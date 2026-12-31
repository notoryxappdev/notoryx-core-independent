/// Automation rules: what can set one off, what it does then, and how the
/// rules, their options and what they did are kept.
///
/// Channels and people are kept by key, never by slot, because every radio
/// has its channels in other places. Everything is stored in the settings,
/// so it is part of the password protected backup. That includes web
/// addresses, which can hold a secret: they never go into the log.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'bots.dart' show isSafetyTraffic;
import 'connection.dart';
import 'cover_mode.dart';
import 'mesh_links.dart' show hashtagName;
import 'region_tag.dart' show channelMark;
import 'rule_web.dart';

const rulesSetting = 'automation.rules';
const ruleOptionsSetting = 'automation.options';
const ruleLogSetting = 'automation.log';
const ruleTimesSetting = 'automation.times';

/// How many rules there can be, and how many conditions or actions in one.
const maxRules = 50;
const maxRuleParts = 10;

/// The longest text that can be written for an action, in characters.
const maxRuleText = 120;
const maxRuleName = 40;

/// How many runs the log keeps.
const maxRuleLog = 200;

const ruleBatteryChoices = [
  5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, //
];
const ruleIntervalChoices = [15, 30, 60, 120, 240, 480, 720, 1440];

/// A chat, by what stays the same on every radio.
final class RuleTarget {
  const RuleTarget({
    required this.isChannel,
    required this.key,
    required this.name,
  });

  RuleTarget.channel(Channel c)
    : this(isChannel: true, key: channelMark(c.secret), name: c.name);

  RuleTarget.contact(Contact c)
    : this(isChannel: false, key: c.publicKey, name: c.name);

  final bool isChannel;

  /// A channel's [channelMark], or a contact's public key in hex.
  final String key;

  /// What it was called when it was chosen.
  final String name;

  Map<String, Object?> toJson() => {
    'channel': isChannel,
    'key': key,
    'name': name,
  };

  static RuleTarget? fromJson(Object? json) => switch (json) {
    {
      'channel': final bool isChannel,
      'key': final String key,
      'name': final String name,
    } =>
      RuleTarget(isChannel: isChannel, key: key, name: name),
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is RuleTarget && other.isChannel == isChannel && other.key == key;

  @override
  int get hashCode => Object.hash(isChannel, key);
}

int _int(Object? v, int fallback, int min, int max) =>
    (v is int ? v : fallback).clamp(min, max);

/// Something that can set a rule off. Most are states that hold for a
/// while; an [isEvent] only happens.
sealed class RuleCondition {
  const RuleCondition();

  /// Whether it happens at one moment instead of holding for a while.
  bool get isEvent => false;

  /// Whether everything it needs is filled in.
  bool get isComplete => true;

  Map<String, Object?> toJson();

  /// Null for something this version doesn't know.
  static RuleCondition? fromJson(Object? json) {
    if (json is! Map) return null;
    return switch (json['type']) {
      'battery' => BatteryCondition(
        percent: _int(json['percent'], 20, 5, 80),
        below: json['below'] != false,
      ),
      'area' => AreaCondition(
        latitude: (json['lat'] as num?)?.toDouble(),
        longitude: (json['lon'] as num?)?.toDouble(),
        radius: _int(json['radius'], 500, 100, 5000),
        enter: json['enter'] != false,
      ),
      'node' => NodeCondition(
        node: RuleTarget.fromJson(json['node']),
        minutes: _int(json['minutes'], 30, 10, 240),
        quiet: json['quiet'] == true,
      ),
      'radio' => RadioCondition(connected: json['connected'] != false),
      'message' => MessageCondition(
        contains: json['contains'] as String? ?? '',
        from: RuleTarget.fromJson(json['from']),
        nameOnChannels: json['byName'] == true,
        directOnly: json['direct'] == true,
        channel: RuleTarget.fromJson(json['channel']),
      ),
      'new' => NewNodeCondition(repeatersOnly: json['repeaters'] == true),
      'daily' => DailyCondition(minute: _int(json['minute'], 480, 0, 1439)),
      'every' => EveryCondition(minutes: _int(json['minutes'], 60, 15, 1440)),
      _ => null,
    };
  }
}

/// The radio's battery went under a level, or came over it.
final class BatteryCondition extends RuleCondition {
  const BatteryCondition({this.percent = 20, this.below = true});

