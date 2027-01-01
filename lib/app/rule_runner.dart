/// Runs the automation rules: feeds the engine with what happens, and does
/// what the rules say, within the limits everything automatic keeps to.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'units.dart' show distanceUnitProvider;
import '../data/data.dart';
import '../radio/radio.dart';
import 'alert_choices.dart';
import 'app_lock.dart';
import 'auto_send.dart';
import 'area_messages.dart' show chatLimitedProvider;
import 'automated_text.dart';
import 'battery_level.dart';
import 'blocking.dart';
import 'bots.dart' show botMaxAge, isSafetyTraffic;
import 'calls_for_help.dart';
import 'chat_send.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'language.dart';
import 'mesh_alerts.dart' show lastHeardTimes;
import 'mesh_links.dart' show hashtagName, hashtagSecret;
import 'message_filters.dart' show hiddenReason;
import 'node_journal.dart' show advertIn, loggedNodes;
import 'notifications.dart';
import 'own_position.dart';
import 'reactions.dart' show parseReaction;
import 'region_tag.dart' show channelMark;
import 'rule_engine.dart';
import 'rule_text.dart';
import 'rule_web.dart';
import 'rules.dart';
import 'safety.dart';
import 'telemetry.dart' show selfTelemetryIntervalProvider;
import 'trip.dart';

/// How long a rule's message may wait for its turn. Later it would tell of
/// something long past.
const ruleSendWait = Duration(minutes: 10);

/// How long a rule leaves the radio alone after using it.
const ruleRest = Duration(minutes: 15);

/// Most messages from all rules in [ruleBurstTime]. Automatic replies count
/// too, as they share the air.
const ruleBurstLimit = 3;
const ruleBurstTime = Duration(minutes: 10);

/// Most runs of one rule's notifications, sounds and web requests in
/// [ruleBurstTime].
const rulePhoneLimit = 10;

/// How long after connecting nodes start to count as new: the ones the
/// radio knows already arrive first.
const _newNodesAfter = Duration(minutes: 3);

/// How often the rules look at the radio and the clock.
final ruleCheckEveryProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 30),
);

/// Plays the system's alert sound, and says whether there is one: phones
/// have none, so there a notification makes the sound.
final ruleSoundProvider = Provider<Future<bool> Function()>(
  (ref) => () async {
    final desktop = switch (defaultTargetPlatform) {
      TargetPlatform.macOS ||
      TargetPlatform.windows ||
      TargetPlatform.linux => !kIsWeb,
      _ => false,
    };
    if (desktop) await SystemSound.play(SystemSoundType.alert);
    return desktop;
  },
);

/// Whether the phone lets the app notify. Asked each time, as it can change
/// in the phone's settings.
final ruleMayNotifyProvider = Provider<Future<bool> Function()>(
  (ref) => () async {
    final asked = ref.listen(notificationsAllowedProvider.future, (_, _) {});
    try {
      return await asked.read();
    } finally {
      asked.close();
    }
  },
);

/// One action as it would go now.
final class RulePlan {
  const RulePlan(
    this.action, {
    this.text,
    this.held,
    this.thread,
    this.sync,
    this.battery,
  });

  final RuleAction action;

  /// The filled in text, for actions that have one.
  final String? text;

  /// Why it wouldn't happen. Null when it would.
  final RuleOutcome? held;

  /// Where a message goes, on the connected radio.
  final String? thread;

  /// The connection it was worked out for.
  final MeshSync? sync;

  /// The radio's battery, for a web request.
  final int? battery;
}

/// Keeps the rules running while the app does.
final ruleRunnerProvider = Provider<RuleRunner>((ref) {
  // Loaded now, so that the first notification is already in the right unit.
  ref.listen(distanceUnitProvider, (_, _) {});
  final runner = RuleRunner(ref);
  ref.onDispose(runner._close);
  runner._start();
  return runner;
});

class RuleRunner {
  RuleRunner(this._ref);

  final Ref _ref;
  RuleEngine? _engine;
  Timer? _timer;
  final _subscriptions = <StreamSubscription<void>>[];

