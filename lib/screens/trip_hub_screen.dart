import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/place_post.dart' show placeWords;
import '../app/safety.dart';
import '../app/trip.dart';
import '../app/trip_ruok.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/core_widgets.dart';
import '../widgets/notice.dart';
import 'background_layer.dart';
import 'connect_screen.dart';
import 'pin_pad.dart' show CoverGate;
import 'trip_brief_screen.dart';
import 'trip_log_view.dart';
import 'trip_plan_screen.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';
import '../widgets/empty_note.dart';

/// A day and a time, short, in the phone's own way of writing them.
String tripTime(BuildContext context, DateTime t) {
  final day = MaterialLocalizations.of(context).formatShortDate(t);
  return '$day ${TimeOfDay.fromDateTime(t).format(context)}';
}

/// The trip for the radio whose chats are showing: the plan and who is on
/// it, the checks before setting off, and the log.
class TripHubScreen extends ConsumerWidget {
  const TripHubScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    // The plan, the roster and the log would give the cover away, so this
    // page asks for the real PIN.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final radioKey = ref.watch(radioKeyProvider);
    if (radioKey == null) {
      return BackgroundLayer(
        scene: BackdropScene.more,
        child: Scaffold(
          appBar: AppBar(title: Text(context.l10n.homeTrip)),
          body: EmptyNote(
            icon: Icons.hiking_rounded,
            title: context.l10n.noRadioYetConnect,
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ConnectScreen(),
                  ),
                ),
                child: Text(context.l10n.connect),
              ),
            ],
          ),
        ),
      );
    }
    return _Hub(radioKey: radioKey);
  }
}

class _Hub extends StatefulWidget {
  const _Hub({required this.radioKey});

  final String radioKey;

  @override
  State<_Hub> createState() => _HubState();
}

class _HubState extends State<_Hub> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 3, vsync: this);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return BackgroundLayer(
      scene: BackdropScene.more,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.homeTrip),
          bottom: TabBar(
            controller: _tabs,
            tabs: [
              Tab(text: l10n.homeTrip),
              Tab(text: l10n.tripTabReady),
              Tab(text: l10n.tripTabLog),
            ],
          ),
        ),
        body: TabBarView(
          controller: _tabs,
          children: [
            _TripTab(
              radioKey: widget.radioKey,
              onReview: () => _tabs.animateTo(1),
            ),
            _ReadyTab(radioKey: widget.radioKey),
            TripLogView(radioKey: widget.radioKey),
          ],
        ),
      ),
    );
  }
}

class _TripTab extends StatelessWidget {
  const _TripTab({required this.radioKey, required this.onReview});

  final String radioKey;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.only(top: Gap.sm, bottom: Gap.xl),
    children: [
      _TripCard(radioKey: radioKey, onReview: onReview),
      _RuokCard(radioKey: radioKey),
      SectionLabel(context.l10n.tripContacts),
      _Roster(radioKey: radioKey),
    ],
  );
}

/// Where the trip stands, with the buttons to plan, start and end it.
class _TripCard extends ConsumerStatefulWidget {
  const _TripCard({required this.radioKey, required this.onReview});

  final String radioKey;
  final VoidCallback onReview;

  @override
  ConsumerState<_TripCard> createState() => _TripCardState();
}

class _TripCardState extends ConsumerState<_TripCard> {
  bool _busy = false;

