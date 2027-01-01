/// Hiding channel posts you don't want: ones someone keeps repeating, ones
/// that match your own rules, and ones like those you marked as spam.
///
/// Nothing is deleted. A hidden post keeps the reason with it, so chats can
/// say how many are hidden and why, and any of them can be shown again. An
/// SOS is never hidden, and only your own rules can hide a post that
/// mentions you.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/protocol/colour_photo.dart';
import 'blocking.dart';
import 'bots.dart' show isSafetyTraffic;
import 'connection.dart';
import 'cover_mode.dart';
import 'internet_posts.dart' show channelMark;
import 'shared_items.dart';
import 'spam_crowd.dart';
import 'spam_filter.dart';
import 'text_folding.dart';

/// Where a rule looks.
enum RuleField { text, sender, either }

/// How much of it has to match.
enum RuleMatch { contains, word, exact }

/// Anywhere but in the middle of a word.
const _wordEdge =
    r'(?:(?<![\p{L}\p{N}\p{Mn}\p{Mc}])|(?![\p{L}\p{N}\p{Mn}\p{Mc}]))';

/// One of the person's own rules.
final class FilterRule {
  FilterRule({
    required this.id,
    required this.words,
    this.field = RuleField.text,
    this.match = RuleMatch.contains,
    this.on = true,
  });

  final int id;
  final String words;
  final RuleField field;
  final RuleMatch match;
  final bool on;

  FilterRule copyWith({
    String? words,
    RuleField? field,
    RuleMatch? match,
    bool? on,
  }) => FilterRule(
    id: id,
    words: words ?? this.words,
    field: field ?? this.field,
    match: match ?? this.match,
    on: on ?? this.on,
  );

  late final _wanted = foldText(words);
  late final _wholeWord = RegExp(
    '$_wordEdge${RegExp.escape(_wanted)}$_wordEdge',
    unicode: true,
  );

  /// Whether there is nothing to look for, so it never matches.
  bool get isEmpty => _wanted.isEmpty;

  /// Whether a post from [sender] saying [text] matches, on or off.
  bool matches({required String text, String? sender}) =>
      _matches(_Folded(text, sender));

  bool _matches(_Folded post) => switch (field) {
    RuleField.text => _isIn(post.text),
    RuleField.sender => _isIn(post.sender),
    RuleField.either => _isIn(post.text) || _isIn(post.sender),
  };

  bool _isIn(String folded) =>
      !isEmpty &&
      switch (match) {
        RuleMatch.contains => folded.contains(_wanted),
        RuleMatch.word => _wholeWord.hasMatch(folded),
        RuleMatch.exact => folded == _wanted,
      };

  Map<String, Object?> toJson() => {
    'id': id,
    'words': words,
    'field': field.name,
    'match': match.name,
    'on': on,
  };

  static FilterRule? fromJson(Object? json) => switch (json) {
    {'id': final int id, 'words': final String words} => FilterRule(
      id: id,
      words: words,
      field:
          RuleField.values.asNameMap()[(json as Map)['field']] ??
          RuleField.text,
      match: RuleMatch.values.asNameMap()[json['match']] ?? RuleMatch.contains,
      on: json['on'] != false,
    ),
    _ => null,
  };
}

/// A post's words, folded once however many rules look at them.
class _Folded {
  _Folded(this._text, this._sender);

  final String _text;
  final String? _sender;

  late final text = foldText(_text);
  late final sender = foldText(_sender ?? '');
}

/// Why a post is hidden.
enum HiddenKind {
  /// The same person kept posting it.
  repeat,

  /// One of the person's rules.
  rule,

  /// They marked this very post as spam.
  marked,

  /// It's close to one they marked.
  alike,

  /// Several names posted the same.
  crowd,

  /// It has one character many times in a row.
  run,
}

typedef HiddenReason = ({HiddenKind kind, String? words});

/// What a message's `hiddenBy` says, or null when it's shown.
HiddenReason? hiddenReason(Message m) {
  final raw = m.hiddenBy;
  if (raw == null || raw.isEmpty) return null;
  final colon = raw.indexOf(':');
  final name = colon < 0 ? raw : raw.substring(0, colon);
  return (
    kind: HiddenKind.values.asNameMap()[name] ?? HiddenKind.alike,
    words: colon < 0 ? null : raw.substring(colon + 1),
  );
}

