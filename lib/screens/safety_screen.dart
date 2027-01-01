import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/backdrop.dart';
import 'background_layer.dart';

import 'field_log_screen.dart';
import '../app/field_report.dart';
import 'field_report_screen.dart';
import 'trip_brief_screen.dart';
import '../app/app_lock.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/quiet_call.dart';
import '../app/safety.dart';
import '../app/safety_chats.dart';
import '../app/safety_people.dart';
import '../app/safety_radios.dart';
import '../data/data.dart';
import '../radio/radio.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../app/sos_relay.dart';
import '../app/post_signing.dart';
import 'quiet_call_screen.dart';
import 'radios_screen.dart';
import 'sos_ask.dart';

/// SOS, "I'm OK" check-ins, and the check-in timer.
class SafetyScreen extends ConsumerStatefulWidget {
  const SafetyScreen({super.key});

  @override
  ConsumerState<SafetyScreen> createState() => _SafetyScreenState();
}

class _SafetyScreenState extends ConsumerState<SafetyScreen> {
  bool _busy = false;

  Future<void> _run(Future<bool> Function() action, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    setState(() => _busy = true);
    try {
      final home = await action();
      messenger.showSnackBar(
        SnackBar(content: Text(home ? done : l10n.netHelpAwayBody)),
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

  Future<void> _startTimer(Duration every) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(safetyProvider.notifier).startTimer(every);
    } on SafetyException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _startSos(String who) => _run(
    () => ref.read(openedSosProvider.notifier).send(),
    context.l10n.sosSentTo(who, ref.read(sosRepeatProvider).inMinutes),
  );

  /// The SOS with nobody chosen yet: who gets it is picked first.
  Future<void> _startFirstSos() async {
    final to = await chooseSosRecipient(context);
    if (to == null || !mounted) return;
    final log = ref.read(connectionLogProvider);
    await _run(
      () => sendFirstSos(
        ref.read(safetyProvider.notifier),
        to,
        send: ref.read(openedSosProvider.notifier).send,
        onError: (e) => log.add('keeping the main chat: $e'),
      ),
      context.l10n.sosSentTo(to.name, ref.read(sosRepeatProvider).inMinutes),
    );
  }

  Future<void> _endSos({required bool allClear}) async {
    if (!allClear) {
      final stop = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.stopTheSOSWithoutAnAll),
          content: Text(context.l10n.itStopsRepeatingButNobodyIs),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.keepItGoing),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.stop),
            ),
          ],
        ),
      );
      if (stop != true || !mounted) return;
    }
    await _run(
      () => ref.read(openedSosProvider.notifier).end(allClear: allClear),
      context.l10n.sosEnded('$allClear'),
    );
  }

  /// "#trail", "#trail and 2 trip contacts", "1 trip contact".
  static String _who(AppLocalizations l10n, String? main, int trip) {
    final people = trip == 0 ? null : l10n.whoTripContacts(trip);
    if (main == null) return people ?? l10n.whoNobody;
    return people == null ? main : l10n.whoAnd(main, people);
  }

  Future<void> _pickTripContact(List<Contact> choices) async {
    final notifier = ref.read(safetyProvider.notifier);
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(context.l10n.addATripContact),
        children: [
          if (choices.isEmpty)
            Padding(
              padding: EdgeInsets.all(16),
              child: Text(context.l10n.noOtherPeopleInYourContacts),
            ),
          for (final c in choices)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, c.publicKey),
              child: Text(c.name),
            ),
        ],
      ),
    );
    if (picked != null) await notifier.addTripContact(picked);
  }

  String _time(DateTime t) {
    final day = MaterialLocalizations.of(context).formatShortDate(t);
    return '$day ${TimeOfDay.fromDateTime(t).format(context)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final radioKey = ref.watch(radioKeyProvider);
    final connected = ref.watch(connectionProvider) is Connected;
    final safety = ref.watch(shownSafetyProvider);
    // While the app is locked, the only copy of this page that can be seen
    // is the one opened from the lock screen.
    final shut = ref.watch(
      appLockProvider.select((lock) => !lock.loaded || lock.locked),
    );
    final channels = radioKey == null
        ? const <Channel>[]
        : ref.watch(channelsProvider(radioKey)).value ?? const <Channel>[];
    final contacts = radioKey == null
        ? const <Contact>[]
        : (ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[])
              .where((c) => c.type == NodeType.chat.value)
              .toList();
    final targets = <String, String>{
      for (final c in channels) Threads.channel(c.slot): c.name,
      for (final c in contacts) Threads.direct(c.publicKey): c.name,
    };
    final people = ref.watch(safetyPeopleProvider);
    final main = people.where((p) => p.isMain).firstOrNull;
    final target =
        main != null && !main.gone && targets.containsKey(main.thread)
        ? main.thread
        : null;
    String nameOf(String chat) =>
        (chat.startsWith('c:')
            ? channelOf(channels, chat)?.name ??
                  (chat == main?.chat ? main?.name : null)
            : targets[chat]) ??
        context.l10n.unknownThread(
          chat.startsWith('c:')
              ? threadOf(chat).substring(2)
              : chat.substring(2, 8),
        );
    final recipients = [
      for (final p in people)
        if (!p.isMain || target != null) p.chat,
    ];
    final trip = safety.tripContacts;
    final who = _who(
      context.l10n,
      target == null ? null : targets[target],
      trip.length,
    );
    final canSend = connected && recipients.isNotEmpty && !_busy;
    // One that goes on has those it went to, whatever became of the list. An
    // SOS can also go out on another radio while this one is away.
    final anyone =
        recipients.isNotEmpty ||
        safety.sosActive && ref.watch(sosChatsProvider).isNotEmpty;
    final canCall =
        anyone && !_busy && (connected || ref.watch(othersCanCallProvider));
    final notifier = ref.read(safetyProvider.notifier);

    return BackgroundLayer(
      scene: BackdropScene.home,
      themeOnly: true,
      child: Scaffold(
        appBar: AppBar(title: Text(context.l10n.safety)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!shut) const QuietReportCard(),
            DropdownButtonFormField<String?>(
              initialValue: target,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.l10n.mainChat,
                helperText: context.l10n.aChannelYourGroupWatchesOr,
              ),
              items: [
                DropdownMenuItem(value: null, child: Text(context.l10n.none)),
                for (final MapEntry(:key, :value) in targets.entries)
                  DropdownMenuItem(
                    value: key,
                    child: Row(
                      children: [
                        Icon(
                          key.startsWith('c:') ? Icons.tag : Icons.person,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(value)),
                      ],
                    ),
                  ),
              ],
              // Who gets the SOS is not for whoever holds a locked phone.
              onChanged: shut ? null : notifier.setTarget,
            ),
            if (main != null && main.gone)
              Padding(
                key: const ValueKey('hpin-main-gone'),
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  context.l10n.hpinMainGone(main.name ?? context.l10n.theChat),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
            Text(context.l10n.tripContacts, style: theme.textTheme.titleSmall),
            Text(
              context.l10n.upToPeopleWhoAlsoGet(maxTripContacts),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final key in trip)
                  if (shut)
                    Chip(
                      avatar: const Icon(Icons.person, size: 18),
                      label: Text(nameOf(Threads.direct(key))),
                    )
                  else
                    InputChip(
                      avatar: const Icon(Icons.person, size: 18),
                      label: Text(nameOf(Threads.direct(key))),
                      deleteButtonTooltipMessage: context.l10n.removeHop(
                        nameOf(Threads.direct(key)),
                      ),
                      onDeleted: () => notifier.removeTripContact(key),
                    ),
                if (trip.length < maxTripContacts && !shut)
                  ActionChip(
                    avatar: const Icon(Icons.person_add_alt, size: 18),
                    label: Text(context.l10n.addTripContact),
                    onPressed: () => _pickTripContact(
                      contacts
                          .where((c) => !trip.contains(c.publicKey))
                          .toList(),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            const SosRadioOffer(),
            if (safety.sosActive &&
                !ref.watch(coverModeProvider) &&
                !ref.watch(callsReachSomeoneProvider))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  context.l10n.mradioSosNobody,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            if (safety.sosActive)
              _SosActiveCard(
                safety: safety,
                repeat: ref.watch(sosRepeatProvider),
                time: _time,
                busy: _busy,
                canSend: canCall,
                onSendAgain: () => _run(
                  ref.read(openedSosProvider.notifier).send,
                  context.l10n.sosSentAgain,
                ),
                onSafe: () => _endSos(allClear: true),
                onStop: () => _endSos(allClear: false),
              )
            else
              HoldToSendButton(
                label: context.l10n.holdForSos,
                who: recipients.isEmpty ? null : who,
                enabled: canCall || (connected && !_busy && recipients.isEmpty),
                onSend: () => recipients.isEmpty
                    ? unawaited(_startFirstSos())
                    : _startSos(who),
              ),
            const SizedBox(height: 12),
            SizedBox(
              height: 56,
              child: FilledButton.tonalIcon(
                onPressed: canSend
                    ? () => _run(
                        notifier.checkIn,
                        context.l10n.checkInSentOk(who),
                      )
                    : null,
                icon: const Icon(Icons.check_circle_outline),
                label: Text(CheckInKind.ok.shown(context.l10n)),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (final (i, kind) in CheckInKind.values.skip(1).indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: canSend
                          ? () => _run(
                              () => notifier.checkIn(kind),
                              context.l10n.checkInSent(
                                who,
                                kind.shown(context.l10n),
                              ),
                            )
                          : null,
                      child: Text(
                        kind.shown(context.l10n),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Text(
              !connected
                  ? context.l10n.connectRadioToSend
                  : recipients.isEmpty
                  ? context.l10n.chooseMainChatFirst
                  : context.l10n.safetyExplainer(
                      who,
                      ref.watch(sosRepeatProvider).inMinutes,
                    ),
              style: theme.textTheme.bodySmall,
            ),
            if (safety.lastRecord case final record?)
              _CheckInReport(
                record: record,
                nameOf: nameOf,
                time: _time,
                canResend: canSend,
                onResend: (missed) => _run(
                  () => notifier.resendCheckIn(missed),
                  context.l10n.sentAgainTo(missed.length),
                ),
              )
            else if (safety.lastCheckIn case final last?)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  context.l10n.lastCheckIn(_time(last)),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (trip.isNotEmpty && !shut) ...[
              const SizedBox(height: 16),
              DropdownButtonFormField<Duration?>(
                initialValue: safety.quietLimit,
                decoration: InputDecoration(
                  labelText: context.l10n.warnMeIfATripContact,
                  helperText: context.l10n.nothingFromThemACheckIn,
                ),
                items: [
                  DropdownMenuItem(
                    value: null,
                    child: Text(context.l10n.never),
                  ),
                  for (final d in quietChoices)
                    DropdownMenuItem(
                      value: d,
                      child: Text(_every(context.l10n, d)),
                    ),
                ],
                onChanged: notifier.setQuietLimit,
              ),
            ],
            if (!shut) const Divider(height: 40),
            // Behind the lock this page is for SOS and check-ins only: what
            // was sent and received, the reports, the timer and the other
            // choices wait for an unlock.
            for (final report in const [saluteReport, nineLineReport])
              if (!shut)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.assignment_outlined),
                  title: Text(report.shownTitle(context.l10n)),
                  subtitle: Text(context.l10n.fillInAReportAndSend),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => FieldReportScreen(template: report),
                    ),
                  ),
                ),
            // Under the cover the trip brief would ask for the PIN.
            if (!shut && !ref.watch(coverModeProvider))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.map_outlined),
                title: Text(context.l10n.tripBrief),
                subtitle: Text(context.l10n.tellYourPeopleWhereYouRe),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const TripBriefScreen(),
                  ),
                ),
              ),
            if (ref.watch(radioKeyProvider) case final radioKey? when !shut)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.article_outlined),
                title: Text(context.l10n.fieldLog),
                subtitle: Text(context.l10n.everythingSentAndReceived),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => FieldLogScreen(radioKey: radioKey),
                  ),
                ),
              ),
            if (!shut) ...[
              const SizedBox(height: 16),
              Text(
                context.l10n.checkInTimer,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                context.l10n.goingSomewhereAloneSetHowOften,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<Duration?>(
                initialValue: safety.timerOn ? safety.every : null,
                decoration: InputDecoration(
                  labelText: context.l10n.checkInEvery,
                ),
                items: [
                  DropdownMenuItem(value: null, child: Text(context.l10n.off)),
                  for (final d in checkInChoices)
                    DropdownMenuItem(
                      value: d,
                      child: Text(_every(context.l10n, d)),
                    ),
                ],
                onChanged: recipients.isEmpty
                    ? null
                    : (d) {
                        final safety = ref.read(safetyProvider.notifier);
                        if (d == null) {
                          safety.stopTimer();
                        } else {
                          unawaited(_startTimer(d));
                        }
                      },
              ),
            ],
            if (safety.due case final due? when safety.timerOn)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  context.l10n.nextCheckInDue(_time(due)),
                  style: theme.textTheme.titleSmall,
                ),
              ),
            if (!shut) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.signSafetyTitle),
                subtitle: Text(context.l10n.signSafetySubtitle),
                value: ref.watch(postSigningProvider).value?.safety ?? true,
                onChanged: (on) =>
                    ref.read(postSigningProvider.notifier).set(safety: on),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.signAllTitle),
                subtitle: Text(context.l10n.signAllSubtitle),
                value: ref.watch(postSigningProvider).value?.all ?? false,
                onChanged: (on) =>
                    ref.read(postSigningProvider.notifier).set(all: on),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.relaySosTitle),
                subtitle: Text(context.l10n.relaySosSubtitle),
                value: ref.watch(sosRelaySwitchProvider).value ?? false,
                onChanged: ref.read(sosRelaySwitchProvider.notifier).set,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  context.l10n.tellIfIMiss(
                    recipients.isEmpty ? context.l10n.theChat : who,
                  ),
                ),
                subtitle: Text(
                  context.l10n.minutesAfterTheReminderNeedsThe(
                    ref.watch(checkInGraceProvider).inMinutes,
                  ),
                ),
                value: safety.alertOnMiss,
                onChanged: (v) =>
                    ref.read(safetyProvider.notifier).setAlertOnMiss(v),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _every(AppLocalizations l10n, Duration d) => d.inMinutes < 60
      ? l10n.everyMinutes(d.inMinutes)
      : l10n.everyHours(d.inHours);
}

