import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/fleet.dart';
import '../app/fleet_poll.dart';
import '../app/fleet_radio.dart';
import '../app/safety.dart';
import '../l10n/l10n.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/notice.dart';
import 'fleet_add_screen.dart';
import 'fleet_bulk_screen.dart';
import 'fleet_cards.dart';
import 'fleet_repeater_screen.dart';
import 'fleet_station_screen.dart';
import '../widgets/chip_icon.dart';
import '../widgets/light_tap.dart';

/// When each repeater was last heard: by a poll, or by an advert the
/// connected radio stored, whichever is later.
final fleetLastHeardProvider = Provider.autoDispose<Map<String, DateTime>>((
  ref,
) {
  final now = ref.watch(safetyClockProvider)();
  final radioKey = ref.watch(radioKeyProvider);
  final contacts = radioKey == null
      ? null
      : ref.watch(contactsProvider(radioKey)).value;
  final adverts = {
    for (final c in contacts ?? const [])
      c.publicKey.toLowerCase(): c.lastAdvert,
  };
  final out = <String, DateTime>{};
  for (final r in ref.watch(fleetProvider).value ?? const <FleetRepeater>[]) {
    var heard = r.health.answeredAt;
    final seconds = adverts[r.key] ?? 0;
    if (seconds > 0) {
      final advert = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
      // A repeater with a wrong clock can claim to be heard tomorrow.
      if (!advert.isAfter(now) && (heard == null || advert.isAfter(heard))) {
        heard = advert;
      }
    }
    if (heard != null) out[r.key] = heard;
  }
  return out;
});

/// The person's own repeaters: how each is doing, with polling by hand or
/// on a schedule.
class FleetScreen extends ConsumerStatefulWidget {
  const FleetScreen({super.key});

  @override
  ConsumerState<FleetScreen> createState() => _FleetScreenState();
}

class _FleetScreenState extends ConsumerState<FleetScreen> {
  FleetSort _sort = FleetSort.status;

