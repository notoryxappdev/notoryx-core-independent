/// Decides when automation rules run. It only looks at what it's given, so
/// it knows nothing of radios, screens or the time by itself.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'rules.dart';
import 'zone_alerts.dart' show metresBetween;

/// A set time this late still counts; later it was missed.
const ruleTimeGrace = Duration(minutes: 30);

/// How long after the start a missing radio counts as missing. The app
/// connects by itself first, and that is no news.
const ruleStartGrace = Duration(minutes: 2);

/// How far a battery has to come back over its level before going under it
/// counts again, in percent.
const _batterySlack = 3;

/// What is known at one moment. Null is not known.
final class RuleReadings {
  const RuleReadings({
    this.radioKey = '',
    this.connectedSince,
    this.battery,
    this.position,
    this.heard = const {},
  });

  /// The radio in use, or the last one. Readings of one radio say nothing
  /// about another.
  final String radioKey;

  /// Null while no radio is connected.
  final DateTime? connectedSince;

  /// In percent.
  final int? battery;
  final ({double lat, double lon})? position;

  /// When each node was last heard, by public key.
  final Map<String, DateTime> heard;
}

/// A message that came in, as rules see it.
final class RuleMessage {
  const RuleMessage({
    required this.text,
    this.senderKey,
    this.senderName,
    this.channelKey,
    this.isSafety = false,
  });

  final String text;

  /// The writer's key, for a direct message.
  final String? senderKey;
  final String? senderName;

  /// The channel it is on. Null for a direct message.
  final String? channelKey;

  /// Whether it's an SOS or a check-in, which no machine may answer.
  final bool isSafety;
}

/// A rule that has to run now, or whose time was [missed].
final class RuleFiring {
  const RuleFiring(
    this.rule,
    this.cause, {
    this.missed = false,
    this.node,
    this.text,
    this.isSafety = false,
  });

  final AutomationRule rule;

  /// What set it off.
  final RuleCondition cause;
  final bool missed;

  /// Who it is about, and what they wrote.
  final String? node;
  final String? text;
  final bool isSafety;
}

class RuleEngine {
  /// [times] is what [times] held when the app was last open.
  RuleEngine([Map<String, DateTime> times = const {}]) : times = {...times};

  /// When each timed condition last came round.
  final Map<String, DateTime> times;

  /// Whether each state held when last known: by condition, then by radio.
  final _held = <String, Map<String, bool>>{};
  DateTime? _started;
  bool _wasConnected = false;

  static String _key(AutomationRule rule, int index) =>
      '${rule.id}|$index|${jsonEncode(rule.conditions[index].toJson())}';

  static String _allKey(AutomationRule rule) =>
      '${rule.id}|all|${jsonEncode([for (final c in rule.conditions) c.toJson()])}';

  /// Everything set off by the change from the last readings to [now]. What
  /// is seen for the first time is only remembered.
  List<RuleFiring> tick(
    Iterable<AutomationRule> rules,
    RuleReadings now, {
    required DateTime at,
  }) {
    final started = _started ??= at;
    if (now.connectedSince != null) _wasConnected = true;
    final settled =
        _wasConnected || at.difference(started).abs() >= ruleStartGrace;
    final active = [
      for (final r in rules)
        if (r.on) r,
    ];
    _forgetOthers(active);

    final firings = <RuleFiring>[];
    for (final rule in active) {
      RuleCondition? cause;
      RuleCondition? missed;
      for (final (i, c) in rule.conditions.indexed) {
        final key = _key(rule, i);
        if (c.isEvent) {
          switch (_timeOf(c, key, at, settled)) {
            case _Due.now:
              cause ??= c;
            case _Due.missed:
              missed ??= c;
            case _Due.no:
          }
        } else if (_changes(
          key,
          now.radioKey,
          _read(c, key, now, at, settled),
        )) {
          if (!rule.matchAll) cause ??= c;
        }
      }
      if (rule.matchAll) {
        final hasEvent = rule.conditions.any((c) => c.isEvent);
        if (hasEvent) {
          if (!_restHolds(rule, now.radioKey)) cause = missed = null;
        } else if (_changes(
          _allKey(rule),
          now.radioKey,
          _allHold(rule, now.radioKey),
        )) {
          cause = rule.conditions.first;
        }
      }
      if (cause != null) {
        firings.add(RuleFiring(rule, cause, node: _nodeOf(cause)));
      } else if (missed != null) {
        firings.add(RuleFiring(rule, missed, missed: true));
      }
    }
    return firings;
  }

