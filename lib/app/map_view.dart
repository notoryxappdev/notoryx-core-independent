/// How the map looks: names and readings beside the markers, and whether
/// the map itself is dark.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'cover_mode.dart';

/// From this zoom in, names stand beside the markers.
const markerNamesFromZoom = 14.0;

const _prefix = 'map.view.';

/// Which reading stands under a marker.
enum MapReading { both, battery, temperature, none }

/// When the map is dark.
enum MapDark {
  /// Along with the app's dark theme.
  theme,
  always,
  never,
}

/// What the person chose for the look of the map.
typedef MapView = ({
  bool names,
  MapReading reading,
  MapDark dark,
  bool guesses,
});

const usualMapView = (
  names: true,
  reading: MapReading.both,
  dark: MapDark.theme,
  guesses: false,
);

/// The look of the map, the same for every radio. Under the cover it is as
/// new, except that it stays as dark as it was.
final mapViewProvider = StreamProvider<MapView>((ref) {
  final covered = ref.watch(coverModeProvider);
  return ref.watch(storeProvider).watchSettingsWithPrefix(_prefix).map((m) {
    final dark = MapDark.values.asNameMap()[m['dark']] ?? usualMapView.dark;
    return covered
        ? (
            names: usualMapView.names,
            reading: usualMapView.reading,
            dark: dark,
            guesses: false,
          )
        : (
            names: m['names'] != '0',
            reading:
                MapReading.values.asNameMap()[m['reading']] ??
                usualMapView.reading,
            dark: dark,
            guesses: m['guesses'] == '1',
          );
  });
});

Future<void> setMapNames(MeshStore store, bool on) =>
    store.saveSetting('${_prefix}names', on ? '1' : '0');

Future<void> setMapReading(MeshStore store, MapReading reading) =>
    store.saveSetting('${_prefix}reading', reading.name);

Future<void> setMapDark(MeshStore store, MapDark dark) =>
    store.saveSetting('${_prefix}dark', dark.name);

/// Shows or hides guessed places. Off until turned on.
Future<void> setMapGuesses(MeshStore store, bool on) =>
    store.saveSetting('${_prefix}guesses', on ? '1' : '0');
