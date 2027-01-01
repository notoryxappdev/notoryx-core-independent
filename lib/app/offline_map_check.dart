/// Whether the map still works at a place without internet.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import 'connection.dart';
import 'map_download.dart';
import 'map_packs.dart';

/// Whether a map with these [bounds] (west, south, east, north) has [at]. A
/// map that doesn't say where it is counts as having it.
bool mapHolds(List<double>? bounds, LatLng at) =>
    bounds == null ||
    bounds.length != 4 ||
    (at.longitude >= bounds[0] &&
        at.latitude >= bounds[1] &&
        at.longitude <= bounds[2] &&
        at.latitude <= bounds[3]);

/// The least share of its tiles an area must have to count. A few missing
/// ones don't matter.
const _enoughOfArea = 0.9;

/// Whether [area] was downloaded far enough to rely on.
bool mostlyThere(MapArea area) =>
    area.pack.tileCount > 0 &&
    area.pack.tileCount >= area.wanted * _enoughOfArea;

/// Tells whether a downloaded area or the map pack in use has a place, or
/// without a place, whether there is any. Null when that can't be told.
final offlineMapProvider = Provider<Future<bool?> Function(LatLng? at)>(
  (ref) => (at) async {
    try {
      final areas = await ref.read(mapAreasProvider.future);
      final active = await ref
          .read(storeProvider)
          .setting(activeMapPackSetting);
      final packs = (active ?? '').isEmpty
          ? const <MapPackInfo>[]
          : await ref.read(mapPacksProvider.future);
      final bounds = [
        for (final a in areas)
          if (mostlyThere(a)) a.pack.bounds,
        for (final p in packs)
          if (p.fileName == active) p.bounds,
      ];
      return at == null
          ? bounds.isNotEmpty
          : bounds.any((b) => mapHolds(b, at));
    } on Object {
      return null;
    }
  },
);