  Future<void> _start() async {
    final l10n = context.l10n;
    setState(() => _busy = true);
    try {
      // Taken before anything is waited for: the page may be gone by then.
      final trip = ref.read(tripControllerProvider(widget.radioKey));
      final checks = await ref.read(
        tripReadinessCheckProvider(widget.radioKey),
      )();
      if (!mounted) return;
      ref.invalidate(tripReadinessProvider(widget.radioKey));
      if (checks.any((c) => c.blocker)) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(context.l10n.tripStartBlockedTitle),
            content: _CheckList(checks.where((c) => c.blocker).toList()),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(context.l10n.close),
              ),
            ],
          ),
        );
        return;
      }
      if (checks.isNotEmpty) {
        final choice = await showDialog<_StartChoice>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(context.l10n.tripStartWarningsTitle),
            content: _CheckList(checks),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(context.l10n.cancel),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, _StartChoice.review),
                child: Text(context.l10n.review),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, _StartChoice.start),
                child: Text(context.l10n.tripStartAnyway),
              ),
            ],
          ),
        );
        if (choice == _StartChoice.review) widget.onReview();
        if (choice != _StartChoice.start) return;
      }
      await trip.start();
      if (mounted) showNotice(context, l10n.tripLogStarted);
    } on SafetyException catch (e) {
      if (mounted) showNotice(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _end() async {
    final l10n = context.l10n;
    await ref.read(tripControllerProvider(widget.radioKey)).end();
    if (mounted) showNotice(context, l10n.tripLogEnded);
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final p = CorePalette.of(context);
    final radioKey = widget.radioKey;
    final plan =
        ref.watch(tripPlanProvider(radioKey)).value ?? const TripPlan();
    final safety = ref.watch(safetyProvider).value ?? const SafetyState();
    final connected = ref.watch(connectionProvider) is Connected;
    final quiet = [
      for (final person in ref.watch(tripRosterProvider(radioKey)))
        if (person.overdue) person.name,
    ];
    final started = plan.startedAt;
    final canStart = connected && safety.tripContacts.isNotEmpty && !_busy;
    return GlassCard(
      child: Padding(
        padding: const EdgeInsets.all(Gap.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              plan.name.isEmpty ? l10n.tripDefaultName : plan.name,
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: Gap.xs),
            Text(
              started == null
                  ? l10n.tripNotStarted
                  : l10n.tripStartedAt(tripTime(context, started)),
              key: const ValueKey('trip-state'),
              style: theme.textTheme.titleSmall,
            ),
            if (started != null) ...[
              const SizedBox(height: Gap.xs),
              Text(switch (safety) {
                SafetyState(timerOn: true, :final due?) => l10n.nextCheckInDue(
                  tripTime(context, due),
                ),
                SafetyState(every: != null) => l10n.tripCheckInMissed,
                _ => l10n.tripNoTimer,
              }),
            ],
            if (quiet.isNotEmpty) ...[
              const SizedBox(height: Gap.xs),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, size: 18, color: p.warn),
                  const SizedBox(width: Gap.xs),
                  Expanded(child: Text(l10n.tripQuietNames(quiet.join(', ')))),
                ],
              ),
            ] else if (started != null && safety.quietLimit != null) ...[
              const SizedBox(height: Gap.xs),
              Text(l10n.tripNobodyQuiet),
            ],
            if (started == null && !connected) ...[
              const SizedBox(height: Gap.xs),
              Text(
                l10n.connectARadioToUseThis,
                style: theme.textTheme.bodySmall,
              ),
            ] else if (started == null && safety.tripContacts.isEmpty) ...[
              const SizedBox(height: Gap.xs),
              Text(l10n.tripNobodyToAsk, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: Gap.md),
            Wrap(
              spacing: Gap.sm,
              runSpacing: Gap.xs,
              children: [
                if (started == null)
                  FilledButton.icon(
                    key: const ValueKey('trip-start'),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(l10n.tripStart),
                    onPressed: canStart ? _start : null,
                  )
                else
                  FilledButton.icon(
                    key: const ValueKey('trip-end'),
                    icon: const Icon(Icons.flag_outlined),
                    label: Text(l10n.tripEnd),
                    onPressed: _end,
                  ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.edit_note_rounded),
                  label: Text(l10n.tripPlan),
                  onPressed: () => _open(TripPlanScreen(radioKey: radioKey)),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.hiking_rounded),
                  label: Text(l10n.tripBrief),
                  onPressed: () => _open(const TripBriefScreen()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

enum _StartChoice { review, start }

/// The findings of the readiness checks, one under the other.
class _CheckList extends StatelessWidget {
  const _CheckList(this.checks);

  final List<TripCheck> checks;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final check in checks)
        Padding(
          padding: const EdgeInsets.only(bottom: Gap.md),
          child: _CheckText(check),
        ),
    ],
  );
}

/// One finding: what is wrong, and under it why that matters.
class _CheckText extends StatelessWidget {
  const _CheckText(this.check);

  final TripCheck check;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final p = CorePalette.of(context);
    final names = check.names.join(', ');
    final (title, body) = switch (check.kind) {
      TripCheckKind.nobodyToReach => (
        l10n.tripCheckNobodyTitle,
        l10n.tripCheckNobodyBody,
      ),
      TripCheckKind.radioOff => (
        l10n.tripCheckRadioTitle,
        l10n.tripCheckRadioBody,
      ),
      TripCheckKind.batteryUnknown => (
        l10n.tripCheckBatteryUnknownTitle,
        l10n.tripCheckBatteryUnknownBody,
      ),
      TripCheckKind.batteryLow => (
        l10n.tripCheckBatteryLowTitle(check.percent ?? 0),
        l10n.tripCheckBatteryLowBody(tripLowBatteryPercent),
      ),
      TripCheckKind.contactGone => (
        l10n.tripCheckGoneTitle,
        l10n.tripCheckGoneBody(names),
      ),
      TripCheckKind.noPath => (
        l10n.tripCheckNoPathTitle,
        l10n.tripCheckNoPathBody(names),
      ),
      TripCheckKind.notificationsOff => (
        l10n.tripCheckNotifyTitle,
        l10n.tripCheckNotifyBody,
      ),
      TripCheckKind.noPosition => (
        l10n.tripCheckPositionTitle,
        l10n.tripCheckPositionBody,
      ),
      TripCheckKind.noOfflineMap => (
        l10n.gautTripMapTitle,
        l10n.gautTripMapBody,
      ),
      TripCheckKind.backgroundLimited => (
        l10n.gautTripBackgroundTitle,
        l10n.gautTripBackgroundBody,
      ),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          check.blocker ? Icons.block_rounded : Icons.warning_amber_rounded,
          size: 20,
          color: check.blocker ? p.alert : p.warn,
        ),
        const SizedBox(width: Gap.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleSmall),
              Text(body, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}

/// What the checks found, with a way to run them again.
class _ReadyTab extends ConsumerWidget {
  const _ReadyTab({required this.radioKey});

  final String radioKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final checks = ref.watch(tripReadinessProvider(radioKey));
    final found = checks.value;
    return ListView(
      padding: const EdgeInsets.only(top: Gap.sm, bottom: Gap.xl),
      children: [
        if (found == null)
          const Padding(
            padding: EdgeInsets.all(Gap.xl),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (found.isEmpty)
          GlassCard(
            child: ListTile(
              leading: Icon(
                Icons.check_circle_outline_rounded,
                color: CorePalette.of(context).signal,
              ),
              title: Text(l10n.tripReadyTitle),
              subtitle: Text(l10n.tripReadyBody),
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, Gap.sm),
            child: Text(
              found.any((c) => c.blocker)
                  ? l10n.tripReadyBlocked
                  : l10n.tripReadyWarnings,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          for (final check in found)
            GlassCard(
              child: Padding(
                padding: const EdgeInsets.all(Gap.lg),
                child: _CheckText(check),
              ),
            ),
        ],
        Padding(
          padding: const EdgeInsets.all(Gap.lg),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.refresh_rounded),
              label: Text(l10n.refresh),
              onPressed: checks.isLoading
                  ? null
                  : () => ref.invalidate(tripReadinessProvider(radioKey)),
            ),
          ),
        ),
      ],
    );
  }
}

/// Everyone on the trip: how long since they were heard, and the last
/// thing they wrote.
class _Roster extends ConsumerWidget {
  const _Roster({required this.radioKey});

  final String radioKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people = ref.watch(tripRosterProvider(radioKey));
    if (people.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
        child: Text(context.l10n.tripNoRoster),
      );
    }
    return Column(
      children: [
        for (final person in people)
          _RosterRow(radioKey: radioKey, person: person),
      ],
    );
  }
}