  MeshSync? _sync;
  DateTime? _connectedSince;
  final _heard = <String, DateTime>{};

  /// Nodes that aren't new.
  final _known = <String>{};
  Future<void> _knownLoaded = Future.value();

  /// When each rule last used the radio, by id.
  final _usedRadio = <String, DateTime>{};
  final _phoneRuns = <int, List<DateTime>>{};
  Future<void> _last = Future.value();

  static const _usedPrefix = 'used:';

  MeshStore get _store => _ref.read(storeProvider);
  RuleStore get _rules => _ref.read(ruleStoreProvider);
  DateTime _now() => _ref.read(safetyClockProvider)();
  bool get _covered => _ref.read(coverModeProvider);

  void _start() {
    _ref.listen(connectionProvider, (_, next) {
      _follow(next);
      check();
    });
    _ref.listen(storedRulesProvider, (_, _) => check());
    _ref.listen(ownPositionProvider, (_, _) => check());
    _follow(_ref.read(connectionProvider));
    _timer = Timer.periodic(_ref.read(ruleCheckEveryProvider), (_) => check());
    check();
  }

  void _close() {
    _timer?.cancel();
    _unsubscribe();
  }

  void _unsubscribe() {
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    _subscriptions.clear();
  }

  void _follow(RadioConnectionState state) {
    if (state is! Connected) {
      _unsubscribe();
      _sync = null;
      _connectedSince = null;
      return;
    }
    if (identical(state.sync, _sync)) return; // only its settings changed
    _unsubscribe();
    final sync = _sync = state.sync;
    final radioKey = state.radio.key;
    final since = _connectedSince = _now();
    _known.clear();
    _knownLoaded = _loadKnown(radioKey, since);
    _subscriptions.addAll([
      sync.session.pushes.listen((push) {
        if (push is AdvertHeard) _heard[push.publicKey.hex] = _now();
      }),
      sync.incoming.listen((m) => unawaited(_inTurn(() => _onMessage(m)))),
      sync.heard.listen((packet) {
        final advert = advertIn(packet)?.advert;
        if (advert == null || advert.publicKey == radioKey) return;
        _heard[advert.publicKey] = _now();
        if (_known.contains(advert.publicKey)) return;
        // Asked before the radio's own news of this node can be stored.
        final stored = _store.knowsNode(radioKey, advert.publicKey);
        unawaited(_inTurn(() => _onAdvert(radioKey, advert, stored)));
      }),
    ]);
  }

  Future<void> _loadKnown(String radioKey, DateTime now) async {
    try {
      final logged = await loggedNodes(_ref.read(databaseProvider), radioKey);
      _known.addAll(logged.map((n) => n.nodeKey));
      final times = await lastHeardTimes(
        _store,
        radioKey,
        logged: logged,
        now: now,
        bySender: true,
      );
      for (final MapEntry(:key, :value) in times.entries) {
        final known = _heard[key];
        if (known == null || known.isBefore(value)) _heard[key] = value;
      }
    } on Object catch (e) {
      _note('loading nodes', e);
    }
  }

  /// Runs [job] after everything before it, so limits are counted right.
  Future<void> _inTurn(Future<void> Function() job) =>
      _last = _last.then((_) async {
        if (!_ref.mounted) return;
        try {
          await job();
        } on Object catch (e) {
          if (_ref.mounted) _note('running', e);
        }
      });

  /// Only the kind of error: its text could name an address or a person.
  void _note(String what, Object e) => _ref
      .read(connectionLogProvider)
      .add('automation, $what: ${e.runtimeType}');

  /// Looks at the radio and the clock, and runs what is due.
  Future<void> check() => _inTurn(() async {
    final rules = _ref.read(storedRulesProvider).value;
    if (rules == null) return;
    await _tick(rules);
  });

