import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/distance_text.dart';
import '../app/places.dart';
import '../app/range_rings.dart' show DistanceUnit;
import '../app/trail_data.dart';
import '../app/trail_router.dart';
import '../app/trail_store.dart';
import '../l10n/l10n.dart';
import 'places_layer.dart';
import 'starting_map.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

/// "3.4", for sizes in megabytes.
String megabytes(int bytes) => (bytes / 1e6).toStringAsFixed(1);

/// Download trails, then plan a walk along them with no signal: tap where
/// to start, tap where to finish.
class TrailsScreen extends ConsumerStatefulWidget {
  const TrailsScreen({super.key});

  @override
  ConsumerState<TrailsScreen> createState() => _TrailsScreenState();
}

class _TrailsScreenState extends ConsumerState<TrailsScreen> {
  final _map = MapController();
  TrailBox? _view;
  LatLng? _start;
  LatLng? _end;
  TrailRouteResult? _result;

  /// Counts the searches, so an answer to an old one is dropped.
  int _search = 0;

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  /// A tap on the map: the start, then the finish, then a new start.
  void _tapped(LatLng at) =>
      _start == null || _end != null ? _setStart(at) : _setEnd(at);

  void _setStart(LatLng at) {
    setState(() {
      _start = at;
      _end = null;
      _result = null;
      _search++;
    });
  }

  Future<void> _setEnd(LatLng at) async {
    final start = _start;
    final search = ++_search;
    setState(() {
      _end = at;
      _result = null;
    });
    if (start == null) return;
    final found = await ref.read(trailRouteFinderProvider)(start, at);
    if (mounted && search == _search) setState(() => _result = found);
  }

  void _clear() => setState(() {
    _start = _end = null;
    _result = null;
    _search++;
  });

