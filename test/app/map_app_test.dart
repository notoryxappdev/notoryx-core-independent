// Opening a position in the phone's map app.
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/map_app.dart';

class _Covered extends CoverMode {
  @override
  bool build() => true;
}

void main() {
  const at = LatLng(-46.25, 8.5);

  test('each system gets the address it knows', () {
    expect(
      mapAppUri(at, TargetPlatform.android).toString(),
      'geo:-46.250000,8.500000?q=-46.250000,8.500000',
    );
    for (final apple in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      final uri = mapAppUri(at, apple);
      expect(uri.host, 'maps.apple.com');
      expect(uri.queryParameters['ll'], '-46.250000,8.500000');
    }
    expect(
      mapAppUri(at, TargetPlatform.windows).toString(),
      'https://www.openstreetmap.org/?mlat=-46.250000&mlon=8.500000'
      '#map=15/-46.250000/8.500000',
    );
    expect(
      mapAppUri(const LatLng(0.0000001, 0), TargetPlatform.android).toString(),
      startsWith('geo:0.000000,0.000000'),
    );
  });

  test('nothing opens under the cover', () async {
    final opened = <Uri>[];
    final c = ProviderContainer(
      overrides: [
        coverModeProvider.overrideWith(_Covered.new),
        mapAppLauncherProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ],
    );
    addTearDown(c.dispose);
    await c.read(openInMapAppProvider)(at);
    expect(opened, isEmpty);
  });
}