  Future<void> _tick(List<AutomationRule> rules) async {
    final RuleEngine engine;
    if (_engine case final ready?) {
      engine = ready;
    } else {
      final times = await _rules.times();
      for (final MapEntry(:key, :value) in times.entries) {
        if (key.startsWith(_usedPrefix)) {
          _usedRadio[key.substring(_usedPrefix.length)] = value;
        }
      }
      engine = _engine = RuleEngine(times);
    }
    await _knownLoaded;
    final now = _now();
    final before = {...engine.times};
    final firings = engine.tick(
      rules,
      RuleReadings(
        radioKey: _ref.read(radioKeyProvider) ?? '',
        connectedSince: _connectedSince,
        battery:
            rules.any(
              (r) => r.on && r.conditions.any((c) => c is BatteryCondition),
            )
            ? await _battery()
            : null,
        position: _ref.read(ownPositionProvider),
        heard: _heard,
      ),
      at: now,
    );
    // Saved before anything is done, so nothing is done twice.
    if (!mapEquals(before, engine.times)) await _saveTimes();
    await _runAll(firings, now);
  }

  Future<void> _saveTimes() {
    _usedRadio.removeWhere((_, at) => _now().difference(at).abs() > ruleRest);
    return _rules.saveTimes({
      ...?_engine?.times,
      for (final MapEntry(:key, :value) in _usedRadio.entries)
        '$_usedPrefix$key': value,
    });
  }

  /// The connected radio's battery, from its newest stored reading.
  Future<int?> _battery() async {
    final state = _ref.read(connectionProvider);
    if (state is! Connected) return null;
    final key = state.radio.key;
    final sample = (await _store.watchLatestTelemetry(key).first)[key];
    if (sample == null) return null;
    final age = _now().difference(
      DateTime.fromMillisecondsSinceEpoch(sample.at),
    );
    if (age > _ref.read(selfTelemetryIntervalProvider) * 2) return null;
    final volts = batteryVolts(sample);
    if (volts == null) return null;
    return batteryPercent(
      volts,
      BatteryChemistry.tryFrom(
        await _store.setting(ownBatteryTypeSetting(key)),
      ),
    );
  }

  Future<void> _onAdvert(
    String radioKey,
    AdvertData advert,
    Future<bool> stored,
  ) async {
    await _knownLoaded;
    final isKnown = await stored;
    if (!_known.add(advert.publicKey) || isKnown) return;
    final since = _connectedSince;
    final rules = _ref.read(storedRulesProvider).value;
    final engine = _engine;
    if (since == null || rules == null || engine == null) return;
    final now = _now();
    if (now.difference(since) < _newNodesAfter) return;
    if ((await readBlockList(_store)).keys.contains(advert.publicKey)) return;
    final name = advert.name ?? '';
    await _runAll(
      engine.onNewNode(
        rules,
        name: name.isEmpty ? advert.publicKey.substring(0, 8) : name,
        isRepeater: NodeType.fromByte(advert.type) == NodeType.repeater,
        radioKey: radioKey,
      ),
      now,
    );
  }

  Future<void> _onMessage(Message m) async {
    final isDirect = m.kind == MessageKind.direct;
    if (isDirect && !m.outgoing && !isAutomated(m.body)) _noteWritten(m);
    final rules = _ref.read(storedRulesProvider).value;
    if (rules == null || !rules.any((r) => r.on)) return;
    await _tick(rules);
    if (!await _mayActOn(m)) return;
    final channel = isDirect ? null : await _channelIn(m.radioKey, m.thread);
    if (!isDirect && channel == null) return;
    final contact = isDirect
        ? await _store.contact(m.radioKey, m.thread.substring(2))
        : null;
    await _runAll(
      _engine!.onMessage(
        rules,
        RuleMessage(
          text: m.body,
          senderKey: isDirect ? m.thread.substring(2) : null,
          senderName: isDirect ? contact?.name : m.senderName,
          channelKey: channel == null ? null : channelMark(channel.secret),
          isSafety: isSafetyTraffic(m.body),
        ),
        radioKey: m.radioKey,
      ),
      _now(),
    );
  }

