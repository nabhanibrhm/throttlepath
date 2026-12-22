package id.co.opentrack.throttlepath

import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

class MainActivity : FlutterActivity() {

    private val channelName = "id.co.opentrack.throttlepath/share"
    private val instagramPackage = "com.instagram.android"

    /**
     * Picture-in-Picture bridge. Held as a field because it has to be reachable
     * from the activity lifecycle callbacks below, unlike the fire-and-forget
     * channels set up alongside it.
     */
    private var pip: PipController? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Constellation status for the acquiring readout. Registers itself as an
        // EventChannel stream handler; it holds no GNSS resources until Dart
        // subscribes.
        GnssStatusStreamer(applicationContext, flutterEngine.dartExecutor.binaryMessenger)

        pip = PipController(this, flutterEngine.dartExecutor.binaryMessenger)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareToInstagram" -> handleShare(call.argument("filePath"),
                        call.argument("topColor"), call.argument("bottomColor"), result)
                    "saveToGallery" -> handleSaveToGallery(call.argument("filePath"), result)
                    "shareFile" -> handleShareFile(call.argument("filePath"),
                        call.argument("mimeType"), call.argument("title"), result)
                    "openMaps" -> handleOpenMaps(call.argument("url"), result)
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Home or Recents pressed. The only entry point for PiP on this API level —
     * `setAutoEnterEnabled` is API 31+ and the test device is API 28.
     */
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        pip?.onUserLeaveHint()
    }

    /**
     * Relayed to Dart so it can swap the widget tree between the full app and the
     * compact PiP card.
     *
     * The manifest's `configChanges` list already absorbs the screen-size/density
     * changes a PiP resize causes, so the activity is *not* recreated around this
     * callback and the in-progress ride's UI state survives it.
     */
    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pip?.onPipModeChanged(isInPictureInPictureMode)
    }

    private fun handleShare(
        filePath: String?,
        topColor: String?,
        bottomColor: String?,
        result: MethodChannel.Result,
    ) {
        if (filePath.isNullOrEmpty()) {
            result.error("no_path", "filePath is required", null)
            return
        }
        val file = File(filePath)
        if (!file.exists()) {
            result.error("missing_file", "Share image not found: $filePath", null)
            return
        }

        val uri: Uri = try {
            FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        } catch (e: IllegalArgumentException) {
            result.error("provider_error", e.message, null)
            return
        }

        // Try Instagram Stories first; fall back to the system share sheet.
        if (shareToInstagramStory(uri, topColor, bottomColor)) {
            result.success("story")
        } else {
            shareViaChooser(uri)
            result.success("chooser")
        }
    }

    /**
     * Launches the Instagram Stories composer with our PNG as an interactive
     * sticker over a colour gradient. Returns false if Instagram can't handle it
     * (not installed / older version), so the caller can fall back.
     */
    private fun shareToInstagramStory(uri: Uri, top: String?, bottom: String?): Boolean {
        val intent = Intent("com.instagram.share.ADD_TO_STORY").apply {
            setPackage(instagramPackage)
            // Instagram's ADD_TO_STORY filter matches on a MIME type; without it
            // the intent won't resolve (even with the extras below).
            type = "image/png"
            putExtra("interactive_asset_uri", uri)
            if (!top.isNullOrEmpty()) putExtra("top_background_color", top)
            if (!bottom.isNullOrEmpty()) putExtra("bottom_background_color", bottom)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }

        // Instagram reads interactive_asset_uri in its own process — grant it
        // explicitly in addition to the intent flag.
        grantUriPermission(
            instagramPackage, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION
        )

        // Launch directly and let ActivityNotFoundException drive the fallback —
        // more reliable than resolveActivity(), which is finicky for custom
        // actions / package visibility.
        return try {
            startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            false
        }
    }

    /** Standard Android share sheet fallback (image/png). */
    private fun shareViaChooser(uri: Uri) {
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "image/png"
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(send, "Share ride"))
    }

    /**
     * Opens a Google Maps link in the Maps app, or in whatever handles web links
     * when Maps is missing or disabled.
     */
    private fun handleOpenMaps(url: String?, result: MethodChannel.Result) {
        if (url.isNullOrEmpty()) {
            result.error("no_url", "url is required", null)
            return
        }
        val view = Intent(Intent.ACTION_VIEW, Uri.parse(url))
        try {
            startActivity(Intent(view).setPackage("com.google.android.apps.maps"))
            result.success(null)
        } catch (e: ActivityNotFoundException) {
            try {
                startActivity(view)
                result.success(null)
            } catch (e: ActivityNotFoundException) {
                result.error("no_target", "Nothing on this device can open maps", null)
            }
        }
    }

    /**
     * Sends an arbitrary cached file out through the system share sheet.
     *
     * The image path above is Instagram-specific (ADD_TO_STORY, a PNG MIME type,
     * an explicit package grant); GPX has no single destination — a rider mails it
     * to themselves, drops it in Drive, or opens it in a mapping app — so this
     * takes the MIME type from the caller and always shows the chooser.
     */
    private fun handleShareFile(
        filePath: String?,
        mimeType: String?,
        title: String?,
        result: MethodChannel.Result,
    ) {
        if (filePath.isNullOrEmpty()) {
            result.error("no_path", "filePath is required", null)
            return
        }
        val file = File(filePath)
        if (!file.exists()) {
            result.error("missing_file", "File not found: $filePath", null)
            return
        }

        val uri: Uri = try {
            FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        } catch (e: IllegalArgumentException) {
            result.error("provider_error", e.message, null)
            return
        }

        val label = title ?: "Share"
        val send = Intent(Intent.ACTION_SEND).apply {
            type = mimeType ?: "*/*"
            putExtra(Intent.EXTRA_STREAM, uri)
            putExtra(Intent.EXTRA_SUBJECT, label)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            startActivity(Intent.createChooser(send, label))
            result.success(null)
        } catch (e: ActivityNotFoundException) {
            result.error("no_target", "Nothing on this device can receive the file", null)
        }
    }

    /**
     * Copies the rendered PNG into the device's Photos app via MediaStore, in a
     * "ThrottlePath" album (Android 10+). On Android 9 and below, MediaStore
     * inserts need the legacy WRITE_EXTERNAL_STORAGE permission — if that's
     * missing, the insert throws and we report "permission_denied" so the Dart
     * side can request it and retry, rather than declaring/requesting it
     * upfront on every Android version.
     */
    private fun handleSaveToGallery(filePath: String?, result: MethodChannel.Result) {
        if (filePath.isNullOrEmpty()) {
            result.error("no_path", "filePath is required", null)
            return
        }
        val file = File(filePath)
        if (!file.exists()) {
            result.error("missing_file", "Share image not found: $filePath", null)
            return
        }

        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "throttlepath_${System.currentTimeMillis()}.png")
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/ThrottlePath")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }

        val itemUri = try {
            contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
        } catch (e: SecurityException) {
            result.error("permission_denied", e.message, null)
            return
        }
        if (itemUri == null) {
            result.error("save_failed", "MediaStore insert returned null", null)
            return
        }

        try {
            contentResolver.openOutputStream(itemUri)?.use { out ->
                file.inputStream().use { input -> input.copyTo(out) }
            } ?: throw IOException("Could not open output stream")

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val donePending = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
                contentResolver.update(itemUri, donePending, null, null)
            }
            result.success(null)
        } catch (e: Exception) {
            contentResolver.delete(itemUri, null, null)
            result.error("save_failed", e.message, null)
        }
    }
}
