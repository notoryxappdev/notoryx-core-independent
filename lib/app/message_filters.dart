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
import 'blocking.dart';
import 'connection.dart';
import 'spam_filter.dart';
import 'text_folding.dart';

/// Where a rule looks.
enum RuleField { text, sender, either }

/// How much of it has to match.
enum RuleMatch { contains, word, exact }

/// One of the person's own rules.
final class FilterRule {
  const FilterRule({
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

  FilterRule copyWith({bool? on}) => FilterRule(
    id: id,
    words: words,
    field: field,
    match: match,
    on: on ?? this.on,
  );

  /// Whether a post from [sender] saying [text] matches, on or off.
  bool matches({required String text, String? sender}) {
    final wanted = foldText(words);
    if (wanted.isEmpty) return false;
    return switch (field) {
      RuleField.text => _finds(wanted, text),
      RuleField.sender => _finds(wanted, sender ?? ''),
      RuleField.either => _finds(wanted, text) || _finds(wanted, sender ?? ''),
    };
  }

  bool _finds(String wanted, String within) {
    final folded = foldText(within);
    return switch (match) {
      RuleMatch.contains => folded.contains(wanted),
      RuleMatch.exact => folded == wanted,
      RuleMatch.word => RegExp(
        '(?<![\\p{L}\\p{N}])${RegExp.escape(wanted)}(?![\\p{L}\\p{N}])',
        unicode: true,
      ).hasMatch(folded),
    };
  }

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

/// The spam and other posts the person has pointed out.
const _examplesKept = 200;

/// How alike two posts have to be, from 0 to 1.
const _alikeFrom = 0.6;

/// Three letters at a time, with every number the same, so the usual small
/// changes to a copied text don't matter.
Set<String> _shingles(String text) {
  final flat = foldedWords(text)
      .join(' ')
      .replaceAll(RegExp(r'\p{N}+', unicode: true), '#');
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
  });

  /// Hide what someone keeps repeating.
  final bool repeats;
  final List<FilterRule> rules;

  /// Posts marked as spam, and ones said not to be, newest last.
  final List<String> spam;
  final List<String> fine;

  late final _spam = [for (final s in spam) _shingles(s)];
  late final _fine = [for (final s in fine) _shingles(s)];

  bool get hidesNothing => !repeats && spam.isEmpty && !rules.any((r) => r.on);

  /// Why to hide [m], or null to show it. [isRepeat] says whether its
  /// sender already posted the same often enough.
  String? verdict(Message m, {String? myName, bool isRepeat = false}) {
    if (m.outgoing || m.kind != MessageKind.channel || mentionsSos(m.body)) {
      return null;
    }
    for (final rule in rules) {
      if (rule.on && rule.matches(text: m.body, sender: m.senderName)) {
        return '${HiddenKind.rule.name}:${rule.words}';
      }
    }
    if (mentions(m.body, myName)) return null;
    if (repeats && isRepeat) return HiddenKind.repeat.name;
    if (_spam.isEmpty) return null;
    final it = _shingles(m.body);
    double best(List<Set<String>> examples) =>
        examples.fold(0, (top, e) => math.max(top, _likeness(it, e)));
    final asSpam = best(_spam);
    return asSpam >= _alikeFrom && asSpam > best(_fine)
        ? HiddenKind.alike.name
        : null;
  }

  /// Why to hide each of [oldestFirst], for those whose reason changes. What
  /// the person decided about a post stays.
  Map<int, String?> changes(List<Message> oldestFirst, {String? myName}) {
    final repeated = repeats
        ? spamRepeats(oldestFirst, myName: myName)
        : const <int>{};
    return {
      for (final m in oldestFirst)
        if (m.hiddenBy != _keepShown && m.hiddenBy != HiddenKind.marked.name)
          if (verdict(m, myName: myName, isRepeat: repeated.contains(m.id))
              case final reason when reason != m.hiddenBy)
            m.id: reason,
    };
  }
}

const filterRulesSetting = 'filter_rules';
const filterExamplesSetting = 'filter_examples';

/// The setup stored posts were last gone through with.
const _appliedSetting = 'filters_applied';

final messageFiltersProvider = Provider<MessageFilters>(
  (ref) => MessageFilters(ref.watch(storeProvider)),
);

/// The filter settings as they change.
final filterSetupProvider = StreamProvider<FilterSetup>(
  (ref) => ref.watch(messageFiltersProvider).watchSetup(),
);

/// What the filters hid, newest first.
final hiddenPostsProvider = StreamProvider.family<List<Message>, String>(
  (ref, radioKey) => ref.watch(storeProvider).watchHidden(radioKey),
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

/// The person's filters, and applying them.
class MessageFilters {
  MessageFilters(this._store);

  final MeshStore _store;
  Future<void> _work = Future.value();

  static FilterSetup _read(String? repeats, String? rules, String? examples) {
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
    final said = decode(examples);
    final list = decode(rules);
    return FilterSetup(
      repeats: repeats == '1',
      rules: [
        for (final r in list is List ? list : const []) ?FilterRule.fromJson(r),
      ],
      spam: texts(said is Map ? said['spam'] : null),
      fine: texts(said is Map ? said['fine'] : null),
    );
  }

  Future<FilterSetup> setup() async => _read(
    await _store.setting(spamFilterSetting),
    await _store.setting(filterRulesSetting),
    await _store.setting(filterExamplesSetting),
  );

  Stream<FilterSetup> watchSetup() => _store
      .watchSettingsWithPrefix('')
      .map(
        (s) => (
          s[spamFilterSetting],
          s[filterRulesSetting],
          s[filterExamplesSetting],
        ),
      )
      .distinct()
      .map((s) => _read(s.$1, s.$2, s.$3));

  /// Why to hide [m], which has just been stored, or null to show it.
  Future<String?> judge(Message m) async {
    if (m.outgoing || m.kind != MessageKind.channel) return null;
    final setup = await this.setup();
    if (setup.hidesNothing) return null;
    final myName = (await _store.radio(m.radioKey))?.name;
    final lately = !setup.repeats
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
      isRepeat: spamRepeats(lately, myName: myName).contains(m.id),
    );
  }

  /// Goes through every stored post, unless nothing changed since the last
  /// time.
  Future<void> reapply() => _work = _work.then((_) => _reapply());

  Future<void> _reapply() async {
    final setup = await this.setup();
    final mark = jsonEncode([
      setup.repeats,
      setup.rules,
      setup.spam,
      setup.fine,
    ]);
    final before = await _store.setting(_appliedSetting);
    if (before == mark || (before == null && setup.hidesNothing)) return;
    for (final radio in await _store.watchRadios().first) {
      final posts = await _store.channelPosts(radioKey: radio.publicKey);
      final threads = <String, List<Message>>{};
      for (final m in posts) {
        (threads[m.thread] ??= []).add(m);
      }
      for (final thread in threads.values) {
        final changed = setup.changes(thread, myName: radio.name);
        if (changed.isNotEmpty) await _store.setHiddenBy(changed);
        // Lets the screen draw between chats.
        await Future<void>.delayed(Duration.zero);
      }
    }
    await _store.saveSetting(_appliedSetting, mark);
  }

  Future<void> _saveRules(List<FilterRule> rules) => rules.isEmpty
      ? _store.removeSetting(filterRulesSetting)
      : _store.saveSetting(filterRulesSetting, jsonEncode(rules));

  /// Adds [rule], or replaces the one with its id.
  Future<void> saveRule(FilterRule rule) async {
    final rules = (await setup()).rules;
    final at = rules.indexWhere((r) => r.id == rule.id);
    await _saveRules([
      for (final (i, r) in rules.indexed) i == at ? rule : r,
      if (at < 0) rule,
    ]);
  }

  Future<void> removeRule(int id) async => _saveRules([
    for (final r in (await setup()).rules)
      if (r.id != id) r,
  ]);

  Future<void> _saveExamples(List<String> spam, List<String> fine) {
    List<String> newest(List<String> list) =>
        list.skip(math.max(0, list.length - _examplesKept)).toList();
    return _store.saveSetting(
      filterExamplesSetting,
      jsonEncode({'spam': newest(spam), 'fine': newest(fine)}),
    );
  }

  /// Hides [m], and from now on posts like it.
  Future<void> markSpam(Message m) async {
    final now = await setup();
    await _store.setHiddenBy({m.id: HiddenKind.marked.name});
    await _saveExamples(
      [...now.spam.where((t) => t != m.body), m.body],
      [...now.fine.where((t) => t != m.body)],
    );
    await reapply();
  }

  /// Shows [m] whatever the filters say. When it was hidden as spam, posts
  /// like it are shown from now on too.
  Future<void> show(Message m) async {
    await _store.setHiddenBy({m.id: _keepShown});
    final kind = hiddenReason(m)?.kind;
    if (kind != HiddenKind.marked && kind != HiddenKind.alike) return;
    final now = await setup();
    await _saveExamples(
      [...now.spam.where((t) => t != m.body)],
      [...now.fine.where((t) => t != m.body), m.body],
    );
    await reapply();
  }

  /// Forgets every post marked as spam or not, and shows them again.
  Future<void> forgetMarked() async {
    for (final radio in await _store.watchRadios().first) {
      final posts = await _store.channelPosts(radioKey: radio.publicKey);
      await _store.setHiddenBy({
        for (final m in posts)
          if (m.hiddenBy == HiddenKind.marked.name) m.id: null,
      });
    }
    await _store.removeSetting(filterExamplesSetting);
    await reapply();
  }
}