  /// Notes that someone wrote [m]. One that comes late says when they were
  /// there, not that they are there now.
  void _noteWritten(Message m) {
    final now = _now();
    final sent = DateTime.fromMillisecondsSinceEpoch(m.sentAt * 1000);
    final at = now.difference(sent) > botMaxAge ? sent : now;
    final key = m.thread.substring(2);
    final known = _heard[key];
    if (known == null || known.isBefore(at)) _heard[key] = at;
  }

  /// Whether [rule] is still on, just as it was when it was set off.
  Future<bool> _isCurrent(AutomationRule rule) async {
    final stored = decodeRules(await _store.setting(rulesSetting));
    final now = stored.where((r) => r.id == rule.id).firstOrNull;
    return now != null &&
        now.on &&
        jsonEncode(now.toJson()) == jsonEncode(rule.toJson());
  }

  Future<Channel?> _channelIn(String radioKey, String thread) async {
    for (final c in await _store.channels(radioKey)) {
      if (Threads.channel(c.slot) == thread) return c;
    }
    return null;
  }

  /// Whether rules may look at [m] at all: something a person wrote just
  /// now, in a chat the person wants to hear from.
  Future<bool> _mayActOn(Message m) async {
    if (m.outgoing ||
        (m.textType != TextType.plain.value &&
            m.textType != TextType.signedPlain.value) ||
        isAutomated(m.body) ||
        parseReaction(m.body) != null ||
        hiddenReason(m) != null) {
      return false;
    }
    final sent = DateTime.fromMillisecondsSinceEpoch(m.sentAt * 1000);
    if (_now().difference(sent).abs() > botMaxAge) return false;
    if ((await readBlockList(_store)).blocks(m)) return false;
    return switch (await _store.alertsFor(m.radioKey, m.thread)) {
      ChatAlerts.all => true,
      ChatAlerts.none => false,
      ChatAlerts.mentions => mentions(m.body, _ref.read(radioNameProvider)),
    };
  }

  Future<void> _runAll(List<RuleFiring> firings, DateTime now) async {
    for (final f in firings) {
      if (_covered) return;
      if (f.rule.tripOnly && !await _onTrip()) continue;
      if (f.missed) {
        await _log(f.rule, now, [
          (action: 'time', outcome: RuleOutcome.missed),
        ]);
      } else {
        await _run(f, now);
      }
    }
  }

  Future<bool> _onTrip() async {
    final radioKey = _ref.read(radioKeyProvider);
    return radioKey != null &&
        (await _ref.read(tripStoreProvider(radioKey)).plan()).started;
  }

  Future<void> _log(
    AutomationRule rule,
    DateTime at,
    List<({String action, RuleOutcome outcome})> results, {
    bool byHand = false,
  }) => _rules.log(
    RuleLogEntry(
      at: at,
      ruleId: rule.id,
      rule: rule.name,
      results: results,
      byHand: byHand,
    ),
  );

  /// Does everything a rule says, one after another. Web requests may take
  /// a while, so nothing waits for them but the log.
  Future<void> _run(RuleFiring f, DateTime now, {bool byHand = false}) async {
    final phoneOk = byHand || _phoneMayRun(f.rule, now);
    final resting = !byHand && _isResting(f.rule, now);
    var usedRadio = false;
    var notified = false;
    final results = <Future<({String action, RuleOutcome outcome})>>[];
    for (final action in f.rule.actions) {
      // The one before may have taken a while.
      if (!byHand && !await _isCurrent(f.rule)) break;
      Future<RuleOutcome> outcome;
      if (action.usesRadio ? resting : !phoneOk) {
        outcome = Future.value(
          action.usesRadio ? RuleOutcome.resting : RuleOutcome.tooOften,
        );
      } else {
        RulePlan plan;
        try {
          plan = await _plan(action, f, now);
        } on Object catch (e) {
          _note(action.type, e);
          plan = RulePlan(action, held: RuleOutcome.failed);
        }
        // Looked at again right here: the cover can go up at any moment.
        if (_covered) break;
        if (plan.held case final held?) {
          outcome = Future.value(held);
        } else if (action is WebAction) {
          outcome = _callWeb(action, f, plan, now);
        } else {
          final RuleOutcome done;
          if (action.usesRadio) {
            if (!byHand && !await _isCurrent(f.rule)) break;
            final why = await _heldAtLast(plan, f);
            if (_covered) break;
            done = why ?? await _do(plan, f, now, notified: notified);
            usedRadio |=
                why == null &&
                (action is SendAction || done == RuleOutcome.done);
          } else {
            done = await _do(plan, f, now, notified: notified);
          }
          notified |= action is NotifyAction && done.ok;
          outcome = Future.value(done);
        }
      }
      results.add(outcome.then((o) => (action: action.type, outcome: o)));
    }
    if (usedRadio) {
      _usedRadio['${f.rule.id}'] = now;
      await _saveTimes();
    }
    // Turned off or changed before it did anything.
    if (results.isEmpty) return;
    unawaited(
      Future.wait(results)
          .then((done) async {
            if (_ref.mounted) await _log(f.rule, now, done, byHand: byHand);
          })
          .catchError((Object e) {
            if (_ref.mounted) _note('log', e);
          }),
    );
  }

