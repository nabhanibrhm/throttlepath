import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:throttlepath/data/database_service.dart';
import 'package:throttlepath/data/models/ride.dart';
import 'package:throttlepath/data/models/track_point.dart';
import 'package:throttlepath/data/models/trip.dart';
import 'package:throttlepath/services/backup_service.dart';

/// Points Isar at the desktop library its own package ships, so these run on real
/// databases with nothing downloaded.
Future<void> _loadIsar() async {
  final config = jsonDecode(
      await File('.dart_tool/package_config.json').readAsString()) as Map;
  final root = (config['packages'] as List).firstWhere(
      (p) => p['name'] == 'isar_community_flutter_libs')['rootUri'] as String;
  final dir = Uri.parse(root).toFilePath();
  await Isar.initializeIsarCore(libraries: {
    Abi.windowsX64: '$dir/windows/libisar.dll',
    Abi.linuxX64: '$dir/linux/libisar.so',
    Abi.macosX64: '$dir/macos/libisar.dylib',
    Abi.macosArm64: '$dir/macos/libisar.dylib',
  });
}

const _schemas = [RideSchema, TrackPointSchema, TripSchema];
const _none =
    DatabaseCounts(rideRows: 0, rides: 0, trips: 0, points: 0, lastRide: null);

void main() {
  late Directory dir;
  File file(String name) => File('${dir.path}/$name');

  setUp(() async => dir = await Directory.systemTemp.createTemp('tp_backup'));
  tearDown(() => dir.delete(recursive: true));

  /// Incompressible, so cutting the packed file is sure to cut data.
  List<int> noise(int n) {
    final r = Random(1);
    return [for (var i = 0; i < n; i++) r.nextInt(256)];
  }

  BackupInfo infoFor(int bytes) => BackupInfo(
        createdAt: DateTime(2026, 12, 22, 20),
        appVersion: '1.3.0',
        counts: _none,
        databaseBytes: bytes,
      );

  Matcher refuses(String words) => throwsA(isA<BackupException>()
      .having((e) => e.message, 'message', contains(words)));

  group('the backup file', () {
    Future<File> packed() async {
      final src = await file('src').writeAsBytes(noise(200000));
      await packBackup(src, file('packed'), infoFor(200000));
      return file('packed');
    }

    test('unpacks to exactly the bytes that went in', () async {
      await unpackBackup(await packed(), file('out'));
      expect(await file('out').readAsBytes(), await file('src').readAsBytes());
    });

    test('is refused when cut off, at any depth', () async {
      final whole = await (await packed()).readAsBytes();
      for (final keep in [whole.length - 1, whole.length ~/ 2, 400, 60]) {
        await file('cut').writeAsBytes(whole.sublist(0, keep));
        await expectLater(
            unpackBackup(file('cut'), file('out')), refuses('damaged'),
            reason: 'kept $keep bytes');
      }
    });

    test('is refused when a byte in the middle has changed', () async {
      final bytes = await (await packed()).readAsBytes();
      bytes[bytes.length ~/ 2] ^= 0xFF;
      await file('bad').writeAsBytes(bytes);
      await expectLater(
          unpackBackup(file('bad'), file('out')), refuses('damaged'));
    });

    test('is refused when it is some other file', () async {
      for (final other in [<int>[], utf8.encode('hello\nworld\n'), noise(9000)]) {
        await file('other').writeAsBytes(other);
        await expectLater(unpackBackup(file('other'), file('out')),
            refuses('not a ThrottlePath backup'));
      }
    });

    test('is refused when a newer app wrote it', () async {
      final header = {...infoFor(1).toJson(), 'format': kBackupFormat + 1};
      await file('newer')
          .writeAsString('THROTTLEPATH-BACKUP\n${jsonEncode(header)}\n');
      await expectLater(
          unpackBackup(file('newer'), file('out')), refuses('newer version'));
    });
  });

  group('the swap', () {
    late RestoreSwap swap;
    setUp(() => swap = RestoreSwap(dir));

    Future<String?> read(File f) async =>
        await f.exists() ? f.readAsString() : null;

    test('does nothing when no restore is waiting', () async {
      await swap.live.writeAsString('mine');
      await swap.apply();
      await swap.confirm();
      expect(await read(swap.live), 'mine');
      expect(await swap.previous.exists(), isFalse);
      expect(await swap.rollBack(), isFalse);
    });

    test('puts the backup in place and keeps what was there', () async {
      await swap.live.writeAsString('mine');
      await swap.pending.writeAsString('backup');
      await file('default.isar-lck').writeAsString('lock');
      await swap.apply();
      await swap.confirm();
      expect(await read(swap.live), 'backup');
      expect(await read(swap.previous), 'mine');
      expect(await file('default.isar-lck').exists(), isFalse);

      await swap.apply(); // the next ordinary launch
      expect(await read(swap.live), 'backup');
    });

    test('a database that will not open is swapped back', () async {
      await swap.live.writeAsString('mine');
      await swap.pending.writeAsString('broken');
      await swap.apply();
      expect(await swap.rollBack(), isTrue);
      expect(await read(swap.live), 'mine');
    });

    test('a launch that died opening it is undone by the next launch', () async {
      await swap.live.writeAsString('mine');
      await swap.pending.writeAsString('broken');
      await swap.apply(); // and then the process is gone, unconfirmed
      await RestoreSwap(dir).apply();
      expect(await read(swap.live), 'mine');
    });

    test('being cut off between the two moves loses nothing', () async {
      // `live` already moved aside, the backup not yet in its place.
      await swap.previous.writeAsString('mine');
      await swap.pending.writeAsString('backup');
      await file('restore_unproven').writeAsString('');
      await swap.apply();
      await swap.confirm();
      expect(await read(swap.live), 'backup');
      expect(await read(swap.previous), 'mine');
    });

    test('undoing twice returns to the restored data', () async {
      await swap.live.writeAsString('mine');
      await swap.pending.writeAsString('backup');
      await swap.apply();
      await swap.confirm();
      for (final expected in ['mine', 'backup']) {
        await swap.previous.rename(swap.pending.path);
        await swap.apply();
        await swap.confirm();
        expect(await read(swap.live), expected);
      }
    });
  });

  group('with a real database', () {
    setUpAll(_loadIsar);

    test('every ride, trip and point comes back unchanged', () async {
      final db = await Isar.open(_schemas,
          directory: dir.path, name: 'source', inspector: false);
      await db.writeTxn(() async {
        final trip = await db.trips.put(Trip()
          ..name = 'Puncak'
          ..createdAt = DateTime(2026, 12, 1));
        for (var r = 0; r < 3; r++) {
          final id = await db.rides.put(Ride()
            ..startTime = DateTime(2026, 12, 1 + r, 6)
            ..name = 'Ride $r, “pagi”'
            ..totalDistanceMeters = 1000.5 * r
            ..durationSeconds = 60
            ..movingSeconds = 50
            ..averageSpeedKmh = 40
            ..maxSpeedKmh = 80
            ..routeBlob = [0.1, 0.2, r / 3]
            ..tripId = r == 0 ? null : trip);
          await db.trackPoints.putAll([
            for (var i = 0; i < 200; i++)
              TrackPoint()
                ..rideId = id
                ..latitude = -6.2 + i * 1e-4
                ..longitude = 106.9
                ..speedMps = i / 7
                ..timestamp = DateTime(2026, 12, 1 + r, 6, 0, i),
          ]);
        }
      });
      Future<List<Object>> dump(Isar d) async => [
            await d.rides.where().exportJson(),
            await d.trips.where().exportJson(),
            await d.trackPoints.where().exportJson(),
          ];
      final before = await dump(db);

      await db.copyToFile(file('copy').path);
      await db.close();
      final counts = await DatabaseService.countsIn(dir.path, 'source');
      expect(counts.rideRows, 3);
      expect(counts.rides, 1);
      expect(counts.trips, 1);
      expect(counts.points, 600);
      expect(counts.lastRide, DateTime(2026, 12, 3, 6));

      await packBackup(
          file('copy'),
          file('packed'),
          BackupInfo(
            createdAt: DateTime(2026, 12, 22),
            appVersion: '1.3.0',
            counts: counts,
            databaseBytes: await file('copy').length(),
          ));
      final info = await unpackBackup(file('packed'), file('restored.isar'));
      expect(info.counts.sameRowsAs(counts), isTrue);
      expect(info.counts.lastRide!.isAtSameMomentAs(counts.lastRide!), isTrue);

      final restored = await Isar.open(_schemas,
          directory: dir.path, name: 'restored', inspector: false);
      expect(await dump(restored), before);
      await restored.close();
    });

    test('a file that is not a database is not counted as one', () async {
      await file('junk.isar').writeAsBytes(noise(65536));
      await expectLater(
          DatabaseService.countsIn(dir.path, 'junk'), throwsA(anything));
    });
  });
}
