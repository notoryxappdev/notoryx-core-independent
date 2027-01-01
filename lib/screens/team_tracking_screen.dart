import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/distance_text.dart';
import '../app/connection.dart';
import '../app/team_tracking.dart';
import '../app/time_ago.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'position_map_screen.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

/// The time now, again every [teamTickProvider], so ages on screen keep up.
final teamNowProvider = StreamProvider.autoDispose<DateTime>((ref) async* {
  final clock = ref.watch(teamClockProvider);
  yield clock();
  yield* Stream.periodic(ref.watch(teamTickProvider), (_) => clock());
});

String _ago(AppLocalizations l10n, DateTime at, DateTime now) =>
    timeAgo(at.millisecondsSinceEpoch ~/ 1000, now, l10n);

/// Team tracking on a page of its own: the controls, and who has shared a
/// position in the last day.
class TeamTrackingScreen extends ConsumerWidget {
  const TeamTrackingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider);
    final members = radioKey == null
        ? const <TeamMember>[]
        : ref.watch(teamPositionsProvider(radioKey)).value ??
              const <TeamMember>[];
    final now =
        ref.watch(teamNowProvider).value ?? ref.read(teamClockProvider)();
    return Scaffold(
      appBar: AppBar(title: Text(l10n.teamTrackingTitle)),
      body: ListView.builder(
        key: const Key('team-tracking-list'),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        itemCount: members.isEmpty ? 3 : members.length + 2,
        itemBuilder: (context, i) {
          if (i == 0) return const TeamTrackingCard();
          if (i == 1) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(0, 24, 0, 8),
              child: Semantics(
                header: true,
                child: Text(
                  l10n.teamPeopleTitle,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            );
          }
          if (members.isEmpty) return Text(l10n.teamPeopleNone);
          return _MemberTile(member: members[i - 2], now: now);
        },
      ),
    );
  }
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({required this.member, required this.now});

  final TeamMember member;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final latest = member.latest;
    final stale = teamFixIsStale(latest.at, now);
    final name = member.mine ? l10n.teamYou : member.name;
    final where =
        '${latest.where.latitude.toStringAsFixed(5)}, '
        '${latest.where.longitude.toStringAsFixed(5)}';
    final age = _ago(l10n, latest.at, now);
    return Opacity(
      opacity: stale ? 0.55 : 1,
      child: ListTile(
        key: Key('team-member-${member.id}'),
        contentPadding: EdgeInsets.zero,
        leading: Icon(stale ? Icons.history : Icons.person_pin_circle_outlined),
        title: Text(name),
        subtitle: Text(
          stale ? '${l10n.teamPinOld(age)}\n$where' : '$age\n$where',
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                PositionMapScreen(position: latest.where, label: name),
          ),
        ),
      ),
    );
  }
}

/// The team tracking controls: the switch, which private channel, and how
/// often. Works on its own inside any page.
class TeamTrackingCard extends ConsumerStatefulWidget {
  const TeamTrackingCard({super.key});

  @override
  ConsumerState<TeamTrackingCard> createState() => _TeamTrackingCardState();
}

class _TeamTrackingCardState extends ConsumerState<TeamTrackingCard> {
  /// The channel picked while tracking is off, as its key in hex.
  String? _picked;
  bool _switching = false;