  bool _isResting(AutomationRule rule, DateTime now) {
    final last = _usedRadio['${rule.id}'];
    return last != null && now.difference(last).abs() < ruleRest;
  }

  bool _phoneMayRun(AutomationRule rule, DateTime now) {
    final runs = _phoneRuns[rule.id] ??= [];
    runs.removeWhere((t) => now.difference(t).abs() >= ruleBurstTime);
    if (runs.length >= rulePhoneLimit) return false;
    runs.add(now);
    return true;
  }

  /// Whether another message fits in what rules may send, after [more]
  /// others that are planned.
  bool _hasRoom([int more = 0]) {
    final now = _now();
    final budget = _ref.read(autoSendBudgetProvider);
    return budget.sentIn(ruleBurstTime, now) + more < ruleBurstLimit &&
        budget.sentIn(const Duration(hours: 1), now) + more <
            autoSendHourlyLimit;
  }

  /// Works out what [action] would do now, without doing it. [planned]
  /// messages are taken to go out before it.
  Future<RulePlan> _plan(
    RuleAction action,
    RuleFiring f,
    DateTime now, {
    int planned = 0,
  }) async {
    await _ref.read(autoSendBudgetProvider).loaded;
    final battery = await _battery();
    String fill(String template, [String? text]) => fillRuleText(
      template,
      rule: f.rule.name,
      at: now,
      battery: battery,
      node: f.node,
      text: text ?? f.text,
    );
    switch (action) {
      case NotifyAction():
        final said = fill(action.text);
        return RulePlan(
          action,
          text: said.isNotEmpty
              ? said
              : f.text ??
                    ruleConditionText(
                      _ref.read(appL10nProvider),
                      f.cause,
                      _ref.read(distanceUnitProvider),
                    ),
          held: await _notifyHeld(now),
        );
      case SoundAction():
        return RulePlan(action, held: await _soundHeld(now));
      case WebAction():
        final said = fill(action.text);
        return RulePlan(
          action,
          text: said.isNotEmpty ? said : f.text,
          battery: battery,
          held: !(await _rules.options()).web
              ? RuleOutcome.webOff
              : ruleWebAddress(action.address) == null
              ? RuleOutcome.webFailed
              : null,
        );
      case JoinAction():
        final held = await _radioHeld(f);
        return RulePlan(
          action,
          held: held,
          sync: switch (_ref.read(connectionProvider)) {
            Connected(:final sync) => sync,
            _ => null,
          },
        );
      case SendAction():
        final text = taggedAutomatic(fill(action.text));
        RulePlan held(RuleOutcome why) =>
            RulePlan(action, text: text, held: why);
        if (await _radioHeld(f) case final why?) return held(why);
        // Anything that reads like a call for help would be taken for one.
        if (isSafetyTraffic(fill(action.text))) return held(RuleOutcome.safety);
        final state = _ref.read(connectionProvider);
        if (state is! Connected) return held(RuleOutcome.notConnected);
        final (:thread, held: noChat) = await _chatFor(
          action.to!,
          state.radio.key,
        );
        if (thread == null) return held(noChat!);
        if (_ref.read(
          chatLimitedProvider((radioKey: state.radio.key, thread: thread)),
        )) {
          return held(RuleOutcome.areaLimit);
        }
        final fitting = await shortenedToFit(
          _store,
          thread,
          f.text ?? '',
          (text) => taggedAutomatic(fill(action.text, text)),
          radioKey: state.radio.key,
          radioName: state.radio.self.name,
        );
        if (fitting == null) return held(RuleOutcome.tooLong);
        return RulePlan(
          action,
          text: fitting,
          thread: thread,
          sync: state.sync,
          held: _hasRoom(planned) ? null : RuleOutcome.limit,
        );
    }
  }

