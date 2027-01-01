/// Reading new messages aloud by themselves, while the app is in front.
///
/// Speech comes on top of alerts and never in their place. It goes by the
/// same rules, one message after another. A call for help goes before
/// everything else, and nothing is said under the cover or a closed lock.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/protocol/colour_photo.dart';
import '../radio/radio.dart' show TextType;
import 'app_lock.dart';
import 'calls_for_help.dart';
import 'chat_translation.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'demo.dart';
import 'gifs.dart';
import 'language.dart';
import 'link_preview.dart';
import 'message_standing.dart';
import 'notifications.dart';
import 'place_post.dart';
import 'radios.dart';
import 'reactions.dart';
import 'read_aloud.dart';
import 'safety.dart';
import 'shared_items.dart';
import 'short_letters.dart';

const readNewSetting = 'read_new_aloud';

/// Which new messages are read aloud.
enum ReadNew {
  never(''),
  direct('direct'),
  all('all');

  const ReadNew(this.id);

  /// What it is saved as. Never change one.
  final String id;

  static ReadNew _of(String? saved) =>
      values.firstWhere((r) => r.id == saved, orElse: () => never);
}

final readNewProvider = StreamProvider<ReadNew>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(readNewSetting)
      .map((s) => ReadNew._of(s[''])),
);

Future<void> setReadNew(MeshStore store, ReadNew which) =>
    which == ReadNew.never
    ? store.removeSetting(readNewSetting)
    : store.saveSetting(readNewSetting, which.id);

/// The most of a new message that is read, in characters.
const readNewLength = 300;

final _mention = RegExp(r'@\[([^\]]{1,32})\]');
final _sos = RegExp(r'\bSOS\b', caseSensitive: false);

/// What was [written] as it is said: links and positions by what they are, names without
/// their brackets, and SOS as its letters.
String spokenBody(String written, AppLocalizations l10n) {
  final help = helpInPlace(written);
  if (help != null) {
    written = help;
  } else if (parsePlacePost(written) case final place?) {
    return place.label.isEmpty || place.tracked
        ? l10n.clangSaidPosition
        : l10n.gmapSaidPlace(spokenBody(place.label, l10n));
  }
  final body = withFullLetters(written);
  final text = StringBuffer();
  var from = 0;
  for (final (:start, :link) in webLinks(body)) {
    text
      ..write(body.substring(from, start))
      ..write(l10n.clangSaidLink);
    from = start + link.length;
  }
  text.write(body.substring(from));
  return withoutPositions(
        withoutMeshLinks('$text', l10n.clangSaidLink),
        l10n.clangSaidPosition,
      )
      .replaceAllMapped(_mention, (m) => m[1]!)
      .replaceAll(_sos, 'S O S')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// [text] with at most [readNewLength] characters.
String _short(String text) {
  final all = text.characters;
  return all.length <= readNewLength ? text : '${all.take(readNewLength)}';
}

/// What to say for the new [message] in the chat called [chat], or null for
/// what makes no sense out loud: reactions, GIFs and photos.
String? spokenMessage(Message message, String chat, AppLocalizations l10n) {
  final body = message.body;
  if (parseReaction(body) != null ||
      gifIdIn(body) != null ||
      anyPhotoIdIn(body) != null) {
    return null;
  }
  final said = _short(spokenBody(body, l10n));
  if (said.isEmpty) return null;
  final place = chat.replaceFirst(RegExp('^#'), '');
  return switch (message.senderName) {
    final sender? when sender.trim().isNotEmpty => l10n.clangSaysIn(
      sender,
      place,
      said,
    ),
    _ => l10n.senderSays(place, said),
  };
}

/// How long a call for help waits to be read, so the sound of its alert is
/// heard first.
final callPauseProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 2),
);

/// Reads messages out one after another. True while something is read.
final readingAloudProvider = NotifierProvider<ReadingAloud, bool>(
  ReadingAloud.new,
);

class ReadingAloud extends Notifier<bool> {
  /// The most that waits its turn. What comes on top isn't read.
  static const most = 3;

  final _waiting = <({String text, bool call})>[];

  /// Raised to end what is being read.
  int _run = 0;

  /// Whether that is a call for help.
  bool _onCall = false;
  Timer? _look;

  @override
  bool build() {
    ref.listen(coverModeProvider, (_, up) {
      if (up) unawaited(stop());
    });
    ref.listen(appLockProvider.select((l) => l.locked), (_, locked) {
      if (locked) unawaited(stop());
    });
    ref.listen(demoProvider, (_, demo) {
      if (demo != null) unawaited(stop());
    });
    final left = AppLifecycleListener(onHide: () => unawaited(stop()));
    ref.onDispose(() {
      left.dispose();
      _look?.cancel();
      _run++;
      if (_said) unawaited(_voice.stop().catchError((Object _) {}));
    });
    return false;
  }

  /// Whether anything was said yet, so that a voice nobody used isn't
  /// started only to be stopped.
  bool _said = false;
  late final Voice _voice = ref.read(voiceProvider);