  Future<void> _set(bool on, String? channelKey) async {
    final tracking = ref.read(teamTrackingProvider.notifier);
    setState(() => _switching = true);
    try {
      if (on) {
        if (channelKey != null) await tracking.turnOn(channelKey);
      } else {
        await tracking.turnOff();
      }
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final state =
        ref.watch(teamTrackingProvider).value ?? const TeamTrackingState();
    final connection = ref.watch(connectionProvider);
    final connected = connection is Connected;
    final radioKey = ref.watch(radioKeyProvider);
    final channels = radioKey == null
        ? const <Channel>[]
        : teamChannels(
            ref.watch(channelsProvider(radioKey)).value ?? const <Channel>[],
          );
    final keys = [for (final c in channels) toHex(c.secret)];
    final elsewhere = state.on && state.radioKey != radioKey;
    final chosen = state.on
        ? state.channelKey
        : keys.contains(_picked)
        ? _picked
        : keys.firstOrNull;
    final now =
        ref.watch(teamNowProvider).value ?? ref.read(teamClockProvider)();
    final status = switch (state) {
      TeamTrackingState(on: false, ended: TeamTrackingEnd.timeUp) =>
        l10n.teamTrackingEndedTime,
      TeamTrackingState(on: false, ended: TeamTrackingEnd.channelGone) =>
        l10n.teamTrackingEndedChannel,
      TeamTrackingState(on: false) => null,
      _ when elsewhere || !connected => l10n.teamTrackingOtherRadio,
      TeamTrackingState(waitingForPosition: true) => l10n.teamTrackingWaiting,
      TeamTrackingState(:final lastSentAt?) => l10n.teamTrackingLastSent(
        _ago(l10n, lastSentAt, now),
      ),
      _ => l10n.teamTrackingNotSentYet,
    };
    return Card(
      key: const Key('team-tracking-card'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              key: const Key('team-tracking-switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.teamTrackingSwitch),
              subtitle: Text(
                state.on
                    ? l10n.teamTrackingEndsAt(
                        TimeOfDay.fromDateTime(state.endsAt!).format(context),
                      )
                    : !connected
                    ? l10n.connectARadioToUseThis
                    : l10n.teamTrackingNote,
              ),
              value: state.on,
              // Turning it off always works; turning it on needs a radio
              // and a private channel.
              onChanged:
                  _switching || (!state.on && (!connected || chosen == null))
                  ? null
                  : (on) => _set(on, chosen),
            ),
            if (state.on) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.visibility_outlined,
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(l10n.teamTrackingNote)),
                ],
              ),
              const SizedBox(height: 8),
            ],
            if (status != null) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  status,
                  key: const Key('team-tracking-status'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (channels.isEmpty && !state.on)
              Text(
                l10n.teamTrackingNoChannels,
                key: const Key('team-tracking-no-channels'),
              )
            else
              DropdownButtonFormField<String>(
                // Rebuilt when the choice changes from outside.
                key: ValueKey('team-tracking-channel-$chosen-${state.on}'),
                initialValue: keys.contains(chosen) ? chosen : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: l10n.teamTrackingChannel,
                  helperText: state.on ? l10n.teamTrackingLocked : null,
                  helperMaxLines: 2,
                ),
                items: [
                  for (final c in channels)
                    DropdownMenuItem(
                      value: toHex(c.secret),
                      child: Text(c.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                // Locked while sharing, so a position never goes to a
                // channel that was picked by a slip of the finger.
                onChanged: state.on
                    ? null
                    : (key) => setState(() => _picked = key),
              ),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              key: ValueKey('team-tracking-interval-${state.intervalMinutes}'),
              initialValue: state.intervalMinutes,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: l10n.teamTrackingEvery,
                helperText: l10n.teamTrackingRules(
                  shownAccuracy(
                    teamMinMoveMetres,
                    ref.watch(distanceUnitProvider),
                  ),
                ),
                helperMaxLines: 4,
              ),
              items: [
                for (final minutes in teamIntervals)
                  DropdownMenuItem(
                    value: minutes,
                    child: Text(l10n.teamTrackingMinutes(minutes)),
                  ),
              ],
              onChanged: (minutes) {
                if (minutes == null) return;
                unawaited(
                  ref.read(teamTrackingProvider.notifier).setInterval(minutes),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// The team on a map: a pin with a name and an age for everyone who has
/// shared a tracked position in the last day, and a dashed line along
/// where they have been. Old positions are faded. Goes in a [FlutterMap]'s
/// children.
class TeamLayer extends ConsumerWidget {
  const TeamLayer({required this.radioKey, super.key});

  final String radioKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!(ref.watch(teamLayerProvider).value ?? true)) {
      return const SizedBox.shrink();
    }
    final members =
        ref.watch(teamPositionsProvider(radioKey)).value ??
        const <TeamMember>[];
    // Nothing to show: no clock is started either.
    if (members.isEmpty) return const SizedBox.shrink();
    final now =
        ref.watch(teamNowProvider).value ?? ref.read(teamClockProvider)();
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return Stack(
      children: [
        PolylineLayer(
          polylines: [
            for (final m in members)
              if (m.trail.length > 1)
                Polyline(
                  points: [for (final f in m.trail) f.where],
                  strokeWidth: 3,
                  color: scheme.tertiary.withValues(
                    alpha: teamFixIsStale(m.latest.at, now) ? 0.4 : 0.9,
                  ),
                  pattern: StrokePattern.dashed(segments: const [10, 8]),
                ),
          ],
        ),
        MarkerLayer(
          markers: [
            for (final m in members)
              Marker(
                key: ValueKey('team-pin-${m.id}'),
                point: m.latest.where,
                width: 140,
                height: 76,
                // The tip of the pin sits on the place.
                alignment: Alignment.topCenter,
                child: TeamPin(
                  name: m.mine ? l10n.teamYou : m.name,
                  age: _ago(l10n, m.latest.at, now),
                  stale: teamFixIsStale(m.latest.at, now),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// One person's pin: their name and how old the position is. A stale one
/// is faded and says so in words too.
class TeamPin extends StatelessWidget {
  const TeamPin({
    required this.name,
    required this.age,
    required this.stale,
    super.key,
  });

  final String name;
  final String age;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return Semantics(
      container: true,
      label: stale
          ? l10n.teamPinLabel(name, l10n.teamPinOld(age))
          : l10n.teamPinLabel(name, age),
      child: ExcludeSemantics(
        child: Opacity(
          opacity: stale ? 0.5 : 1,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Text(
                    '$name\n$age',
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.15,
                      color: scheme.onTertiaryContainer,
                    ),
                  ),
                ),
              ),
              Icon(
                stale ? Icons.location_off : Icons.location_on,
                size: 30,
                color: scheme.tertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tracked position in a chat, as one short line instead of the raw
/// post.
class TeamPositionLine extends StatelessWidget {
  const TeamPositionLine({required this.body, super.key});

  /// The post as it was sent.
  final String body;

  @override
  Widget build(BuildContext context) {
    final post = parseTeamPost(body);
    if (post == null) return Text(body);
    final where =
        '${post.at.latitude.toStringAsFixed(5)}, '
        '${post.at.longitude.toStringAsFixed(5)}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.share_location, size: 18),
        const SizedBox(width: 6),
        Flexible(child: Text('${context.l10n.teamPositionShared} · $where')),
      ],
    );
  }
}
