import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/auto_send.dart';
import 'package:notoryx_core/app/automated_text.dart';
import 'package:notoryx_core/app/rules.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  const trail = RuleTarget(isChannel: true, key: 'c1', name: '#trail');
  const sam = RuleTarget(isChannel: false, key: 'aa', name: 'Sam');
  final all = AutomationRule(
    id: 7,
    name: 'Everything',
    on: true,
    tripOnly: true,
    conditions: const [
      BatteryCondition(percent: 30),
      AreaCondition(latitude: 45.5, longitude: 7, radius: 900, enter: false),
      NodeCondition(node: sam, minutes: 40, quiet: true),
      RadioCondition(connected: false),
      MessageCondition(contains: 'hi', from: sam, nameOnChannels: true),
      MessageCondition(channel: trail),
      NewNodeCondition(repeatersOnly: true),
      DailyCondition(minute: 425),
      EveryCondition(minutes: 120),
    ],
    actions: const [
      NotifyAction(text: 'n'),
      SendAction(to: trail, text: 's'),
      JoinAction(name: 'ridge'),
      SoundAction(),
      WebAction(address: 'https://example.org/x', text: 'w'),
    ],
  );

  test('every condition and action comes back as it was saved', () {
    final back = decodeRules(encodeRules([all])).single;
    expect(jsonEncode(back.toJson()), jsonEncode(all.toJson()));
    expect(back.on, isTrue);
  });

  test('a rule with a part from a newer version is kept but off', () {
    final json = all.toJson();
    (json['when']! as List).add({'type': 'tomorrow'});
    final back = decodeRules(jsonEncode([json])).single;
    expect(back.on, isFalse);
    expect(back.conditions, hasLength(9));
  });

  test('damaged data gives no rules, or the ones that can be read', () {
    expect(decodeRules('nonsense'), isEmpty);
    expect(decodeRules('{}'), isEmpty);
    expect(
      decodeRules(
        jsonEncode([
          5,
          {'id': 'x'},
          all.toJson(),
        ]),
      ),
      hasLength(1),
    );
    expect(decodeRuleLog('[{"at": "x"}]'), isEmpty);
    expect(RuleOptions.decode('[').web, isFalse);
  });

  test('new rules are off, and say what they still need', () {
    const rule = AutomationRule(id: 1);
    expect(rule.on, isFalse);
    expect(rule.problem, RuleProblem.name);
    final named = rule.copyWith(name: 'A');
    expect(named.problem, RuleProblem.condition);
    expect(
      named.copyWith(conditions: const [AreaCondition()]).problem,
      RuleProblem.conditionDetails,
    );
    final daily = named.copyWith(conditions: const [DailyCondition()]);
    expect(daily.problem, RuleProblem.action);
    expect(
      daily.copyWith(actions: const [SendAction(text: 'x')]).problem,
      RuleProblem.details,
    );
    expect(daily.copyWith(actions: const [SoundAction()]).problem, isNull);
  });

  test('two events can not both be needed at once', () {
    const rule = AutomationRule(
      id: 1,
      name: 'A',
      conditions: [DailyCondition(), MessageCondition()],
      actions: [SoundAction()],
    );
    expect(rule.problem, isNull);
    expect(rule.copyWith(matchAll: true).problem, RuleProblem.oneEvent);
  });

  test('a message that reads like an SOS or a check-in is refused', () {
    for (final text in ['SOS - I need help.', 'Check-in: OK.']) {
      expect(SendAction(to: trail, text: text).isComplete, isFalse);
    }
    expect(const SendAction(to: trail, text: 'Hello').isComplete, isTrue);
  });

  test('quiet hours can go past midnight', () {
    DateTime at(int hour) => DateTime(2026, 12, 1, hour);
    const night = RuleOptions(quiet: true);
    expect([21, 22, 3, 7].map((h) => night.isQuiet(at(h))), [
      false,
      true,
      true,
      false,
    ]);
    const noon = RuleOptions(quiet: true, quietFrom: 720, quietTo: 780);
    expect([11, 12, 13].map((h) => noon.isQuiet(at(h))), [false, true, false]);
    expect(const RuleOptions().isQuiet(at(23)), isFalse);
    expect(const RuleOptions().web, isFalse);
  });

  group('stored', () {
    late MeshDatabase db;
    late MeshStore store;
    late RuleStore rules;
    setUp(() {
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      rules = RuleStore(store);
    });
    tearDown(() => db.close());

    RuleLogEntry entry(int minute, RuleOutcome o, {int id = 1}) => RuleLogEntry(
      at: DateTime(2026, 1, 1).add(Duration(minutes: minute)),
      ruleId: id,
      rule: 'A',
      results: [(action: 'send', outcome: o)],
    );

    test('saves, changes, switches and removes rules', () async {
      expect(await rules.save(all.copyWith(on: false)), isTrue);
      await rules.setOn(7, on: true);
      await rules.save(const AutomationRule(id: 8, name: 'Half'));
      await rules.setOn(8, on: true); // not finished, so it stays off
      var now = decodeRules(await store.setting(rulesSetting));
      expect(now.map((r) => r.on), [true, false]);
      await rules.save(now.first.copyWith(name: 'New name'));
      await rules.remove(8);
      now = decodeRules(await store.setting(rulesSetting));
      expect(now.single.name, 'New name');
    });

    test('there is a most to how many rules there can be', () async {
      await store.saveSetting(
        rulesSetting,
        encodeRules([
          for (var i = 0; i < maxRules; i++) AutomationRule(id: i, name: '$i'),
        ]),
      );
      expect(await rules.save(const AutomationRule(id: 99)), isFalse);
      expect(await rules.save(const AutomationRule(id: 3, name: 'x')), isTrue);
    });

    test('the log is newest first, counts repeats and is capped', () async {
      await rules.log(entry(0, RuleOutcome.done));
      await rules.log(entry(1, RuleOutcome.limit));
      await rules.log(entry(2, RuleOutcome.limit));
      final log = decodeRuleLog(await store.setting(ruleLogSetting));
      expect(log.map((e) => (e.results.single.outcome, e.count)), [
        (RuleOutcome.limit, 2),
        (RuleOutcome.done, 1),
      ]);
      expect(log.first.at.minute, 2);
      var long = <RuleLogEntry>[];
      for (var i = 0; i < maxRuleLog + 5; i++) {
        long = withRuleLogEntry(long, entry(i, RuleOutcome.done, id: i));
      }
      expect(long, hasLength(maxRuleLog));
      expect(long.first.ruleId, maxRuleLog + 4);
      await rules.clearLog();
      expect(await store.setting(ruleLogSetting), isNull);
    });

    test('times survive', () async {
      final at = DateTime(2026, 5, 4, 3);
      await rules.saveTimes({'a': at});
      expect(await rules.times(), {'a': at});
      await store.saveSetting(ruleTimesSetting, 'nonsense');
      expect(await rules.times(), isEmpty);
    });
  });

  test('the shared allowance counts one hour of messages', () {
    final budget = AutoSendBudget();
    final now = DateTime(2026, 1, 1, 12);
    for (var i = 0; i < autoSendHourlyLimit; i++) {
      final at = now.add(Duration(minutes: i));
      expect(budget.hasRoom(at), isTrue);
      budget.note(at);
    }
    final later = now.add(const Duration(minutes: 59));
    expect(budget.hasRoom(later), isFalse);
    expect(budget.hasRoom(now.add(const Duration(minutes: 60))), isTrue);
    expect(budget.sentIn(const Duration(minutes: 10), later), 0);
  });

  test('automatic messages are marked, once', () {
    expect(taggedAutomatic('Hello'), '[auto] Hello');
    expect(taggedAutomatic('[auto] Hello'), '[auto] Hello');
    expect(isAutomated('  [BOT] pong'), isTrue);
    expect(isAutomated('my [auto] text'), isFalse);
  });
}
