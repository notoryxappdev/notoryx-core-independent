/// Translating messages as they come, and what the person writes before it
/// is sent. All of it happens on this device, with languages it already
/// has: nothing here downloads one.
///
/// The original is never changed. Calls for help and check-ins are read by
/// their own words before anything here sees them, and the person's own are
/// never translated.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/protocol/colour_photo.dart';
import '../radio/radio.dart' show TextType;
import 'calls_for_help.dart';
import 'chat_mark.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'gifs.dart';
import 'kept_text.dart';
import 'language.dart';
import 'place_post.dart';
import 'reactions.dart';
import 'short_letters.dart';
import 'team_tracking.dart' show parseTeamPost;
import 'text_folding.dart';
import 'translate.dart';

const translationSetting = 'translation';

/// Languages by their own names: the app's, and others often met.
const languageNames = <String, String>{
  ...appLanguages,
  'ar': 'العربية',
  'be': 'Беларуская',
  'ca': 'Català',
  'cs': 'Čeština',
  'da': 'Dansk',
  'el': 'Ελληνικά',
  'et': 'Eesti',
  'fi': 'Suomi',
  'he': 'עברית',
  'hi': 'हिन्दी',
  'hr': 'Hrvatski',
  'id': 'Bahasa Indonesia',
  'lt': 'Lietuvių',
  'lv': 'Latviešu',
  'mk': 'Македонски',
  'no': 'Norsk',
  'ro': 'Română',
  'th': 'ไทย',
  'tr': 'Türkçe',
  'vi': 'Tiếng Việt',
};

String languageName(String code) => languageNames[code] ?? code.toUpperCase();

/// The most chats remembered with a choice of their own.
const _mostChats = 200;

@immutable
final class TranslationSetup {
  const TranslationSetup({
    this.reads = false,
    this.readIn,
    this.notIn = const [],
    this.writes = false,
    this.writeIn = const {},
    this.declined = const [],
  });

  factory TranslationSetup._from(String? raw) {
    try {
      final j = jsonDecode(raw ?? '{}') as Map<String, Object?>;
      return TranslationSetup(
        reads: j['reads'] == true,
        readIn: j['readIn'] as String?,
        notIn: [...?(j['notIn'] as List?)?.cast<String>()],
        writes: j['writes'] == true,
        writeIn: {...?(j['writeIn'] as Map?)?.cast<String, String>()},
        declined: [...?(j['declined'] as List?)?.cast<String>()],
      );
    } on Object {
      return const TranslationSetup();
    }
  }

  /// Whether messages are translated as they come.
  final bool reads;

  /// The language to read them in; null for the app's.
  final String? readIn;

  /// Chats, by their mark, whose messages aren't.
  final List<String> notIn;

  /// Whether translating is offered at the message box.
  final bool writes;

  /// The language last written in, by the chat's mark.
  final Map<String, String> writeIn;

  /// Languages the person didn't want to download.
  final List<String> declined;

  String? _toJson() {
    final j = {
      if (reads) 'reads': true,
      'readIn': ?readIn,
      if (notIn.isNotEmpty) 'notIn': notIn,
      if (writes) 'writes': true,
      if (writeIn.isNotEmpty) 'writeIn': writeIn,
      if (declined.isNotEmpty) 'declined': declined,
    };
    return j.isEmpty ? null : jsonEncode(j);
  }

  TranslationSetup _with({
    bool? reads,
    String? Function()? readIn,
    List<String>? notIn,
    bool? writes,
    Map<String, String>? writeIn,
    List<String>? declined,
  }) => TranslationSetup(
    reads: reads ?? this.reads,
    readIn: readIn == null ? this.readIn : readIn(),
    notIn: notIn ?? this.notIn,
    writes: writes ?? this.writes,
    writeIn: writeIn ?? this.writeIn,
    declined: declined ?? this.declined,
  );
}

