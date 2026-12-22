import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:throttlepath/core/maps_directions.dart';
import 'package:throttlepath/services/share_channel.dart';
import 'package:throttlepath/theme/app_theme.dart';
import 'package:throttlepath/ui/maps_directions_sheet.dart';

/// East for ~5.5 km, then south for ~5.5 km, one fix every ~55 m.
final _corner = [
  for (var i = 0; i <= 100; i++) LatLng(-6.2, 106.9 + i * 0.0005),
  for (var i = 1; i <= 100; i++) LatLng(-6.2 - i * 0.0005, 106.95),
];

/// A staircase with far more turns than a link has stops for.
final _stairs = [
  for (var i = 0; i < 40; i++) ...[
    LatLng(-6.2 - i * 0.01, 106.9 + i * 0.01),
    LatLng(-6.2 - i * 0.01, 106.91 + i * 0.01),
  ],
];

void main() {
  test('a straight ride needs no stops and a corner needs exactly one', () {
    expect(shapeStops(_corner.sublist(0, 101)), isEmpty);
    expect(shapeStops(_corner), [_corner[100]]);
    expect(shapeStops(const []), isEmpty);
  });

  test('stops never exceed the limit and stay in riding order', () {
    final stops = shapeStops(_stairs);
    expect(stops, hasLength(kMaxMapsStops));
    final order = [for (final s in stops) _stairs.indexOf(s)];
    expect(order, [...order]..sort());
  });

  test('the way back ends at the start, reversed, from wherever the rider is',
      () {
    final q = wayBackSameRoads(_stairs).queryParameters;
    expect(q['api'], '1');
    expect(q['destination'], '-6.20000,106.90000');
    expect(q['travelmode'], 'two-wheeler');
    expect(q.containsKey('origin'), isFalse);
    final lats = [
      for (final s in q['waypoints']!.split('|')) double.parse(s.split(',')[0]),
    ];
    expect(lats.first, lessThan(lats.last), reason: 'far end comes first');

    expect(wayBackFastest(_stairs).queryParameters.containsKey('waypoints'),
        isFalse);
  });

  test('riding again passes the start and stays inside the link limits', () {
    final url = rideAgain(_stairs);
    final stops = url.queryParameters['waypoints']!.split('|');
    expect(stops.first, '-6.20000,106.90000');
    expect(stops.length, lessThanOrEqualTo(kMaxMapsStops));
    expect('$url'.length, lessThan(2048));
  });

  group('the sheet', () {
    final sent = <String>[];
    setUp(() {
      sent.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ShareChannel.channel, (call) async {
        if (call.method != 'openMaps') throw MissingPluginException();
        sent.add((call.arguments as Map)['url'] as String);
        return null;
      });
    });

    Future<void> open(WidgetTester t, List<LatLng> path, {bool live = false}) async {
      await t.pumpWidget(MaterialApp(
        theme: buildDarkTheme(),
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => showMapsDirections(c, path: path, live: live),
              child: const Text('go'),
            ),
          ),
        ),
      ));
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
    }

    testWidgets('sends the chosen link to Google Maps', (t) async {
      await open(t, _corner);
      await t.tap(find.text('Way back, same roads'));
      await t.pumpAndSettle();
      expect(sent, ['${wayBackSameRoads(_corner)}']);
    });

    testWidgets('a finished round trip has no way back to offer', (t) async {
      await open(t, [..._corner, ..._corner.reversed]);
      expect(find.text('Way back, same roads'), findsNothing);
      expect(find.text('Ride it again'), findsOneWidget);
    });

    testWidgets('mid-ride offers the way back but not a repeat', (t) async {
      await open(t, [..._corner, ..._corner.reversed], live: true);
      expect(find.text('Way back, same roads'), findsOneWidget);
      expect(find.text('Ride it again'), findsNothing);
    });

    testWidgets('an empty track says so instead of opening Maps', (t) async {
      await open(t, const []);
      expect(find.text('There is no route to open yet.'), findsOneWidget);
      expect(sent, isEmpty);
    });
  });
}