  final int percent;
  final bool below;

  @override
  Map<String, Object?> toJson() => {
    'type': 'battery',
    'percent': percent,
    'below': below,
  };
}

/// The radio came into a circle, or left it.
final class AreaCondition extends RuleCondition {
  const AreaCondition({
    this.latitude,
    this.longitude,
    this.radius = 500,
    this.enter = true,
  });

  final double? latitude, longitude;

  /// In metres.
  final int radius;
  final bool enter;

  @override
  bool get isComplete =>
      latitude != null &&
      longitude != null &&
      latitude!.abs() <= 90 &&
      longitude!.abs() <= 180;

  @override
  Map<String, Object?> toJson() => {
    'type': 'area',
    'lat': latitude,
    'lon': longitude,
    'radius': radius,
    'enter': enter,
  };
}

/// Someone was not heard for a while, or is heard again after that.
final class NodeCondition extends RuleCondition {
  const NodeCondition({this.node, this.minutes = 30, this.quiet = false});

  final RuleTarget? node;
  final int minutes;
  final bool quiet;

  @override
  bool get isComplete => node != null;

  @override
  Map<String, Object?> toJson() => {
    'type': 'node',
    'node': node?.toJson(),
    'minutes': minutes,
    'quiet': quiet,
  };
}

/// The radio connected, or its connection was lost.
final class RadioCondition extends RuleCondition {
  const RadioCondition({this.connected = true});

  final bool connected;

  @override
  Map<String, Object?> toJson() => {'type': 'radio', 'connected': connected};
}

/// A message came in.
final class MessageCondition extends RuleCondition {
  const MessageCondition({
    this.contains = '',
    this.from,
    this.nameOnChannels = false,
    this.directOnly = false,
    this.channel,
  });

  /// Looked for anywhere in the text, ignoring case. Empty is any text.
  final String contains;

  /// Who wrote it, or null for anyone. Known by key, which only a direct
  /// message shows.
  final RuleTarget? from;

  /// Also takes channel posts under [from]'s name, which can be faked.
  final bool nameOnChannels;

  /// Only direct messages, or only one [channel].
  final bool directOnly;
  final RuleTarget? channel;

  @override
  bool get isEvent => true;

  /// A person is never known on a channel without going by the name.
  @override
  bool get isComplete => from == null || channel == null || nameOnChannels;

  @override
  Map<String, Object?> toJson() => {
    'type': 'message',
    'contains': contains,
    'from': from?.toJson(),
    'byName': nameOnChannels,
    'direct': directOnly,
    'channel': channel?.toJson(),
  };
}

/// A node, or a repeater, was heard for the first time.
final class NewNodeCondition extends RuleCondition {
  const NewNodeCondition({this.repeatersOnly = false});

  final bool repeatersOnly;

  @override
  bool get isEvent => true;

  @override
  Map<String, Object?> toJson() => {'type': 'new', 'repeaters': repeatersOnly};
}

/// A time of day, by the phone's clock.
final class DailyCondition extends RuleCondition {
  const DailyCondition({this.minute = 480});

  /// Minutes after midnight.
  final int minute;

  @override
  bool get isEvent => true;

  @override
  Map<String, Object?> toJson() => {'type': 'daily', 'minute': minute};
}

/// Every so often.
final class EveryCondition extends RuleCondition {
  const EveryCondition({this.minutes = 60});

  final int minutes;

  @override
  bool get isEvent => true;