Future<TranslationSetup> readTranslationSetup(MeshStore store) async =>
    TranslationSetup._from(await store.setting(translationSetting));

final translationSetupProvider = StreamProvider<TranslationSetup>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(translationSetting)
      .map((s) => TranslationSetup._from(s[''])),
);

/// Changes what the person chose about translation.
final class TranslationChoices {
  TranslationChoices(this._store);

  final MeshStore _store;

  Future<void> _change(TranslationSetup Function(TranslationSetup now) to) =>
      _store.changeSetting(
        translationSetting,
        (raw) => to(TranslationSetup._from(raw))._toJson(),
      );

  static List<T> _newest<T>(List<T> all) =>
      all.length <= _mostChats ? all : all.sublist(all.length - _mostChats);

  /// Turning it on also asks again about languages declined before.
  Future<void> setReads({required bool on}) =>
      _change((s) => s._with(reads: on, declined: on ? const [] : null));

  Future<void> setReadIn(String? code) =>
      _change((s) => s._with(readIn: () => code));

  Future<void> setReadsIn(String mark, {required bool on}) => _change(
    (s) => s._with(
      notIn: _newest([
        for (final m in s.notIn)
          if (m != mark) m,
        if (!on) mark,
      ]),
    ),
  );

  Future<void> setWrites({required bool on}) =>
      _change((s) => s._with(writes: on));

  Future<void> setWriteIn(String mark, String code) => _change((s) {
    final all = {...s.writeIn}..remove(mark);
    all[mark] = code;
    return s._with(writeIn: Map.fromEntries(_newest([...all.entries])));
  });

  Future<void> decline(String code) =>
      _change((s) => s._with(declined: {...s.declined, code}.toList()));
}

final translationChoicesProvider = Provider<TranslationChoices>(
  (ref) => TranslationChoices(ref.watch(storeProvider)),
);

/// The language messages are read in.
final readingLanguageProvider = Provider<String>(
  (ref) =>
      ref.watch(translationSetupProvider).value?.readIn ??
      ref.watch(appL10nProvider).localeName.split('_').first,
);

final _letter = RegExp(r'\p{L}', unicode: true);
final _word = RegExp(r'\p{L}+', unicode: true);

/// Scripts that put no spaces between words.
final _unspaced = RegExp(
  r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}]',
  unicode: true,
);
final _number = RegExp(r'\d+(?:[.,:]\d+)*');

/// Whether [body] is something other than words: a reaction, GIF, photo,
/// shared place, team position or bot command.
bool _isNoText(String body) =>
    parseReaction(body) != null ||
    gifIdIn(body) != null ||
    anyPhotoIdIn(body) != null ||
    parseTeamPost(body) != null ||
    parsePlacePost(body) != null ||
    body.trimLeft().startsWith('!');

String _words(String text) => [
  for (final p in partsOf(text))
    if (!p.kept) p.text,
].join(' ');

/// The part of a message reading [body] that is worth translating: without
/// the name it answers. Null when there's too little to tell its language.
String? worthTranslating(String body) {
  if (_isNoText(body)) return null;
  final text = (parseReply(body)?.text ?? body).trim();
  final words = _words(text);
  if (_unspaced.allMatches(words).length >= 6) return text;
  return _word.allMatches(words).length >= 4 &&
          _letter.allMatches(words).length >= 12
      ? text
      : null;
}

/// Whether the person's own [text] can be translated before it's sent.
/// Never a call for help or a check-in: others read those by their words.
bool canTranslateOwn(String text) =>
    !_isNoText(text) &&
    !isSafetyText(text) &&
    _letter.allMatches(_words(text)).length >= 2;

