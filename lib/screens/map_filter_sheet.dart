import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/favourites_view.dart';
import '../app/map_filter.dart';
import '../app/map_view.dart';
import '../app/stale_nodes.dart';
import '../l10n/l10n.dart';
import 'map_nodes.dart';
import '../widgets/light_tap.dart';

/// Lets the person choose which nodes of [radioKey] the map draws, and what
/// stands beside them.
Future<void> showMapFilter(BuildContext context, String radioKey) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => MapFilterSheet(radioKey: radioKey),
    );

String _heardName(AppLocalizations l, MapHeard heard) => switch (heard) {
  MapHeard.any => l.gmapHeardAny,
  MapHeard.hour => l.gmapHeardHour,
  MapHeard.sixHours => l.gmapHeardSixHours,
  MapHeard.today => l.gmapHeardToday,
  MapHeard.day => l.gmapHeardDay,
  MapHeard.week => l.gmapHeardWeek,
  MapHeard.month => l.gmapHeardMonth,
  MapHeard.quarter => l.gmapHeardQuarter,
  MapHeard.halfYear => l.gmapHeardHalfYear,
  MapHeard.stale => l.gmapHeardStale,
};

/// One tap choices first, then the longer spans.
const _heardOrder = [
  MapHeard.any,
  MapHeard.hour,
  MapHeard.today,
  MapHeard.stale,
  MapHeard.sixHours,
  MapHeard.day,
  MapHeard.week,
  MapHeard.month,
  MapHeard.quarter,
  MapHeard.halfYear,
];

/// The choices for the map's nodes.
class MapFilterSheet extends ConsumerStatefulWidget {
  const MapFilterSheet({required this.radioKey, super.key});

  final String radioKey;

  @override
  ConsumerState<MapFilterSheet> createState() => _MapFilterSheetState();
}

class _MapFilterSheetState extends ConsumerState<MapFilterSheet> {
  late final _key = TextEditingController(
    text: ref.read(mapFilterProvider).value?.keyStart.toUpperCase(),
  );
  bool _badKey = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  void _change(MapFilter Function(MapFilter now) change) =>
      changeMapFilter(ref, change);

