import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/position.dart';
import '../app/trail_data.dart' show TrailBox;
import '../l10n/l10n.dart';
import '../presets/area_presets_provider.dart' show radioPositionProvider;
import 'map_tab.dart' show mapTilesProvider;

/// A map that opens where the person is, or where their radio is, with a
/// button to go to the phone's position. It never asks for permission by
/// itself, only when the button is pressed.
class StartingMap extends ConsumerStatefulWidget {
  const StartingMap({
    required this.controller,
    required this.children,
    this.fallback,
    this.onTap,
    this.onView,
    super.key,
  });

  final MapController controller;

  /// Drawn over the tiles, under the credits.
  final List<Widget> children;

  /// Where to open when neither position is known.
  final LatLng? fallback;
  final void Function(LatLng at)? onTap;

  /// Hears the part of the map in view: once at the start, then whenever
  /// it changes.
  final void Function(TrailBox view)? onView;

  @override
  ConsumerState<StartingMap> createState() => _StartingMapState();
}

class _StartingMapState extends ConsumerState<StartingMap> {
  bool _touched = false;
  bool _locating = false;
  LatLng? _phone;

  /// Goes to the phone's position if the app may already use it and the
  /// person hasn't moved the map meanwhile.
  Future<void> _begin() async {
    _tellView(widget.controller.camera);
    final here = await ref.read(allowedPhonePositionProvider)();
    if (!mounted || here == null) return;
    setState(() => _phone = here);
    if (!_touched) widget.controller.move(here, 13);
  }

  Future<void> _locate() async {
    final messenger = ScaffoldMessenger.of(context);
    final off = context.l10n.locationIsOffOrNotAllowed;
    setState(() => _locating = true);
    LatLng? here;
    try {
      here = await ref.read(phonePositionProvider)();
    } on Object {
      here = null;
    }
    if (!mounted) return;
    setState(() {
      _locating = false;
      _phone = here ?? _phone;
    });
    if (here == null) {
      messenger.showSnackBar(SnackBar(content: Text(off)));
    } else {
      _touched = true;
      widget.controller.move(here, 14);
    }
  }

  void _tellView(MapCamera camera) {
    final view = visibleBox(camera);
    if (view != null) widget.onView?.call(view);
  }

  @override
  Widget build(BuildContext context) {
    final radio = ref.watch(radioPositionProvider);
    final start = radio == null
        ? widget.fallback
        : LatLng(radio.lat, radio.lon);
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      children: [
        FlutterMap(
          mapController: widget.controller,
          options: MapOptions(
            initialCenter: start ?? const LatLng(20, 0),
            initialZoom: start == null ? 2 : 12,
            onMapReady: _begin,
            onTap: (_, at) => widget.onTap?.call(at),
            onPositionChanged: (camera, byHand) {
              if (byHand) _touched = true;
              // The map can report this while it's being laid out.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _tellView(widget.controller.camera);
              });
            },
          ),
          children: [
            ?ref.watch(mapTilesProvider),
            ...widget.children,
            if (_phone case final phone?)
              MarkerLayer(
                markers: [
                  Marker(
                    point: phone,
                    width: 24,
                    height: 24,
                    child: IgnorePointer(
                      child: Semantics(
                        label: context.l10n.youLabel,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.blue,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            const RichAttributionWidget(
              attributions: [
                TextSourceAttribution('OpenStreetMap contributors'),
              ],
            ),
          ],
        ),
        PositionedDirectional(
          top: 12,
          end: 12,
          child: IconButton.filledTonal(
            key: const ValueKey('map-go-to-me'),
            tooltip: context.l10n.goToMyLocation,
            onPressed: _locating ? null : _locate,
            icon: _locating
                ? SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: scheme.primary,
                    ),
                  )
                : const Icon(Icons.near_me_outlined),
          ),
        ),
      ],
    );
  }
}

/// The part of the world [camera] shows, or null when it's no use as an
/// area: across the date line, or nothing at all.
TrailBox? visibleBox(MapCamera camera) {
  final view = camera.visibleBounds;
  final TrailBox box = (
    south: view.south.clamp(-85.0, 85.0),
    west: view.west.clamp(-180.0, 180.0),
    north: view.north.clamp(-85.0, 85.0),
    east: view.east.clamp(-180.0, 180.0),
  );
  return box.south < box.north && box.west < box.east ? box : null;
}