  Future<void> _find() async {
    final found = await showModalBottomSheet<TrailFind>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const _SearchSheet(),
    );
    if (found == null || !mounted) return;
    final l10n = context.l10n;
    _map.move(found.at, 14);
    final use = await showDialog<void Function()>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(found.name),
        children: [
          for (final (key, label, action) in [
            (
              'trail-start-here',
              l10n.trailStartHere,
              () => _setStart(found.at),
            ),
            if (_start != null)
              ('trail-end-here', l10n.trailEndHere, () => _setEnd(found.at)),
            ('trail-only-show', l10n.showOnMap, () {}),
          ])
            SimpleDialogOption(
              key: ValueKey(key),
              onPressed: () => Navigator.of(dialog).pop(action),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(label),
              ),
            ),
        ],
      ),
    );
    if (mounted) use?.call();
  }

  Future<void> _download(TrailBox box) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final downloader = ref.read(trailDownloadProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => AreaNameDialog(
        title: l10n.trailDownloadTitle,
        label: l10n.trailAreaName,
        action: l10n.download,
        maxLength: maxTrailAreaName,
        body: l10n.trailDownloadBody(
          shownArea(boxSquareKm(box), ref.read(distanceUnitProvider)),
        ),
      ),
    );
    if (name == null) return;
    final problem = await downloader.download(box, name);
    // The person may have left this screen, and the area's name must not
    // show under the cover.
    if (container.read(coverModeProvider)) return;
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(switch (problem) {
          null => l10n.trailDownloaded(name),
          TrailDownloadProblem.cancelled => l10n.trailCancelled,
          TrailDownloadProblem.noConnection => l10n.trailErrNoConnection,
          TrailDownloadProblem.tooSlow => l10n.trailErrTooSlow,
          TrailDownloadProblem.busy => l10n.trailErrBusy,
          TrailDownloadProblem.tooMuch => l10n.trailErrTooMuch,
          TrailDownloadProblem.nothing => l10n.trailErrNothing,
          TrailDownloadProblem.broken => l10n.trailErrBroken,
          TrailDownloadProblem.full => l10n.trailErrFull,
          TrailDownloadProblem.notSaved => l10n.trailErrNotSaved,
        }),
      ),
    );
  }

  Future<void> _save(TrailRoute route) async {
    final start = _start, end = _end;
    if (start == null || end == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final editor = ref.read(placesEditorProvider);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => AreaNameDialog(
        title: l10n.trailSave,
        label: l10n.trailRouteName,
        action: l10n.save,
        initial: l10n.trailRouteDefault,
        maxLength: maxPlaceName,
      ),
    );
    if (name == null) return;
    final added = await editor.addRoute(
      PlaceRoute(name: name, points: trailRoutePoints(route, start, end)),
    );
    final full = !added && (await editor.all()).routes.length >= maxRoutes;
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          added
              ? l10n.placesRouteSaved
              : full
              ? l10n.placesFull
              : l10n.placesAlreadySaved,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final l10n = context.l10n;
    final areas = ref.watch(trailAreasProvider).value ?? const [];
    final scheme = Theme.of(context).colorScheme;
    final start = _start, end = _end;
    final route = switch (_result) {
      final TrailRoute route => route,
      _ => null,
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.trailTitle),
        actions: [
          IconButton(
            key: const ValueKey('trail-search'),
            tooltip: l10n.trailSearch,
            icon: const Icon(Icons.search),
            onPressed: _find,
          ),
          IconButton(
            key: const ValueKey('trail-areas'),
            tooltip: l10n.trailAreas,
            icon: const Icon(Icons.folder_outlined),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              showDragHandle: true,
              builder: (_) => const _AreasSheet(),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, room) => Column(
          children: [
            Expanded(
              child: StartingMap(
                controller: _map,
                fallback: areas.isEmpty ? null : _middle(areas.first.box),
                onTap: _tapped,
                onView: (view) {
                  if (view != _view) setState(() => _view = view);
                },
                children: [
                  _AreaOutlines(areas: areas),
                  _TrailOverlay(areas: areas),
                  PlacesLayer(onWaypoint: (w) => _tapped(w.at)),
                  if (route != null && start != null && end != null)
                    PolylineLayer(
                      polylines: [
                        for (final off in [
                          [start, route.points.first],
                          [route.points.last, end],
                        ])
                          Polyline(
                            points: off,
                            strokeWidth: 3,
                            color: scheme.error,
                            pattern: StrokePattern.dashed(
                              segments: const [6, 6],
                            ),
                          ),
                        Polyline(
                          points: route.points,
                          strokeWidth: 5,
                          color: scheme.primary,
                          borderStrokeWidth: 2,
                          borderColor: scheme.surface,
                        ),
                      ],
                    ),
                  MarkerLayer(
                    markers: [
                      if (start != null)
                        _endMarker(start, Icons.trip_origin, l10n.trailStart),
                      if (end != null)
                        _endMarker(end, Icons.flag_circle, l10n.trailEnd),
                    ],
                  ),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: room.maxHeight * 0.55),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _RoutePanel(
                        hasAreas: areas.isNotEmpty,
                        start: start,
                        end: end,
                        result: _result,
                        onClear: _clear,
                        onSave: _save,
                      ),
                      _DownloadPanel(view: _view, onDownload: _download),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Marker _endMarker(LatLng at, IconData icon, String label) => Marker(
    point: at,
    width: 36,
    height: 36,
    child: IgnorePointer(
      child: Semantics(
        label: label,
        child: Icon(
          icon,
          size: 32,
          color: Theme.of(context).colorScheme.primary,
          shadows: const [Shadow(color: Color(0xCC000000), blurRadius: 4)],
        ),
      ),
    ),
  );
}

LatLng _middle(TrailBox box) =>
    LatLng((box.south + box.north) / 2, (box.west + box.east) / 2);

/// The edges of each downloaded area.
class _AreaOutlines extends StatelessWidget {
  const _AreaOutlines({required this.areas});

  final List<TrailArea> areas;

  @override
  Widget build(BuildContext context) => PolygonLayer(
    polygons: [
      for (final TrailArea(:box) in areas)
        Polygon(
          points: [
            LatLng(box.south, box.west),
            LatLng(box.north, box.west),
            LatLng(box.north, box.east),
            LatLng(box.south, box.east),
          ],
          borderColor: Theme.of(context).colorScheme.secondary,
          borderStrokeWidth: 2,
        ),
    ],
  );
}

/// The downloaded trails themselves, so there's something to tap where no
/// map tiles are saved. Only when zoomed in enough to tell them apart.
class _TrailOverlay extends ConsumerStatefulWidget {
  const _TrailOverlay({required this.areas});

  final List<TrailArea> areas;

  @override
  ConsumerState<_TrailOverlay> createState() => _TrailOverlayState();
}

class _TrailOverlayState extends ConsumerState<_TrailOverlay> {
  static const _fromZoom = 12.0;

  /// What was worked out last, and the box it's good for.
  TrailBox? _drawnBox;
  Set<TrailLines> _drawnFrom = const {};
  List<List<LatLng>> _drawn = const [];

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final view = visibleBox(camera);
    if (view == null || camera.zoom < _fromZoom) return const SizedBox.shrink();
    final from = <TrailLines>{
      for (final area in widget.areas)
        if (boxesMeet(area.reach, view))
          ?ref.watch(trailLinesProvider(area.id)).value,
    };
    final known = _drawnBox;
    final fits =
        known != null &&
        boxHolds(known, LatLng(view.south, view.west)) &&
        boxHolds(known, LatLng(view.north, view.east)) &&
        from.length == _drawnFrom.length &&
        from.containsAll(_drawnFrom);
    if (!fits) {
      // Half a screen more on every side, so small moves need no new work.
      final up = (view.north - view.south) / 2;
      final side = (view.east - view.west) / 2;
      final box = (
        south: view.south - up,
        west: view.west - side,
        north: view.north + up,
        east: view.east + side,
      );
      _drawnBox = box;
      _drawnFrom = from;
      _drawn = [for (final lines in from) ...lines.within(box)];
    }
    if (_drawn.isEmpty) return const SizedBox.shrink();
    final color = Theme.of(context).colorScheme.tertiary.withValues(alpha: 0.7);
    return PolylineLayer(
      polylines: [
        for (final line in _drawn)
          Polyline(points: line, strokeWidth: 2, color: color),
      ],
    );
  }
}

/// What to do next, or what was found.
class _RoutePanel extends ConsumerWidget {
  const _RoutePanel({
    required this.hasAreas,
    required this.start,
    required this.end,
    required this.result,
    required this.onClear,
    required this.onSave,
  });

  final bool hasAreas;
  final LatLng? start;
  final LatLng? end;
  final TrailRouteResult? result;
  final VoidCallback onClear;
  final void Function(TrailRoute route) onSave;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final unit = ref.watch(distanceUnitProvider);
    if (!hasAreas) return Text(l10n.trailNoAreas);
    if (start == null || end == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(start == null ? l10n.trailTapStart : l10n.trailTapEnd),
          ),
          if (start != null)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                key: const ValueKey('trail-clear'),
                onPressed: onClear,
                child: Text(l10n.trailClear),
              ),
            ),
        ],
      );
    }
    return switch (result) {
      null => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.trailLooking),
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
      ),
      NoTrailRoute(:final problem) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(_problemText(l10n, problem, unit)),
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              key: const ValueKey('trail-clear'),
              onPressed: onClear,
              child: Text(l10n.trailClear),
            ),
          ),
        ],
      ),
      final TrailRoute route => _RouteFound(
        route: route,
        unit: unit,
        onClear: onClear,
        onSave: () => onSave(route),
      ),
    };
  }
}

