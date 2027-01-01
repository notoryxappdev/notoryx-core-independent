import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_lock.dart';
import '../app/app_pin.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/demo_mode.dart';
import '../app/quiet_call.dart';
import '../app/safety.dart';
import '../app/safety_chats.dart';
import '../app/safety_people.dart';
import '../app/stay_awake.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../widgets/core_widgets.dart';
import '../widgets/utf8_limit.dart';
import 'demo_gate.dart';
import 'pin_pad.dart';
import 'safety_screen.dart';

/// Asks for one of the two PINs again and closes with the digits typed, so
/// that the other one can be held against them. They are kept nowhere.
MaterialPageRoute<String> askPinRoute(PinMatch wanted) =>
    MaterialPageRoute(builder: (_) => _AskPinScreen(wanted: wanted));

/// [save] for a new PIN that must not be a slip away from [other].
Future<PinProblem?> Function(String pin) farFrom(
  String? other,
  Future<PinProblem?> Function(String pin) save,
) =>
    (pin) async => other != null && pin != other && pinsTooClose(pin, other)
    ? PinProblem.tooClose
    : save(pin);

class _AskPinScreen extends ConsumerStatefulWidget {
  const _AskPinScreen({required this.wanted});

  /// [PinMatch.real] or [PinMatch.duress].
  final PinMatch wanted;

  @override
  ConsumerState<_AskPinScreen> createState() => _AskPinScreenState();
}

class _AskPinScreenState extends ConsumerState<_AskPinScreen> {
  String _typed = '';

  Future<PinAnswer> _check(String pin) async {
    _typed = pin;
    if (widget.wanted == PinMatch.real) return checkRealPin(ref, pin);
    final answer = await ref.read(appPinProvider.notifier).check(pin);
    return answer.match == PinMatch.real
        ? (match: PinMatch.wrong, wait: Duration.zero)
        : answer;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.hpinTitle)),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: PinCheckPane(
              title: widget.wanted == PinMatch.real
                  ? l10n.pinEnterCurrent
                  : l10n.hpinEnterSecond,
              submitLabel: l10n.pinContinue,
              check: _check,
              onMatch: (_) => Navigator.of(context).pop(_typed),
            ),
          ),
        ),
      ),
    );
  }
}

String _useName(AppLocalizations l10n, SecondPinUse use) => switch (use) {
  SecondPinUse.nothing => l10n.hpinNothing,
  SecondPinUse.message => l10n.hpinMessage,
  SecondPinUse.sos => l10n.hpinSos,
};

/// The row on the lock's settings that says what the second PIN does.
class QuietCallTile extends ConsumerWidget {
  const QuietCallTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final quiet = ref.watch(quietCallProvider);
    return ListTile(
      key: const ValueKey('hpin-tile'),
      leading: const Icon(Icons.sos),
      title: Text(l10n.hpinTitle),
      subtitle: Text(_useName(l10n, quiet.choice.use)),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const QuietCallScreen())),
    );
  }
}