/// The `hiddenBy` of a post the person said to show.
const _keepShown = '';

/// What the person decided about a post themself, which filters leave alone.
final _decided = {_keepShown, HiddenKind.marked.name};

/// Whether [m] may be hidden at all: only channel posts from other people,
/// and never a call for help.
bool canHide(Message m) =>
    !m.outgoing && m.kind == MessageKind.channel && !neverHidden(m.body);

/// The spam and other posts the person has pointed out.
const _examplesKept = 200;

/// How alike two posts have to be, from 0 to 1.
const _alikeFrom = 0.6;

final _letter = RegExp(r'\p{L}', unicode: true);
final _number = RegExp(r'\p{N}+', unicode: true);

/// Whether nearly the same as [text] is something else altogether: a
/// position, a link, a photo, a number or an emoji.
bool _onlyLikeItself(String text) =>
    !_letter.hasMatch(text) ||
    text.contains('meshcore://') ||
    sharedPosition(text) != null ||
    anyPhotoIdIn(text) != null;

/// Three letters at a time, with every number the same, so the usual small
/// changes to a copied text don't matter.
Set<String> _shingles(String text) {
  if (_onlyLikeItself(text)) return {foldText(text)};
  final flat = foldedWords(text).join(' ').replaceAll(_number, '#');
  if (flat.length < 12) return {flat};
  return {for (var i = 0; i + 3 <= flat.length; i++) flat.substring(i, i + 3)};
}

double _likeness(Set<String> a, Set<String> b) {
  final (small, large) = a.length < b.length ? (a, b) : (b, a);
  // Can't reach the mark however much they share.
  if (2 * small.length < _alikeFrom * (small.length + large.length)) return 0;
  return 2 * small.where(large.contains).length / (a.length + b.length);
}

/// How alike two posts are, from 0 to 1.
double likeness(String a, String b) => _likeness(_shingles(a), _shingles(b));

/// Every filter setting, ready to use on posts.
final class FilterSetup {
  FilterSetup({
    this.repeats = false,
    this.rules = const [],
    this.spam = const [],
    this.fine = const [],
    this.copies = spamCopiesShown,
    this.crowds = false,
    this.runs = false,
    this.unfiltered = const {},
  });

  /// Hide what someone keeps repeating.
  final bool repeats;
  final List<FilterRule> rules;

  /// Posts marked as spam, and ones said not to be, newest last.
  final List<String> spam;
  final List<String> fine;

  /// How many copies of a repeated post stay visible.
  final int copies;

  /// Hide the same sentence from several names.
  final bool crowds;

  /// Hide a post with one character many times in a row.
  final bool runs;

  /// The channels where nothing is hidden, by [channelMark].
  final Set<String> unfiltered;

  late final _spam = [for (final s in spam) _shingles(s)];
  late final _fine = [for (final s in fine) _shingles(s)];

  bool get hidesNothing =>
      !repeats && !crowds && !runs && spam.isEmpty && !rules.any((r) => r.on);

  /// Why to hide [m], or null to show it. [isRepeat] says whether its
  /// sender already posted the same often enough, [isCrowd] whether enough
  /// other names did. [channel] is the [channelMark] of its channel.
  String? verdict(
    Message m, {
    String? myName,
    bool isRepeat = false,
    bool isCrowd = false,
    String? channel,
  }) {
    if (!canHide(m)) return null;
    return verdictOn(
      m.body,
      sender: m.senderName,
      myName: myName,
      isRepeat: isRepeat,
      isCrowd: isCrowd,
      channel: channel,
    );
  }

