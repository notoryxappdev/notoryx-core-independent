import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/cover_mode.dart';
import '../app/map_download.dart';
import '../app/trail_data.dart' show TrailBox;
import '../l10n/l10n.dart';
import 'starting_map.dart';
import 'trails_screen.dart' show AreaNameDialog, confirmAreaDelete, megabytes;
import '../app/demo_mode.dart';
import 'demo_gate.dart';
import '../widgets/light_tap.dart';

/// The map's tiles with the credit the downloaded areas need. It's part of
/// the tiles so that every map in the app shows it.
class DownloadedMapTiles extends StatelessWidget {
  const DownloadedMapTiles({required this.tiles, super.key});

  final Widget tiles;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      tiles,
      const Align(
        alignment: Alignment.bottomLeft,
        child: ColoredBox(
          color: Color(0xCCFFFFFF),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            child: Text(
              downloadedMapCredit,
              style: TextStyle(fontSize: 10, color: Colors.black),
            ),
          ),
        ),
      ),
    ],
  );
}

/// What a map style is called.
String mapStyleName(AppLocalizations l10n, MapStyle style) => switch (style) {
  MapStyle.outdoors => l10n.mapdlStyleOutdoors,
  MapStyle.streets => l10n.mapdlStyleStreets,
  MapStyle.plain => l10n.mapdlStylePlain,
};

/// Downloads the part of the map in view, with the person's own key, and
/// lists the areas on the phone.
class MapDownloadScreen extends ConsumerStatefulWidget {
  const MapDownloadScreen({super.key});

  @override
  ConsumerState<MapDownloadScreen> createState() => _MapDownloadScreenState();
}

class _MapDownloadScreenState extends ConsumerState<MapDownloadScreen> {
  final _map = MapController();
  TrailBox? _view;
  RangeValues _zooms = RangeValues(
    usualMapZooms.min.toDouble(),
    usualMapZooms.max.toDouble(),
  );
  MapStyle _style = MapStyle.outdoors;

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  Future<void> _editKey() async {
    final messenger = ScaffoldMessenger.of(context);
    final notSaved = context.l10n.mapdlKeyNotSaved;
    final keys = ref.read(mapKeyStoreProvider);
    final key = await showDialog<String>(
      context: context,
      builder: (_) => const _KeyDialog(),
    );
    if (key == null) return;
    final saved = await keys.write(key);
    if (!saved) {
      messenger.clearSnackBars();
      messenger.showSnackBar(SnackBar(content: Text(notSaved)));
    }
    if (mounted) ref.invalidate(hasMapKeyProvider);
  }

  Future<void> _removeKey() async {
    await ref.read(mapKeyStoreProvider).write(null);
    if (mounted) ref.invalidate(hasMapKeyProvider);
  }

