import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/buzzer.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/offscreen_app.dart';

void main() {
  test('reads what the radio says', () {
    expect(parseBuzzer('> on'), isTrue);
    expect(parseBuzzer('OFF\n'), isFalse);
    expect(parseBuzzer('??: buzzer'), isNull);
    expect(buzzerTaken('OK'), isTrue);
    expect(buzzerTaken('> OK - buzzer on'), isTrue);
    expect(buzzerTaken('okay not really'), isFalse);
    expect(buzzerTaken('Error'), isFalse);
  });

  Future<(OffscreenApp, List<String>)> open(
    String Function(String command) answer, {
    int versionCode = 14,
  }) async {
    final asked = <String>[];
    final app = await OffscreenApp.open(
      prepare: (app) {
        final usual = (app..radio.versionCode = versionCode).link.onSend!;
        app.link.onSend = (frame) {
          if (frame[0] != CommandCode.runCliCommand) return usual(frame);
          final text = utf8.decode(frame.sublist(1));
          asked.add(text);
          return [
            [ResponseCode.cliReply, ...utf8.encode(answer(text))],
          ];
        };
      },
    );
    return (app, asked);
  }

  test('moves only when the radio took it', () async {
    var take = true;
    final (app, asked) = await open(
      (c) => c.startsWith('get') ? '> off' : (take ? 'OK' : 'Error'),
    );
    expect(await app.container.read(buzzerProvider.future), isFalse);
    final buzzer = app.container.read(buzzerProvider.notifier);
    expect(await buzzer.set(on: true), isTrue);
    expect(app.container.read(buzzerProvider).value, isTrue);
    take = false;
    expect(await buzzer.set(on: false), isFalse);
    expect(app.container.read(buzzerProvider).value, isTrue);
    expect(asked, ['get buzzer', 'set buzzer on', 'set buzzer off']);
    await app.close();
  });

  test('older firmware is never asked', () async {
    final (app, asked) = await open((_) => '> on', versionCode: 13);
    expect(await app.container.read(buzzerProvider.future), isNull);
    expect(asked, isEmpty);
    await app.close();
  });

  test('a radio without one shows no switch', () async {
    final (app, _) = await open((_) => '??: buzzer');
    expect(await app.container.read(buzzerProvider.future), isNull);
    await app.close();
  });
}
