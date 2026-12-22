import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../data/database_service.dart';
import 'settings_service.dart';
import 'share_channel.dart';
import 'tracking_service.dart';

/// A backup or restore that could not go ahead, worded for the rider.
class BackupException implements Exception {
  const BackupException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// What a backup file says it holds. Written ahead of the data so a restore can
/// refuse a wrong or newer file before unpacking it, and check the result after.
class BackupInfo {
  const BackupInfo({
    required this.createdAt,
    required this.appVersion,
    required this.counts,
    required this.databaseBytes,
  });

  final DateTime createdAt;
  final String appVersion;
  final DatabaseCounts counts;

  /// Size of the unpacked database. A cut-off gzip stream can unpack without an
  /// error, so this is what catches one.
  final int databaseBytes;

  Map<String, Object?> toJson() => {
        'format': kBackupFormat,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'appVersion': appVersion,
        'rows': counts.rideRows,
        'rides': counts.rides,
        'trips': counts.trips,
        'points': counts.points,
        'lastRide': counts.lastRide?.toUtc().toIso8601String(),
        'bytes': databaseBytes,
      };

  static BackupInfo fromJson(Map<String, dynamic> m) {
    if ((m['format'] as int) > kBackupFormat) {
      throw const BackupException(
          'This backup is from a newer version of ThrottlePath. Update the app '
          'first.');
    }
    final last = m['lastRide'] as String?;
    return BackupInfo(
      createdAt: DateTime.parse(m['createdAt'] as String),
      appVersion: m['appVersion'] as String,
      counts: DatabaseCounts(
        rideRows: m['rows'] as int,
        rides: m['rides'] as int,
        trips: m['trips'] as int,
        points: m['points'] as int,
        lastRide: last == null ? null : DateTime.parse(last),
      ),
      databaseBytes: m['bytes'] as int,
    );
  }
}

/// Raise this whenever a change to an Isar model or to the file layout means an
/// older build could not read the result. An older build then refuses the file
/// instead of silently dropping the fields it does not know.
const int kBackupFormat = 1;

const String _magic = 'THROTTLEPATH-BACKUP';
const _notABackup =
    BackupException('That file is not a ThrottlePath backup.');
const _damaged = BackupException(
    'That backup is damaged or incomplete. Nothing on this phone was changed.');

/// Writes [database] to [target]: a marker line, a line of JSON, then the gzipped
/// database.
Future<void> packBackup(File database, File target, BackupInfo info) async {
  final sink = target.openWrite();
  try {
    sink.write('$_magic\n${jsonEncode(info.toJson())}\n');
    await sink.addStream(database.openRead().transform(gzip.encoder));
  } finally {
    await sink.close();
  }
}

/// Reads and checks [backup]'s header, and says where its data begins.
Future<({BackupInfo info, int dataStart})> _readHeader(File backup) async {
  // The header is a few hundred bytes. Bounded, so picking a film by mistake
  // does not read a film.
  final head = <int>[];
  await for (final chunk in backup.openRead(0, 4096)) {
    head.addAll(chunk);
  }
  final first = head.indexOf(10);
  if (first < 0 || latin1.decode(head.sublist(0, first)) != _magic) {
    throw _notABackup;
  }
  final second = head.indexOf(10, first + 1);
  if (second < 0) throw _damaged;
  try {
    final json = jsonDecode(utf8.decode(head.sublist(first + 1, second)));
    return (
      info: BackupInfo.fromJson(json as Map<String, dynamic>),
      dataStart: second + 1,
    );
  } on BackupException {
    rethrow;
  } catch (_) {
    throw _damaged;
  }
}

/// Unpacks [backup] into [target] and checks it arrived whole.
Future<BackupInfo> unpackBackup(File backup, File target) async {
  final (:info, :dataStart) = await _readHeader(backup);
  // Gzip ends with its checksum and then the unpacked size. The decoder skips the
  // checksum without a word when the end is missing, so the end is checked first.
  final length = await backup.length();
  if (length < dataStart + 8) throw _damaged;
  final tail = await backup.openRead(length - 4).expand((b) => b).toList();
  final size = ByteData.sublistView(Uint8List.fromList(tail))
      .getUint32(0, Endian.little);
  if (size != info.databaseBytes & 0xFFFFFFFF) throw _damaged;

  // Not an IOSink: closing one after its stream failed throws an error of its
  // own, which would hide the reason.
  final out = await target.open(mode: FileMode.write);
  try {
    await for (final chunk
        in backup.openRead(dataStart).transform(gzip.decoder)) {
      await out.writeFrom(chunk);
    }
  } on FormatException {
    throw _damaged; // failed gzip's checksum
  } finally {
    await out.close();
  }
  if (await target.length() != info.databaseBytes) throw _damaged;
  return info;
}

/// The file moves that put a restored database in place, kept apart from Isar and
/// the platform so every interruption can be tested.
///
/// The live database can only be replaced while nothing has it open, and both the
/// UI and the recording isolate open it. So a restore is only *staged* while the
/// app runs, and [apply] swaps it in at the next launch, before the first open.
/// The old database is always moved aside, never deleted.
class RestoreSwap {
  RestoreSwap(this.directory);

