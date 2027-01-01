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

  /// Done once the voice is set up. Null before that, and when it failed.
  Future<void>? _ready;

  /// Raised by everything said and every stop, so that what is still
  /// starting then never speaks.
  int _turn = 0;

  /// Done when what is being said now ends.
  Completer<void>? _saying;

  @override
  Future<void> say(String text) async {
    final turn = ++_turn;
    await _hush();
    if (turn != _turn) return;
    try {
      await (_ready ??= _prepare());
    } on Object {
      _ready = null;
      rethrow;
    }
    if (turn != _turn) return;
    final saying = _saying = Completer<void>();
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
      onTimeout: () async {
        if (turn == _turn) await _hush();
      },
    );
  }

  Future<void> _prepare() async {
    await _tts.awaitSpeakCompletion(true);
    // Where speaking fails later on, only this tells.
    _tts.setErrorHandler((message) {
      final now = _saying;
      if (now != null && !now.isCompleted) {
        now.completeError(StateError('$message'));
      }
    });
  }

  @override
  Future<void> stop() {
    _turn++;
    return _hush();
  }

  /// Ends what is being said, without a say in what comes next.
  Future<void> _hush() async {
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