/// [text] translated, with mentions, links, channel names, positions and
/// numbers as they were.
Future<String> translateKeeping(
  MessageTranslator translator,
  String text, {
  required String from,
  required String to,
}) async {
  Future<String> plain(String part) async {
    if (!_letter.hasMatch(part)) return part;
    final words = part.trim();
    final at = part.indexOf(words);
    final result = await translator.translate(words, from: from, to: to);
    return part.substring(0, at) +
        result.trim() +
        part.substring(at + words.length);
  }

  List<String> numbers(String s) =>
      [for (final m in _number.allMatches(s)) m[0]!]..sort();

  final out = StringBuffer();
  for (final part in partsOf(text)) {
    if (part.kept) {
      out.write(part.text);
      continue;
    }
    final whole = await plain(part.text);
    if (listEquals(numbers(whole), numbers(part.text))) {
      out.write(whole);
      continue;
    }
    // It wrote a number another way, such as a time. Going around the
    // numbers reads less well, but keeps them.
    var at = 0;
    for (final m in _number.allMatches(part.text)) {
      out
        ..write(await plain(part.text.substring(at, m.start)))
        ..write(m[0]);
      at = m.end;
    }
    out.write(await plain(part.text.substring(at)));
  }
  return out.toString();
}

/// What came of translating a message.
sealed class TranslationResult {
  const TranslationResult();
}

final class Translated extends TranslationResult {
  const Translated(this.from, this.text);

  final String from;
  final String text;
}

/// It needs languages this device doesn't have yet.
final class NeedsDownload extends TranslationResult {
  const NeedsDownload(this.from, this.codes);

  final String from;
  final List<String> codes;
}

final class _Job {
  _Job(this.text, this.to, this.order);

  final String text;
  final String to;
  final int order;
  final done = Completer<TranslationResult?>();
}

/// Translates incoming messages one at a time, the newest first. Remembers
/// what it made while the app runs.
final class TranslationDesk {
  TranslationDesk(this._translator);

  final MessageTranslator _translator;
  final _known = <(String, String), Translated?>{};
  final _jobs = <_Job>[];
  bool _busy = false;
  int _forgot = 0;

  static const _most = 400;

  /// How long one message may take, so none holds up the others.
  static const _patience = Duration(seconds: 20);

  /// Translates [text]; null when there's nothing to show. A higher [order]
  /// goes first. [onWait] gets a way to take it back while it waits.
  FutureOr<TranslationResult?> ask(
    String text, {
    required String to,
    required int order,
    void Function(void Function() cancel)? onWait,
  }) {
    if (_known.containsKey((text, to))) return _known[(text, to)];
    final job = _Job(text, to, order);
    _jobs.add(job);
    onWait?.call(() {
      if (_jobs.remove(job)) job.done.complete(null);
    });
    unawaited(_work());
    return job.done.future;
  }

  Future<void> _work() async {
    if (_busy) return;
    _busy = true;
    // What is built together asks together.
    await Future<void>.delayed(Duration.zero);
    while (_jobs.isNotEmpty) {
      final job = _jobs.reduce((a, b) => b.order > a.order ? b : a);
      _jobs.remove(job);
      final forgot = _forgot;
      TranslationResult? result;
      try {
        // Two messages can say the same.
        result = _known.containsKey((job.text, job.to))
            ? _known[(job.text, job.to)]
            : await _translate(job.text, job.to).timeout(_patience);
        if (forgot != _forgot) {
          result = null;
        } else if (result is! NeedsDownload) {
          _known[(job.text, job.to)] = result as Translated?;
          if (_known.length > _most) _known.remove(_known.keys.first);
        }
      } on Object {
        result = null; // the original is there
      }
      job.done.complete(result);
    }
    _busy = false;
  }

  Future<TranslationResult?> _translate(String written, String to) async {
    // As it was before letters were swapped to make room.
    final text = withFullLetters(written);
    final from = await _translator.detect(_words(text));
    if (from == null) return null;
    switch (await planTranslation(_translator, from: from, to: to)) {
      case AlreadyInLanguage() || Unsupported():
        return null;
      case NeedsModels(:final codes):
        return NeedsDownload(from, codes);
      case Ready():
        final result = await translateKeeping(
          _translator,
          text,
          from: from,
          to: to,
        );
        return result.trim().isEmpty || foldText(result) == foldText(text)
            ? null
            : Translated(from, result);
    }
  }