  /// The same for a channel post from someone else that isn't a stored
  /// message, by its [body] and [sender].
  String? verdictOn(
    String body, {
    String? sender,
    String? myName,
    bool isRepeat = false,
    bool isCrowd = false,
    String? channel,
  }) {
    if (neverHidden(body) || unfiltered.contains(channel)) return null;
    final post = _Folded(body, sender);
    for (final rule in rules) {
      if (rule.on && rule._matches(post)) {
        return '${HiddenKind.rule.name}:${rule.words}';
      }
    }
    if (mentions(body, myName)) return null;
    if (repeats && isRepeat) return HiddenKind.repeat.name;
    if (crowds && isCrowd) return HiddenKind.crowd.name;
    if (runs && hasLongRun(body)) return HiddenKind.run.name;
    // Everyone's check-ins read the same.
    if (_spam.isEmpty || isSafetyTraffic(body)) return null;
    final it = _shingles(body);
    double best(List<Set<String>> examples) =>
        examples.fold(0, (top, e) => math.max(top, _likeness(it, e)));
    final asSpam = best(_spam);
    return asSpam >= _alikeFrom && asSpam > best(_fine)
        ? HiddenKind.alike.name
        : null;
  }

  /// Why to hide each of [posts], for those whose reason changes. What the
  /// person decided about a post stays. [seen] and [crowd] know the posts
  /// before these, and [channels] the [channelMark] of each chat.
  Future<Map<int, String?>> changes(
    List<Message> posts,
    RepeatFinder seen, {
    CrowdFinder? crowd,
    Map<String, String> channels = const {},
  }) async {
    final changed = <int, String?>{};
    await _inSlices(posts, (m) {
      final isRepeat = repeats && seen.isRepeat(m);
      final isCrowd = crowds && (crowd?.isCrowd(m) ?? false);
      if (_decided.contains(m.hiddenBy)) return;
      final reason = verdict(
        m,
        myName: seen.myName,
        isRepeat: isRepeat,
        isCrowd: isCrowd,
        channel: channels[m.thread],
      );
      if (reason != m.hiddenBy) changed[m.id] = reason;
    });
    return changed;
  }
}

/// Runs [work] on each of [items], pausing often enough for the screen to
/// keep moving.
Future<void> _inSlices<T>(Iterable<T> items, void Function(T item) work) async {
  final busy = Stopwatch()..start();
  for (final item in items) {
    work(item);
    if (busy.elapsedMilliseconds < 8) continue;
    await Future<void>.delayed(Duration.zero);
    busy.reset();
  }
}

/// What a rule would have done: how many of [total] posts it hides, and the
/// newest three of those.
typedef RuleTrial = ({int hidden, int total, List<Message> examples});

/// Posts to try a rule on while it's being written.
class PostsToTry {
  PostsToTry(Iterable<Message> newestFirst)
    : _posts = [
        for (final m in newestFirst)
          (message: m, folded: _Folded(m.body, m.senderName)),
      ];

  final List<({Message message, _Folded folded})> _posts;

  /// Tries [rule], on or off, without hiding anything.
  Future<RuleTrial> tryOut(FilterRule rule) async {
    var hidden = 0;
    final examples = <Message>[];
    await _inSlices(_posts, (post) {
      final m = post.message;
      if (!rule._matches(post.folded)) return;
      if (m.hiddenBy == _keepShown || !canHide(m)) return;
      hidden++;
      if (examples.length < 3) examples.add(m);
    });
    return (hidden: hidden, total: _posts.length, examples: examples);
  }
}

const filterRulesSetting = 'filter_rules';
const filterExamplesSetting = 'filter_examples';

/// How many copies stay, the other signs of spam, and the channels left
/// alone, in one entry.
const filterMoreSetting = 'filter_more';

/// How many channels can be left alone.
const _unfilteredKept = 200;

/// The setup stored posts were last gone through with.
const _appliedSetting = 'filters_applied';

final messageFiltersProvider = Provider<MessageFilters>(
  (ref) => MessageFilters(ref.watch(storeProvider)),
);

/// The filter settings as they change.
final filterSetupProvider = StreamProvider<FilterSetup>(
  (ref) => ref.watch(messageFiltersProvider).watchSetup(),
);

/// How many hidden posts are listed at most, the newest ones.
const hiddenPostsListed = 500;

/// What the filters hid, newest first.
final hiddenPostsProvider = StreamProvider.family<List<Message>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const [],
    () => ref
        .watch(storeProvider)
        .watchHidden(radioKey, limit: hiddenPostsListed),
  ),
);

