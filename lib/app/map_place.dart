import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import 'cover_mode.dart';

/// Where the map was left, so it opens there again after a look at another
/// tab. In memory only. Going under the cover or coming out of it forgets
/// the place, as it can show where the person was looking.
final mapPlaceProvider = Provider<MapPlace>((ref) {
  ref.watch(coverModeProvider);
  return MapPlace();
});

/// Changes without telling anyone: only a map that opens reads it.
class MapPlace {
  ({LatLng centre, double zoom, double rotation})? last;
}