  /// The rules [message] sets off. Call [tick] first, so that the states
  /// are up to date.
  List<RuleFiring> onMessage(
    Iterable<AutomationRule> rules,
    RuleMessage message, {
    required String radioKey,
  }) => _onEvent(
    rules,
    radioKey,
    (c) => c is MessageCondition && _matches(c, message),
    (rule, c) => RuleFiring(
      rule,
      c,
      node: message.senderName,
      text: message.text,
      isSafety: message.isSafety,
    ),
  );

  /// The rules set off by hearing a node for the first time.
  List<RuleFiring> onNewNode(
    Iterable<AutomationRule> rules, {
    required String name,
    required bool isRepeater,
    required String radioKey,
  }) => _onEvent(
    rules,
    radioKey,
    (c) => c is NewNodeCondition && (isRepeater || !c.repeatersOnly),
    (rule, c) => RuleFiring(rule, c, node: name),
  );

  List<RuleFiring> _onEvent(
    Iterable<AutomationRule> rules,
    String radioKey,
    bool Function(RuleCondition c) happened,
    RuleFiring Function(AutomationRule rule, RuleCondition c) firing,
  ) => [
    for (final rule in rules)
      if (rule.on && (!rule.matchAll || _restHolds(rule, radioKey)))
        if (rule.conditions.where(happened).firstOrNull case final cause?)
          firing(rule, cause),
  ];

  static String? _nodeOf(RuleCondition c) =>
      c is NodeCondition ? c.node?.name : null;

  static bool _matches(MessageCondition c, RuleMessage m) {
    final wanted = c.contains.trim().toLowerCase();
    if (!m.text.toLowerCase().contains(wanted)) return false;
    final channel = m.channelKey;
    if (c.directOnly && channel != null) return false;
    if (c.channel case final only? when only.key != channel) return false;
    final from = c.from;
    if (from == null) return true;
    return channel == null
        ? m.senderKey == from.key
        : c.nameOnChannels && m.senderName == from.name;
  }

  /// Drops what is known about rules that are gone, changed or off, so one
  /// that is turned on again starts afresh.
  void _forgetOthers(List<AutomationRule> active) {
    final keys = {
      for (final r in active) ...[
        _allKey(r),
        for (var i = 0; i < r.conditions.length; i++) _key(r, i),
      ],
    };
    _held.removeWhere((key, _) => !keys.contains(key));
    times.removeWhere((key, _) => !keys.contains(key));
  }

  /// Notes that a state is [value] now, null for not known, which leaves it
  /// as it was. True when it went from not holding to holding.
  bool _changes(String key, String radioKey, bool? value) {
    if (value == null) return false;
    final byRadio = _held[key] ??= {};
    final before = byRadio[radioKey];
    byRadio[radioKey] = value;
    return before == false && value;
  }

  bool? _heldBefore(String key, String radioKey) => _held[key]?[radioKey];

  /// Whether everything in [rule] that isn't an event holds.
  bool _restHolds(AutomationRule rule, String radioKey) =>
      rule.conditions.indexed.every(
        (c) => c.$2.isEvent || _heldBefore(_key(rule, c.$1), radioKey) == true,
      );

  bool? _allHold(AutomationRule rule, String radioKey) {
    final all = [
      for (var i = 0; i < rule.conditions.length; i++)
        _heldBefore(_key(rule, i), radioKey),
    ];
    if (all.contains(false)) return false;
    return all.contains(null) ? null : true;
  }