/// What they hid in one chat, newest first.
final hiddenInChatProvider =
    StreamProvider.family<List<Message>, ({String radioKey, String thread})>(
      (ref, chat) => ref
          .watch(storeProvider)
          .watchHidden(
            chat.radioKey,
            thread: chat.thread,
            limit: hiddenPostsListed,
          ),
    );

/// Goes through stored posts again whenever a filter changes, which also
/// covers a restored backup.
final filterKeeperProvider = Provider<void>((ref) {
  final filters = ref.watch(messageFiltersProvider);
  final log = ref.read(connectionLogProvider);
  final sub = filters.watchSetup().listen((_) async {
    try {
      await filters.reapply();
    } on Object catch (e) {
      log.add('message filters: $e');
    }
  });
  ref.onDispose(sub.cancel);
});

/// Runs jobs one after another. One that fails doesn't stop the next.
class _InTurn {
  Future<void> _last = Future.value();

  Future<void> run(Future<void> Function() job) {
    final done = _last.then((_) => job());
    _last = done.then((_) {}, onError: (_) {});
    return done;
  }
}

/// The filter settings as they are stored.
typedef _Stored = ({
  String? repeats,
  String? rules,
  String? examples,
  String? more,
});

/// How many stored posts are gone through at once.
const _atOnce = 500;

/// How many posts a rule is tried on.
const _triedOn = 2000;

/// The person's filters, and applying them.
class MessageFilters {
  MessageFilters(this._store);

  final MeshStore _store;
  final _edits = _InTurn();
  final _runs = _InTurn();

  /// The last settings read, so they aren't worked out again for every post.
  ({_Stored from, FilterSetup setup})? _latest;

  FilterSetup _read(_Stored from) {
    final latest = _latest;
    if (latest != null && latest.from == from) return latest.setup;
    Object? decode(String? raw) {
      try {
        return raw == null ? null : jsonDecode(raw);
      } on FormatException {
        return null;
      }
    }

    List<String> texts(Object? list) => [
      for (final t in list is List ? list : const [])
        if (t is String) t,
    ];
    final said = decode(from.examples);
    final list = decode(from.rules);
    final more = switch (decode(from.more)) {
      final Map<String, Object?> m => m,
      _ => const <String, Object?>{},
    };
    final setup = FilterSetup(
      repeats: from.repeats == '1',
      rules: [
        for (final r in list is List ? list : const []) ?FilterRule.fromJson(r),
      ],
      spam: texts(said is Map ? said['spam'] : null),
      fine: texts(said is Map ? said['fine'] : null),
      copies: switch (more['copies']) {
        final int n when spamCopyChoices.contains(n) => n,
        _ => spamCopiesShown,
      },
      crowds: more['crowds'] == true,
      runs: more['runs'] == true,
      unfiltered: texts(more['unfiltered']).toSet(),
    );
    _latest = (from: from, setup: setup);
    return setup;
  }

  Future<FilterSetup> setup() async => _read((
    repeats: await _store.setting(spamFilterSetting),
    rules: await _store.setting(filterRulesSetting),
    examples: await _store.setting(filterExamplesSetting),
    more: await _store.setting(filterMoreSetting),
  ));

  Stream<FilterSetup> watchSetup() => _store
      .watchSettingsWithPrefix('')
      .map(
        (s) => (
          (
            repeats: s[spamFilterSetting],
            rules: s[filterRulesSetting],
            examples: s[filterExamplesSetting],
            more: s[filterMoreSetting],
          ),
          // Says when posts came in that were never gone through.
          s[_appliedSetting],
        ),
      )
      .distinct()
      .map((s) => _read(s.$1));