  Future<void> _download(MapAreaPlan unnamed, int tiles) async {
    final l10n = context.l10n;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => AreaNameDialog(
        title: l10n.mapdlTitle,
        label: l10n.trailAreaName,
        action: l10n.download,
        maxLength: maxMapAreaName,
        body:
            '${l10n.mapdlEstimate(tiles, _roughMegabytes(tiles))}\n'
            '${l10n.mapdlCounts}',
      ),
    );
    if (name == null || !mounted) return;
    await _run((
      name: name,
      box: unnamed.box,
      minZoom: unnamed.minZoom,
      maxZoom: unnamed.maxZoom,
      style: unnamed.style,
    ));
  }

  Future<void> _run(MapAreaPlan plan, {String? into}) async {
    final messenger = ScaffoldMessenger.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final l10n = context.l10n;
    final end = await ref
        .read(mapDownloadProvider.notifier)
        .download(plan, into: into);
    // The person may have left this screen, and the area's name must not
    // show under the cover.
    if (end == null || container.read(coverModeProvider)) return;
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text(switch (end) {
          MapDownloadEnd.finished => l10n.mapdlEndFinished(plan.name),
          MapDownloadEnd.someMissing => l10n.mapdlEndMissing,
          MapDownloadEnd.cancelled => l10n.mapdlEndCancelled,
          MapDownloadEnd.badKey => l10n.mapdlEndBadKey,
          MapDownloadEnd.limit => l10n.mapdlEndLimit,
          MapDownloadEnd.noConnection => l10n.mapdlEndNoConnection,
          MapDownloadEnd.full => l10n.mapdlEndFull,
          MapDownloadEnd.notSaved => l10n.mapdlEndNotSaved,
        }),
      ),
    );
  }

  Future<void> _delete(MapArea area) async {
    final sure = await confirmAreaDelete(
      context,
      name: area.pack.name,
      body: context.l10n.mapdlDeleteBody,
    );
    if (sure && mounted) await deleteMapArea(ref, area.pack.fileName);
  }

  Future<void> _deleteDamaged(DamagedMapArea file) async {
    final sure = await confirmAreaDelete(
      context,
      name: context.l10n.mapdlDamaged,
      body: context.l10n.mapdlDeleteBody,
    );
    if (sure && mounted) await deleteMapArea(ref, file.fileName);
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final damaged = ref.watch(damagedMapAreasProvider).value ?? const [];
    final hasKey = ref.watch(hasMapKeyProvider).value ?? false;
    final now = ref.watch(mapDownloadProvider);
    final areas = ref.watch(listedMapAreasProvider).value ?? const [];
    final view = _view;
    final MapAreaPlan? plan = view == null
        ? null
        : (
            name: '',
            box: view,
            minZoom: _zooms.start.round(),
            maxZoom: _zooms.end.round(),
            style: _style,
          );
    final tiles = plan == null ? 0 : countTiles(plan);
    final tooMany = tiles > maxMapTiles;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.mapdlTitle)),
      body: Column(
        children: [
          Expanded(
            flex: 2,
            child: StartingMap(
              controller: _map,
              fallback: areas.isEmpty ? null : _middle(areas.first.plan.box),
              onView: (view) {
                if (view != _view) setState(() => _view = view);
              },
              children: [
                PolygonLayer(
                  polygons: [
                    for (final area in areas)
                      Polygon(
                        points: _corners(area.plan.box),
                        borderColor: theme.colorScheme.secondary,
                        borderStrokeWidth: 2,
                        color: theme.colorScheme.secondary.withValues(
                          alpha: 0.12,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                if (now != null)
                  _Progress(now: now)
                else ...[
                  Text(
                    tooMany
                        ? l10n.mapdlTooMany(tiles, maxMapTiles)
                        : l10n.mapdlEstimate(tiles, _roughMegabytes(tiles)),
                    style: tooMany
                        ? TextStyle(color: theme.colorScheme.error)
                        : null,
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    key: const ValueKey('map-download'),
                    onPressed: plan == null || tooMany || !hasKey
                        ? null
                        : () => _download(plan, tiles),
                    icon: const Icon(Icons.download_outlined),
                    label: Text(l10n.download),
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  l10n.mapdlZoom(_zooms.start.round(), _zooms.end.round()),
                  style: theme.textTheme.titleSmall,
                ),
                RangeSlider(
                  values: _zooms,
                  min: minMapZoom.toDouble(),
                  max: maxMapZoom.toDouble(),
                  divisions: maxMapZoom - minMapZoom,
                  labels: RangeLabels(
                    '${_zooms.start.round()}',
                    '${_zooms.end.round()}',
                  ),
                  onChanged: (v) => setState(() => _zooms = v),
                ),
                Text(l10n.mapdlZoomNote, style: theme.textTheme.bodySmall),
                const SizedBox(height: 16),
                Text(l10n.mapdlStyle, style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final style in MapStyle.values)
                      ChoiceChip(
                        label: Text(mapStyleName(l10n, style)),
                        selected: style == _style,
                        onSelected: ticked(
                          (_) => setState(() => _style = style),
                        ),
                      ),
                  ],
                ),
                const Divider(height: 32),
                Text(l10n.mapdlKey, style: theme.textTheme.titleSmall),
                Text(hasKey ? l10n.mapdlKeySaved : l10n.mapdlKeyNone),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      key: const ValueKey('map-key-edit'),
                      onPressed: _editKey,
                      child: Text(
                        hasKey ? l10n.mapdlKeyChange : l10n.mapdlKeyAdd,
                      ),
                    ),
                    if (hasKey)
                      TextButton(
                        key: const ValueKey('map-key-remove'),
                        onPressed: _removeKey,
                        child: Text(l10n.mapdlKeyRemove),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(l10n.mapdlIntro, style: theme.textTheme.bodySmall),
                const Divider(height: 32),
                Text(l10n.trailAreas, style: theme.textTheme.titleSmall),
                Text(
                  areas.isEmpty ? l10n.trailAreasEmpty : l10n.mapdlOnMap,
                  style: theme.textTheme.bodySmall,
                ),
                for (final area in areas)
                  _AreaTile(
                    area: area,
                    // The file being filled can't be changed meanwhile.
                    onFinish: now != null || !hasKey
                        ? null
                        : () => _run(area.plan, into: area.pack.fileName),
                    onDelete: now != null ? null : () => _delete(area),
                  ),
                for (final file in damaged)
                  ListTile(
                    key: ValueKey('map-damaged-${file.fileName}'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.broken_image_outlined),
                    title: Text(l10n.mapdlDamaged),
                    subtitle: Text(
                      l10n.mapdlDamagedNote(megabytes(file.bytes)),
                    ),
                    trailing: IconButton(
                      key: ValueKey('map-area-delete-${file.fileName}'),
                      tooltip: l10n.trailDeleteTitle(l10n.mapdlDamaged),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _deleteDamaged(file),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static int _roughMegabytes(int tiles) =>
      (tiles * usualTileBytes / 1e6).ceil();
}

LatLng _middle(TrailBox box) =>
    LatLng((box.south + box.north) / 2, (box.west + box.east) / 2);

List<LatLng> _corners(TrailBox box) => [
  LatLng(box.south, box.west),
  LatLng(box.north, box.west),
  LatLng(box.north, box.east),
  LatLng(box.south, box.east),
];

class _Progress extends ConsumerWidget {
  const _Progress({required this.now});

  final MapDownload now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.mapdlProgress(now.name, now.done, now.total)),
        if (now.failed > 0) Text(l10n.mapdlFailed(now.failed)),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: now.total == 0 ? null : (now.done + now.failed) / now.total,
        ),
        const SizedBox(height: 4),
        Text(l10n.mapdlKeepOpen, style: Theme.of(context).textTheme.bodySmall),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(
            key: const ValueKey('map-download-stop'),
            onPressed: ref.read(mapDownloadProvider.notifier).cancel,
            child: Text(l10n.stop),
          ),
        ),
      ],
    );
  }
}

class _AreaTile extends StatelessWidget {
  const _AreaTile({
    required this.area,
    required this.onFinish,
    required this.onDelete,
  });

  final MapArea area;
  final VoidCallback? onFinish;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final pack = area.pack;
    return Column(
      key: ValueKey('map-area-${pack.fileName}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.map_outlined),
          title: Text(pack.name),
          subtitle: Text(
            l10n.mapdlAreaLine(
              pack.tileCount,
              area.wanted,
              megabytes(pack.bytes),
              area.plan.minZoom,
              area.plan.maxZoom,
            ),
          ),
          trailing: IconButton(
            key: ValueKey('map-area-delete-${pack.fileName}'),
            tooltip: l10n.trailDeleteTitle(pack.name),
            icon: const Icon(Icons.delete_outline),
            onPressed: onDelete,
          ),
        ),
        if (pack.tileCount < area.wanted)
          OutlinedButton.icon(
            key: ValueKey('map-area-finish-${pack.fileName}'),
            onPressed: onFinish,
            icon: const Icon(Icons.download_outlined),
            label: Text(l10n.mapdlFinish),
          ),
      ],
    );
  }
}

/// Asks for the person's key. Gives back the key, or null.
class _KeyDialog extends StatefulWidget {
  const _KeyDialog();

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _key = TextEditingController();
  bool _wrong = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  void _accept() {
    final key = _key.text.trim();
    if (looksLikeMapKey(key)) {
      Navigator.of(context).pop(key);
    } else {
      setState(() => _wrong = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.mapdlKey),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.mapdlKeyNote),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('map-key-field'),
            controller: _key,
            autofocus: true,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: l10n.mapdlKey,
              errorText: _wrong ? l10n.mapdlKeyBad : null,
              errorMaxLines: 3,
            ),
            onSubmitted: (_) => _accept(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('map-key-save'),
          onPressed: _accept,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