  /// Whether new messages may be read out at all right now.
  bool get _allowed {
    final lock = ref.read(appLockProvider);
    return ref.read(foregroundCheckProvider)() &&
        lock.loaded &&
        !lock.locked &&
        !ref.read(coverModeProvider) &&
        !ref.read(demoModeProvider) &&
        ref.read(demoProvider) == null;
  }

  /// Whether only calls for help may be read: this person is calling for
  /// help, or their check-in is due and the phone reminds them.
  bool get _onlyCalls {
    final now = ref.read(safetyClockProvider)();
    if (ref.read(callingForHelpProvider).isOn(now)) return true;
    final safety = ref.read(safetyProvider).value;
    return safety != null &&
        (safety.sosActive || (safety.due?.isBefore(now) ?? false));
  }

  /// Reads [text] once it's its turn. A [call] for help ends anything else
  /// and what waited.
  void add(String text, {bool call = false}) {
    if (!_allowed) return;
    if (call) {
      _waiting.removeWhere((w) => !w.call);
    } else if (_onlyCalls) {
      return;
    }
    if (_waiting.length >= most) return;
    _waiting.add((text: text, call: call));
    if (!state || (call && !_onCall)) unawaited(_readAll());
  }

  Future<void> _readAll() async {
    final run = ++_run;
    state = true;
    // Calling for help doesn't wait for the end of a sentence.
    _look?.cancel();
    _look = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!_onCall && _onlyCalls) unawaited(stop());
    });
    try {
      while (_waiting.isNotEmpty) {
        final next = _waiting.removeAt(0);
        if (!_allowed || (!next.call && _onlyCalls)) continue;
        _onCall = next.call;
        if (next.call) {
          if (_said) await _voice.stop();
          await Future<void>.delayed(ref.read(callPauseProvider));
          if (run != _run) return;
        }
        _said = true;
        await _voice.say(next.text);
        if (run != _run) return;
      }
    } on Object catch (e) {
      if (run != _run) return;
      _waiting.clear();
      ref.read(connectionLogProvider).add('read aloud: $e');
    }
    _done();
  }

  void _done() {
    _look?.cancel();
    _onCall = false;
    state = false;
  }

  /// Reads [text] now, because the person asked. What waited isn't read any
  /// more. Throws when this device can't.
  Future<void> now(String text) async {
    _waiting.clear();
    final run = ++_run;
    _look?.cancel();
    _onCall = false;
    state = true;
    _said = true;
    try {
      await _voice.say(text);
    } finally {
      if (run == _run) {
        // What came in the meantime has its turn.
        if (_waiting.isEmpty) {
          _done();
        } else {
          unawaited(_readAll());
        }
      }
    }
  }

  /// Ends what is being read, and what waits with it.
  Future<void> stop() async {
    _waiting.clear();
    _run++;
    if (state) _done();
    // Whatever this thinks is going on, a voice that was ever asked to speak
    // may still be at it.
    if (!_said) return;
    try {
      await _voice.stop();
    } on Object {
      // Nothing to stop then.
    }
  }
}

/// Posts read already: two radios can hear the same one. Apart from what
/// alerts remember, so neither holds the other back.
final _readPostsProvider = Provider<Set<String>>((ref) => {});

/// Reads the new [message], heard by a radio called [myName], when the
/// person wants that.
final newMessageReaderProvider =
    Provider<Future<void> Function(Message message, {required String myName})>(
      (ref) => (message, {required myName}) async {
        try {
          final store = ref.read(storeProvider);
          final which = ReadNew._of(await store.setting(readNewSetting));
          final isChannel = message.kind == MessageKind.channel;
          if (which == ReadNew.never ||
              (which == ReadNew.direct && isChannel) ||
              message.outgoing ||
              message.textType == TextType.cliData.value) {
            return;
          }
          final how = await standingOf(
            store,
            message,
            names: ref.read(ownRadioNamesProvider(myName)),
          );
          if (how == null || how.quiet) return;
          final chat = await chatLinkFor(
            store,
            message.radioKey,
            message.thread,
          );
          if (!ref.mounted) return;
          final call = isCallForHelp(message.body);
          // A call for help doesn't wait for a translation.
          final translated = call
              ? null
              : await translationToRead(ref, message);
          if (!ref.mounted) return;
          final text = spokenMessage(
            translated == null ? message : message.copyWith(body: translated),
            chat.title,
            ref.read(appL10nProvider),
          );
          if (text == null) return;
          if (isChannel) {
            final secret = (await store.channels(message.radioKey))
                .where((c) => 'c:${c.slot}' == message.thread)
                .firstOrNull
                ?.secret;
            if (!ref.mounted) return;
            final read = ref.read(_readPostsProvider);
            if (!read.add(
              [
                secret?.join(','),
                message.sentAt,
                message.senderName,
                message.body,
              ].join('|'),
            )) {
              return;
            }
            if (read.length > 200) read.remove(read.first);
          }
          ref.read(readingAloudProvider.notifier).add(text, call: call);
        } on Object catch (e) {
          if (ref.mounted) {
            ref.read(connectionLogProvider).add('read aloud: $e');
          }
        }
      },
    );
