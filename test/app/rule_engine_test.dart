import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/rule_engine.dart';
import 'package:notoryx_core/app/rules.dart';
import 'package:notoryx_core/app/short_letters.dart';

void main() {
  const sam = RuleTarget(isChannel: false, key: 'aa', name: 'Sam');
  const trail = RuleTarget(isChannel: true, key: 'c1', name: '#trail');
  final start = DateTime(2026, 12, 1, 12);

  AutomationRule rule(
    List<RuleCondition> when, {
    bool all = false,
    bool on = true,
  }) => AutomationRule(
    id: 1,
    name: 'R',
    on: on,
    matchAll: all,
    conditions: when,
    actions: const [SoundAction()],
  );

  /// The engine with a clock that only moves when told to.
  late RuleEngine engine;
  late DateTime now;
  setUp(() {
    engine = RuleEngine();
    now = start;
  });

  List<RuleFiring> look(
    AutomationRule r, {
    String radio = 'r1',
    DateTime? since,
    bool connected = true,
    int? battery,
    ({double lat, double lon})? at,
    Map<String, DateTime> heard = const {},
    Duration after = const Duration(minutes: 1),
  }) {
    now = now.add(after);
    return engine.tick(
      [r],
      RuleReadings(
        radioKey: radio,
        connectedSince: connected ? since ?? start : null,
        battery: battery,
        position: at,
        heard: heard,
      ),
      at: now,
    );
  }

  test('nothing runs at the start, however low the battery is', () {
    final r = rule(const [BatteryCondition()]);
    expect(look(r, battery: 5), isEmpty);
    expect(look(r, battery: 4), isEmpty);
  });

  test('a battery level counts once per crossing, with some slack', () {
    final r = rule(const [BatteryCondition()]);
    final fired = [
      for (final level in [50, 19, 18, 20, 19, 22, 19, 23, 19])
        look(r, battery: level).length,
    ];
    expect(fired, [0, 1, 0, 0, 0, 0, 0, 0, 1]);
    final up = rule(const [BatteryCondition(percent: 80, below: false)]);
    expect([70, 80, 78, 80, 76, 80].map((l) => look(up, battery: l).length), [
      0,
      1,
      0,
      0,
      0,
      1,
    ]);
  });

  test('an unknown battery changes nothing, and each radio has its own', () {
    final r = rule(const [BatteryCondition()]);
    look(r, battery: 50);
    expect(look(r), isEmpty);
    expect(look(r, radio: 'r2', battery: 10), isEmpty);
    expect(look(r, battery: 10), hasLength(1));
  });

  test('coming into and leaving an area, without wobbling on the edge', () {
    const enter = AreaCondition(latitude: 45, longitude: 7);
    final into = rule(const [enter]);
    ({double lat, double lon}) north(double metres) =>
        (lat: 45 + metres / 111195, lon: 7);
    expect(
      [
        900,
        490,
        520,
        490,
        600,
        400,
      ].map((m) => look(into, at: north(m.toDouble())).length),
      [0, 1, 0, 0, 0, 1],
    );
    engine = RuleEngine();
    final out = rule(const [
      AreaCondition(latitude: 45, longitude: 7, enter: false),
    ]);
    expect(
      [
        100,
        520,
        600,
        520,
        100,
        900,
      ].map((m) => look(out, at: north(m.toDouble())).length),
      [0, 0, 1, 0, 0, 1],
    );
  });

  test('someone going quiet and coming back', () {
    final quiet = rule(const [NodeCondition(node: sam, quiet: true)]);
    final heard = {'aa': start};
    expect(look(quiet, heard: heard), isEmpty);
    expect(
      look(quiet, heard: heard, after: const Duration(minutes: 28)),
      isEmpty,
    );
    final fired = look(quiet, heard: heard);
    expect(fired.single.node, 'Sam');
    expect(look(quiet, heard: heard), isEmpty);

    engine = RuleEngine();
    now = start;
    final back = rule(const [NodeCondition(node: sam)]);
    // Never heard: only known to be away once the radio listened that long.
    expect(look(back, after: const Duration(minutes: 5)), isEmpty);
    expect(look(back, after: const Duration(minutes: 30)), isEmpty);
    expect(look(back, heard: {'aa': now}), hasLength(1));
  });

  test('time without a radio is no silence', () {
    final r = rule(const [NodeCondition(node: sam, quiet: true)]);
    look(r, heard: {'aa': start});
    look(r, connected: false, after: const Duration(hours: 3));
    final again = now;
    expect(look(r, since: again, heard: {'aa': start}), isEmpty);
    expect(
      look(
        r,
        since: again,
        heard: {'aa': start},
        after: const Duration(minutes: 30),
      ),
      hasLength(1),
    );
  });

  test('the radio connecting and getting lost', () {
    final lost = rule(const [RadioCondition(connected: false)]);
    expect(look(lost, connected: false, after: Duration.zero), isEmpty);
    expect(look(lost), isEmpty);
    expect(look(lost, connected: false), hasLength(1));
    expect(look(lost, connected: false), isEmpty);

    engine = RuleEngine();
    final found = rule(const [RadioCondition()]);
    // The app connecting by itself at the start is no news.
    expect(look(found, connected: false, after: Duration.zero), isEmpty);
    expect(look(found), isEmpty);
    look(found, connected: false);
    expect(look(found), hasLength(1));
  });

  group('messages', () {
    int hits(MessageCondition c, RuleMessage m) => engine
        .onMessage(
          [
            rule([c]),
          ],
          m,
          radioKey: 'r1',
        )
        .length;
    const direct = RuleMessage(
      text: 'Water at the HUT',
      senderKey: 'aa',
      senderName: 'Sam',
    );
    const post = RuleMessage(
      text: 'Water',
      senderName: 'Sam',
      channelKey: 'c1',
    );

    test('by words, ignoring case', () {
      expect(hits(const MessageCondition(contains: 'the hut'), direct), 1);
      expect(hits(const MessageCondition(contains: 'food'), direct), 0);
      expect(hits(const MessageCondition(), direct), 1);
    });

    test('by words with letters that look the same', () {
      final sent = RuleMessage(
        text: withShortLetters('Встреча у моста'),
        senderKey: 'aa',
      );
      expect(hits(const MessageCondition(contains: 'встреча у'), sent), 1);
      expect(hits(const MessageCondition(contains: 'река'), sent), 0);
      // One made of nothing visible doesn't match everything.
      expect(hits(const MessageCondition(contains: '\u200B'), sent), 0);
    });

    test('by where', () {
      expect(hits(const MessageCondition(directOnly: true), direct), 1);
      expect(hits(const MessageCondition(directOnly: true), post), 0);
      expect(hits(const MessageCondition(channel: trail), post), 1);
      expect(hits(const MessageCondition(channel: trail), direct), 0);
    });

    test('by person: the key, and a name only when asked for', () {
      expect(hits(const MessageCondition(from: sam), direct), 1);
      expect(
        hits(
          const MessageCondition(from: sam),
          const RuleMessage(text: 'x', senderKey: 'bb', senderName: 'Sam'),
        ),
        0,
      );
      expect(hits(const MessageCondition(from: sam), post), 0);
      expect(
        hits(const MessageCondition(from: sam, nameOnChannels: true), post),
        1,
      );
    });

    test('carry who and what', () {
      final f = engine
          .onMessage(
            [
              rule(const [MessageCondition()]),
            ],
            direct,
            radioKey: 'r1',
          )
          .single;
      expect((f.node, f.text), ('Sam', 'Water at the HUT'));
    });
  });

  test('new nodes, and only repeaters', () {
    int hits(bool repeatersOnly, bool isRepeater) => engine
        .onNewNode(
          [
            rule([NewNodeCondition(repeatersOnly: repeatersOnly)]),
          ],
          name: 'Ridge Relay',
          isRepeater: isRepeater,
          radioKey: 'r1',
        )
        .length;
    expect([hits(false, false), hits(false, true)], [1, 1]);
    expect([hits(true, false), hits(true, true)], [0, 1]);
  });

  group('together', () {
    test('all states: runs when the last one comes true, once', () {
      final r = rule(const [BatteryCondition(), RadioCondition()], all: true);
      look(r, battery: 50);
      expect(look(r, battery: 10), hasLength(1));
      expect(look(r, battery: 10), isEmpty);
    });

    test('an event only counts while the states hold', () {
      final r = rule(const [
        MessageCondition(contains: 'where'),
        BatteryCondition(),
      ], all: true);
      const asks = RuleMessage(text: 'where are you', senderKey: 'aa');
      look(r, battery: 50);
      expect(engine.onMessage([r], asks, radioKey: 'r1'), isEmpty);
      expect(look(r, battery: 10), isEmpty);
      expect(engine.onMessage([r], asks, radioKey: 'r1'), hasLength(1));
      expect(engine.onMessage([r], asks, radioKey: 'r1'), hasLength(1));
    });

    test('any: each one runs it', () {
      final r = rule(const [
        BatteryCondition(),
        RadioCondition(connected: false),
      ]);
      look(r, battery: 50);
      expect(look(r, battery: 10), hasLength(1));
      expect(look(r, connected: false), hasLength(1));
    });
  });

  group('times', () {
    final daily = rule(const [DailyCondition(minute: 13 * 60)]);

    test('every day, once', () {
      expect(look(daily), isEmpty);
      expect(look(daily, after: const Duration(minutes: 58)), isEmpty);
      expect(look(daily).single.missed, isFalse);
      expect(look(daily), isEmpty);
      expect(look(daily, after: const Duration(hours: 23)), isEmpty);
      expect(look(daily, after: const Duration(minutes: 59)), hasLength(1));
    });

    test('a time already past today waits for tomorrow', () {
      now = DateTime(2026, 12, 1, 13, 5);
      expect(look(daily), isEmpty);
    });

    RuleFiring? reopened(Duration later) {
      engine = RuleEngine();
      now = start;
      look(daily);
      final kept = engine.times;
      engine = RuleEngine(kept);
      now = start.add(const Duration(hours: 1));
      return look(daily, after: later).firstOrNull;
    }

    test('late by up to half an hour still runs, later was missed', () {
      expect(reopened(const Duration(minutes: 29))!.missed, isFalse);
      expect(reopened(const Duration(minutes: 31))!.missed, isTrue);
      expect(look(daily), isEmpty);
    });

    test('a late one waits for the radio to connect', () {
      look(daily);
      engine = RuleEngine(engine.times);
      now = start.add(const Duration(minutes: 65));
      expect(look(daily, connected: false), isEmpty);
      expect(look(daily), hasLength(1));
      // Without a radio at all it doesn't wait for long.
      engine = RuleEngine({for (final k in engine.times.keys) k: start});
      now = start.add(const Duration(minutes: 65));
      expect(look(daily, connected: false), isEmpty);
      expect(
        look(daily, connected: false, after: ruleStartGrace),
        hasLength(1),
      );
    });

    test('every so often', () {
      final r = rule(const [EveryCondition(minutes: 15)]);
      look(r);
      expect(look(r, after: const Duration(minutes: 14)), isEmpty);
      expect(look(r), hasLength(1));
      expect(look(r), isEmpty);
      expect(look(r, after: const Duration(hours: 5)).single.missed, isTrue);
    });

    test('a clock set back a little does not run today a second time', () {
      look(daily);
      expect(look(daily, after: const Duration(minutes: 80)), hasLength(1));
      expect(look(daily, after: const Duration(hours: -1)), isEmpty);
      expect(look(daily, after: const Duration(minutes: 45)), isEmpty);
      expect(look(daily, after: const Duration(minutes: 30)), isEmpty);
      expect(
        look(daily, after: const Duration(hours: 23, minutes: 30)),
        hasLength(1),
      );
    });

    test('a clock set back starts over instead of running wild', () {
      look(daily);
      expect(look(daily, after: const Duration(days: -400)), isEmpty);
      expect(look(daily), isEmpty);
    });
  });

  test('a rule that is off, or was just turned on, starts afresh', () {
    final r = rule(const [BatteryCondition()]);
    look(r, battery: 50);
    expect(look(r.copyWith(on: false), battery: 10), isEmpty);
    expect(look(r, battery: 10), isEmpty);
  });

  test('fills in a text once, whatever the message holds', () {
    String fill(String t, {String? text, int? battery}) => fillRuleText(
      t,
      rule: 'R',
      at: DateTime(2026, 1, 1, 7, 5),
      battery: battery,
      node: 'Sam',
      text: text,
    );
    expect(
      fill('{rule} {time} {battery} {node}: {text}', text: 'a {rule}'),
      'R 07:05 ? Sam: a {rule}',
    );
    expect(fill('{battery} {other}', battery: 40), '40% {other}');
  });
}