/// A big red button that sends only after being held for [hold], so a
/// pocket or a stray tap can't call for help. Moving the finger away calls
/// it off at any time. A screen reader or a keyboard has nothing to hold, so
/// for them it asks first.
class HoldToSendButton extends StatefulWidget {
  const HoldToSendButton({
    required this.label,
    required this.onSend,
    this.enabled = true,
    this.hold = const Duration(seconds: 2),
    this.who,
    super.key,
  });

  /// Who it goes to, for the question. With null [onSend] asks by itself,
  /// so there is no second question.
  final String? who;

  final String label;
  final VoidCallback onSend;
  final bool enabled;
  final Duration hold;

  @override
  State<HoldToSendButton> createState() => _HoldToSendButtonState();
}

class _HoldToSendButtonState extends State<HoldToSendButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: widget.hold,
    // This is time to think, not decoration. Without it a phone set to less
    // motion would send after a twentieth of the hold.
    animationBehavior: AnimationBehavior.preserve,
  )..addStatusListener(_done);

  /// How far a finger may slide before the hold is called off.
  static const _slack = 24.0;

  bool _focused = false;
  bool _asking = false;

  void _done(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _progress.reset();
      // Some screen readers pass a hold on as it is.
      if (MediaQuery.accessibleNavigationOf(context)) {
        unawaited(_ask());
        return;
      }
      // A firm buzz says it went, for someone not looking at the screen.
      HapticFeedback.heavyImpact();
      widget.onSend();
    }
  }

  void _start() {
    HapticFeedback.lightImpact();
    _progress.forward();
  }

  void _moved(LongPressMoveUpdateDetails to) {
    // Stays off until the next press, as only that starts it.
    if (to.offsetFromOrigin.distance > _slack) _progress.reset();
  }

  Future<void> _ask() async {
    if (_asking) return;
    final who = widget.who;
    if (who == null) return widget.onSend();
    _asking = true;
    try {
      if (!await askToSendSos(context, who: who) || !mounted) return;
      HapticFeedback.heavyImpact();
      widget.onSend();
    } finally {
      _asking = false;
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  void _hint() => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        context.l10n.keepHoldingForSecondsToSend(widget.hold.inSeconds),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final enabled = widget.enabled;
    final background = enabled ? p.alert : p.surface;
    final foreground = enabled ? readableOn(p.alert) : p.muted;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      hint: context.l10n.uishSosHint,
      focusable: enabled,
      focused: _focused,
      onTap: enabled ? _ask : null,
      onLongPress: enabled ? _ask : null,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: enabled,
        onShowFocusHighlight: (on) => setState(() => _focused = on),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => _ask(),
          ),
        },
        child: GestureDetector(
          onTap: enabled ? _hint : null,
          onLongPressDown: enabled ? (_) => _start() : null,
          onLongPressMoveUpdate: _moved,
          onLongPressCancel: () => _progress.reverse(),
          onLongPressUp: () {
            if (_progress.status != AnimationStatus.completed) {
              _progress.reverse();
            }
          },
          // A long press is recognised well before [hold]; the controller
          // decides when it sends.
          onLongPress: enabled ? () {} : null,
          child: AnimatedBuilder(
            animation: _progress,
            builder: (context, _) => Container(
              constraints: const BoxConstraints(minHeight: 56),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(22),
                border: _focused ? Border.all(color: p.ink, width: 3) : null,
                boxShadow: enabled
                    ? [
                        BoxShadow(
                          color: p.alert.withValues(alpha: 0.35),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ]
                    : null,
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: FractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: _progress.value,
                      child: ColoredBox(
                        color: foreground.withValues(alpha: 0.25),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 8,
                      children: [
                        Icon(Icons.sos_rounded, size: 24, color: foreground),
                        Flexible(
                          child: Text(
                            _progress.value > 0
                                ? context.l10n.keepHolding
                                : widget.label,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: foreground,
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown instead of the SOS button while an SOS is going on.
class _SosActiveCard extends StatelessWidget {
  const _SosActiveCard({
    required this.safety,
    required this.repeat,
    required this.time,
    required this.busy,
    required this.canSend,
    required this.onSendAgain,
    required this.onSafe,
    required this.onStop,
  });

  final SafetyState safety;
  final Duration repeat;
  final String Function(DateTime) time;
  final bool busy;
  final bool canSend;
  final VoidCallback onSendAgain;
  final VoidCallback onSafe;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final answered = safety.sosAnsweredBy;
    final last = safety.sosLastSent;
    final sends = safety.sosSends;
    return Card(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.sos, color: scheme.onErrorContainer, size: 32),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.l10n.sosActive,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: scheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DefaultTextStyle.merge(
              style: TextStyle(color: scheme.onErrorContainer),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.l10n.since(time(safety.sosSince!))),
                  Text(
                    last == null
                        ? context.l10n.sosSentTimes(sends)
                        : context.l10n.sosSentTimesLast(sends, time(last)),
                  ),
                  if (answered != null)
                    Text(
                      context.l10n.answeredByItNoLongerRepeats(answered),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    )
                  else if (last != null)
                    Text(
                      context.l10n.nextRepeatUnlessSomeoneAnswers(
                        time(last.add(repeat)),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: canSend ? onSafe : null,
              icon: const Icon(Icons.check_circle),
              label: Text(context.l10n.iMSafe),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: canSend ? onSendAgain : null,
                    child: Text(context.l10n.sendAgainNow),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextButton(
                    onPressed: busy ? null : onStop,
                    child: Text(context.l10n.stopWithoutAllClear),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A red bar across the home screen while an SOS is going on, so it can't
/// be forgotten. Tapping it opens the Safety screen.
class SosBanner extends ConsumerWidget {
  const SosBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(shownSafetyProvider);
    if (!s.sosActive) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final answered = s.sosAnsweredBy;
    return Material(
      color: scheme.error,
      child: InkWell(
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const SafetyScreen())),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              Icon(Icons.sos, color: scheme.onError),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  answered == null
                      ? context.l10n.sosActiveRepeating
                      : context.l10n.sosAnsweredBy(answered),
                  style: TextStyle(color: scheme.onError),
                ),
              ),
              Icon(Icons.chevron_right, color: scheme.onError),
            ],
          ),
        ),
      ),
    );
  }
}

/// Who the latest check-in reached, with a resend for the ones it missed.
class _CheckInReport extends ConsumerWidget {
  const _CheckInReport({
    required this.record,
    required this.nameOf,
    required this.time,
    required this.canResend,
    required this.onResend,
  });

  final CheckInRecord record;
  final String Function(String thread) nameOf;
  final String Function(DateTime) time;
  final bool canResend;
  final void Function(Set<String> missed) onResend;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final ids = [for (final s in record.sends) ?s.messageId];
    final messages =
        ref.watch(checkInMessagesProvider(ids.join(','))).value ??
        const <Message>[];
    final byId = {for (final m in messages) m.id: m};
    final missed = <String>{};
    final rows = <Widget>[];
    for (final send in record.sends) {
      final m = send.messageId == null ? null : byId[send.messageId];
      final channel = send.thread.startsWith('c:');
      final (icon, status) = switch (m?.status) {
        _ when send.messageId == null => (
          Icons.error_outline,
          context.l10n.notSent,
        ),
        MessageStatus.delivered => (Icons.done_all, context.l10n.reached),
        MessageStatus.sent when channel => (
          Icons.check,
          context.l10n.sentChannelsDontConfirm,
        ),
        MessageStatus.sent => (Icons.check, context.l10n.sentNotConfirmed),
        MessageStatus.pending => (Icons.schedule, context.l10n.sendingStatus),
        MessageStatus.failed => (
          Icons.error_outline,
          context.l10n.didntReachThem,
        ),
        _ => (Icons.schedule, context.l10n.sendingStatus),
      };
      if (send.messageId == null || m?.status == MessageStatus.failed) {
        missed.add(send.thread);
      }
      final name = nameOf(send.thread);
      rows.add(
        Semantics(
          label: '$name: $status',
          excludeSemantics: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: icon == Icons.error_outline
                      ? theme.colorScheme.error
                      : null,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(name)),
                Text(status, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      );
    }
    return Card(
      // Each recipient reads as its own line to a screen reader.
      semanticContainer: false,
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.l10n.lastCheckIn2(
                record.kind.shown(context.l10n),
                time(record.at),
              ),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            ...rows,
            if (missed.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: canResend ? () => onResend(missed) : null,
                  icon: const Icon(Icons.refresh),
                  label: Text(context.l10n.sendAgainToMissed(missed.length)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