  final Directory directory;

  File _file(String name) => File('${directory.path}/$name');
  File get live => _file('default.isar');
  File get pending => _file('pending_restore.isar');

  /// What was live before the last swap.
  File get previous => _file('before_restore.isar');

  /// Present from the swap until the swapped database has opened once. Finding it
  /// at launch means that open took the app down with it.
  File get _unproven => _file('restore_unproven');

  /// Swaps a staged database in, or undoes a swap that never opened. Safe to
  /// repeat after being cut off at any step.
  Future<void> apply() async {
    if (await pending.exists()) {
      await _unproven.writeAsString('', flush: true);
      // Absent when a previous attempt was cut off between the two moves; the
      // rider's data is then already in `previous` and must not be overwritten.
      if (await live.exists()) await _move(live, previous);
      await _move(pending, live);
    } else if (await _unproven.exists()) {
      await rollBack();
    }
  }

  /// The swapped database opened: stop treating it as suspect.
  Future<void> confirm() async {
    if (await _unproven.exists()) await _unproven.delete();
  }

  /// Puts the previous database back. False when there is no unproven swap.
  Future<bool> rollBack() async {
    if (!await _unproven.exists()) return false;
    final hadPrevious = await previous.exists();
    if (hadPrevious) await _move(previous, live);
    await _unproven.delete();
    return hadPrevious;
  }

  /// Renames within one folder, so it either happens or it does not.
  Future<void> _move(File from, File to) async {
    await _deleteLock(from);
    await _deleteLock(to);
    await from.rename(to.path);
  }

  Future<void> _deleteLock(File database) async {
    final lock = File('${database.path}-lck');
    if (await lock.exists()) await lock.delete();
  }
}

/// Backs up every ride, trip and GPS point to one file, and restores from it.
class BackupService {
  BackupService._();

  static const _checkName = 'restore_check';

  static Future<RestoreSwap> _swap() async =>
      RestoreSwap(await getApplicationDocumentsDirectory());

  /// Opens the database at launch, first finishing any restore that is waiting.
  static Future<void> openDatabase() async {
    final swap = await _swap();
    // A ride survives the UI being closed, and its isolate has the file open.
    final recording = await TrackingService.instance.isTracking();
    if (!recording) await swap.apply();
    try {
      await DatabaseService.instance.open();
    } catch (_) {
      if (recording || !await swap.rollBack()) rethrow;
      await DatabaseService.instance.open();
    }
    if (!recording) await swap.confirm();
  }

  static Future<void> _refuseWhileRecording() async {
    if (await TrackingService.instance.isTracking()) {
      throw const BackupException('Finish your ride first, then try again.');
    }
  }

  static Future<Directory> _workFolder() async {
    final dir = await ShareChannel.cacheFolder('backup');
    // Left behind if the app was closed mid-way; each is the size of the history.
    await for (final f in dir.list()) {
      await f.delete(recursive: true);
    }
    return dir;
  }