/// Chooses what the second PIN does, and lets the person practise it.
class QuietCallScreen extends ConsumerWidget {
  const QuietCallScreen({super.key});

  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    SecondPinUse use,
  ) async {
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    if (use == SecondPinUse.nothing) {
      if (!ref.read(quietCallProvider).on) return;
      if (await nav.push<String>(askPinRoute(PinMatch.real)) == null) return;
      await ref.read(quietCallProvider.notifier).setChoice(use);
      messenger.showSnackBar(SnackBar(content: Text(l10n.hpinOff)));
      return;
    }
    final on = await nav.push<bool>(
      MaterialPageRoute(builder: (_) => QuietCallStartScreen(use: use)),
    );
    if (on ?? false) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.hpinOn)));
    }
  }

  Future<void> _practise(BuildContext context, WidgetRef ref) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.hpinPractice),
        content: SingleChildScrollView(
          child: Text(
            context.l10n.hpinPracticeBody(
              practiceTime.inMinutes,
              quietWait.inSeconds,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            key: const ValueKey('hpin-practice-start'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.hpinPracticeStart),
          ),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    await ref.read(quietCallProvider.notifier).startPractice();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    // It would show that there is a second PIN, and what it does.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    final quiet = ref.watch(quietCallProvider);
    final works = ref.watch(secondPinWorksProvider);
    final reached = ref.watch(safetyPeopleProvider).any((p) => !p.gone);
    final sos = ref.watch(shownSafetyProvider).sosActive;
    final until = quiet.practiceUntil;
    final error = TextStyle(color: Theme.of(context).colorScheme.error);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.hpinTitle)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          if (!works)
            _Line(l10n.hpinNeedsLock, style: error)
          else if (!reached) ...[
            _Line(l10n.hpinNeedsPeople, style: error),
            const _SafetyButton(),
          ],
          RadioGroup<SecondPinUse>(
            groupValue: quiet.choice.use,
            onChanged: (use) {
              if (use != null) unawaited(_choose(context, ref, use));
            },
            child: Column(
              children: [
                for (final use in SecondPinUse.values)
                  RadioListTile<SecondPinUse>(
                    key: ValueKey('hpin-${use.name}'),
                    value: use,
                    // Off can always be chosen.
                    enabled: use == SecondPinUse.nothing || works && reached,
                    title: Text(_useName(l10n, use)),
                    subtitle: Text(switch (use) {
                      SecondPinUse.nothing => l10n.hpinNothingNote,
                      SecondPinUse.message => l10n.hpinMessageNote,
                      SecondPinUse.sos => l10n.hpinSosNote(
                        ref.watch(sosRepeatProvider).inMinutes,
                      ),
                    }),
                  ),
              ],
            ),
          ),
          if (quiet.on) ...[
            if (quiet.choice.text case final text?)
              _Line(l10n.hpinSays(helpText(null, text))),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: _OnTimeNote(),
            ),
            SectionLabel(l10n.hpinPractice),
            if (until != null) ...[
              Semantics(
                liveRegion: true,
                child: _Line(
                  l10n.hpinPracticeOn(
                    TimeOfDay.fromDateTime(until).format(context),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('hpin-practice-lock'),
                leading: const Icon(Icons.lock_clock_outlined),
                title: Text(l10n.pinLockNow),
                onTap: () {
                  Navigator.of(context).popUntil((route) => route.isFirst);
                  ref.read(appLockProvider.notifier).lockNow();
                },
              ),
              ListTile(
                key: const ValueKey('hpin-practice-end'),
                leading: const Icon(Icons.close),
                title: Text(l10n.hpinPracticeEnd),
                onTap: ref.read(quietCallProvider.notifier).endPractice,
              ),
            ] else
              ListTile(
                key: const ValueKey('hpin-practice'),
                leading: const Icon(Icons.fitness_center),
                title: Text(l10n.hpinPracticeTry),
                subtitle: Text(l10n.hpinPracticeNote),
                enabled: works && !sos,
                onTap: () => unawaited(_practise(context, ref)),
              ),
          ],
          _Line(l10n.hpinNotInBackup),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.text, {this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
    child: Text(text, style: style),
  );
}

class _SafetyButton extends StatelessWidget {
  const _SafetyButton();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton(
        onPressed: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const SafetyScreen())),
        child: Text(context.l10n.safety),
      ),
    ),
  );
}

/// Says that Android may be late with the screen off, and opens the page to
/// allow better. Shows nothing where that is allowed or not needed.
class _OnTimeNote extends ConsumerStatefulWidget {
  const _OnTimeNote();

  @override
  ConsumerState<_OnTimeNote> createState() => _OnTimeNoteState();
}

class _OnTimeNoteState extends ConsumerState<_OnTimeNote> {
  bool? _onTime;
  late final AppLifecycleListener _back;

  @override
  void initState() {
    super.initState();
    // Coming back from that page it can have changed.
    _back = AppLifecycleListener(onResume: () => unawaited(_look()));
    unawaited(_look());
  }

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  Future<void> _look() async {
    final onTime = await ref.read(stayAwakeProvider).onTime();
    if (mounted) setState(() => _onTime = onTime);
  }