  @override
  Map<String, Object?> toJson() => {'type': 'every', 'minutes': minutes};
}

/// Something a rule does.
sealed class RuleAction {
  const RuleAction();

  bool get isComplete => true;

  /// Whether it needs the radio, and so is held back by its limits.
  bool get usesRadio => false;

  /// The name it has in the log.
  String get type;

  Map<String, Object?> toJson();

  static RuleAction? fromJson(Object? json) {
    if (json is! Map) return null;
    final text = json['text'] as String? ?? '';
    return switch (json['type']) {
      'notify' => NotifyAction(text: text),
      'send' => SendAction(to: RuleTarget.fromJson(json['to']), text: text),
      'join' => JoinAction(name: json['name'] as String? ?? ''),
      'sound' => const SoundAction(),
      'web' => WebAction(address: json['address'] as String? ?? '', text: text),
      _ => null,
    };
  }
}

/// Shows a notification on this phone.
final class NotifyAction extends RuleAction {
  const NotifyAction({this.text = ''});

  final String text;

  @override
  String get type => 'notify';

  @override
  Map<String, Object?> toJson() => {'type': type, 'text': text};
}

/// Sends a message over the radio.
final class SendAction extends RuleAction {
  const SendAction({this.to, this.text = ''});

  final RuleTarget? to;
  final String text;

  @override
  bool get usesRadio => true;

  @override
  bool get isComplete =>
      to != null && text.trim().isNotEmpty && !isSafetyTraffic(text);

  @override
  String get type => 'send';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'to': to?.toJson(),
    'text': text,
  };
}

/// Puts a hashtag channel on the radio.
final class JoinAction extends RuleAction {
  const JoinAction({this.name = ''});

  final String name;

  @override
  bool get usesRadio => true;

  /// The radio keeps up to 31 bytes of a channel's name.
  @override
  bool get isComplete {
    final full = hashtagName(name);
    return full.length > 1 && utf8.encode(full).length <= 31;
  }

  @override
  String get type => 'join';

  @override
  Map<String, Object?> toJson() => {'type': type, 'name': name};
}

final class SoundAction extends RuleAction {
  const SoundAction();

  @override
  String get type => 'sound';

  @override
  Map<String, Object?> toJson() => {'type': type};
}

/// Calls a web address.
final class WebAction extends RuleAction {
  const WebAction({this.address = '', this.text = ''});

  final String address;
  final String text;

  @override
  bool get isComplete => ruleWebAddress(address) != null;

  @override
  String get type => 'web';

  @override
  Map<String, Object?> toJson() => {
    'type': type,
    'address': address,
    'text': text,
  };
}

/// What still keeps a rule from being saved.
enum RuleProblem {
  name,
  condition,
  conditionDetails,
  oneEvent,
  action,
  details,
}

/// One automation rule.
final class AutomationRule {
  const AutomationRule({
    required this.id,
    this.name = '',
    this.on = false,
    this.matchAll = false,
    this.tripOnly = false,
    this.conditions = const [],
    this.actions = const [],
  });

  final int id;
  final String name;

  /// Off until the person turns it on.
  final bool on;

  /// Whether every condition has to hold, or one is enough.
  final bool matchAll;

  /// Only acts while a trip is going on.
  final bool tripOnly;
  final List<RuleCondition> conditions;
  final List<RuleAction> actions;

  bool get needsWeb => actions.any((a) => a is WebAction);

  /// Every chat its messages go to.
  Iterable<RuleTarget> get targets => [
    for (final a in actions)
      if (a is SendAction) ?a.to,
  ];

  RuleProblem? get problem {
    if (name.trim().isEmpty) return RuleProblem.name;
    if (conditions.isEmpty) return RuleProblem.condition;
    if (!conditions.every((c) => c.isComplete)) {
      return RuleProblem.conditionDetails;
    }
    // Two things that each happen at one moment never happen together.
    if (matchAll && conditions.where((c) => c.isEvent).length > 1) {
      return RuleProblem.oneEvent;
    }
    if (actions.isEmpty) return RuleProblem.action;
    return actions.every((a) => a.isComplete) ? null : RuleProblem.details;
  }

