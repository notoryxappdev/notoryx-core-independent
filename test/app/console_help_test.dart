import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/console_help.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/repeater_settings.dart';
import 'package:notoryx_core/app/risky_commands.dart';
import 'package:notoryx_core/app/secret_commands.dart';
import 'package:notoryx_core/data/data.dart';

const _secrets = {
  'password hunter2': 'password',
  '4F|password hunter2': '4F|password',
  'set guest.password let me in': 'set guest.password',
  'SET  Prv.Key 00ff00ff': 'SET  Prv.Key',
  'set wifi.pwd hunter2': 'set wifi.pwd',
  'set wifi.password hunter2': 'set wifi.password',
  'set bridge.secret hunter2': 'set bridge.secret',
  'password now: hunter2': 'password now:',
  '4F|password now: hunter2': '4F|password now:',
  'login hunter2': 'login',
};

Message _line(int id, String body, {bool out = false, int at = 0}) => Message(
  id: id,
  radioKey: 'r',
  thread: 'd:x',
  kind: MessageKind.direct,
  body: body,
  outgoing: out,
  sentAt: at,
  storedAt: at * 1000,
  status: MessageStatus.sent,
  attempts: 1,
  textType: 1,
);

void main() {
  test('a password or key is left out, wherever it is', () {
    for (final MapEntry(key: command, value: rest) in _secrets.entries) {
      expect(hasSecret(command), isTrue, reason: command);
      expect(withoutSecret(command), '$rest ••••••', reason: command);
    }
    for (final fine in [
      'ver',
      'set name Ridge Relay',
      'get guest.password',
      'get public.key',
      'set path.hash.mode 1',
      'setperm 4f2a91c0 1',
      'password',
      '',
    ]) {
      expect(hasSecret(fine), isFalse, reason: fine);
      expect(withoutSecret(fine), fine);
    }
  });

  group('the history', () {
    late ProviderContainer container;
    setUp(() => container = ProviderContainer());
    tearDown(() => container.dispose());
    List<String> of(ConsoleKind kind) =>
        container.read(consoleHistoryProvider(kind));
    void add(String command) => container
        .read(consoleHistoryProvider(ConsoleKind.repeater).notifier)
        .add(command);

    test('keeps the last fifty of each kind, and never a secret', () {
      _secrets.keys.forEach(add);
      expect(of(ConsoleKind.repeater), isEmpty);
      for (var i = 0; i < 60; i++) {
        add('get $i');
      }
      add('get 30');
      expect(of(ConsoleKind.repeater), hasLength(maxConsoleHistory));
      expect(of(ConsoleKind.repeater).last, 'get 30');
      expect(of(ConsoleKind.repeater).first, 'get 10');
      expect(of(ConsoleKind.radio), isEmpty);
    });

    test('is empty behind the cover', () {
      add('ver');
      container.read(coverModeProvider.notifier).raise();
      expect(of(ConsoleKind.repeater), isEmpty);
    });
  });

  test('a late answer is put to its command', () {
    final lines = consoleLines([
      _line(1, '01|ver', out: true, at: 100),
      _line(2, '02|clock', out: true, at: 110),
      _line(3, '02|12:00', at: 112),
      _line(4, '01|v1.14', at: 300),
    ]);
    expect(lines[2].text, '12:00');
    expect((lines[2].answers, lines[2].late), (null, false));
    expect(lines[3].text, 'v1.14');
    expect((lines[3].answers, lines[3].late), ('ver', true));
  });

  test('without tags it is the first still open, unless given up on', () {
    final quick = consoleLines([
      _line(1, 'ver', out: true, at: 100),
      _line(2, 'clock', out: true, at: 101),
      _line(3, 'v1.14', at: 103),
      _line(4, '12:00', at: 104),
    ]);
    expect((quick[2].answers, quick[2].late), ('ver', false));
    expect(quick[3].answers, 'clock');
    final late = consoleLines([
      _line(1, 'password hunter2', out: true, at: 100),
      _line(2, 'password now: hunter2', at: 400),
    ]);
    expect(late[0].text, 'password ••••••');
    expect(late[1].text, 'password now: ••••••');
    expect((late[1].answers, late[1].late), ('password ••••••', true));
  });

  test('the answer to a question for a secret is left out', () {
    for (final asks in [
      'get guest.password',
      '4F|get prv.key',
      'GET  bridge.secret',
      'get wifi.pwd',
    ]) {
      expect(readsSecret(asks), isTrue, reason: asks);
    }
    for (final fine in ['get public.key', 'get name', 'get', 'set prv.key x']) {
      expect(readsSecret(fine), isFalse, reason: fine);
    }
    final tagged = consoleLines([
      _line(1, '01|get guest.password', out: true, at: 100),
      _line(2, '02|ver', out: true, at: 101),
      _line(3, '02|v1.14', at: 103),
      _line(4, '01|> hunter2', at: 104),
      _line(5, '01|> hunter2', at: 105),
    ]);
    expect(
      [for (final l in tagged) l.text],
      ['get guest.password', 'ver', 'v1.14', '> ••••••', '> ••••••'],
    );
    // Without a tag it could be either, so the first answer is left out.
    final plain = consoleLines([
      _line(1, 'get prv.key', out: true, at: 100),
      _line(2, '00ff00ff', at: 900),
      _line(3, 'ver', out: true, at: 901),
      _line(4, 'v1.14', at: 902),
    ]);
    expect([for (final l in plain) l.text].skip(1), ['••••••', 'ver', 'v1.14']);
  });

  test('an answer to an earlier question does not end the wait for a '
      'secret', () {
    final lines = consoleLines([
      _line(1, 'ver', out: true, at: 100),
      _line(2, '01|clock', out: true, at: 101),
      _line(3, 'get prv.key', out: true, at: 102),
      _line(4, 'board', out: true, at: 103),
      _line(5, 'v1.14', at: 104),
      _line(6, '12:00', at: 105),
      _line(7, '00ff00ff', at: 106),
      _line(8, 'Tower', at: 107),
    ]);
    expect(
      [for (final l in lines.skip(4)) l.text],
      ['••••••', '••••••', '••••••', 'Tower'],
    );
  });

  test('a secret that never came does not hide answers for ever', () {
    final limit = openCommandLimit.inSeconds;
    List<String> answers(int at) => [
      for (final l in consoleLines([
        _line(1, 'get prv.key', out: true, at: 100),
        _line(2, 'ver', out: true, at: at),
        _line(3, 'v1.14', at: at + 1),
        _line(4, 'board', out: true, at: at + 2),
        _line(5, 'Tower', at: at + 3),
      ]))
        if (!l.outgoing) l.text,
    ];
    expect(answers(100 + limit - 10), ['••••••', 'Tower']);
    expect(answers(100 + limit + 10), ['v1.14', 'Tower']);
  });

  test('the list has each command once, and asks before the risky ones', () {
    for (final kind in ConsoleKind.values) {
      final all = [for (final c in knownCommands(kind)) c.command];
      expect(all.toSet(), hasLength(all.length));
      for (final command in quickCommands(kind)) {
        expect(all, contains(command));
        expect(isDestructiveCommand(command), isFalse);
      }
    }
    final repeater = knownCommands(ConsoleKind.repeater);
    for (final setting in RepeaterSetting.values) {
      expect(repeater.where((c) => c.setting == setting), isNotEmpty);
    }
    for (final c in repeater.where((c) => c.group == CommandGroup.care)) {
      expect(isDestructiveCommand(c.command), isTrue, reason: c.command);
    }
  });
}