String _problemText(
  AppLocalizations l10n,
  TrailRouteProblem problem,
  DistanceUnit unit,
) => switch (problem) {
  TrailRouteProblem.noArea => l10n.trailProblemNoArea,
  TrailRouteProblem.startTooFar => l10n.trailProblemStart(
    shownDistance(trailReach, unit),
  ),
  TrailRouteProblem.endTooFar => l10n.trailProblemEnd(
    shownDistance(trailReach, unit),
  ),
  TrailRouteProblem.notConnected => l10n.trailProblemApart,
  TrailRouteProblem.tooMuchData => l10n.trailProblemTooMuch,
  TrailRouteProblem.samePlace => l10n.trailProblemSame,
  TrailRouteProblem.damaged => l10n.trailProblemDamaged,
};

class _RouteFound extends StatelessWidget {
  const _RouteFound({
    required this.route,
    required this.unit,
    required this.onClear,
    required this.onSave,
  });

  final TrailRoute route;
  final DistanceUnit unit;
  final VoidCallback onClear;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final time = route.walkingTime;
    final hours = time.inHours, minutes = time.inMinutes % 60;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            l10n.trailTotal(shownDistance(route.metres, unit)),
            style: theme.textTheme.titleMedium,
          ),
        ),
        Text(l10n.trailOnTrails(shownDistance(route.trailMetres, unit))),
        if (route.startOffMetres >= 1)
          Text(l10n.trailOffStart(shownDistance(route.startOffMetres, unit))),
        if (route.endOffMetres >= 1)
          Text(l10n.trailOffEnd(shownDistance(route.endOffMetres, unit))),
        const SizedBox(height: 4),
        Text(
          l10n.trailTime(
            hours == 0
                ? l10n.trailMinutes(minutes)
                : l10n.trailHoursMinutes(hours, minutes),
          ),
        ),
        Text(
          l10n.trailTimeNote(shownDistance(walkingPace, unit)),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Text(l10n.trailSafety, style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 8,
          children: [
            TextButton(
              key: const ValueKey('trail-clear'),
              onPressed: onClear,
              child: Text(l10n.trailClear),
            ),
            FilledButton.icon(
              key: const ValueKey('trail-save'),
              onPressed: onSave,
              icon: const Icon(Icons.save_outlined),
              label: Text(l10n.trailSave),
            ),
          ],
        ),
      ],
    );
  }
}