  AutomationRule copyWith({
    String? name,
    bool? on,
    bool? matchAll,
    bool? tripOnly,
    List<RuleCondition>? conditions,
    List<RuleAction>? actions,
  }) => AutomationRule(
    id: id,
    name: name ?? this.name,
    on: on ?? this.on,
    matchAll: matchAll ?? this.matchAll,
    tripOnly: tripOnly ?? this.tripOnly,
    conditions: conditions ?? this.conditions,
    actions: actions ?? this.actions,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'on': on,
    'all': matchAll,
    'trip': tripOnly,
    'when': [for (final c in conditions) c.toJson()],
    'do': [for (final a in actions) a.toJson()],
  };

  /// Null when it can't be read at all. A part this version doesn't know is
  /// left out, and then the rule is off, because without it the rule could
  /// act when it shouldn't.
  static AutomationRule? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final when = json['when'];
    final does = json['do'];
    if (id is! int || when is! List || does is! List) return null;
    T? read<T>(T? Function(Object? json) parse, Object? part) {
      try {
        return parse(part);
      } on Object {
        return null;
      }
    }

    final conditions = [
      for (final c in when.take(maxRuleParts)) ?read(RuleCondition.fromJson, c),
    ];
    final actions = [
      for (final a in does.take(maxRuleParts)) ?read(RuleAction.fromJson, a),
    ];
    final rule = AutomationRule(
      id: id,
      name: json['name'] is String ? json['name'] as String : '',
      matchAll: json['all'] == true,
      tripOnly: json['trip'] == true,
      conditions: conditions,
      actions: actions,
    );
    final whole =
        conditions.length == when.length &&
        actions.length == does.length &&
        rule.problem == null;
    return rule.copyWith(on: whole && json['on'] == true);
  }
}

List<Object?> _list(String? raw) {
  if (raw == null) return const [];
  try {
    final json = jsonDecode(raw);
    return json is List ? json : const [];
  } on FormatException {
    return const [];
  }
}

List<AutomationRule> decodeRules(String? raw) => [
  for (final r in _list(raw).take(maxRules)) ?AutomationRule.fromJson(r),
];

String encodeRules(List<AutomationRule> rules) =>
    jsonEncode([for (final r in rules) r.toJson()]);

/// What goes for every rule.
final class RuleOptions {
  const RuleOptions({
    this.web = false,
    this.quiet = false,
    this.quietFrom = 22 * 60,
    this.quietTo = 7 * 60,
  });

  /// Whether rules may call web addresses.
  final bool web;

  /// Whether there are hours without notifications and sounds from rules,
  /// and which, in minutes after midnight.
  final bool quiet;
  final int quietFrom, quietTo;

  /// Whether [now] is in the quiet hours, which may go past midnight.
  bool isQuiet(DateTime now) {
    if (!quiet || quietFrom == quietTo) return false;
    final minute = now.hour * 60 + now.minute;
    return quietFrom < quietTo
        ? minute >= quietFrom && minute < quietTo
        : minute >= quietFrom || minute < quietTo;
  }

  RuleOptions copyWith({
    bool? web,
    bool? quiet,
    int? quietFrom,
    int? quietTo,
  }) => RuleOptions(
    web: web ?? this.web,
    quiet: quiet ?? this.quiet,
    quietFrom: quietFrom ?? this.quietFrom,
    quietTo: quietTo ?? this.quietTo,
  );

  String encode() => jsonEncode({
    'web': web,
    'quiet': quiet,
    'from': quietFrom,
    'to': quietTo,
  });

