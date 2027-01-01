/// Opening a position in the phone's own map app.
library;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/data.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'demo_mode.dart';

/// Where the system opens [at]: the map app the person uses on Android, the
/// maps that come with an iPhone or a Mac, and a map in the browser on
/// other computers.
Uri mapAppUri(LatLng at, TargetPlatform platform) {
  // Six figures is about 10 cm, and never the e-notation of a tiny number.
  final lat = at.latitude.toStringAsFixed(6);
  final lon = at.longitude.toStringAsFixed(6);
  return switch (platform) {
    // The place twice: the first moves the map, the second puts a pin there.
    TargetPlatform.android => Uri.parse('geo:$lat,$lon?q=$lat,$lon'),
    TargetPlatform.iOS || TargetPlatform.macOS => Uri.parse(
      'https://maps.apple.com/?ll=$lat,$lon&q=$lat,$lon',
    ),
    _ => Uri.parse(
      'https://www.openstreetmap.org/?mlat=$lat&mlon=$lon#map=15/$lat/$lon',
    ),
  };
}

/// Opens an address outside the app. False when nothing could. Tests
/// replace this.
final mapAppLauncherProvider = Provider<Future<bool> Function(Uri uri)>(
  (ref) => (uri) async {
    if (demoRefuses(ref)) return true;
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on PlatformException {
      return false;
    }
  },
);

/// Kept once the person was told that the other app gets the place.
const mapAppToldSetting = 'map_app.told';

/// Whether the person was told already.
Future<bool> mapAppTold(MeshStore store) async =>
    await store.setting(mapAppToldSetting) == '1';

/// Opens a position in the map app. False when there is none. Does nothing
/// under the cover.
final openInMapAppProvider = Provider<Future<bool> Function(LatLng at)>(
  (ref) => (at) async {
    if (ref.read(coverModeProvider)) return true;
    return ref.read(mapAppLauncherProvider)(
      mapAppUri(at, defaultTargetPlatform),
    );
  },
);

/// Remembers that the person was told.
Future<void> rememberMapAppTold(WidgetRef ref) =>
    ref.read(storeProvider).saveSetting(mapAppToldSetting, '1');
