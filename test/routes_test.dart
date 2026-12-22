import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:throttlepath/core/units.dart';
import 'package:throttlepath/data/models/ride.dart';
import 'package:throttlepath/data/route_summary.dart';
import 'package:throttlepath/providers/history_providers.dart';
import 'package:throttlepath/providers/settings_providers.dart';
import 'package:throttlepath/theme/app_theme.dart';
import 'package:throttlepath/ui/route_detail_screen.dart';
import 'package:throttlepath/ui/routes_screen.dart';

const _toWork = 'qquh1>qquhd@morning';
const _home = 'qquhd>qquh1@afternoon';

var _id = 0;

/// Run number [n] of a route: later [n] is a later day.
Ride run(int n, int minutes,
        {String? key = _toWork,
        double km = 15,
        String? from = 'Jatiasih, Bekasi',
        String? to = 'Bekasi Barat, Bekasi',
        bool finished = true}) =>
    Ride()
      ..id = ++_id
      ..startTime = DateTime(2026, 12, 1, 5, 23).add(Duration(days: n))
      ..endTime = finished ? DateTime(2026, 12, 1, 6).add(Duration(days: n)) : null
      ..routeKey = key
      ..totalDistanceMeters = km * 1000
      ..durationSeconds = minutes * 60 + 30
      ..movingSeconds = minutes * 60
      ..averageSpeedKmh = 40
      ..maxSpeedKmh = 90
      ..startPlace = from
      ..endPlace = to;

void main() {
  group('grouping', () {
    test('lists routes with enough finished runs, most ridden first', () {
      final routes = summarizeRoutes([
        for (var i = 0; i < 3; i++) run(i, 30, key: _home),
        for (var i = 0; i < 5; i++) run(i, 20),
        for (var i = 0; i < 2; i++) run(i, 20, key: 'a>b@night'),
        run(3, 20, key: 'a>b@night', finished: false),
        for (var i = 0; i < 4; i++) run(i, 20, key: null),
        for (var i = 0; i < 4; i++) run(i, 0, key: 'c>d@night'),
      ]);
      expect([for (final r in routes) r.key], [_toWork, _home]);
      expect(routes.first.runs, hasLength(5));
    });

    test('takes the name most of its runs have', () {
      final route = summarizeRoutes([
        run(3, 20, to: 'Bekasi Selatan, Bekasi'),
        run(2, 20),
        run(1, 20, from: null),
        run(0, 20),
      ]).single;
      expect(route.startPlace, 'Jatiasih, Bekasi');
      expect(route.endPlace, 'Bekasi Barat, Bekasi');
    });
  });

  group('times', () {
    test('usual is the middle run, best the shortest, latest the newest', () {
      final route =
          summarizeRoutes([run(0, 20), run(3, 24), run(1, 18), run(2, 60)])
              .single;
      expect(route.usualSeconds, 22 * 60);
      expect(route.bestSeconds, 18 * 60);
      expect(route.latest.movingSeconds, 24 * 60);
    });

    test('a detour is kept in the list but not in the times', () {
      final route = summarizeRoutes([
        run(0, 5, km: 1.5),
        run(1, 5, km: 1.6),
        run(2, 6, km: 1.5),
        run(3, 39, km: 21.3),
        run(4, 2, km: 0.8),
      ]).single;
      expect(route.runs, hasLength(5));
      expect([for (final r in route.runs) r.isDetour],
          [true, true, false, false, false]);
      expect(route.bestSeconds, 5 * 60);
      expect(route.usualSeconds, 5 * 60);
    });

    test('runs split evenly between two lengths still leave usual times', () {
      final route = summarizeRoutes([
        run(0, 5, km: 1),
        run(1, 5, km: 1),
        run(2, 30, km: 10),
        run(3, 30, km: 10),
      ]).single;
      expect(route.regularRides, hasLength(2));
      expect(route.usualSeconds, 5 * 60);
    });
  });

  group('trend', () {
    List<Ride> days(List<int> minutes) =>
        [for (var i = 0; i < minutes.length; i++) run(i, minutes[i])];

    test('compares the last five runs with the five before', () {
      final faster =
          summarizeRoutes(days([99, 25, 25, 25, 25, 25, 22, 22, 22, 22, 50]))
              .single;
      expect(faster.trendSeconds, -180);
      expect(routeTakeaway(faster), contains('3:00 faster'));

      final slower =
          summarizeRoutes(days([20, 20, 20, 20, 20, 22, 22, 22, 22, 22])).single;
      expect(routeTakeaway(slower), contains('2:00 slower'));
    });

    test('says nothing until there are ten, and calls noise the same', () {
      final few = summarizeRoutes(days([20, 20, 20, 20, 20, 20, 20])).single;
      expect(few.trendSeconds, isNull);
      expect(routeTakeaway(few), startsWith('3 more runs'));

      final same = summarizeRoutes(days(List.filled(10, 20))).single;
      expect(routeTakeaway(same), contains('about as long'));
    });
  });

  group('screens', () {
    Future<void> pump(WidgetTester t, Widget screen, List<Ride> rides,
        {ThemeData? theme}) async {
      t.view.physicalSize = const Size(353 * 3, 760 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(ProviderScope(
        overrides: [
          routesProvider.overrideWith((ref) async => summarizeRoutes(rides)),
          speedUnitProvider
              .overrideWith((ref) => SpeedUnitController(SpeedUnit.kmh)),
        ],
        child: MaterialApp(theme: theme ?? buildDarkTheme(), home: screen),
      ));
      await t.pumpAndSettle();
    }

    testWidgets('a route opens to its times and runs', (t) async {
      await pump(t, const RoutesScreen(), [
        run(0, 20),
        run(1, 18),
        run(2, 21),
        run(3, 45, km: 30),
      ]);
      expect(find.text('MORNING'), findsOneWidget);
      expect(find.text('Jatiasih, Bekasi → Bekasi Barat, Bekasi'),
          findsOneWidget);
      expect(find.text('4 runs · 15.0 km · best 18:00'), findsOneWidget);

      await t.tap(find.text('MORNING'));
      await t.pumpAndSettle();
      expect(find.text('Morning route'), findsOneWidget);
      expect(find.text('BEST'), findsOneWidget);
      expect(find.textContaining('1 detour left out'), findsOneWidget);
      await t.scrollUntilVisible(find.text('best'), 200);
      expect(find.text('best'), findsOneWidget);
      expect(find.text('detour'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('no repeated routes yet says how to get one', (t) async {
      await pump(t, const RoutesScreen(), [run(0, 20)]);
      expect(find.textContaining('No routes yet'), findsOneWidget);
    });

    testWidgets('identical times and many runs both draw', (t) async {
      for (final n in [3, 91]) {
        await pump(t, RouteDetailScreen(key: ValueKey(n), routeKey: _toWork),
            [for (var i = 0; i < n; i++) run(i, 20)],
            theme: buildLightTheme());
        expect(t.takeException(), isNull, reason: '$n runs');
      }
    });
  });

  test('a run from another year shows it', () {
    final now = DateTime(2027, 1, 5);
    expect(runDate(DateTime(2026, 12, 22, 5, 23), now: now),
        'Dec 22, 2026 · 05:23');
    expect(runDate(DateTime(2027, 1, 2, 17, 4), now: now), 'Jan 2 · 17:04');
  });
}