class _RosterRow extends ConsumerWidget {
  const _RosterRow({required this.radioKey, required this.person});

  final String radioKey;
  final TripRosterPerson person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final now =
        ref.watch(tripNowProvider).value ?? ref.watch(safetyClockProvider)();
    final last = ref
        .watch(tripLastMessageProvider((radioKey: radioKey, key: person.key)))
        .value;
    final minutes = person.minutesQuiet(now);
    return GlassCard(
      child: ListTile(
        key: ValueKey('trip-person-${person.key}'),
        leading: Icon(
          person.overdue
              ? Icons.warning_amber_rounded
              : Icons.person_outline_rounded,
          color: person.overdue ? p.warn : p.muted,
        ),
        title: Text(person.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              minutes == null
                  ? l10n.tripNeverHeard
                  : l10n.tripLastHeard(
                      minutes == 0 ? l10n.agoJustNow : l10n.agoMinutes(minutes),
                    ),
            ),
            if (!person.onRadio) Text(l10n.tripNotOnRadio),
            if (last != null)
              Text(
                l10n.tripLastMessage(placeWords(last.body) ?? last.body),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        trailing: person.overdue
            ? Text(
                l10n.tripOverdue,
                style: TextStyle(color: p.warn, fontWeight: FontWeight.w600),
              )
            : null,
      ),
    );
  }
}

/// Asks everyone on the trip whether they are OK, and counts the answers.
class _RuokCard extends ConsumerStatefulWidget {
  const _RuokCard({required this.radioKey});

  final String radioKey;

  @override
  ConsumerState<_RuokCard> createState() => _RuokCardState();
}

