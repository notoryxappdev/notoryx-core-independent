/// Speaking a message with the device's own text-to-speech. Nothing leaves
/// the device.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../l10n/l10n.dart';

/// Says things out loud. The app uses [DeviceVoice]; tests swap in a fake.
abstract interface class Voice {
  /// Says [text] in place of anything still being said, and waits until it
  /// has been said or was stopped.
  Future<void> say(String text);

  Future<void> stop();

  /// Whether there is a voice to speak with.
  Future<bool> canSpeak();
}

/// What to read for a message from [sender].
String readAloudText(
  String sender,
  String body, {
  required bool mine,
  AppLocalizations? l10n,
}) => mine
    ? l10n?.youSaid(body) ?? 'You said: $body'
    : l10n?.senderSays(sender, body) ?? '$sender says: $body';

/// The voice this device came with.
final class DeviceVoice implements Voice {
  final _tts = FlutterTts();
  bool _ready = false;

  /// Done when what is being said now ends.
  Completer<void>? _saying;

  @override
  Future<void> say(String text) async {
    await stop();
    final saying = _saying = Completer<void>();
    if (!_ready) {
      _ready = true;
      await _tts.awaitSpeakCompletion(true);
      // Where speaking fails later on, only this tells.
      _tts.setErrorHandler((message) {
        final now = _saying;
        if (now != null && !now.isCompleted) {
          now.completeError(StateError('$message'));
        }
      });
    }
    // Stopped, or told to say something else, in the meantime.
    if (saying.isCompleted) return;
    unawaited(
      _tts
          .speak(text, focus: true)
          .then(
            (_) {
              if (!saying.isCompleted) saying.complete();
            },
            onError: (Object e, StackTrace s) {
              if (!saying.isCompleted) saying.completeError(e, s);
            },
          ),
    );
    // A voice that never says it is done must not hold up the rest.
    await saying.future.timeout(
      Duration(seconds: 15 + text.length ~/ 4),
      onTimeout: stop,
    );
  }

  @override
  Future<void> stop() async {
    final saying = _saying;
    _saying = null;
    if (saying != null && !saying.isCompleted) saying.complete();
    await _tts.stop();
  }

  @override
  Future<bool> canSpeak() async {
    try {
      final languages = await _tts.getLanguages;
      return languages is Iterable && languages.isNotEmpty;
    } on Object {
      return false;
    }
  }
}

final voiceProvider = Provider<Voice>((ref) => DeviceVoice());

/// Whether this device has a voice, for the settings to say so.
final hasVoiceProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.watch(voiceProvider).canSpeak(),
);