/// The download button, or how far a download is.
class _DownloadPanel extends ConsumerWidget {
  const _DownloadPanel({required this.view, required this.onDownload});

  final TrailBox? view;
  final void Function(TrailBox box) onDownload;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final unit = ref.watch(distanceUnitProvider);
    if (ref.watch(trailDownloadProvider) case final now?) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              now.reading
                  ? l10n.trailReading(now.name)
                  : l10n.trailDownloading(now.name, megabytes(now.bytes)),
            ),
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                key: const ValueKey('trail-stop'),
                onPressed: ref.read(trailDownloadProvider.notifier).cancel,
                child: Text(l10n.stop),
              ),
            ),
          ],
        ),
      );
    }
    final box = view;
    final size = box == null ? null : boxSquareKm(box);
    final tooBig = size == null || size > maxTrailSquareKm;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (size != null && tooBig)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                l10n.trailAreaTooBig(
                  shownArea(size, unit),
                  shownArea(maxTrailSquareKm, unit),
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          OutlinedButton.icon(
            key: const ValueKey('trail-download'),
            onPressed: tooBig || box == null ? null : () => onDownload(box),
            icon: const Icon(Icons.download_outlined),
            label: Text(l10n.trailDownload),
          ),
        ],
      ),
    );
  }
}

/// Asks for a name. Gives back the trimmed name, or null when the person
/// backs out.
class AreaNameDialog extends StatefulWidget {
  const AreaNameDialog({
    required this.title,
    required this.label,
    required this.action,
    required this.maxLength,
    this.body,
    this.initial = '',
    super.key,
  });

  final String title;
  final String label;

  /// What the button that accepts says.
  final String action;
  final int maxLength;
  final String? body;
  final String initial;

  @override
  State<AreaNameDialog> createState() => _AreaNameDialogState();
}

class _AreaNameDialogState extends State<AreaNameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _accept() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.body case final body?) ...[
          Text(body),
          const SizedBox(height: 12),
        ],
        TextField(
          key: const ValueKey('area-name'),
          controller: _name,
          autofocus: true,
          maxLength: widget.maxLength,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: widget.label),
          onSubmitted: (_) => _accept(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.l10n.cancel),
      ),
      ListenableBuilder(
        listenable: _name,
        builder: (context, _) => FilledButton(
          key: const ValueKey('area-name-ok'),
          onPressed: _name.text.trim().isEmpty ? null : _accept,
          child: Text(widget.action),
        ),
      ),
    ],
  );
}

/// Asks before deleting the area called [name].
Future<bool> confirmAreaDelete(
  BuildContext context, {
  required String name,
  required String body,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(dialog.l10n.trailDeleteTitle(name)),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(dialog.l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('area-delete-ok'),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(dialog.l10n.delete),
          ),
        ],
      ),
    ) ??
    false;