  bool? _read(
    RuleCondition c,
    String key,
    RuleReadings now,
    DateTime at,
    bool settled,
  ) {
    final connected = now.connectedSince != null;
    final before = _heldBefore(key, now.radioKey);
    switch (c) {
      case RadioCondition(connected: final wanted):
        return settled ? connected == wanted : null;
      case BatteryCondition(:final percent, :final below):
        final level = now.battery;
        if (!connected || level == null) return null;
        final slack = before == true ? _batterySlack : 0;
        return below ? level < percent + slack : level >= percent - slack;
      case AreaCondition(:final latitude?, :final longitude?):
        final here = now.position;
        if (!connected || here == null) return null;
        final metres = metresBetween(here.lat, here.lon, latitude, longitude);
        // A position wobbling on the edge must not cross it each time.
        final wasInside = before != null && before == c.enter;
        final inside =
            metres <= c.radius + (wasInside ? math.max(15, c.radius * .1) : 0);
        return inside == c.enter;
      case NodeCondition(:final node?, :final minutes, :final quiet):
        final since = now.connectedSince;
        if (since == null) return null;
        final window = Duration(minutes: minutes);
        final last = now.heard[node.key];
        if (last != null && at.difference(last) < window) return !quiet;
        // Silence only counts while a radio was there to hear them.
        return at.difference(since) >= window ? quiet : null;
      default:
        return null;
    }
  }

  _Due _timeOf(RuleCondition c, String key, DateTime at, bool settled) {
    if (c is! DailyCondition && c is! EveryCondition) return _Due.no;
    final last = times[key];
    // The clock was set back a little: today's time isn't due a second time.
    if (c is DailyCondition &&
        last != null &&
        last.isAfter(at) &&
        last.difference(at) < const Duration(days: 1)) {
      return _Due.no;
    }
    // New, or the clock was set back since.
    if (last == null || last.isAfter(at)) {
      times[key] = at;
      return _Due.no;
    }
    // A time that passed while the app was closed waits for the radio, or
    // its message would have nowhere to go.
    if (!settled) return _Due.no;
    final Duration late, grace;
    if (c is EveryCondition) {
      final interval = Duration(minutes: c.minutes);
      late = at.difference(last) - interval;
      grace = interval ~/ 2 < ruleTimeGrace ? interval ~/ 2 : ruleTimeGrace;
      if (late < Duration.zero) return _Due.no;
    } else {
      final minute = (c as DailyCondition).minute;
      DateTime on(int day) =>
          DateTime(at.year, at.month, day, minute ~/ 60, minute % 60);
      final today = on(at.day);
      final latest = today.isAfter(at) ? on(at.day - 1) : today;
      if (!latest.isAfter(last)) return _Due.no;
      late = at.difference(latest);
      grace = ruleTimeGrace;
    }
    times[key] = at;
    return late <= grace ? _Due.now : _Due.missed;
  }
}

enum _Due { no, now, missed }

final _placeholder = RegExp(r'\{(rule|time|battery|node|text)\}');

/// The names that can stand in a rule's text, in the order they are listed.
const rulePlaceholders = '{rule} {time} {battery} {node} {text}';

/// Fills in [template]. Done in one go, so a name in a message that looks
/// like a placeholder stays as it is.
String fillRuleText(
  String template, {
  required String rule,
  required DateTime at,
  int? battery,
  String? node,
  String? text,
}) {
  String two(int n) => n.toString().padLeft(2, '0');
  return template
      .replaceAllMapped(
        _placeholder,
        (m) => switch (m[1]) {
          'rule' => rule,
          'time' => '${two(at.hour)}:${two(at.minute)}',
          'battery' => battery == null ? '?' : '$battery%',
          'node' => node ?? '?',
          _ => text ?? '',
        },
      )
      .trim();
}