  /// Drops everything, also what is being worked on.
  void forget() {
    _forgot++;
    _known.clear();
    for (final job in _jobs) {
      job.done.complete(null);
    }
    _jobs.clear();
  }
}

/// Null where this device can't translate.
final translationDeskProvider = Provider<TranslationDesk?>((ref) {
  final translator = ref.watch(translatorProvider);
  if (translator == null) return null;
  final desk = TranslationDesk(translator);
  ref.listen(coverModeProvider, (_, up) {
    if (up) desk.forget();
  });
  ref.onDispose(desk.forget);
  return desk;
});

/// Whether messages in the chat with [mark] are translated as they come.
bool _readsIn(TranslationSetup setup, String? mark) =>
    setup.reads && mark != null && !setup.notIn.contains(mark);

final translatesChatProvider = Provider.family<bool, String?>(
  (ref, mark) =>
      ref.watch(translatorProvider) != null &&
      !ref.watch(coverModeProvider) &&
      _readsIn(
        ref.watch(translationSetupProvider).value ?? const TranslationSetup(),
        mark,
      ),
);

/// Languages the messages of a chat need that this device doesn't have: the
/// codes to download, by the chat's mark and the language they are in.
typedef MissingLanguage = ({String chat, String from});

final missingLanguagesProvider =
    NotifierProvider<MissingLanguages, Map<MissingLanguage, List<String>>>(
      MissingLanguages.new,
    );

class MissingLanguages extends Notifier<Map<MissingLanguage, List<String>>> {
  @override
  Map<MissingLanguage, List<String>> build() {
    // What is missing is for reading in one language.
    ref.watch(readingLanguageProvider);
    return const {};
  }

  void add(String chat, NeedsDownload needs) {
    final key = (chat: chat, from: needs.from);
    if (!state.containsKey(key)) state = {...state, key: needs.codes};
  }

  /// Something was downloaded: whoever still misses one says so again.
  void lookAgain() => state = const {};
}

/// Raised when a language was downloaded, so that messages on screen are
/// tried again.
final languagesFetchedProvider = NotifierProvider<LanguagesFetched, int>(
  LanguagesFetched.new,
);

class LanguagesFetched extends Notifier<int> {
  @override
  int build() => 0;

  void add() {
    ref.read(missingLanguagesProvider.notifier).lookAgain();
    state++;
  }
}

/// The translation of a message on screen, worked out while it is there.
final shownTranslationProvider = FutureProvider.autoDispose
    .family<TranslationResult?, ({int id, String text})>((ref, ask) {
      if (ref.watch(coverModeProvider)) return null;
      ref.watch(languagesFetchedProvider);
      final desk = ref.watch(translationDeskProvider);
      if (desk == null) return null;
      return desk.ask(
        ask.text,
        to: ref.watch(readingLanguageProvider),
        order: ask.id,
        onWait: ref.onDispose,
      );
    });

/// The translation to read aloud for a new [message], or null to read it as
/// it is. Doesn't wait long.
Future<String?> translationToRead(Ref ref, Message message) async {
  final desk = ref.read(translationDeskProvider);
  if (desk == null || message.textType == TextType.cliData.value) return null;
  final store = ref.read(storeProvider);
  final setup = await readTranslationSetup(store);
  if (!setup.reads) return null;
  final mark = await chatMark(store, message.radioKey, message.thread);
  final text = worthTranslating(message.body);
  if (!_readsIn(setup, mark) || text == null || !ref.mounted) return null;
  final result = await Future.value(
    desk.ask(
      text,
      to: setup.readIn ?? ref.read(appL10nProvider).localeName.split('_').first,
      order: message.id,
    ),
  ).timeout(const Duration(seconds: 4), onTimeout: () => null);
  return result is Translated ? result.text : null;
}
