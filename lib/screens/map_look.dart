import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/demo_mode.dart';
import '../app/map_view.dart';

/// Darkens daytime map tiles: inverted brightness with a slight blue cast,
/// so roads and labels stay readable.
const _nightTiles = ColorFilter.matrix([
  -0.25, -0.62, -0.08, 0, 240, //
  -0.25, -0.62, -0.08, 0, 244, //
  -0.22, -0.58, -0.07, 0, 252, //
  0, 0, 0, 1, 0, //
]);

/// The map [tiles], darkened when the person wants a dark map. Every map in
/// the app draws its tiles through this.
class MapLook extends ConsumerWidget {
  const MapLook({required this.tiles, super.key});

  final Widget tiles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dark = switch (ref.watch(mapViewProvider).value?.dark) {
      MapDark.always => true,
      MapDark.never => false,
      _ => Theme.of(context).brightness == Brightness.dark,
    };
    // The demo shows a note instead of tiles.
    return dark && !ref.watch(demoModeProvider)
        ? ColorFiltered(colorFilter: _nightTiles, child: tiles)
        : tiles;
  }
}