  @override
  Widget build(BuildContext context) => _onTime ?? true
      ? const SizedBox.shrink()
      : Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),
            Text(context.l10n.hpinOnTime),
            TextButton(
              key: const ValueKey('hpin-on-time'),
              onPressed: ref.read(stayAwakeProvider).askOnTime,
              child: Text(context.l10n.hpinOnTimeAllow),
            ),
          ],
        );
}

/// The one page to read before it is switched on: who is told, what they
/// get, and what can go wrong. Closes with true once it is on.
class QuietCallStartScreen extends ConsumerStatefulWidget {
  const QuietCallStartScreen({required this.use, super.key});

  final SecondPinUse use;

  @override
  ConsumerState<QuietCallStartScreen> createState() =>
      _QuietCallStartScreenState();
}

class _QuietCallStartScreenState extends ConsumerState<QuietCallStartScreen> {
  final _text = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _text.text = ref.read(quietCallProvider).choice.text ?? '';
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() => _busy = true);
    try {
      await _ask();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _ask() async {
    final nav = Navigator.of(context);
    final l10n = context.l10n;
    final pins = ref.read(appPinProvider.notifier);
    final real = await nav.push<String>(askPinRoute(PinMatch.real));
    if (real == null) return;
    final second = await nav.push<String>(askPinRoute(PinMatch.duress));
    if (second == null || !mounted) return;
    if (pinsTooClose(real, second)) {
      final change = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.hpinTooCloseTitle),
          content: SingleChildScrollView(child: Text(l10n.hpinTooCloseBody)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              key: const ValueKey('hpin-new-second'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.pinDuressChange),
            ),
          ],
        ),
      );
      if (change != true) return;
      final saved = await nav.push<bool>(
        MaterialPageRoute(
          builder: (_) => NewPinScreen(
            title: l10n.pinDuressChange,
            save: farFrom(real, pins.setDuress),
          ),
        ),
      );
      if (saved != true) return;
    }
    if (!mounted) return;
    await ref
        .read(quietCallProvider.notifier)
        .setChoice(widget.use, text: _text.text);
    nav.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final people = ref.watch(safetyPeopleProvider);
    final once = widget.use == SecondPinUse.message;
    final own = _text.text.trim();
    final says = helpText(null, once && own.isNotEmpty ? own : null);
    final ready =
        !_busy &&
        people.any((p) => !p.gone) &&
        ref.watch(secondPinWorksProvider);
    return Scaffold(
      appBar: AppBar(title: Text(_useName(l10n, widget.use))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.hpinGoesTo, style: theme.textTheme.titleSmall),
          for (final p in people)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(
                p.chat.startsWith('c:') ? Icons.tag : Icons.person,
                size: 20,
              ),
              title: Text(
                p.gone
                    ? l10n.hpinMainGone(p.name ?? l10n.theChat)
                    : p.name ?? l10n.unknownThread(p.thread.substring(2)),
                style: p.gone
                    ? TextStyle(color: theme.colorScheme.error)
                    : null,
              ),
            ),
          Text(l10n.hpinGoesToNote, style: theme.textTheme.bodySmall),
          const SizedBox(height: 16),
          if (once)
            TextField(
              key: const ValueKey('hpin-text'),
              controller: _text,
              inputFormatters: [Utf8LimitFormatter(maxQuietTextBytes)],
              decoration: InputDecoration(
                labelText: l10n.hpinOwnText,
                helperText: l10n.hpinOwnTextNote,
                helperMaxLines: 6,
                counterText:
                    '${utf8.encode(_text.text).length}/$maxQuietTextBytes',
              ),
              onChanged: (_) => setState(() {}),
            ),
          const SizedBox(height: 8),
          Text(l10n.hpinSays(says), key: const ValueKey('hpin-says')),
          const SizedBox(height: 16),
          Text(l10n.hpinWhatHappens, style: theme.textTheme.titleSmall),
          for (final line in [
            l10n.hpinRead1(quietWait.inSeconds),
            l10n.hpinRead2,
            once
                ? l10n.hpinRead3Once
                : l10n.hpinRead3Sos(ref.watch(sosRepeatProvider).inMinutes),
            l10n.hpinRead4,
            l10n.hpinLookNow,
            l10n.hpinRead5,
            l10n.hpinRead6,
            l10n.hpinRead7,
            l10n.hpinRead8,
          ])
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const ExcludeSemantics(child: Text('•  ')),
                  Expanded(child: Text(line)),
                ],
              ),
            ),
          const _OnTimeNote(),
          const SizedBox(height: 16),
          Text(
            l10n.hpinNeverTried,
            style: TextStyle(
              color: theme.colorScheme.error,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const ValueKey('hpin-start'),
            onPressed: ready ? () => unawaited(_start()) : null,
            child: Text(l10n.hpinStart, textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }
}

/// Says what the second PIN sent, when and to whom, or what a practice would
/// have sent. Only after the real PIN.
class QuietReportCard extends ConsumerStatefulWidget {
  const QuietReportCard({super.key});

  @override
  ConsumerState<QuietReportCard> createState() => _QuietReportCardState();
}

class _QuietReportCardState extends ConsumerState<QuietReportCard> {
  bool _busy = false;

  Future<void> _safe() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    setState(() => _busy = true);
    try {
      final home = await ref
          .read(safetyProvider.notifier)
          .endSos(allClear: true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(home ? l10n.hpinSafeSent : l10n.netHelpAwayBody),
        ),
      );
    } on SafetyException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on RadioRequestException {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.theRadioCouldNotSendIt)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final call = ref.watch(quietReportProvider);
    if (call == null) return const _ChangedListCard();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final connected = ref.watch(connectionProvider) is Connected;
    final calls = ref.read(quietCallProvider.notifier);
    final waiting = call.phase == QuietPhase.waiting;
    final sending = ref.watch(quietCallProvider.select((q) => q.sending));
    final open = call.wanted && !waiting ? call.open.toSet() : const <String>{};
    String names(Iterable<String> who) => [
      for (final p in call.people)
        if (who.contains(whoIs(p.chat))) p.name,
    ].join(', ');
    String time(DateTime t) =>
        MaterialLocalizations.of(context).formatTimeOfDay(
          TimeOfDay.fromDateTime(t),
          alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
        );
    final says = switch (call.phase) {
      QuietPhase.cancelled => l10n.hpinPracticeInTime(quietWait.inSeconds),
      QuietPhase.waiting when sending != QuietSending.no => l10n.hpinSendingNow,
      QuietPhase.waiting || QuietPhase.counting =>
        connected ? l10n.hpinWaitingRefused : l10n.hpinWaitingNoRadio,
      QuietPhase.sent when !call.practice => null,
      _ when call.rounds.isEmpty || call.rounds.first.to.isEmpty =>
        l10n.hpinPracticeNobody,
      _ when !call.hadRadio => l10n.hpinPracticeNoRadio,
      _ => l10n.hpinPracticeWould(
        call.rounds.first.at.difference(call.at).inSeconds,
      ),
    };
    final card = Card(
      key: const ValueKey('hpin-report'),
      semanticContainer: false,
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              call.practice ? l10n.hpinPracticeReport : l10n.hpinReport,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(l10n.hpinEntered(time(call.at))),
            if (says != null) ...[const SizedBox(height: 4), Text(says)],
            for (final round in call.rounds)
              _Round(round: round, time: time, practice: call.practice),
            if (open.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(l10n.hpinStillTrying(names(open))),
              ),
            if (call.givenUp.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(l10n.hpinNotReached(names(call.givenUp))),
              ),
            if (call.practice &&
                call.use == SecondPinUse.sos &&
                call.phase == QuietPhase.sent)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  l10n.hpinPracticeRepeats(
                    ref.watch(sosRepeatProvider).inMinutes,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            if (!call.practice &&
                !call.over &&
                call.use == SecondPinUse.message &&
                call.phase == QuietPhase.sent)
              FilledButton.icon(
                key: const ValueKey('hpin-safe'),
                onPressed: connected && !_busy
                    ? () => unawaited(_safe())
                    : null,
                icon: const Icon(Icons.check_circle),
                label: Text(l10n.iMSafe),
              ),
            OutlinedButton(
              key: const ValueKey('hpin-dismiss'),
              // Once it is on its way it can't be stopped.
              onPressed: call.wanted && sending == QuietSending.out
                  ? null
                  : calls.dismiss,
              child: Text(
                waiting ? l10n.hpinStopWaiting : l10n.hpinDismiss,
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [card, const _ChangedListCard()],
    );
  }
}

/// Asks about a list of who gets calls for help that was changed under the
/// cover. Until the person has answered, their own list counts.
class _ChangedListCard extends ConsumerWidget {
  const _ChangedListCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(changedListProvider);
    if (list == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider);
    final contacts = radioKey == null
        ? const <Contact>[]
        : ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[];
    String nameOf(String chat) =>
        (chat.startsWith('c:')
            ? list.name
            : contacts
                  .where((c) => Threads.direct(c.publicKey) == chat)
                  .firstOrNull
                  ?.name) ??
        l10n.unknownThread(
          chat.startsWith('c:')
              ? threadOf(chat).substring(2)
              : chat.substring(2, 8),
        );
    final names = chatsOf(list).map(nameOf).join(', ');
    void decide({required bool use}) =>
        unawaited(ref.read(quietCallProvider.notifier).decideList(use: use));
    return Card(
      key: const ValueKey('hpin-list'),
      semanticContainer: false,
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.hpinListTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(l10n.hpinListChanged(names.isEmpty ? l10n.whoNobody : names)),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('hpin-list-keep'),
              onPressed: () => decide(use: false),
              child: Text(l10n.hpinListKeep, textAlign: TextAlign.center),
            ),
            OutlinedButton(
              key: const ValueKey('hpin-list-use'),
              onPressed: () => decide(use: true),
              child: Text(l10n.hpinListUse, textAlign: TextAlign.center),
            ),
          ],
        ),
      ),
    );
  }
}