  /// Why to hide [m], which is already stored, or null to show it.
  Future<String?> judge(Message m) async {
    if (!canHide(m)) return null;
    final setup = await this.setup();
    if (setup.hidesNothing) return null;
    final myName = (await _store.radio(m.radioKey))?.name;
    final channel = (await _marks(m.radioKey))[m.thread];
    if (setup.unfiltered.contains(channel)) return null;
    final lately = !setup.repeats && !setup.crowds
        ? const <Message>[]
        : await _store.channelPosts(
            radioKey: m.radioKey,
            thread: m.thread,
            since: DateTime.fromMillisecondsSinceEpoch(m.storedAt)
                .subtract(spamWindow),
          );
    return setup.verdict(
      m,
      myName: myName,
      isRepeat:
          setup.repeats &&
          spamRepeats(
            lately,
            myName: myName,
            copies: setup.copies,
          ).contains(m.id),
      isCrowd: setup.crowds && _inCrowd(lately, m, myName),
      channel: channel,
    );
  }

  static bool _inCrowd(List<Message> lately, Message m, String? myName) {
    final crowd = CrowdFinder(myName: myName);
    var found = false;
    for (final post in lately) {
      final isCrowd = crowd.isCrowd(post);
      if (post.id == m.id) found = isCrowd;
    }
    return found;
  }

  /// Which channel is in each of the chats of a radio now.
  Future<Map<String, String>> _marks(String radioKey) async => {
    for (final c in await _store.channels(radioKey))
      Threads.channel(c.slot): channelMark(c.secret),
  };

  /// Changes one part of [filterMoreSetting]. Null, false and an empty list
  /// remove it.
  Future<void> _saveMore(String name, Object? Function(Object? now) change) =>
      _edits.run(
        () => _store.changeSetting(filterMoreSetting, (raw) {
          Map<String, Object?> more;
          try {
            more = {...jsonDecode(raw ?? '{}') as Map<String, Object?>};
          } on Object {
            more = {};
          }
          final next = change(more[name]);
          if (next == null || next == false || next is List && next.isEmpty) {
            more.remove(name);
          } else {
            more[name] = next;
          }
          return more.isEmpty ? null : jsonEncode(more);
        }),
      );

  /// Sets how many copies of a repeated post stay visible.
  Future<void> setCopies(int copies) =>
      _saveMore('copies', (_) => copies == spamCopiesShown ? null : copies);

  /// Hides the same sentence from several names, or doesn't.
  Future<void> setCrowds({required bool on}) => _saveMore('crowds', (_) => on);

  /// Hides posts with one character many times in a row, or doesn't.
  Future<void> setRuns({required bool on}) => _saveMore('runs', (_) => on);

  /// Filters the channel with this [secret], or leaves all its posts
  /// visible. What the person decided about a post themself stays.
  Future<void> setFiltered(List<int> secret, {required bool on}) {
    final mark = channelMark(secret);
    return _saveMore('unfiltered', (now) {
      final others = [
        for (final m in now is List ? now : const [])
          if (m is String && m != mark) m,
      ];
      final kept = [...others, if (!on) mark];
      return kept.sublist(math.max(0, kept.length - _unfilteredKept));
    });
  }

  /// Goes through every stored post, unless nothing changed since the last
  /// time.
  Future<void> reapply() => _runs.run(() async {
    final setup = await this.setup();
    final mark = jsonEncode([
      setup.repeats,
      setup.rules,
      setup.spam,
      setup.fine,
      // Left out while none is in use, so an update alone doesn't have
      // every stored post gone through again.
      if (setup.copies != spamCopiesShown ||
          setup.crowds ||
          setup.runs ||
          setup.unfiltered.isNotEmpty) ...[
        setup.copies,
        setup.crowds,
        setup.runs,
        [...setup.unfiltered]..sort(),
      ],
    ]);
    final before = await _store.setting(_appliedSetting);
    if (before == mark || (before == null && setup.hidesNothing)) return;
    for (final radio in await _store.watchRadios().first) {
      final seen = RepeatFinder(myName: radio.name, copies: setup.copies);
      final crowd = CrowdFinder(myName: radio.name);
      final channels = await _marks(radio.publicKey);
      var posts = const <Message>[];
      do {
        posts = await _store.channelPosts(
          radioKey: radio.publicKey,
          after: posts.lastOrNull?.id,
          limit: _atOnce,
        );
        final changed = await setup.changes(
          posts,
          seen,
          crowd: crowd,
          channels: channels,
        );
        if (changed.isNotEmpty) {
          // The person may have decided about one meanwhile.
          await _store.setHiddenBy(changed, keep: _decided);
        }
      } while (posts.length == _atOnce);
    }
    await _store.saveSetting(_appliedSetting, mark);
  });

