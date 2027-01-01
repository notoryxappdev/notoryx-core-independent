import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/bot_commands.dart';
import 'package:notoryx_core/app/bot_log.dart';
import 'package:notoryx_core/app/bots.dart';
import 'package:notoryx_core/app/short_letters.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  final now = DateTime(2026, 11, 9, 12);
  final thread = 'd:${'ab' * 32}';

  Message message(
    String body, {
    String? on,
    String? sender,
    String? author,
    MessageKind kind = MessageKind.direct,
    bool outgoing = false,
    Duration age = Duration.zero,
    int textType = 0,
  }) => Message(
    id: 1,
    radioKey: 'r',
    kind: kind,
    thread: on ?? thread,
    outgoing: outgoing,
    body: body,
    sentAt: now.subtract(age).millisecondsSinceEpoch ~/ 1000,
    storedAt: now.millisecondsSinceEpoch,
    status: MessageStatus.received,
    attempts: 0,
    textType: textType,
    senderName: sender,
    authorPrefix: author,
  );

  const ping = BotRule(id: 1, trigger: 'ping', reply: 'pong {name}');
  const on = BotSettings(enabled: true, rules: [ping]);

  String? ask(
    BotEngine e,
    Message m, {
    BotSettings s = on,
    bool blocked = false,
    DateTime? at,
    String? mark,
  }) {
    final t = at ?? now;
    final match = e.match(s, m, blocked: blocked, now: t, mark: mark);
    return match == null
        ? null
        : e.answer(
            match,
            senderName: 'Sam',
            now: t,
            facts: BotFacts(now: t, commands: s.answered),
          );
  }

  BotOutcome? held(BotEngine e, Message m, BotSettings s, {DateTime? at}) =>
      e.match(s, m, blocked: false, now: at ?? now)?.held;

  test('answers a match, ignoring case, and fills in the name', () {
    expect(ask(BotEngine(), message('PING?')), 'pong Sam');
    expect(ask(BotEngine(), message('hello')), isNull);
  });

  test('answers words written with letters that look the same', () {
    const bridge = BotSettings(
      enabled: true,
      rules: [BotRule(id: 1, trigger: 'Мост', reply: 'closed')],
    );
    for (final text in ['где мост?', withShortLetters('где мост?')]) {
      expect(ask(BotEngine(), message(text), s: bridge), 'closed');
    }
    expect(ask(BotEngine(), message('где река?'), s: bridge), isNull);
  });

  test('stays silent when off, blocked, outgoing, old or console', () {
    expect(
      ask(BotEngine(), message('ping'), s: const BotSettings(rules: [ping])),
      isNull,
    );
    expect(ask(BotEngine(), message('ping'), blocked: true), isNull);
    expect(ask(BotEngine(), message('ping', outgoing: true)), isNull);
    expect(
      ask(BotEngine(), message('ping', age: const Duration(minutes: 11))),
      isNull,
    );
    expect(ask(BotEngine(), message('ping', textType: 1)), isNull);
  });

  test('never answers SOS or check-in traffic, even if it matches', () {
    const any = BotSettings(
      enabled: true,
      rules: [BotRule(id: 2, trigger: '', reply: 'away')],
    );
    for (final text in [
      'SOS - I need help.',
      'sos (2) ping',
      'Check-in: OK.',
      'Missed check-in (due 07:05).',
    ]) {
      expect(ask(BotEngine(), message(text), s: any), isNull, reason: text);
    }
    expect(ask(BotEngine(), message('sossage'), s: any), 'away');
  });

  test('channels only when the rule allows, and away is direct only', () {
    final post = message('ping', on: 'c:1', kind: MessageKind.channel);
    expect(ask(BotEngine(), post), isNull);
    const open = BotSettings(
      enabled: true,
      rules: [BotRule(id: 3, trigger: 'ping', reply: 'pong', onChannels: true)],
    );
    expect(ask(BotEngine(), post, s: open), 'pong');
    const away = BotSettings(
      enabled: true,
      rules: [BotRule(id: 4, trigger: '', reply: 'away', onChannels: true)],
    );
    expect(ask(BotEngine(), post, s: away), isNull);
  });

  test('waits between repeats', () {
    final e = BotEngine();
    expect(ask(e, message('ping')), isNotNull);
    expect(
      ask(e, message('ping'), at: now.add(const Duration(seconds: 30))),
      isNull,
    );
    expect(
      ask(
        e,
        message('ping', age: const Duration(minutes: -2)),
        at: now.add(const Duration(minutes: 2)),
      ),
      isNotNull,
    );
  });

  test('stops at the hourly limit', () {
    final e = BotEngine();
    for (var i = 0; i < botHourlyLimit; i++) {
      final other = 'd:${i.toRadixString(16).padLeft(2, '0') * 32}';
      expect(ask(e, message('ping', on: other)), isNotNull);
    }
    expect(ask(e, message('ping', on: 'd:${'ff' * 32}')), isNull);
  });

  test('settings survive saving, and bad data turns it off', () {
    final back = BotSettings.fromJson(on.toJson());
    expect(back.enabled, isTrue);
    expect(back.rules.single.reply, 'pong {name}');
    expect(BotSettings.fromJson('nonsense').enabled, isFalse);
  });

  test('commands answer in direct chats, and only ticked channels', () {
    const on = BotSettings(
      enabled: true,
      commands: true,
      commandChannels: {
        'r': {2},
        'another radio': {1},
      },
    );
    expect(ask(BotEngine(), message('!moon'), s: on), contains('lit'));
    expect(
      ask(
        BotEngine(),
        message('!moon', on: 'c:1', kind: MessageKind.channel),
        s: on,
      ),
      isNull,
    );
    expect(
      ask(
        BotEngine(),
        message('!moon', on: 'c:2', kind: MessageKind.channel),
        s: on,
      ),
      contains('lit'),
    );
    const off = BotSettings(enabled: true);
    expect(ask(BotEngine(), message('!moon'), s: off), isNull);
  });

  test('commands keep to the cooldown and never answer SOS', () {
    const on = BotSettings(enabled: true, commands: true);
    final e = BotEngine();
    expect(ask(e, message('!ping'), s: on), isNotNull);
    expect(
      ask(e, message('!ping'), s: on, at: now.add(const Duration(seconds: 10))),
      isNull,
    );
    expect(ask(BotEngine(), message('!ping SOS'), s: on), isNull);
  });

  test('command settings survive saving', () {
    const s = BotSettings(
      enabled: true,
      commands: true,
      commandChannels: {
        'r': {3, 5},
      },
    );
    final back = BotSettings.fromJson(s.toJson());
    expect(back.commands, isTrue);
    expect(back.commandChannels, {
      'r': {3, 5},
    });
  });

  test('answers in a ticked slot only for the channel that was ticked', () {
    const s = BotSettings(
      enabled: true,
      commands: true,
      commandChannels: {
        'r': {2},
      },
      channelMarks: {'r:2': 'aaaa'},
    );
    final post = message('!moon', on: 'c:2', kind: MessageKind.channel);
    expect(ask(BotEngine(), post, s: s, mark: 'aaaa'), contains('lit'));
    expect(ask(BotEngine(), post, s: s, mark: 'bbbb'), isNull);
  });

  test('an unknown command is not for the rules or the away message', () {
    const s = BotSettings(
      enabled: true,
      commands: true,
      rules: [
        BotRule(id: 1, trigger: 'help me', reply: 'rule'),
        BotRule(id: 2, trigger: '', reply: 'away'),
      ],
    );
    expect(ask(BotEngine(), message('!nope help me'), s: s), isNull);
    expect(ask(BotEngine(), message(' !nope'), s: s), isNull);
    expect(ask(BotEngine(), message('hello'), s: s), 'away');
    // With commands off it is a message like any other.
    expect(
      ask(BotEngine(), message('!nope'), s: s.copyWith(commands: false)),
      'away',
    );
  });

  test('a command that is off gets no answer', () {
    const s = BotSettings(
      enabled: true,
      commands: true,
      answered: {BotCommand.dice},
    );
    expect(ask(BotEngine(), message('!dice'), s: s), startsWith('🎲'));
    expect(ask(BotEngine(), message('!moon'), s: s), isNull);
  });

  test('what was on before stays on, and nothing that tells more', () {
    final old = BotSettings.fromJson(
      '{"enabled":true,"rules":[],"commands":true}',
    );
    expect(old.answered, firstBotCommands);
    for (final s in [
      const BotSettings(),
      BotSettings.fromJson('{"enabled":true,"rules":[],"commands":false}'),
    ]) {
      expect(s.answered, usualBotCommands);
      for (final c in [
        BotCommand.sun,
        BotCommand.weather,
        BotCommand.where,
        BotCommand.distance,
      ]) {
        expect(s.answered, isNot(contains(c)));
      }
    }
  });

  test('tells where the person is to one person, never to a group', () {
    const s = BotSettings(
      enabled: true,
      commands: true,
      answered: {BotCommand.where, BotCommand.distance},
      commandChannels: {
        'r': {1},
      },
    );
    for (final c in ['!where', '!distance']) {
      expect(ask(BotEngine(), message(c), s: s), isNotNull);
      expect(
        ask(
          BotEngine(),
          message(c, on: 'c:1', kind: MessageKind.channel),
          s: s,
        ),
        isNull,
      );
      // A post in a room, which everyone there reads.
      expect(ask(BotEngine(), message(c, author: 'aabbccdd'), s: s), isNull);
    }
  });

  test('only the people picked may ask', () {
    final s = BotSettings(
      enabled: true,
      commands: true,
      people: [(key: 'ab' * 32, name: 'Sam')],
      commandChannels: const {
        'r': {1},
      },
    );
    expect(ask(BotEngine(), message('!moon'), s: s), isNotNull);
    final other = message('!moon', on: 'd:${'cd' * 32}');
    expect(ask(BotEngine(), other, s: s), isNull);
    expect(held(BotEngine(), other, s), BotOutcome.notAllowed);
    Message post(String name) =>
        message('!moon', on: 'c:1', kind: MessageKind.channel, sender: name);
    expect(ask(BotEngine(), post('Sam'), s: s), isNotNull);
    expect(ask(BotEngine(), post('Kim'), s: s), isNull);
  });

  test('the own limits only make it quieter', () {
    const s = BotSettings(
      enabled: true,
      rules: [ping],
      perHour: 2,
      directWait: Duration(minutes: 15),
    );
    final e = BotEngine();
    expect(ask(e, message('ping'), s: s), isNotNull);
    final later = now.add(const Duration(minutes: 9));
    expect(held(e, message('ping'), s, at: later), BotOutcome.tooSoon);
    expect(ask(e, message('ping', on: 'd:${'cd' * 32}'), s: s), isNotNull);
    expect(held(e, message('ping', on: 'd:${'ef' * 32}'), s), BotOutcome.limit);
    // Numbers from a changed file can't lift the app's own limit.
    final loose = BotSettings.fromJson(
      '{"enabled":true,"rules":[],"perHour":9999,"directWait":-5}',
    );
    expect(loose.perHour, botHourlyLimit);
    expect(loose.directWait, Duration.zero);
  });

  test('a rule can be off, want the whole message, or one sender', () {
    BotSettings only(BotRule r) => BotSettings(enabled: true, rules: [r]);
    expect(
      ask(BotEngine(), message('ping'), s: only(ping.switched(on: false))),
      isNull,
    );
    const whole = BotRule(id: 1, trigger: 'ping', reply: 'pong', whole: true);
    expect(ask(BotEngine(), message(' PING '), s: only(whole)), 'pong');
    expect(ask(BotEngine(), message('ping me'), s: only(whole)), isNull);
    final sam = BotRule(
      id: 1,
      trigger: 'ping',
      reply: 'pong',
      onChannels: true,
      from: (key: 'ab' * 32, name: 'Sam'),
    );
    expect(ask(BotEngine(), message('ping'), s: only(sam)), 'pong');
    expect(
      ask(BotEngine(), message('ping', on: 'd:${'cd' * 32}'), s: only(sam)),
      isNull,
    );
    Message post(String name) =>
        message('ping', on: 'c:1', kind: MessageKind.channel, sender: name);
    expect(ask(BotEngine(), post('Sam'), s: only(sam)), 'pong');
    expect(ask(BotEngine(), post('Kim'), s: only(sam)), isNull);
  });

  test('the first rule that fits answers', () {
    const s = BotSettings(
      enabled: true,
      rules: [
        BotRule(id: 1, trigger: 'hut', reply: 'first'),
        BotRule(id: 2, trigger: '', reply: 'away'),
      ],
    );
    expect(ask(BotEngine(), message('the hut?'), s: s), 'first');
    expect(ask(BotEngine(), message('hello'), s: s), 'away');
  });

  test('everything new survives saving', () {
    final s = BotSettings(
      enabled: true,
      rules: [
        BotRule(
          id: 1,
          trigger: 'a',
          reply: 'b',
          on: false,
          whole: true,
          from: (key: 'ab' * 32, name: 'Sam'),
        ),
      ],
      answered: const {BotCommand.where},
      channelMarks: const {'r:1': 'aaaa'},
      people: [(key: 'cd' * 32, name: 'Kim')],
      about: 'us',
      checkIn: 'ok',
      ownLanguage: true,
      perHour: 5,
      directWait: const Duration(minutes: 5),
      channelWait: const Duration(hours: 1),
    );
    expect(BotSettings.fromJson(s.toJson()).toJson(), s.toJson());
    final back = BotSettings.fromJson(s.toJson());
    expect(back.rules.single.from!.name, 'Sam');
    expect(back.rules.single.on, isFalse);
    expect(back.answered, {BotCommand.where});
  });

  test('the list of answers is short, whatever comes in', () async {
    final db = MeshDatabase.inMemory();
    final store = MeshStore(db);
    for (var i = 0; i < maxBotLog + 5; i++) {
      await addBotLog(store, (
        at: now,
        who: 'x' * 500,
        what: '$i',
        outcome: BotOutcome.sent,
      ));
    }
    final log = decodeBotLog(await store.setting(botLogSetting));
    expect(log, hasLength(maxBotLog));
    expect(log.first.what, '${maxBotLog + 4}');
    expect(log.first.who, hasLength(40));
    expect(decodeBotLog('{"x":1}'), isEmpty);
    await db.close();
  });
}
