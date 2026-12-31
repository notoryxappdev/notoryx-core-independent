import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/corridor.dart';
import 'package:notoryx_core/radio/radio.dart';

void main() {
  test('every offered size is one the radio has', () {
    for (final km in corridorSendKm) {
      final circle = AreaCircle(
        latitude: 0,
        longitude: 0,
        radiusCode: corridorRadiusCode(km),
      );
      expect(circle.radiusKm, km);
    }
  });

  test('inside means within any of the circles', () {
    const circles = [
      AreaCircle(latitude: 35, longitude: -80, radiusCode: 3),
      AreaCircle(latitude: 35.1, longitude: -80, radiusCode: 3),
    ];
    expect(insideCorridor(const LatLng(35.13, -80), circles), isTrue);
    expect(insideCorridor(const LatLng(35.2, -80), circles), isFalse);
    expect(insideCorridor(const LatLng(35, -80), const []), isFalse);
    // The other side of the world, where an exact sum finds no answer.
    expect(
      insideCorridor(const LatLng(0.5, 179.7), const [
        AreaCircle(latitude: 0, longitude: 0),
      ]),
      isFalse,
    );
    expect(
      insideCorridor(const LatLng(-40, 10), const [
        AreaCircle(latitude: 0, longitude: 0, radiusCode: unlimitedRadiusCode),
      ]),
      isTrue,
    );
  });

  test('the plan says how sure it is', () {
    AreaRoute route(int reason) => AreaRoute(reason: reason, circles: const []);
    expect(route(0).followsRepeaters, isFalse);
    expect(route(2).followsRepeaters, isTrue);
    expect(route(8).followsRepeaters, isFalse);
    expect((route(8).isThin, route(0x80).isThin), (true, false));
    expect(route(0x80).isBeyondRepeaters, isTrue);
    expect([areaTextCost(1), areaTextCost(3)], [6, 14]);
  });
}
