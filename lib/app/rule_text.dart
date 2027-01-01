/// Rules in words, for the screens and for notifications.
library;

import 'distance_text.dart';
import 'range_rings.dart' show DistanceUnit;
import '../l10n/l10n.dart';
import 'mesh_alerts.dart' show alertTime;
import 'mesh_links.dart' show hashtagName;
import 'rules.dart';

/// "07:05" for minutes after midnight.
String ruleClock(int minute) =>
    '${'${minute ~/ 60}'.padLeft(2, '0')}:${'${minute % 60}'.padLeft(2, '0')}';

/// What sets a rule off, in one line.
String ruleConditionText(
  AppLocalizations l10n,
  RuleCondition c,
  DistanceUnit unit,
) => switch (c) {
  BatteryCondition(:final percent, :final below) =>
    below ? l10n.ruleBatteryBelow(percent) : l10n.ruleBatteryAbove(percent),
  AreaCondition(:final radius, :final enter) =>
    enter
        ? l10n.ruleAreaEnter(shownLimit(radius.toDouble(), unit))
        : l10n.ruleAreaLeave(shownLimit(radius.toDouble(), unit)),
  NodeCondition(:final node, :final minutes, :final quiet) =>
    (quiet ? l10n.ruleNodeQuiet : l10n.ruleNodeBack)(
      node?.name ?? l10n.ruleSomeContact,
      alertTime(l10n, Duration(minutes: minutes)),
    ),
  RadioCondition(:final connected) =>
    connected ? l10n.ruleRadioConnected : l10n.ruleRadioLost,
  MessageCondition() => [
    l10n.ruleMessage,
    if (c.contains.trim().isNotEmpty) '“${c.contains.trim()}”',
    ?c.from?.name,
    ?c.channel?.name,
    if (c.directOnly) l10n.directOnly,
  ].join(' · '),
  NewNodeCondition(:final repeatersOnly) =>
    repeatersOnly ? l10n.ruleNewRepeater : l10n.ruleNewNode,
  DailyCondition(:final minute) => l10n.ruleDaily(ruleClock(minute)),
  EveryCondition(:final minutes) => l10n.ruleEvery(
    alertTime(l10n, Duration(minutes: minutes)),
  ),
};

/// Everything that sets [rule] off, joined by and or or.
String ruleConditionsText(
  AppLocalizations l10n,
  AutomationRule rule,
  DistanceUnit unit,
) =>
    [for (final c in rule.conditions) ruleConditionText(l10n, c, unit)]
        .join(rule.matchAll ? ' ${l10n.ruleJoinAnd} ' : ' ${l10n.ruleJoinOr} ');

/// What an action does, in one line. Never the web address.
String ruleActionText(AppLocalizations l10n, RuleAction a) => switch (a) {
  SendAction(:final to?) => l10n.ruleSendTo(to.name),
  JoinAction(:final name) when a.isComplete => l10n.ruleJoinName(
    hashtagName(name),
  ),
  _ => ruleActionKind(l10n, a.type),
};

/// The name of a kind of action, as the log has it.
String ruleActionKind(AppLocalizations l10n, String type) => switch (type) {
  'notify' => l10n.ruleNotify,
  'send' => l10n.ruleSend,
  'join' => l10n.ruleJoin,
  'sound' => l10n.ruleSound,
  'web' => l10n.ruleWeb,
  // The log's line for a time that was missed.
  _ => l10n.ruleTitle,
};

/// How an action went, or why it is held back.
String ruleOutcomeText(AppLocalizations l10n, RuleOutcome o) => switch (o) {
  RuleOutcome.done => l10n.ruleDone,
  RuleOutcome.already => l10n.ruleAlready,
  RuleOutcome.resting => l10n.ruleHeldRest,
  RuleOutcome.limit => l10n.ruleHeldLimit,
  RuleOutcome.notConnected => l10n.notConnectedToRadio,
  RuleOutcome.sos => l10n.ruleHeldSos,
  RuleOutcome.busy => l10n.ruleHeldBusy,
  RuleOutcome.safety => l10n.ruleHeldSafety,
  RuleOutcome.areaLimit => l10n.ruleHeldArea,
  RuleOutcome.missing => l10n.ruleHeldMissing,
  RuleOutcome.blocked => l10n.ruleHeldBlocked,
  RuleOutcome.tooLong => l10n.tooLongForOneMessage,
  RuleOutcome.channelsFull => l10n.ruleHeldFull,
  RuleOutcome.webOff => l10n.ruleHeldWebOff,
  RuleOutcome.webFailed => l10n.ruleWebFailed,
  RuleOutcome.notificationsOff => l10n.ruleHeldNotify,
  RuleOutcome.quietHours => l10n.ruleQuietHours,
  RuleOutcome.tooOften => l10n.ruleHeldOften,
  RuleOutcome.failed => l10n.ruleFailed,
  RuleOutcome.missed => l10n.ruleMissed,
};
