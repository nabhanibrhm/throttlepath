package id.co.opentrack.throttlepath

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES20
import android.os.Handler
import android.os.Looper
import android.view.Surface
import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.BinaryCodec
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors

/**
 * Turns frames drawn by Flutter into an H.264 MP4.
 *
 * Frames arrive as RGBA and reach the encoder through a GL texture on its input
 * surface, so the phone's own hardware does the colour conversion. Everything runs
 * on one background thread because a GL context belongs to the thread it was made
 * current on.
 */
class ReplayEncoder(messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {

    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    @Volatile
    private var session: Session? = null

    init {
        MethodChannel(messenger, "id.co.opentrack.throttlepath/replay")
            .setMethodCallHandler(this)
        BasicMessageChannel(
            messenger, "id.co.opentrack.throttlepath/replay_frames", BinaryCodec.INSTANCE_DIRECT,
        ).setMessageHandler { rgba, reply -> onFrame(rgba, reply) }
    }

    /** Answers with nothing when the frame went in, or with what went wrong. */
    private fun onFrame(rgba: ByteBuffer?, reply: BasicMessageChannel.Reply<ByteBuffer>) {
        val target = session
        val error = runCatching {
            // The buffer is only lent until this returns, so it is copied here. The
            // sender waits for each answer, so the last copy is no longer in use.
            target!!.load(rgba!!)
        }.exceptionOrNull()
        if (error != null) {
            reply.reply(message(error))
            return
        }
        worker.execute {
            val failure = runCatching { target!!.frame() }.exceptionOrNull()
            main.post { reply.reply(failure?.let(::message)) }
        }
    }

    /** Flutter reads a reply up to its position, from a direct buffer only. */
    private fun message(error: Throwable): ByteBuffer {
        val text = error.toString().toByteArray()
        return ByteBuffer.allocateDirect(text.size).put(text)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val work: () -> Unit = when (call.method) {
            "start" -> {
                {
                    session?.abandon()
                    session = null
                    session = Session(
                        File(call.argument<String>("path")!!),
                        call.argument<Int>("width")!!,
                        call.argument<Int>("height")!!,
                        call.argument<Int>("fps")!!,
                        call.argument<Int>("bitrate")!!,
                    )
                }
            }
            "finish" -> {
                {
                    session!!.finish()
                    session = null
                }
            }
            "cancel" -> {
                {
                    session?.abandon()
                    session = null
                }
            }
            else -> {
                result.notImplemented()
                return
            }
        }
        worker.execute {
            try {
                work()
                main.post { result.success(null) }
            } catch (e: Exception) {
                main.post { result.error("replay_${call.method}", e.toString(), null) }
            }
        }
    }

    /** One video being written. */
    private class Session(
        private val file: File,
        private val width: Int,
        private val height: Int,
        private val fps: Int,
        bitrate: Int,
    ) {
        private val info = MediaCodec.BufferInfo()
        private val pixels = ByteBuffer.allocateDirect(width * height * 4)
        private var codec: MediaCodec? = null
        private var muxer: MediaMuxer? = null
        private var input: Surface? = null
        private var display: EGLDisplay = EGL14.EGL_NO_DISPLAY
        private var context: EGLContext = EGL14.EGL_NO_CONTEXT
        private var window: EGLSurface = EGL14.EGL_NO_SURFACE
        private var track = -1
        private var frames = 0L

        init {
            try {
                file.delete()
                val format = MediaFormat.createVideoFormat(MIME, width, height).apply {
                    setInteger(
                        MediaFormat.KEY_COLOR_FORMAT,
                        MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface,
                    )
                    setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
                    setInteger(MediaFormat.KEY_FRAME_RATE, fps)
                    setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
                }
                val encoder = MediaCodec.createEncoderByType(MIME)
                codec = encoder
                encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                input = encoder.createInputSurface()
                encoder.start()
                muxer = MediaMuxer(file.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                openGl()
            } catch (e: Exception) {
                abandon()
                throw e
            }
        }

        /** Takes in the pixels that [frame] will encode. */
        fun load(rgba: ByteBuffer) {
            require(rgba.remaining() == pixels.capacity()) { "Frame is ${rgba.remaining()} bytes" }
            pixels.clear()
            pixels.put(rgba)
            pixels.flip()
        }

        fun frame() {
            GLES20.glTexSubImage2D(
                GLES20.GL_TEXTURE_2D, 0, 0, 0, width, height,
                GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels,
            )
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            EGLExt.eglPresentationTimeANDROID(
                display, window, frames * 1_000_000_000L / fps,
            )
            check(EGL14.eglSwapBuffers(display, window)) { "eglSwapBuffers failed" }
            frames++
            drain(false)
        }

        fun finish() {
            try {
                codec!!.signalEndOfInputStream()
                drain(true)
                muxer!!.stop()
            } catch (e: Exception) {
                abandon()
                throw e
            }
            release()
        }

        /** Stops wherever it had got to and leaves no half-written file behind. */
        fun abandon() {
            release()
            file.delete()
        }

        private fun drain(toEnd: Boolean) {
            val encoder = codec!!
            while (true) {
                val index = encoder.dequeueOutputBuffer(info, if (toEnd) 10_000L else 0L)
                if (index == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    if (toEnd) continue else return
                }
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    track = muxer!!.addTrack(encoder.outputFormat)
                    muxer!!.start()
                    continue
                }
                if (index < 0) continue
                val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                if (!config && info.size > 0) {
                    val data = encoder.getOutputBuffer(index)!!
                    data.position(info.offset)
                    data.limit(info.offset + info.size)
                    muxer!!.writeSampleData(track, data, info)
                }
                encoder.releaseOutputBuffer(index, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
            }
        }

        private fun openGl() {
            display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            val version = IntArray(2)
            check(EGL14.eglInitialize(display, version, 0, version, 1)) { "eglInitialize" }
            val configs = arrayOfNulls<EGLConfig>(1)
            val found = IntArray(1)
            EGL14.eglChooseConfig(
                display,
                intArrayOf(
                    EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8,
                    EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
                    EGL_RECORDABLE_ANDROID, 1, EGL14.EGL_NONE,
                ),
                0, configs, 0, 1, found, 0,
            )
            check(found[0] > 0) { "No recordable EGL config" }
            context = EGL14.eglCreateContext(
                display, configs[0], EGL14.EGL_NO_CONTEXT,
                intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0,
            )
            window = EGL14.eglCreateWindowSurface(
                display, configs[0], input, intArrayOf(EGL14.EGL_NONE), 0,
            )
            check(EGL14.eglMakeCurrent(display, window, window, context)) { "eglMakeCurrent" }

            val program = GLES20.glCreateProgram()
            GLES20.glAttachShader(program, shader(GLES20.GL_VERTEX_SHADER, VERTEX))
            GLES20.glAttachShader(program, shader(GLES20.GL_FRAGMENT_SHADER, FRAGMENT))
            GLES20.glLinkProgram(program)
            GLES20.glUseProgram(program)
            // x, y, then the texture position. Flutter's first row is the top one.
            val corners = floatArrayOf(
                -1f, -1f, 0f, 1f, 1f, -1f, 1f, 1f, -1f, 1f, 0f, 0f, 1f, 1f, 1f, 0f,
            )
            val buffer = ByteBuffer.allocateDirect(corners.size * 4)
                .order(ByteOrder.nativeOrder()).asFloatBuffer().put(corners)
            for ((name, offset) in listOf("position" to 0, "corner" to 2)) {
                val at = GLES20.glGetAttribLocation(program, name)
                buffer.position(offset)
                GLES20.glVertexAttribPointer(at, 2, GLES20.GL_FLOAT, false, 16, buffer)
                GLES20.glEnableVertexAttribArray(at)
            }
            val texture = IntArray(1)
            GLES20.glGenTextures(1, texture, 0)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, texture[0])
            for (p in listOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) {
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, p, GLES20.GL_NEAREST)
            }
            for (p in listOf(GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_TEXTURE_WRAP_T)) {
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, p, GLES20.GL_CLAMP_TO_EDGE)
            }
            GLES20.glTexImage2D(
                GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, width, height, 0,
                GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, null,
            )
            GLES20.glViewport(0, 0, width, height)
            val error = GLES20.glGetError()
            check(error == GLES20.GL_NO_ERROR) { "GL error $error" }
        }

        private fun shader(type: Int, source: String): Int {
            val shader = GLES20.glCreateShader(type)
            GLES20.glShaderSource(shader, source)
            GLES20.glCompileShader(shader)
            val ok = IntArray(1)
            GLES20.glGetShaderiv(shader, GLES20.GL_COMPILE_STATUS, ok, 0)
            check(ok[0] != 0) { GLES20.glGetShaderInfoLog(shader) }
            return shader
        }

        /** Safe at any stage, including halfway through opening. */
        private fun release() {
            if (display != EGL14.EGL_NO_DISPLAY) {
                EGL14.eglMakeCurrent(
                    display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT,
                )
                if (window != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display, window)
                if (context != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(display, context)
                EGL14.eglReleaseThread()
                // Not eglTerminate: the display is shared with Flutter's renderer.
                display = EGL14.EGL_NO_DISPLAY
            }
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            runCatching { muxer?.release() }
            runCatching { input?.release() }
            codec = null
            muxer = null
            input = null
        }
    }

    private companion object {
        const val MIME = MediaFormat.MIMETYPE_VIDEO_AVC
        const val EGL_RECORDABLE_ANDROID = 0x3142
        const val VERTEX = """
            attribute vec4 position;
            attribute vec2 corner;
            varying vec2 at;
            void main() { gl_Position = position; at = corner; }
        """
        const val FRAGMENT = """
            precision mediump float;
            varying highp vec2 at;
            uniform sampler2D frame;
            void main() { gl_FragColor = vec4(texture2D(frame, at).rgb, 1.0); }
        """
    }
}