  void _typed(String text) {
    final start = cleanKeyStart(text);
    setState(() => _badKey = start == null);
    if (start != null) _change((f) => f.copyWith(keyStart: start));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final filter = ref.watch(mapFilterProvider).value ?? const MapFilter();
    ref.listen(mapFilterProvider, (before, now) {
      // "Show all" empties the field too.
      if ((before?.value?.keyStart ?? '') != '' && now.value?.keyStart == '') {
        if (cleanKeyStart(_key.text) != '') _key.clear();
        if (_badKey) setState(() => _badKey = false);
      }
    });
    final store = ref.read(storeProvider);
    final favourites = ref.watch(favouritesOnlyProvider).value ?? false;
    final canBeStale =
        (ref.watch(staleAfterProvider).value ?? StaleAfter.fallback).after !=
        null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Stays in sight while the choices scroll.
          _Heading(l10n.gmapFilterTitle),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: MapNodeCount(nodes: watchMapNodes(ref, widget.radioKey)),
          ),
          Flexible(
            child: ListView(
              key: const Key('map-filter-list'),
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                SwitchListTile(
                  key: const Key('map-filter-people'),
                  title: Text(l10n.gmapPeople),
                  value: filter.people,
                  onChanged: (on) => _change((f) => f.copyWith(people: on)),
                ),
                SwitchListTile(
                  key: const Key('map-filter-repeaters'),
                  title: Text(l10n.gmapRepeaters),
                  value: filter.repeaters,
                  onChanged: (on) => _change((f) => f.copyWith(repeaters: on)),
                ),
                SwitchListTile(
                  key: const Key('map-filter-others'),
                  title: Text(l10n.gmapOthers),
                  value: filter.others,
                  onChanged: (on) => _change((f) => f.copyWith(others: on)),
                ),
                SwitchListTile(
                  key: const Key('map-filter-unadded'),
                  title: Text(l10n.gmapUnadded),
                  value: filter.unadded,
                  onChanged: (on) => _change((f) => f.copyWith(unadded: on)),
                ),
                SwitchListTile(
                  key: const Key('map-filter-favourites'),
                  title: Text(l10n.favouritesOnly),
                  value: favourites,
                  onChanged: (on) => setFavouritesOnly(store, on),
                ),
                SwitchListTile(
                  key: const Key('map-filter-readings'),
                  title: Text(l10n.uishMapReadings),
                  value: filter.readings,
                  onChanged: (on) => _change((f) => f.copyWith(readings: on)),
                ),
                _Heading(l10n.gmapHeard),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final heard in _heardOrder)
                        ChoiceChip(
                          key: Key('map-heard-${heard.name}'),
                          label: Text(_heardName(l10n, heard)),
                          selected: filter.heard == heard,
                          onSelected: ticked(
                            heard == MapHeard.stale && !canBeStale
                                ? null
                                : (_) =>
                                      _change((f) => f.copyWith(heard: heard)),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: TextField(
                    key: const Key('map-filter-key'),
                    controller: _key,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: l10n.gmapKeyStart,
                      errorText: _badKey ? l10n.gmapKeyStartBad : null,
                      errorMaxLines: 3,
                    ),
                    onChanged: _typed,
                  ),
                ),
                SwitchListTile(
                  key: const Key('map-filter-ids'),
                  title: Text(l10n.gmapSharedIds),
                  subtitle: Text(l10n.gmapSharedIdsHint),
                  value: filter.markSharedIds,
                  onChanged: (on) =>
                      _change((f) => f.copyWith(markSharedIds: on)),
                ),
                const MapViewTiles(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What stands beside the markers, and how dark the map is.
class MapViewTiles extends ConsumerWidget {
  const MapViewTiles({this.heading = true, super.key});

  final bool heading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final view = ref.watch(mapViewProvider).value ?? usualMapView;
    final store = ref.read(storeProvider);
    // Under the cover these look as new, so they can't be changed there.
    final covered = ref.watch(coverModeProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (heading) _Heading(l10n.gmapViewTitle),
        if (!covered) ...[
          SwitchListTile(
            key: const Key('map-names'),
            title: Text(l10n.gmapNames),
            subtitle: Text(l10n.gmapNamesHint),
            value: view.names,
            onChanged: (on) => setMapNames(store, on),
          ),
          SwitchListTile(
            key: const Key('map-guesses'),
            title: Text(l10n.gmapGuesses),
            subtitle: Text(l10n.gmapGuessesHint),
            value: view.guesses,
            onChanged: (on) => setMapGuesses(store, on),
          ),
          _Choices<MapReading>(
            title: l10n.gmapReading,
            name: 'map-reading',
            values: MapReading.values,
            picked: view.reading,
            label: (r) => switch (r) {
              MapReading.both => l10n.gmapReadingBoth,
              MapReading.battery => l10n.gmapReadingBattery,
              MapReading.temperature => l10n.gmapReadingTemperature,
              MapReading.none => l10n.gmapReadingNone,
            },
            onPicked: (r) => setMapReading(store, r),
          ),
        ],
        _Choices<MapDark>(
          title: l10n.gmapDark,
          name: 'map-dark',
          values: MapDark.values,
          picked: view.dark,
          label: (d) => switch (d) {
            MapDark.theme => l10n.gmapDarkTheme,
            MapDark.always => l10n.gmapDarkAlways,
            MapDark.never => l10n.gmapDarkNever,
          },
          onPicked: (d) => setMapDark(store, d),
        ),
      ],
    );
  }
}

class _Choices<T extends Enum> extends StatelessWidget {
  const _Choices({
    required this.title,
    required this.name,
    required this.values,
    required this.picked,
    required this.label,
    required this.onPicked,
  });

  final String title;
  final String name;
  final List<T> values;
  final T picked;
  final String Function(T value) label;
  final void Function(T value) onPicked;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.bodyLarge),
        Wrap(
          spacing: 8,
          children: [
            for (final value in values)
              ChoiceChip(
                key: Key('$name-${value.name}'),
                label: Text(label(value)),
                selected: value == picked,
                onSelected: ticked((_) => onPicked(value)),
              ),
          ],
        ),
      ],
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}
