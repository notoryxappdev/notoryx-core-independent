import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/distance_text.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/places.dart';
import '../app/position.dart';
import '../app/text_folding.dart';
import '../app/zone_alerts.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import 'pin_pad.dart';
import 'track_log_screen.dart' show tracksProvider;
import '../app/demo_mode.dart';
import 'demo_gate.dart';

const _radii = <double>[50, 100, 200, 300, 500, 750, 1000, 2000, 5000, 10000];
const _limits = <double>[25, 50, 75, 100, 150, 200, 300, 500, 1000];

int _nearest(List<double> stops, double v) {
  var best = 0;
  for (var i = 1; i < stops.length; i++) {
    if ((stops[i] - v).abs() < (stops[best] - v).abs()) best = i;
  }
  return best;
}

String _onLabel(AppLocalizations l, ZoneAlertOn on) => switch (on) {
  ZoneAlertOn.enter => l.zoneOnEnter,
  ZoneAlertOn.leave => l.zoneOnLeave,
  ZoneAlertOn.both => l.zoneOnBoth,
};

typedef _Centre = ({String label, double lat, double lon, IconData icon});

/// Opens the form for a new zone around [at], called [name] to start with.
/// True once it's added and zone alerts are on.
Future<bool> addZoneAt(
  BuildContext context,
  WidgetRef ref, {
  required LatLng at,
  required String name,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l = context.l10n;
  final notifier = ref.read(zoneSettingsProvider.notifier);
  await ref.read(zoneSettingsProvider.future);
  if (!context.mounted) return false;
  final saved = await showDialog<Zone>(
    context: context,
    builder: (_) => _ZoneDialog(
      existing: null,
      name: name,
      centres: [
        (
          label: name.isEmpty ? l.gmapPlaceTitle : name,
          lat: at.latitude,
          lon: at.longitude,
          icon: Icons.place_outlined,
        ),
      ],
    ),
  );
  if (saved == null) return false;
  final ok = await notifier.saveZone(saved);
  // A zone nobody looks at would be a false promise.
  if (ok) await notifier.setEnabled(true);
  messenger.showSnackBar(
    SnackBar(
      content: Text(ok ? l.gmapZoneAdded : l.zonesFull(ZoneSettings.maxZones)),
    ),
  );
  return ok;
}

/// Zones that alert when someone crosses them, and a trail that alerts when
/// someone wanders off it.
class ZoneAlertsScreen extends ConsumerWidget {
  const ZoneAlertsScreen({super.key});

  Future<void> _edit(BuildContext context, WidgetRef ref, Zone? z) async {
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final radioKey = ref.read(radioKeyProvider);
    final state = ref.read(connectionProvider);
    final self = state is Connected ? state.radio.self : null;
    final editor = ref.read(placesEditorProvider);
    final phone = await ref.read(phonePositionProvider)();
    final places = await editor.all();
    final contacts = radioKey == null
        ? const <Contact>[]
        : ref.read(contactsProvider(radioKey)).value ?? const <Contact>[];
    final centres = <_Centre>[
      if (z != null) (label: z.name, lat: z.lat, lon: z.lon, icon: Icons.radar),
      if (self?.latitude case final lat?)
        if (self?.longitude case final lon?)
          (label: l.zoneCentreRadio, lat: lat, lon: lon, icon: Icons.router),
      if (phone != null)
        (
          label: l.zoneCentrePhone,
          lat: phone.latitude,
          lon: phone.longitude,
          icon: Icons.near_me_outlined,
        ),
      for (final w in places.waypoints)
        (
          label: w.name,
          lat: w.latitude,
          lon: w.longitude,
          icon: Icons.place_outlined,
        ),
      for (final c in contacts)
        if (c.latitude case final lat?)
          if (c.longitude case final lon?)
            if (!(lat == 0 && lon == 0))
              (label: c.name, lat: lat, lon: lon, icon: Icons.person_outline),
    ];
    if (!context.mounted) return;
    if (centres.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(l.zoneNoCentre)));
      return;
    }
    final saved = await showDialog<Zone>(
      context: context,
      builder: (_) => _ZoneDialog(existing: z, centres: centres),
    );
    if (saved == null) return;
    final ok = await ref.read(zoneSettingsProvider.notifier).saveZone(saved);
    if (!ok) {
      messenger.showSnackBar(
        SnackBar(content: Text(l.zonesFull(ZoneSettings.maxZones))),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    // This screen would give the cover away, so it asks for the real PIN.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l = context.l10n;
    final s = ref.watch(zoneSettingsProvider).value;
    final notifier = ref.read(zoneSettingsProvider.notifier);
    final unit = ref.watch(distanceUnitProvider);
    final tracks = ref.watch(tracksProvider).value ?? const <Track>[];
    final routes = ref.watch(placesProvider).value?.routes ?? const [];
    final trails =
        <String, ({String name, bool isRoute, Future<void> Function() pick})>{
          for (final t in tracks)
            ZoneSettings(trackId: t.id).trailMark!: (
              name: t.name,
              isRoute: false,
              pick: () => notifier.setTrack(t.id),
            ),
          for (final r in routes)
            ZoneSettings(routeId: r.id).trailMark!: (
              name: r.name,
              isRoute: true,
              pick: () => notifier.setRoute(r),
            ),
        };
    return Scaffold(
      appBar: AppBar(title: Text(l.zoneAlerts)),
      floatingActionButton: s == null
          ? null
          : FloatingActionButton.extended(
              key: const Key('zone-add'),
              icon: const Icon(Icons.add_location_alt_outlined),
              label: Text(l.zoneAdd),
              onPressed: () => _edit(context, ref, null),
            ),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                SwitchListTile(
                  key: const Key('zones-on'),
                  title: Text(l.zoneAlertsOn),
                  subtitle: Text(l.zoneAlertsHint),
                  value: s.enabled,
                  onChanged: notifier.setEnabled,
                ),
                SwitchListTile(
                  title: Text(l.zoneWatchFavourites),
                  subtitle: Text(l.zoneWatchFavouritesHint),
                  value: s.favouritesOnly,
                  onChanged: notifier.setFavouritesOnly,
                ),
                SwitchListTile(
                  title: Text(l.zoneWatchRadio),
                  value: s.includeRadio,
                  onChanged: notifier.setIncludeRadio,
                ),
                const Divider(),
                ListTile(
                  title: Text(
                    l.zones,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (s.zones.isEmpty) ListTile(subtitle: Text(l.zonesNone)),
                for (final z in s.zones)
                  ListTile(
                    key: Key('zone-${z.id}'),
                    leading: const Icon(Icons.radar),
                    title: Text(z.name),
                    subtitle: Text(
                      '${shownLimit(z.radius, unit)} · ${_onLabel(l, z.on)}',
                    ),
                    trailing: IconButton(
                      tooltip: l.zoneDelete(z.name),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => notifier.deleteZone(z.id),
                    ),
                    onTap: () => _edit(context, ref, z),
                  ),
                const Divider(),
                ListTile(
                  title: Text(
                    l.trailWatch,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  subtitle: Text(l.trailWatchHint),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: DropdownButtonFormField<String?>(
                    // Made again when a deleted route turns the trail off.
                    key: ValueKey('trail-track-${s.trailMark}'),
                    initialValue: trails.containsKey(s.trailMark)
                        ? s.trailMark
                        : null,
                    isExpanded: true,
                    items: [
                      DropdownMenuItem(value: null, child: Text(l.trailNone)),
                      for (final MapEntry(key: mark, value: trail)
                          in trails.entries)
                        DropdownMenuItem(
                          value: mark,
                          child: Row(
                            children: [
                              Icon(
                                trail.isRoute
                                    ? Icons.route_outlined
                                    : Icons.timeline,
                                size: 20,
                                semanticLabel: trail.isRoute
                                    ? l.placesRoutes
                                    : l.trackLog,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  trail.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                    onChanged: (mark) => mark == null
                        ? notifier.setTrack(null)
                        : trails[mark]!.pick(),
                  ),
                ),
                if (s.routeGone)
                  ListTile(
                    key: const Key('trail-route-gone'),
                    leading: const Icon(Icons.info_outline),
                    title: Text(l.gmapRouteGone),
                  ),
                if (s.hasTrail) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Text(
                      l.trailLimit(shownLimit(s.offTrailMetres, unit)),
                    ),
                  ),
                  Slider(
                    value: _nearest(_limits, s.offTrailMetres).toDouble(),
                    max: (_limits.length - 1).toDouble(),
                    divisions: _limits.length - 1,
                    onChanged: (v) =>
                        notifier.setOffTrailMetres(_limits[v.round()]),
                  ),
                ],
              ],
            ),
    );
  }
}

class _ZoneDialog extends ConsumerStatefulWidget {
  const _ZoneDialog({
    required this.existing,
    required this.centres,
    this.name = '',
  });

  final Zone? existing;

  /// What a new zone is called to start with.
  final String name;
  final List<_Centre> centres;

  @override
  ConsumerState<_ZoneDialog> createState() => _ZoneDialogState();
}

class _ZoneDialogState extends ConsumerState<_ZoneDialog> {
  late final _name = TextEditingController(
    text: widget.existing?.name ?? _cut(widget.name),
  );
  static String _cut(String name) => '${name.characters.take(40)}';

  var _centre = 0;
  late var _radius = _nearest(_radii, widget.existing?.radius ?? 300);
  late var _on = widget.existing?.on ?? ZoneAlertOn.both;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(widget.existing == null ? l.zoneAdd : l.zoneEdit),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('zone-name'),
              controller: _name,
              maxLength: 40,
              decoration: InputDecoration(labelText: l.zoneName),
            ),
            _CentreField(
              centres: widget.centres,
              picked: _centre,
              onPicked: (i) => setState(() => _centre = i),
            ),
            const SizedBox(height: 16),
            Text(
              l.zoneRadius(
                shownLimit(_radii[_radius], ref.watch(distanceUnitProvider)),
              ),
            ),
            Slider(
              value: _radius.toDouble(),
              max: (_radii.length - 1).toDouble(),
              divisions: _radii.length - 1,
              onChanged: (v) => setState(() => _radius = v.round()),
            ),
            SegmentedButton<ZoneAlertOn>(
              segments: [
                for (final o in ZoneAlertOn.values)
                  ButtonSegment(value: o, label: Text(_onLabel(l, o))),
              ],
              selected: {_on},
              onSelectionChanged: (v) => setState(() => _on = v.first),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          key: const Key('zone-save'),
          onPressed: () {
            final c = widget.centres[_centre];
            final n = _name.text.trim();
            Navigator.pop<Zone>(context, (
              id:
                  widget.existing?.id ??
                  DateTime.now().microsecondsSinceEpoch.toRadixString(36),
              name: n.isEmpty ? l.zoneDefaultName : n,
              lat: c.lat,
              lon: c.lon,
              radius: _radii[_radius],
              on: _on,
            ));
          },
          child: Text(l.save),
        ),
      ],
    );
  }
}

/// Shows the picked centre; a tap opens the list to pick another from.
class _CentreField extends StatelessWidget {
  const _CentreField({
    required this.centres,
    required this.picked,
    required this.onPicked,
  });

  final List<_Centre> centres;
  final int picked;
  final void Function(int index) onPicked;

  Future<void> _pick(BuildContext context) async {
    final index = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _CentrePicker(centres: centres),
    );
    if (index != null) onPicked(index);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      key: const Key('zone-centre'),
      onTap: () => _pick(context),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: context.l10n.zoneCentre,
          suffixIcon: const Icon(Icons.arrow_drop_down),
        ),
        child: Text(centres[picked].label, overflow: TextOverflow.ellipsis),
      ),
    ),
  );
}

/// Every possible centre, with a search field when there are many.
class _CentrePicker extends StatefulWidget {
  const _CentrePicker({required this.centres});

  final List<_Centre> centres;

  @override
  State<_CentrePicker> createState() => _CentrePickerState();
}

class _CentrePickerState extends State<_CentrePicker> {
  var _query = '';

  @override
  Widget build(BuildContext context) {
    final query = foldText(_query.trim());
    final found = [
      for (final (i, c) in widget.centres.indexed)
        if (foldText(c.label).contains(query)) i,
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.centres.length > 8)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                key: const Key('zone-centre-search'),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: context.l10n.search,
                ),
                onChanged: (text) => setState(() => _query = text),
              ),
            ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: found.length,
              itemBuilder: (context, i) {
                final centre = widget.centres[found[i]];
                return ListTile(
                  key: Key('zone-centre-${found[i]}'),
                  leading: Icon(centre.icon),
                  title: Text(centre.label),
                  onTap: () => Navigator.pop(context, found[i]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