class _RuokCardState extends ConsumerState<_RuokCard> {
  bool _busy = false;

  Future<void> _ask({required bool again}) async {
    final l10n = context.l10n;
    final controller = ref.read(ruokControllerProvider(widget.radioKey));
    setState(() => _busy = true);
    try {
      final count = await (again ? controller.askAgain() : controller.ask());
      if (!mounted) return;
      showNotice(
        context,
        count == 0 ? l10n.theRadioCouldNotSendIt : l10n.ruokSentTo(count),
      );
    } on SafetyException catch (e) {
      if (mounted) showNotice(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _label(RuokState state, AppLocalizations l10n) =>
      switch (state) {
        RuokState.waiting => l10n.ruokWaiting,
        RuokState.ok => l10n.ruokOk,
        RuokState.help => l10n.ruokHelp,
        RuokState.answered => l10n.ruokAnswered,
        RuokState.noAnswer => l10n.ruokNoAnswer,
        RuokState.notSent => l10n.ruokNotSent,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final p = CorePalette.of(context);
    final radioKey = widget.radioKey;
    final round = ref.watch(ruokRoundProvider(radioKey)).value;
    final now =
        ref.watch(tripNowProvider).value ?? ref.watch(safetyClockProvider)();
    final connected = ref.watch(connectionProvider) is Connected;
    final roster =
        ref.watch(safetyProvider).value?.tripContacts ?? const <String>[];
    final names = {
      for (final c in ref.watch(contactsProvider(radioKey)).value ?? const [])
        c.publicKey: c.name,
    };
    final canAsk = connected && roster.isNotEmpty && !_busy;
    final tally = round?.tally(now) ?? const <RuokState, int>{};
    return GlassCard(
      child: Padding(
        padding: const EdgeInsets.all(Gap.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.ruokTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: Gap.xs),
            Text(
              round == null
                  ? l10n.ruokExplain
                  : l10n.ruokAskedAt(tripTime(context, round.startedAt)),
              style: theme.textTheme.bodySmall,
            ),
            if (round != null) ...[
              const SizedBox(height: Gap.sm),
              Wrap(
                key: const ValueKey('ruok-tally'),
                spacing: Gap.sm,
                runSpacing: Gap.xs,
                children: [
                  for (final state in RuokState.values)
                    if (state.index <= RuokState.help.index ||
                        state == RuokState.noAnswer ||
                        (tally[state] ?? 0) > 0)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          '${_label(state, l10n)} ${tally[state] ?? 0}',
                        ),
                      ),
                ],
              ),
              for (final person in round.people)
                ListTile(
                  key: ValueKey('ruok-${person.key}'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(
                    switch (person.stateAt(now)) {
                      RuokState.ok => Icons.check_circle_outline_rounded,
                      RuokState.help => Icons.sos_rounded,
                      RuokState.answered => Icons.chat_bubble_outline_rounded,
                      RuokState.waiting => Icons.hourglass_empty_rounded,
                      RuokState.noAnswer => Icons.help_outline_rounded,
                      RuokState.notSent => Icons.error_outline_rounded,
                    },
                    color: person.stateAt(now) == RuokState.help
                        ? p.alert
                        : p.muted,
                  ),
                  title: Text(names[person.key] ?? shortTripKey(person.key)),
                  subtitle: Text(
                    [
                      _label(person.stateAt(now), l10n),
                      ?person.text,
                    ].join(' · '),
                  ),
                ),
            ],
            const SizedBox(height: Gap.sm),
            Wrap(
              spacing: Gap.sm,
              runSpacing: Gap.xs,
              children: [
                // Only people still on the trip are asked again.
                if (round != null && round.toAskAgain(now).any(roster.contains))
                  FilledButton.tonal(
                    key: const ValueKey('ruok-again'),
                    onPressed: canAsk ? () => _ask(again: true) : null,
                    child: Text(l10n.ruokAskAgain),
                  ),
                FilledButton.tonalIcon(
                  key: const ValueKey('ruok-ask'),
                  icon: const Icon(Icons.record_voice_over_outlined),
                  label: Text(l10n.ruokAskEveryone),
                  onPressed: canAsk ? () => _ask(again: false) : null,
                ),
                if (round != null)
                  TextButton(
                    onPressed: () =>
                        ref.read(ruokControllerProvider(radioKey)).clear(),
                    child: Text(l10n.clear),
                  ),
              ],
            ),
            if (!connected)
              Padding(
                padding: const EdgeInsets.only(top: Gap.xs),
                child: Text(
                  l10n.connectARadioToUseThis,
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