  /// The chat [to] is on the radio [radioKey] now, or why there is none.
  Future<({String? thread, RuleOutcome? held})> _chatFor(
    RuleTarget to,
    String radioKey,
  ) async {
    if (to.isChannel) {
      for (final c in await _store.channels(radioKey)) {
        if (channelMark(c.secret) == to.key) {
          return (thread: Threads.channel(c.slot), held: null);
        }
      }
    } else if (await _store.contact(radioKey, to.key) != null) {
      return (await readBlockList(_store)).keys.contains(to.key)
          ? (thread: null, held: RuleOutcome.blocked)
          : (thread: Threads.direct(to.key), held: null);
    }
    return (thread: null, held: RuleOutcome.missing);
  }

  /// Why [plan] can't go to the radio after all. Working it out took time,
  /// and anything can have changed since. The last look waits for nothing.
  Future<RuleOutcome?> _heldAtLast(RulePlan plan, RuleFiring f) async {
    final sync = plan.sync;
    final radioKey = sync?.radio?.key;
    if (sync == null || radioKey == null) return RuleOutcome.notConnected;
    if (plan.action case SendAction(:final to?)) {
      final (:thread, :held) = await _chatFor(to, radioKey);
      if (held != null) return held;
      if (thread != plan.thread) return RuleOutcome.missing;
    }
    if (await _radioHeld(f) case final why?) return why;
    final state = _ref.read(connectionProvider);
    if (state is! Connected || !identical(state.sync, sync)) {
      return RuleOutcome.notConnected;
    }
    if (plan.thread case final thread?) {
      final chat = (radioKey: radioKey, thread: thread);
      if (_ref.read(chatLimitedProvider(chat))) return RuleOutcome.areaLimit;
      if (!_hasRoom()) return RuleOutcome.limit;
    }
    return null;
  }

  Future<RuleOutcome?> _radioHeld(RuleFiring f) async {
    if (f.isSafety) return RuleOutcome.safety;
    switch (await autoSendHold(_ref)) {
      case AutoSendHold.sos:
        return RuleOutcome.sos;
      case AutoSendHold.busy:
        return RuleOutcome.busy;
      case null:
        return _ref.read(connectionProvider) is Connected
            ? null
            : RuleOutcome.notConnected;
    }
  }

  Future<RuleOutcome?> _notifyHeld(DateTime now) async {
    if ((await _rules.options()).isQuiet(now)) return RuleOutcome.quietHours;
    return await _ref.read(ruleMayNotifyProvider)()
        ? null
        : RuleOutcome.notificationsOff;
  }

  Future<RuleOutcome?> _soundHeld(DateTime now) async =>
      (await _rules.options()).isQuiet(now) ? RuleOutcome.quietHours : null;