  /// Null shows every status.
  FleetStatus? _only;

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final fleet = ref.watch(fleetProvider).value ?? const <FleetRepeater>[];
    final heard = ref.watch(fleetLastHeardProvider);
    final now = ref.watch(safetyClockProvider)();
    final newest = newestFirmware(fleet);
    FleetStatus statusOf(FleetRepeater r) =>
        fleetStatus(r.health, now, newest: newest);
    final shown = [
      for (final r in sortFleet(
        fleet,
        _sort,
        now,
        lastHeard: (r) => heard[r.key],
      ))
        if (_only == null || statusOf(r) == _only) r,
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.fleetTitle),
        actions: [
          IconButton(
            key: const ValueKey('fleet-bulk'),
            tooltip: l10n.fleetBulkTitle,
            icon: const Icon(Icons.tune),
            onPressed: fleet.isEmpty
                ? null
                : () => _open(const FleetBulkScreen()),
          ),
          IconButton(
            key: const ValueKey('fleet-station'),
            tooltip: l10n.grepStationTitle,
            icon: const Icon(Icons.dns_outlined),
            onPressed: () => _open(const FleetStationScreen()),
          ),
          IconButton(
            key: const ValueKey('fleet-add'),
            tooltip: l10n.fleetAdd,
            icon: const Icon(Icons.add),
            onPressed: () => _open(const FleetAddScreen()),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView.builder(
            key: const ValueKey('fleet-list'),
            padding: EdgeInsets.fromLTRB(12, 8, 12, roomUnderList(context)),
            itemCount: shown.length + 2,
            itemBuilder: (context, i) {
              if (i == 0) {
                return _Controls(
                  hasRepeaters: fleet.isNotEmpty,
                  sort: _sort,
                  only: _only,
                  onSort: (s) => setState(() => _sort = s),
                  onOnly: (s) => setState(() => _only = s),
                );
              }
              if (i == shown.length + 1) {
                if (fleet.isEmpty) return _Note(l10n.fleetEmpty);
                if (shown.isEmpty) return _Note(l10n.fleetNoneMatch);
                return const SizedBox.shrink();
              }
              final r = shown[i - 1];
              return FleetHealthCard(
                key: ValueKey('fleet-${r.key}'),
                repeater: r,
                status: statusOf(r),
                now: now,
                lastHeard: heard[r.key],
                onTap: () => _open(FleetRepeaterScreen(repeaterKey: r.key)),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Text(text, textAlign: TextAlign.center),
  );
}

/// Polling, the schedule, and how the list is ordered and filtered.
class _Controls extends ConsumerWidget {
  const _Controls({
    required this.hasRepeaters,
    required this.sort,
    required this.only,
    required this.onSort,
    required this.onOnly,
  });

  final bool hasRepeaters;
  final FleetSort sort;
  final FleetStatus? only;
  final ValueChanged<FleetSort> onSort;
  final ValueChanged<FleetStatus?> onOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final connected = ref.watch(fleetRadioProvider) != null;
    final poll = ref.watch(fleetPollProvider);
    final every = ref.watch(fleetScheduleProvider).value ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!connected) Text(l10n.fleetNoRadio),
                if (poll.running) ...[
                  Text(
                    poll.stopping
                        ? l10n.fleetStopping
                        : l10n.fleetPolling(
                            (poll.done + 1).clamp(1, poll.total),
                            poll.total,
                          ),
                  ),
                  const SizedBox(height: 8),
                  Semantics(
                    label: l10n.fleetPolling(poll.done, poll.total),
                    child: LinearProgressIndicator(
                      value: poll.total == 0 ? null : poll.done / poll.total,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      key: const ValueKey('fleet-stop'),
                      icon: const Icon(Icons.stop),
                      label: Text(l10n.stop),
                      onPressed: poll.stopping
                          ? null
                          : ref.read(fleetPollProvider.notifier).stop,
                    ),
                  ),
                ] else if (connected) ...[
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FilledButton.icon(
                      key: const ValueKey('fleet-poll-all'),
                      icon: const Icon(Icons.sync),
                      label: Text(l10n.fleetPollAll),
                      onPressed: hasRepeaters
                          ? () async {
                              final started = await ref
                                  .read(fleetPollProvider.notifier)
                                  .pollAll();
                              if (!started && context.mounted) {
                                showNotice(context, l10n.fleetRadioBusy);
                              }
                            }
                          : null,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.fleetPollNote,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                const Divider(height: 24),
                Row(
                  children: [
                    Expanded(child: Text(l10n.fleetSchedule)),
                    DropdownButton<int>(
                      key: const ValueKey('fleet-schedule'),
                      value: every,
                      onChanged: (hours) => ref
                          .read(fleetScheduleProvider.notifier)
                          .set(hours ?? 0),
                      items: [
                        for (final hours in fleetScheduleChoices)
                          DropdownMenuItem(
                            value: hours,
                            child: Text(
                              hours == 0
                                  ? l10n.fleetOff
                                  : l10n.fleetScheduleEvery(hours),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                Text(
                  l10n.fleetScheduleNote,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        if (hasRepeaters) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(child: Text(l10n.fleetSortBy)),
                DropdownButton<FleetSort>(
                  key: const ValueKey('fleet-sort'),
                  value: sort,
                  onChanged: (s) => onSort(s ?? sort),
                  items: [
                    for (final s in FleetSort.values)
                      DropdownMenuItem(
                        value: s,
                        child: Text(switch (s) {
                          FleetSort.status => l10n.fleetSortStatus,
                          FleetSort.name => l10n.fleetSortName,
                          FleetSort.battery => l10n.infoBattery,
                          FleetSort.lastHeard => l10n.fleetLastHeard,
                        }),
                      ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(l10n.fleetFilter),
                ChoiceChip(
                  key: const ValueKey('fleet-filter-all'),
                  label: Text(l10n.all),
                  selected: only == null,
                  onSelected: ticked((_) => onOnly(null)),
                ),
                for (final s in FleetStatus.values)
                  ChoiceChip(
                    key: ValueKey('fleet-filter-${s.name}'),
                    avatar: ChipIcon(
                      fleetStatusLook(s, l10n).icon,
                      picked: only == s,
                    ),
                    label: Text(fleetStatusLook(s, l10n).label),
                    selected: only == s,
                    onSelected: ticked((_) => onOnly(only == s ? null : s)),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
