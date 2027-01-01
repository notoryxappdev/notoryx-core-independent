// The device's own voice: a stop, or something newer to say, always wins
// over what is still starting.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/read_aloud.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_tts');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<String> spoken;

  /// Holds up the next call of a method until it is completed.
  late Map<String, Completer<void>> held;
  late bool speaksOn;

  setUp(() {
    spoken = [];
    held = {};
    speaksOn = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'speak') {
        final args = call.arguments;
        spoken.add(args is Map ? args['text'] as String : args as String);
        if (speaksOn) await Completer<void>().future;
      }
      await held.remove(call.method)?.future;
      return 1;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('says it, and is done when that ends', () async {
    final voice = DeviceVoice();
    await voice.say('one');
    await voice.say('two');
    expect(spoken, ['one', 'two']);
  });

  for (final step in ['stop', 'awaitSpeakCompletion']) {
    test('a stop while it is starting ($step) is not lost', () async {
      final voice = DeviceVoice();
      final slow = held[step] = Completer<void>();
      final saying = voice.say('private');
      await pumpEventQueue();
      await voice.stop();
      slow.complete();
      await saying;
      expect(spoken, isEmpty);
      await voice.say('after');
      expect(spoken, ['after']);
    });

    test('of two started at once ($step) only the newer is said', () async {
      final voice = DeviceVoice();
      final slow = held[step] = Completer<void>();
      final older = voice.say('older');
      await pumpEventQueue();
      final newer = voice.say('newer');
      await pumpEventQueue();
      slow.complete();
      await Future.wait([older, newer]);
      expect(spoken, ['newer']);
    });
  }

  test('a stop ends what is being said', () async {
    speaksOn = true;
    final voice = DeviceVoice();
    final saying = voice.say('long');
    await pumpEventQueue();
    expect(spoken, ['long']);
    await voice.stop();
    await saying;
  });

  test('tries to set up again after that failed', () async {
    final voice = DeviceVoice();
    final setUp = held['awaitSpeakCompletion'] = Completer<void>();
    final failed = expectLater(voice.say('one'), throwsA(anything));
    await pumpEventQueue();
    setUp.completeError(PlatformException(code: 'not yet'));
    await failed;
    await voice.say('two');
    expect(spoken, ['two']);
  });
}
