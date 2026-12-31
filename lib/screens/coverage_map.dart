import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../l10n/l10n.dart';
import 'map_tab.dart' show mapTilesProvider;

/// Colours for how well something is received, the same on every coverage
/// map.
const coverageGood = Color(0xFF009E73);
const coverageFair = Color(0xFFE69F00);
const coverageBad = Color(0xFFD55E00);
const coverageUnknown = Color(0xFF9E9E9E);

/// Where the phone was, and where a node says it is.
const captureHere = Color(0xFF00B8D4);
const captureThere = Color(0xFFFFB300);

/// The map the coverage tools share: the app's own tiles, showing all of
/// [fit] at first. Give it another key to have it fit again.
class CoverageMap extends ConsumerWidget {
  const CoverageMap({
    required this.fit,
    required this.children,
    this.controller,
    this.onTap,
    super.key,
  });

  /// The places to show; not empty.
  final List<LatLng> fit;
  final List<Widget> children;
  final MapController? controller;
  final void Function(LatLng at)? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final apart = fit.any((p) => p != fit.first);
    // Never most of the screen, or the page around it couldn't be scrolled.
    final height = math.min(320.0, MediaQuery.sizeOf(context).height * 0.4);
    return SizedBox(
      height: height,
      child: FlutterMap(
        mapController: controller,
        options: MapOptions(
          initialCenter: fit.first,
          initialZoom: 13,
          initialCameraFit: apart
              ? CameraFit.coordinates(
                  coordinates: fit,
                  padding: const EdgeInsets.all(32),
                  maxZoom: 16,
                )
              : null,
          onTap: onTap == null ? null : (_, at) => onTap!(at),
        ),
        children: [
          ?ref.watch(mapTilesProvider),
          ...children,
          const RichAttributionWidget(
            attributions: [TextSourceAttribution('OpenStreetMap contributors')],
          ),
        ],
      ),
    );
  }
}

/// A point on a coverage map that can be tapped, and what it says.
typedef CoveragePoint = ({LatLng at, Color color, String title, String detail});

/// A map of points. A tap shows what is known about the nearest one.
class CoveragePointMap extends StatefulWidget {
  const CoveragePointMap({
    required this.points,
    this.layers = const [],
    super.key,
  });

  /// Not empty. Later ones are drawn on top.
  final List<CoveragePoint> points;

  /// More layers, drawn above the points.
  final List<Widget> layers;

  @override
  State<CoveragePointMap> createState() => _CoveragePointMapState();
}

class _CoveragePointMapState extends State<CoveragePointMap> {
  final _map = MapController();

  /// How far from a point a tap still counts, in pixels.
  static const _reach = 28.0;

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  void _tapped(LatLng at) {
    final camera = _map.camera;
    final tap = camera.latLngToScreenOffset(at);
    CoveragePoint? nearest;
    var best = _reach;
    for (final p in widget.points) {
      final d = (camera.latLngToScreenOffset(p.at) - tap).distance;
      if (d <= best) {
        best = d;
        nearest = p;
      }
    }
    if (nearest case final p?) showCoverageFacts(context, p.title, [p.detail]);
  }

  @override
  Widget build(BuildContext context) => CoverageMap(
    controller: _map,
    fit: [for (final p in widget.points) p.at],
    onTap: _tapped,
    children: [
      CircleLayer(
        circles: [
          for (final p in widget.points)
            CircleMarker(
              point: p.at,
              radius: 7,
              color: p.color,
              borderColor: Colors.black,
              borderStrokeWidth: 1,
            ),
        ],
      ),
      ...widget.layers,
    ],
  );
}

/// Shows a few lines about something tapped on a map.
Future<void> showCoverageFacts(
  BuildContext context,
  String title,
  List<String> lines,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final line in lines) Text(line),
        ],
      ),
    ),
  ),
);

/// Asks a yes or no question. True for yes.
Future<bool> askCoverage(
  BuildContext context, {
  required String title,
  required String yes,
  String? body,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: body == null ? null : Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

/// "31 Dec 2026 14:05" in the phone's own way of writing it.
String coverageTime(BuildContext context, DateTime at) {
  final local = at.toLocal();
  final m = MaterialLocalizations.of(context);
  return '${m.formatMediumDate(local)} '
      '${m.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
}

/// "1:05:09", or "5:09" under an hour.
String coverageLength(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final m = d.inMinutes % 60, s = two(d.inSeconds % 60);
  return d.inHours > 0 ? '${d.inHours}:${two(m)}:$s' : '$m:$s';
}