  static RuleOptions decode(String? raw) {
    const standard = RuleOptions();
    if (raw == null) return standard;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return standard;
      return RuleOptions(
        web: json['web'] == true,
        quiet: json['quiet'] == true,
        quietFrom: _int(json['from'], standard.quietFrom, 0, 1439),
        quietTo: _int(json['to'], standard.quietTo, 0, 1439),
      );
    } on FormatException {
      return standard;
    }
  }
}

/// How an action went, or why it didn't happen.
enum RuleOutcome {
  done,

  /// The channel to join was there already.
  already,

  /// The rule used the radio a short while ago.
  resting,

  /// The allowance of automatic messages is used up.
  limit,
  notConnected,

  /// This phone's own SOS is going on.
  sos,

  /// The radio is scanning networks or being updated.
  busy,

  /// It would answer, or look like, an SOS or a check-in.
  safety,

  /// The chat isn't on the connected radio.
  missing,
  blocked,

  /// The chat is limited to an area, which only the chat itself can keep to.
  areaLimit,
  tooLong,
  channelsFull,
  webOff,
  webFailed,
  notificationsOff,
  quietHours,

  /// The phone's side of the rule ran very often just now.
  tooOften,
  failed,

  /// A set time passed while the app wasn't running.
  missed;

  bool get ok => this == done || this == already;
}

/// One line of the log: a rule that ran, and how each action went. It has
/// no texts, people or addresses.
final class RuleLogEntry {
  const RuleLogEntry({
    required this.at,
    required this.ruleId,
    required this.rule,
    required this.results,
    this.count = 1,
    this.byHand = false,
  });

  final DateTime at;
  final int ruleId;

  /// What the rule was called.
  final String rule;

  /// The type of each action, and how it went.
  final List<({String action, RuleOutcome outcome})> results;

  /// How many times in a row it went exactly like this.
  final int count;

  /// Whether the person tried it out.
  final bool byHand;

  bool _sameAs(RuleLogEntry other) =>
      other.ruleId == ruleId &&
      other.rule == rule &&
      other.byHand == byHand &&
      other.results.length == results.length &&
      other.results.indexed.every((r) => r.$2 == results[r.$1]);

  Map<String, Object?> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'id': ruleId,
    'rule': rule,
    'n': count,
    'hand': byHand,
    'did': [
      for (final r in results) [r.action, r.outcome.name],
    ],
  };

  static RuleLogEntry? fromJson(Object? json) => switch (json) {
    {
      'at': final int at,
      'id': final int id,
      'rule': final String rule,
      'did': final List<Object?> did,
    } =>
      RuleLogEntry(
        at: DateTime.fromMillisecondsSinceEpoch(at),
        ruleId: id,
        rule: rule,
        count: _int((json as Map)['n'], 1, 1, 1 << 30),
        byHand: json['hand'] == true,
        results: [
          for (final r in did)
            if (r case [final String action, final String outcome])
              (
                action: action,
                outcome:
                    RuleOutcome.values.asNameMap()[outcome] ??
                    RuleOutcome.failed,
              ),
        ],
      ),
    _ => null,
  };
}

/// The log, newest first.
List<RuleLogEntry> decodeRuleLog(String? raw) => [
  for (final e in _list(raw).take(maxRuleLog)) ?RuleLogEntry.fromJson(e),
];

/// [log] with [entry] on top. The same again only counts up, so a busy rule
/// doesn't push everything else out.
List<RuleLogEntry> withRuleLogEntry(
  List<RuleLogEntry> log,
  RuleLogEntry entry,
) {
  final last = log.firstOrNull;
  if (last != null && last._sameAs(entry)) {
    return [
      RuleLogEntry(
        at: entry.at,
        ruleId: entry.ruleId,
        rule: entry.rule,
        results: entry.results,
        byHand: entry.byHand,
        count: last.count + 1,
      ),
      ...log.skip(1),
    ];
  }
  return [entry, ...log].take(maxRuleLog).toList();
}

