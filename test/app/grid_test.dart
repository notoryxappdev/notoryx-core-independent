// Coordinate formats, checked against published reference points.
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/distance_text.dart';
import 'package:notoryx_core/app/grid.dart';
import 'package:notoryx_core/app/range_rings.dart';
import 'package:notoryx_core/data/data.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 43°38'33.24"N 79°23'13.7"W, the worked example in the encyclopedia
/// article on UTM: zone 17, 630084 m east, 4833438 m north.
final cnTower = LatLng(
  43 + 38 / 60 + 33.24 / 3600,
  -(79 + 23 / 60 + 13.7 / 3600),
);

const eiffelTower = LatLng(48.8582, 2.2945);

void main() {
  test('decimal and degrees minutes seconds', () {
    expect(decimalText(const LatLng(-8.987654, 46.123456)), '-8.98765, '
        '46.12346');
    expect(dmsText(cnTower), '43°38\'33.2"N 79°23\'13.7"W');
    expect(dmsText(const LatLng(-0.5, 0)), '0°30\'00.0"S 0°00\'00.0"E');
  });

  test('seconds that round up carry into the minutes and degrees', () {
    expect(
      dmsText(const LatLng(9.9999999, -59.9999999)),
      '10°00\'00.0"N 60°00\'00.0"W',
    );
    expect(dmsText(const LatLng(-0.0000001, 0)), startsWith('0°00\'00.0"N'));
  });

  test('UTM matches published points', () {
    final tower = toUtm(cnTower)!;
    expect(tower.zone, 17);
    expect(tower.band, 'T');
    expect(tower.easting, closeTo(630084, 1));
    expect(tower.northing, closeTo(4833438, 1));
    // The worked example of a widely used UTM library.
    final germany = toUtm(const LatLng(51.2, 7.5))!;
    expect(germany.zone, 32);
    expect(germany.band, 'U');
    expect(germany.easting, closeTo(395201.310, 0.01));
    expect(germany.northing, closeTo(5673135.241, 0.01));
    expect(utmText(eiffelTower), '31U 448252 5411933');
  });

  test('UTM on the equator, a central meridian and south of the equator', () {
    final origin = toUtm(const LatLng(0, 3))!;
    expect(origin.easting, closeTo(500000, 1e-6));
    expect(origin.northing, closeTo(0, 1e-6));
    // The edge of a zone on the equator is 166021.44 m, a standard figure.
    expect(toUtm(const LatLng(0, 0))!.easting, closeTo(166021.443, 0.001));
    final south = toUtm(const LatLng(-0.001, 3))!;
    expect(south.band, 'M');
    expect(south.northing, closeTo(10000000 - 110.53, 0.01));
  });

  test('UTM zones around Norway, Svalbard and the date line', () {
    expect(utmZone(60.39, 5.32), 32);
    expect(utmZone(55.9, 5.32), 31);
    expect(utmZone(78.22, 15.64), 33);
    expect(utmZone(78.22, 8.9), 31);
    expect(utmZone(80, 21), 35);
    expect(utmZone(80, 41.9), 37);
    expect(utmZone(0, -180), 1);
    expect(utmZone(0, 179.9), 60);
    expect(utmZone(0, 180), 1);
  });

  test('MGRS matches published points', () {
    expect(mgrsText(eiffelTower), '31U DQ 48251 11932');
    // The Honolulu example, 4QFJ1234567890.
    final honolulu = mgrsText(const LatLng(21.409796, -157.916105))!
        .split(' ');
    expect(honolulu.take(2), ['4Q', 'FJ']);
    expect(int.parse(honolulu[2]), closeTo(12345, 2));
    expect(int.parse(honolulu[3]), closeTo(67890, 2));
    // A whole number of metres isn't cut to the square before.
    expect(mgrsText(const LatLng(0, 3)), '31N EA 00000 00000');
  });

  test('UTM and MGRS stop at 80 south and 84 north', () {
    expect(toUtm(const LatLng(84, 10))!.band, 'X');
    expect(toUtm(const LatLng(-80, 10))!.band, 'C');
    for (final latitude in [84.01, -80.01, 90.0, -90.0]) {
      final at = LatLng(latitude, 10);
      expect(toUtm(at), isNull);
      expect(writePosition(at, CoordinateFormat.utm), decimalText(at));
      expect(writePosition(at, CoordinateFormat.mgrs), decimalText(at));
    }
  });

  test('every zone and band gives a grid square', () {
    for (var lat = -80.0; lat <= 84; lat += 1.7) {
      for (var lon = -180.0; lon <= 180; lon += 1.3) {
        expect(
          mgrsText(LatLng(lat, lon)),
          matches(RegExp(r'^\d{1,2}[C-HJ-NP-X] [A-HJ-NP-Z][A-HJ-NP-V] '
              r'\d{5} \d{5}$')),
        );
      }
    }
  });

  test('Maidenhead matches published points', () {
    const known = {
      'FN31pr': LatLng(41.714775, -72.727260),
      'JN58td': LatLng(48.14666, 11.60833),
      'GF15vc': LatLng(-34.91, -56.21166),
      'FM18lw': LatLng(38.92, -77.065),
      'RE78ir': LatLng(-41.28333, 174.745),
    };
    known.forEach((square, at) => expect(maidenheadText(at), square));
    expect(maidenheadText(const LatLng(90, 180)), 'AR09ax');
    expect(maidenheadText(const LatLng(-90, -180)), 'AA00aa');
  });

  test('the chosen format is kept, and anything unknown is decimal', () async {
    final db = MeshDatabase.inMemory();
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(db.close);
    addTearDown(container.dispose);
    final seen = <CoordinateFormat>[];
    container.listen(
      coordinateFormatProvider,
      (_, next) => next.whenData(seen.add),
    );
    final store = container.read(storeProvider);
    expect(
      await container.read(coordinateFormatProvider.future),
      CoordinateFormat.decimal,
    );
    await setCoordinateFormat(store, CoordinateFormat.mgrs);
    await pumpEventQueue();
    expect(seen.last, CoordinateFormat.mgrs);
    await store.saveSetting(coordinateFormatKey, 'something new');
    await pumpEventQueue();
    expect(seen.last, CoordinateFormat.decimal);
  });

  test('distances in both units, with feet for short ones', () {
    expect(shownDistance(850, DistanceUnit.metric), '850 m');
    expect(shownDistance(12430, DistanceUnit.metric), '12.4 km');
    expect(shownDistance(50, DistanceUnit.imperial), '160 ft');
    expect(shownDistance(12430, DistanceUnit.imperial), '7.7 mi');
  });
}