class _Round extends ConsumerWidget {
  const _Round({
    required this.round,
    required this.time,
    required this.practice,
  });

  final QuietRound round;
  final String Function(DateTime) time;
  final bool practice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final ids = [for (final t in round.to) ?t.id];
    final stored = {
      for (final m
          in ref.watch(checkInMessagesProvider(ids.join(','))).value ??
              const <Message>[])
        m.id: m.status,
    };
    String status(QuietRecipient to) => switch (stored[to.id]) {
      _ when to.id == null => l10n.notSent,
      MessageStatus.delivered => l10n.reached,
      MessageStatus.failed => l10n.didntReachThem,
      MessageStatus.sent when to.thread.startsWith('c:') =>
        l10n.sentChannelsDontConfirm,
      MessageStatus.sent => l10n.sentNotConfirmed,
      _ => l10n.sendingStatus,
    };
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${time(round.at)}  ${round.text}'),
          for (final to in round.to)
            Text(
              practice ? to.name : '${to.name}: ${status(to)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (round.elsewhere > 0)
            Text(
              l10n.hpinElsewhere(round.elsewhere),
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}

/// Stays on Home after the real PIN until the person has read what the
/// second one sent. An SOS that still goes on has a banner of its own.
class QuietReportBanner extends ConsumerWidget {
  const QuietReportBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final call = ref.watch(quietReportProvider);
    if (call == null && ref.watch(changedListProvider) == null) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.secondaryContainer,
      child: InkWell(
        key: const ValueKey('hpin-banner'),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const SafetyScreen())),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              Icon(Icons.info_outline, color: scheme.onSecondaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  call == null
                      ? context.l10n.hpinListTitle
                      : call.practice
                      ? context.l10n.hpinPracticeReport
                      : context.l10n.hpinReport,
                  style: TextStyle(color: scheme.onSecondaryContainer),
                ),
              ),
              Icon(Icons.chevron_right, color: scheme.onSecondaryContainer),
            ],
          ),
        ),
      ),
    );
  }
}
