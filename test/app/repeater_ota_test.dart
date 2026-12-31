import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/repeater_command_line.dart';
import 'package:notoryx_core/app/repeater_ota.dart';

import '../support/fake_repeater.dart';

void main() {
  test('boards waiting for firmware are known by their name', () {
    expect(looksLikeUpdateMode('AdaDFU'), isTrue);
    expect(looksLikeUpdateMode('Ridge Relay OTA'), isTrue);
    expect(looksLikeUpdateMode('board_dfu'), isTrue);
    expect(looksLikeUpdateMode('Ridge Relay'), isFalse);
    expect(looksLikeUpdateMode(''), isFalse);
  });

  group('sending the command', () {
    test('an OK answer means it started', () async {
      final repeater = FakeRepeater()..answers['start ota'] = 'OK - going';
      final line = repeater.line();
      addTearDown(line.dispose);
      final start = await startRepeaterOta(line);
      expect(start.outcome, OtaStartOutcome.started);
      expect(start.reply, 'OK - going');
      expect(repeater.commands, ['start ota']);
    });

    test('any other answer is a refusal, with what it said', () async {
      final repeater = FakeRepeater();
      final line = repeater.line();
      addTearDown(line.dispose);
      final start = await startRepeaterOta(line);
      expect(start.outcome, OtaStartOutcome.refused);
      expect(start.reply, 'Unknown command');
    });

    test('silence is told apart, and the command goes out once', () async {
      final repeater = FakeRepeater()..silent.add('start ota');
      final line = repeater.line(wait: const Duration(milliseconds: 20));
      addTearDown(line.dispose);
      final start = await startRepeaterOta(line);
      expect(start.outcome, OtaStartOutcome.noReply);
      expect(repeater.commands, ['start ota']);
    });

    test('a radio that cannot send', () async {
      final line = RepeaterCommandLine(
        send: (_) async => throw StateError('gone'),
        replies: const Stream.empty(),
        wait: () => const Duration(milliseconds: 20),
      );
      addTearDown(line.dispose);
      expect((await startRepeaterOta(line)).outcome, OtaStartOutcome.notSent);
    });
  });
}