  /// Has every stored post gone through again, for when some came in
  /// without being judged.
  Future<void> judgeAgain() => _store.removeSetting(_appliedSetting);

  Future<void> _saveRules(Iterable<FilterRule> rules) => rules.isEmpty
      ? _store.removeSetting(filterRulesSetting)
      : _store.saveSetting(filterRulesSetting, jsonEncode([...rules]));

  /// Adds [rule], or replaces the one with its id. Rules stay in the order
  /// they were made.
  Future<void> saveRule(FilterRule rule) => _edits.run(() async {
    final others = (await setup()).rules.where((r) => r.id != rule.id);
    await _saveRules([...others, rule]..sort((a, b) => a.id.compareTo(b.id)));
  });

  Future<void> removeRule(int id) => _edits.run(
    () async => _saveRules((await setup()).rules.where((r) => r.id != id)),
  );

  /// The newest posts from people who aren't blocked, on any radio.
  /// Those in channels that aren't filtered are left out.
  Future<PostsToTry> postsToTry() async {
    final posts = await _store.newestChannelPosts(_triedOn);
    final unfiltered = (await setup()).unfiltered;
    if (unfiltered.isEmpty) return PostsToTry(posts);
    final marks = {
      for (final key in {for (final m in posts) m.radioKey})
        key: await _marks(key),
    };
    return PostsToTry(
      posts.where((m) => !unfiltered.contains(marks[m.radioKey]?[m.thread])),
    );
  }

  Future<void> _saveExamples({
    required Iterable<String> spam,
    required Iterable<String> fine,
  }) {
    List<String> newest(Iterable<String> list) =>
        list.skip(math.max(0, list.length - _examplesKept)).toList();
    return _store.saveSetting(
      filterExamplesSetting,
      jsonEncode({'spam': newest(spam), 'fine': newest(fine)}),
    );
  }

  /// Hides [m], and from now on posts like it. Does nothing to one that
  /// [canHide] protects.
  Future<void> markSpam(Message m) async {
    if (!canHide(m)) return;
    await _edits.run(() async {
      final now = await setup();
      await _store.setHiddenBy({m.id: HiddenKind.marked.name});
      await _saveExamples(
        spam: [...now.spam.where((t) => t != m.body), m.body],
        fine: now.fine.where((t) => t != m.body),
      );
    });
    await reapply();
  }

  /// Shows [m] whatever the filters say. When it was hidden as spam, posts
  /// like it are shown from now on too.
  Future<void> show(Message m) async {
    final kind = hiddenReason(m)?.kind;
    final asSpam = kind == HiddenKind.marked || kind == HiddenKind.alike;
    await _edits.run(() async {
      await _store.setHiddenBy({m.id: _keepShown});
      if (!asSpam) return;
      final now = await setup();
      await _saveExamples(
        // One that only looks like it stays marked.
        spam: kind == HiddenKind.marked
            ? now.spam.where((t) => t != m.body)
            : now.spam,
        fine: [...now.fine.where((t) => t != m.body), m.body],
      );
    });
    if (asSpam) await reapply();
  }

  /// Takes back [show] for [m], which still says why it was hidden.
  Future<void> hideAgain(Message m) async {
    final kind = hiddenReason(m)?.kind;
    if (kind == HiddenKind.marked) return markSpam(m);
    await _edits.run(() async {
      if (kind == HiddenKind.alike) {
        final now = await setup();
        await _saveExamples(
          spam: now.spam,
          fine: now.fine.where((t) => t != m.body),
        );
      }
      // The filters may have changed since.
      await _store.setHiddenBy({m.id: await judge(m)});
    });
    await reapply();
  }

  /// Forgets every post marked as spam or not, and shows them again.
  Future<void> forgetMarked() async {
    await _edits.run(() async {
      await _store.clearHiddenBy(HiddenKind.marked.name);
      await _store.removeSetting(filterExamplesSetting);
    });
    await reapply();
  }
}
