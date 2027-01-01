import 'dart:async';

import 'package:notoryx_core/app/read_aloud.dart';

/// Remembers what was [said]. With [holds] it goes on speaking until it is
/// told to [finish], as a real voice does for a while.
final class FakeVoice implements Voice {
  FakeVoice([List<String>? said]) : said = said ?? [];

  final List<String> said;
  bool holds = false;
  bool fails = false;
  bool present = true;
  int stops = 0;
  Completer<void>? _saying;

  bool get speaking => _saying != null;

  void finish() {
    _saying?.complete();
    _saying = null;
  }

  @override
  Future<void> say(String text) async {
    finish();
    if (fails) throw StateError('no voice');
    said.add(text);
    if (!holds) return;
    await (_saying = Completer<void>()).future;
  }

  @override
  Future<void> stop() async {
    stops++;
    finish();
  }

  @override
  Future<bool> canSpeak() async => present;
}