  /// Saves a backup wherever the rider picks. Null when they cancel.
  static Future<DatabaseCounts?> backUp() async {
    await _refuseWhileRecording();
    final db = DatabaseService.instance;
    final counts = await db.counts();
    if (counts.rideRows == 0) {
      throw const BackupException('There are no rides to back up yet.');
    }
    final now = DateTime.now();
    final work = await _workFolder();
    try {
      final copy = File('${work.path}/copy.isar');
      final packed = File('${work.path}/packed');
      await db.isar.copyToFile(copy.path);
      final info = BackupInfo(
        createdAt: now,
        appVersion: (await PackageInfo.fromPlatform()).version,
        counts: counts,
        databaseBytes: await copy.length(),
      );
      await _packOffThread(copy, packed, info);

      String two(int n) => n.toString().padLeft(2, '0');
      final saved = await ShareChannel.channel.invokeMethod<bool>(
        'saveDocument',
        {
          'filePath': packed.path,
          'fileName': 'throttlepath-${now.year}-${two(now.month)}-'
              '${two(now.day)}.tpbackup',
        },
      );
      if (saved != true) return null;
      await SettingsService.instance.saveLastBackup(now);
      return counts;
    } finally {
      await work.delete(recursive: true);
    }
  }

  // Separate functions so each isolate's closure captures only its arguments.
  static Future<void> _packOffThread(File from, File to, BackupInfo info) =>
      Isolate.run(() => packBackup(from, to, info));

  static Future<BackupInfo> _unpackOffThread(File from, File to) =>
      Isolate.run(() => unpackBackup(from, to));

  /// Lets the rider pick a backup and proves it is usable, without touching any
  /// current data. Null when they cancel. Follow with [restoreChecked].
  static Future<BackupInfo?> pickAndCheck() async {
    await _refuseWhileRecording();
    final work = await _workFolder();
    try {
      final picked = File('${work.path}/picked');
      final chosen = await ShareChannel.channel
          .invokeMethod<bool>('openDocument', {'filePath': picked.path});
      if (chosen != true) return null;

      final candidate = File('${work.path}/$_checkName.isar');
      final info = await _unpackOffThread(picked, candidate);
      final DatabaseCounts found;
      try {
        found = await DatabaseService.countsIn(work.path, _checkName);
      } catch (_) {
        throw _damaged;
      }
      if (!found.sameRowsAs(info.counts)) throw _damaged;
      await picked.delete();
      return info;
    } catch (_) {
      await work.delete(recursive: true);
      rethrow;
    }
  }

  /// Replaces everything with the backup [pickAndCheck] just approved, by
  /// restarting the app. Only returns by throwing.
  static Future<void> restoreChecked() async {
    await _refuseWhileRecording();
    final swap = await _swap();
    final work = await ShareChannel.cacheFolder('backup');
    // Copied beside the database and only then renamed: a half-written file must
    // never carry the name that [RestoreSwap.apply] acts on.
    final partial = File('${swap.directory.path}/pending_restore.part');
    try {
      await File('${work.path}/$_checkName.isar').copy(partial.path);
      await partial.rename(swap.pending.path);
    } catch (_) {
      if (await partial.exists()) await partial.delete();
      rethrow;
    } finally {
      await work.delete(recursive: true);
    }
    await _restart(onFailure: () => swap.pending.delete());
  }

  static Future<void> discardChecked() async =>
      (await ShareChannel.cacheFolder('backup')).delete(recursive: true);

  static Future<bool> canUndo() async => (await _swap()).previous.exists();

  /// Goes back to what was here before the last restore. What is live now takes
  /// its place, so an undo can itself be undone.
  static Future<void> undoRestore() async {
    await _refuseWhileRecording();
    final swap = await _swap();
    await swap.previous.rename(swap.pending.path);
    await _restart(
        onFailure: () => swap.pending.rename(swap.previous.path));
  }

  /// A staged file must not outlive a failed restart: rides recorded in the
  /// meantime would be swapped out at some later launch.
  static Future<void> _restart(
      {required Future<void> Function() onFailure}) async {
    try {
      await ShareChannel.channel.invokeMethod('restartApp');
    } catch (_) {
      await onFailure();
      rethrow;
    }
  }
}