/// Reads and writes everything about rules.
class RuleStore {
  const RuleStore(this._store);

  final MeshStore _store;

  /// Adds [rule], or puts it in the place of the one with its id. False when
  /// there are [maxRules] already.
  Future<bool> save(AutomationRule rule) async {
    var saved = true;
    await _store.changeSetting(rulesSetting, (raw) {
      final rules = decodeRules(raw);
      final at = rules.indexWhere((r) => r.id == rule.id);
      if (at >= 0) {
        rules[at] = rule;
      } else if (rules.length >= maxRules) {
        saved = false;
        return raw;
      } else {
        rules.add(rule);
      }
      return encodeRules(rules);
    });
    return saved;
  }

  Future<void> setOn(int id, {required bool on}) => _store.changeSetting(
    rulesSetting,
    (raw) => encodeRules([
      for (final r in decodeRules(raw))
        if (r.id == id) r.copyWith(on: on && r.problem == null) else r,
    ]),
  );

  Future<void> remove(int id) => _store.changeSetting(
    rulesSetting,
    (raw) => encodeRules([
      for (final r in decodeRules(raw))
        if (r.id != id) r,
    ]),
  );

  Future<RuleOptions> options() async =>
      RuleOptions.decode(await _store.setting(ruleOptionsSetting));

  Future<void> changeOptions(RuleOptions Function(RuleOptions now) change) =>
      _store.changeSetting(
        ruleOptionsSetting,
        (raw) => change(RuleOptions.decode(raw)).encode(),
      );

  Future<void> log(RuleLogEntry entry) => _store.changeSetting(
    ruleLogSetting,
    (raw) => jsonEncode([
      for (final e in withRuleLogEntry(decodeRuleLog(raw), entry)) e.toJson(),
    ]),
  );

  Future<void> clearLog() => _store.removeSetting(ruleLogSetting);

  /// When each timed condition last came round and each rule last used the
  /// radio, so closing the app doesn't start them over.
  Future<Map<String, DateTime>> times() async {
    try {
      final json = jsonDecode(await _store.setting(ruleTimesSetting) ?? '{}');
      return {
        for (final MapEntry(:key, :value) in (json as Map).entries)
          if (value is int) '$key': DateTime.fromMillisecondsSinceEpoch(value),
      };
    } on Object {
      return {};
    }
  }

  Future<void> saveTimes(Map<String, DateTime> times) => _store.saveSetting(
    ruleTimesSetting,
    jsonEncode({
      for (final MapEntry(:key, :value) in times.entries)
        key: value.millisecondsSinceEpoch,
    }),
  );
}

final ruleStoreProvider = Provider<RuleStore>(
  (ref) => RuleStore(ref.watch(storeProvider)),
);

Stream<String?> _watch(Ref ref, String key) => ref
    .watch(storeProvider)
    .watchSettingsWithPrefix(key)
    .map((settings) => settings[''])
    .distinct();

/// Every rule as stored, for running them. Screens use [rulesProvider].
final storedRulesProvider = StreamProvider<List<AutomationRule>>(
  (ref) => _watch(ref, rulesSetting).map(decodeRules),
);

/// Every rule, for showing. Empty while the cover is up.
final rulesProvider = StreamProvider<List<AutomationRule>>(
  (ref) => uncovered(
    ref,
    const [],
    () => _watch(ref, rulesSetting).map(decodeRules),
  ),
);

final ruleOptionsProvider = StreamProvider<RuleOptions>(
  (ref) => uncovered(
    ref,
    const RuleOptions(),
    () => _watch(ref, ruleOptionsSetting).map(RuleOptions.decode),
  ),
);

/// What rules did, newest first. Empty while the cover is up.
final ruleLogProvider = StreamProvider<List<RuleLogEntry>>(
  (ref) => uncovered(
    ref,
    const [],
    () => _watch(ref, ruleLogSetting).map(decodeRuleLog),
  ),
);
