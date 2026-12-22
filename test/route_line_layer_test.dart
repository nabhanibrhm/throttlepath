import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:throttlepath/ui/route_line_layer.dart';

void main() {
  test('the line is thin far out, full width up close, and never jumps back', () {
    expect(routeLineWidth(3), 2.5);
    expect(routeLineWidth(11), 2.5);
    expect(routeLineWidth(15), 5);
    expect(routeLineWidth(18), 5);
    for (var z = 3.0; z < 18; z += 0.1) {
      expect(routeLineWidth(z + 0.1), greaterThanOrEqualTo(routeLineWidth(z)));
    }
  });

  testWidgets('zooming restyles the line; panning keeps the same layer',
      (t) async {
    final map = MapController();
    const home = LatLng(-6.24, 106.99);
    await t.pumpWidget(MaterialApp(
      home: FlutterMap(
        mapController: map,
        options: const MapOptions(initialCenter: home, initialZoom: 10),
        children: [
          RouteLineLayer(
            linesFor: (w) => [
              Polyline(
                points: const [home, LatLng(-6.25, 107)],
                strokeWidth: w,
              ),
            ],
          ),
        ],
      ),
    ));
    PolylineLayer layer() =>
        t.widget<PolylineLayer>(find.byWidgetPredicate((w) => w is PolylineLayer));

    final far = layer();
    expect(far.polylines.single.strokeWidth, 2.5);

    map.move(const LatLng(-6.245, 106.995), 10);
    await t.pump();
    expect(identical(layer(), far), isTrue);

    map.move(home, 16);
    await t.pump();
    expect(layer().polylines.single.strokeWidth, 5);
  });
}