  Future<RuleOutcome> _do(
    RulePlan plan,
    RuleFiring f,
    DateTime now, {
    required bool notified,
  }) async {
    try {
      switch (plan.action) {
        case NotifyAction():
          await _notify(f, plan.text!);
        case SoundAction():
          if (!await _ref.read(ruleSoundProvider)() && !notified) {
            if (await _notifyHeld(now) case final held?) return held;
            await _notify(
              f,
              ruleConditionText(
                _ref.read(appL10nProvider),
                f.cause,
                _ref.read(distanceUnitProvider),
              ),
            );
          }
        case SendAction():
          final state = _ref.read(connectionProvider);
          if (state is! Connected) return RuleOutcome.notConnected;
          // Counted first: a message the radio loses may have gone out.
          _ref.read(autoSendBudgetProvider).note(_now());
          await sendToThread(
            state,
            _store,
            plan.thread!,
            plan.text!,
            automatic: true,
            usefulFor: ruleSendWait,
          );
        case JoinAction(:final name):
          final state = _ref.read(connectionProvider);
          if (state is! Connected) return RuleOutcome.notConnected;
          final mark = channelMark(hashtagSecret(name));
          final channels = await _store.channels(state.radio.key);
          if (channels.any((c) => channelMark(c.secret) == mark)) {
            return RuleOutcome.already;
          }
          await state.sync.addChannel(hashtagName(name), hashtagSecret(name));
        case WebAction():
          break; // done by [_callWeb]
      }
      return RuleOutcome.done;
    } on ChannelsFull {
      return RuleOutcome.channelsFull;
    } on Object catch (e) {
      _note(plan.action.type, e);
      return RuleOutcome.failed;
    }
  }

  Future<RuleOutcome> _callWeb(
    WebAction action,
    RuleFiring f,
    RulePlan plan,
    DateTime now,
  ) async {
    final ok = await callRuleWeb(
      _ref.read(ruleWebClientProvider)(),
      ruleWebAddress(action.address)!,
      ruleWebBody(
        rule: f.rule.name,
        at: now,
        battery: plan.battery,
        node: f.node,
        text: plan.text,
      ),
    );
    return ok ? RuleOutcome.done : RuleOutcome.webFailed;
  }

  Future<void> _notify(RuleFiring f, String body) async {
    // A locked app shows no texts on the lock screen.
    var locked = parseAppLock(await _store.setting(appLockSetting)).enabled;
    // One about a message shows no more of it than the message's own alert.
    final shows = f.text == null || isCallForHelp(f.text!)
        ? AlertShows.everything
        : (await readAlertChoices(_store)).shows;
    if (shows == AlertShows.nothing) locked = true;
    final l10n = _ref.read(appL10nProvider);
    if (_covered) return;
    await _ref
        .read(messageNotifierProvider)
        .show(
          id: 'rule|${f.rule.id}'.hashCode & 0x7fffffff,
          title: locked ? 'NOTORYX Independent' : f.rule.name,
          body: locked ? l10n.ruleLockedBody : body,
          chat: (thread: '', title: '', isChannel: false),
          kind: AlertKind.automation,
          offLockScreen: shows == AlertShows.offLockScreen,
        );
  }

  // Trying a rule out

  /// A made up moment for [rule], with what is known from the rule itself.
  static RuleFiring _trial(AutomationRule rule) {
    final message = rule.conditions.whereType<MessageCondition>().firstOrNull;
    final node = rule.conditions.whereType<NodeCondition>().firstOrNull;
    final contains = message?.contains.trim() ?? '';
    return RuleFiring(
      rule,
      rule.conditions.first,
      node: message?.from?.name ?? node?.node?.name,
      text: contains.isEmpty ? null : contains,
    );
  }

  /// What [rule] would do now. Does nothing.
  Future<List<RulePlan>> preview(AutomationRule rule) async {
    final now = _now();
    final plans = <RulePlan>[];
    if (_covered) return plans;
    for (final action in rule.actions) {
      plans.add(
        await _plan(
          action,
          _trial(rule),
          now,
          planned: plans
              .where((p) => p.action is SendAction && p.held == null)
              .length,
        ),
      );
    }
    return plans;
  }

  /// Does what [preview] showed, because the person asked for it. Only the
  /// rule's own rest is skipped; every other limit stays.
  Future<void> runByHand(AutomationRule rule) => _inTurn(() async {
    if (_covered) return;
    await _run(_trial(rule), _now(), byHand: true);
  });
}