/// The downloaded areas, their sizes, and deleting them.
class _AreasSheet extends ConsumerWidget {
  const _AreasSheet();

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    TrailArea area,
  ) async {
    final store = ref.read(storeProvider);
    final folder = ref.read(trailDirProvider.future);
    final sure = await confirmAreaDelete(
      context,
      name: area.name,
      body: context.l10n.trailDeleteBody,
    );
    if (sure) await deleteTrailArea(store, await folder, area.id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final areas = ref.watch(trailAreasProvider).value ?? const [];
    final dates = MaterialLocalizations.of(context);
    final used = areas.fold(0, (sum, a) => sum + a.bytes);
    return ListView(
      shrinkWrap: true,
      children: [
        ListTile(
          title: Semantics(
            header: true,
            child: Text(
              l10n.trailAreas,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          subtitle: Text(
            areas.isEmpty
                ? l10n.trailAreasEmpty
                : l10n.trailAreasTotal(
                    megabytes(used),
                    maxTrailStorage ~/ 1000000,
                  ),
          ),
        ),
        for (final area in areas)
          ListTile(
            key: ValueKey('trail-area-${area.id}'),
            leading: const Icon(Icons.hiking),
            title: Text(area.name),
            subtitle: Text(
              l10n.trailAreaLine(
                megabytes(area.bytes),
                area.places,
                dates.formatMediumDate(area.saved),
              ),
            ),
            trailing: IconButton(
              key: ValueKey('trail-delete-${area.id}'),
              tooltip: l10n.trailDeleteTitle(area.name),
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _delete(context, ref, area),
            ),
          ),
        const SizedBox(height: 16),
      ],
    );
  }
}

/// What a kind of place is called.
String trailPlaceKindName(AppLocalizations l10n, TrailPlaceKind? kind) =>
    switch (kind) {
      null => l10n.trailKindWaypoint,
      TrailPlaceKind.peak => l10n.trailKindPeak,
      TrailPlaceKind.saddle => l10n.trailKindSaddle,
      TrailPlaceKind.spring => l10n.trailKindSpring,
      TrailPlaceKind.hut => l10n.trailKindHut,
      TrailPlaceKind.camp => l10n.trailKindCamp,
      TrailPlaceKind.viewpoint => l10n.trailKindViewpoint,
      TrailPlaceKind.shelter => l10n.trailKindShelter,
      TrailPlaceKind.trailhead => l10n.trailKindTrailhead,
      TrailPlaceKind.settlement => l10n.trailKindSettlement,
    };

IconData _kindIcon(TrailPlaceKind? kind) => switch (kind) {
  null => Icons.place_outlined,
  TrailPlaceKind.peak || TrailPlaceKind.saddle => Icons.terrain,
  TrailPlaceKind.spring => Icons.water_drop_outlined,
  TrailPlaceKind.hut || TrailPlaceKind.shelter => Icons.cabin,
  TrailPlaceKind.camp => Icons.festival_outlined,
  TrailPlaceKind.viewpoint => Icons.visibility_outlined,
  TrailPlaceKind.trailhead => Icons.hiking,
  TrailPlaceKind.settlement => Icons.location_city,
};

/// Finds a downloaded place or an own waypoint by name.
class _SearchSheet extends ConsumerStatefulWidget {
  const _SearchSheet();

  @override
  ConsumerState<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends ConsumerState<_SearchSheet> {
  var _query = '';

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final found = searchTrailPlaces(
      _query,
      places: ref.watch(trailPlacesProvider).value ?? const [],
      waypoints: ref.watch(placesProvider).value?.waypoints ?? const [],
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                key: const ValueKey('trail-search-field'),
                autofocus: true,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  labelText: l10n.trailSearch,
                  hintText: l10n.trailSearchHint,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Expanded(
              child: found.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _query.trim().isEmpty
                            ? l10n.trailSearchHint
                            : l10n.trailSearchNone,
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.builder(
                      itemCount: found.length,
                      itemBuilder: (context, i) => ListTile(
                        leading: Icon(_kindIcon(found[i].kind)),
                        title: Text(found[i].name),
                        subtitle: Text(trailPlaceKindName(l10n, found[i].kind)),
                        onTap: () => Navigator.of(context).pop(found[i]),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
