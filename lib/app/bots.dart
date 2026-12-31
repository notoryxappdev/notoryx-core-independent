/// Automatic replies. Off until you turn them on, and held back hard,
/// because every reply takes airtime on a mesh other people share.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/protocol/emergency_text.dart';
import 'auto_send.dart';
import 'automated_text.dart';
import 'blocking.dart';
import 'bot_commands.dart';
import 'area_messages.dart';
import 'calls_for_help.dart';
import 'chat_send.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'message_filters.dart';
import 'notifications.dart';
import 'safety.dart';
import 'slot_settings.dart';
import 'trip_ruok.dart' show ruokQuestion;

const botSetting = 'bot_settings';

/// Most automatic replies sent in any hour, automation rules' messages
/// included.
const botHourlyLimit = autoSendHourlyLimit;

/// A message older than this is backlog from being away, not a live
/// question, so it gets no reply.
const botMaxAge = Duration(minutes: 10);

const botDirectCooldown = Duration(minutes: 1);
const botChannelCooldown = Duration(minutes: 5);

/// Between command answers on one channel, so a busy channel can't turn
/// the bot into a flood.
const botChannelCommandCooldown = Duration(minutes: 1);

/// How long a rule with no trigger (an away message) stays quiet per chat.
const botAwayCooldown = Duration(hours: 1);

/// When a message contains [trigger], send [reply].
final class BotRule {
  const BotRule({
    required this.id,
    required this.trigger,
    required this.reply,
    this.onChannels = false,
  });

  factory BotRule.fromJson(Map<String, Object?> json) => BotRule(
    id: json['id']! as int,
    trigger: json['trigger']! as String,
    reply: json['reply']! as String,
    onChannels: json['channels'] == true,
  );

  final int id;

  /// Matched anywhere in the message, ignoring case. Empty means every
  /// direct message, which is an away message.
  final String trigger;

  /// May use `{name}` and `{time}`.
  final String reply;

  /// Also answers on channels. An away message never does.
  final bool onChannels;

  bool get isAway => trigger.trim().isEmpty;

  Map<String, Object?> toJson() => {
    'id': id,
    'trigger': trigger,
    'reply': reply,
    'channels': onChannels,
  };
}

final class BotSettings {
  const BotSettings({
    this.enabled = false,
    this.rules = const [],
    this.commands = false,
    this.commandChannels = const {},
  });

  factory BotSettings.fromJson(String? raw) {
    if (raw == null) return const BotSettings();
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      return BotSettings(
        enabled: json['enabled'] == true,
        rules: [
          for (final r in json['rules']! as List<Object?>)
            BotRule.fromJson(r! as Map<String, Object?>),
        ],
        commands: json['commands'] == true,
        commandChannels: _channelsOf(json),
      );
    } on Object {
      return const BotSettings();
    }
  }

  final bool enabled;
  final List<BotRule> rules;

  /// Whether `!ping` and the other commands are answered: always in direct
  /// messages, and on channels only in [commandChannels].
  final bool commands;

  /// Channel slots by the key of the radio they are on: each radio has its
  /// own channels in them.
  final Map<String, Set<int>> commandChannels;

  static Map<String, Set<int>> _channelsOf(Map<String, Object?> json) => {
    for (final MapEntry(:key, :value)
        in ((json['commandChannelsOf'] as Map?) ?? const {}).entries)
      '$key': {...(value as List<Object?>).whereType<int>()},
  };

  BotSettings copyWith({
    bool? enabled,
    List<BotRule>? rules,
    bool? commands,
    Map<String, Set<int>>? commandChannels,
  }) => BotSettings(
    enabled: enabled ?? this.enabled,
    rules: rules ?? this.rules,
    commands: commands ?? this.commands,
    commandChannels: commandChannels ?? this.commandChannels,
  );

  String toJson() => jsonEncode({
    'enabled': enabled,
    'rules': [for (final r in rules) r.toJson()],
    'commands': commands,
    'commandChannelsOf': {
      for (final MapEntry(:key, :value) in commandChannels.entries)
        key: [...value],
    },
  });
}

/// The channels the saved settings [raw] have by slot alone, as they were
/// kept before the app knew several radios.
Set<int> botChannelsBySlot(String? raw) {
  if (raw == null) return const {};
  try {
    final old = (jsonDecode(raw) as Map)['commandChannels'] as List<Object?>?;
    return {...?old?.whereType<int>()};
  } on Object {
    return const {};
  }
}

/// [raw] with its [botChannelsBySlot] given to the radio [radioKey].
String? moveBotChannels(String? raw, String radioKey) {
  final old = botChannelsBySlot(raw);
  if (raw == null || old.isEmpty) return raw;
  final s = BotSettings.fromJson(raw);
  return s
      .copyWith(
        commandChannels: {
          ...s.commandChannels,
          radioKey: {...?s.commandChannels[radioKey], ...old},
        },
      )
      .toJson();
}

/// Whether [text] is SOS or check-in traffic, or asks whether someone is OK.
/// A bot must never answer it: any reply tells the sender's app that a
/// person has answered. That goes for every emergency message, drills too.
bool isSafetyTraffic(String text) =>
    text.toLowerCase().contains(ruokQuestion.toLowerCase()) ||
    RegExp(r'\bsos\b', caseSensitive: false).hasMatch(text) ||
    text.startsWith('Check-in:') ||
    text.startsWith('Missed check-in') ||
    isCallForHelp(text) ||
    EmergencyText.parse(text) != null ||
    EmergencyText.looksCutShort(text);

/// Decides what to reply, and remembers what it has sent.
final class BotEngine {
  BotEngine([AutoSendBudget? budget]) : _budget = budget ?? AutoSendBudget();

  final AutoSendBudget _budget;
  final _lastSent = <String, DateTime>{};

  /// The reply to [m], or null for none. A non-null result counts as sent.
  String? decide(
    BotSettings settings,
    Message m, {
    required String senderName,
    required bool blocked,
    required DateTime now,
    ({double lat, double lon})? position,
    math.Random? random,
  }) {
    if (!settings.enabled || m.outgoing || blocked || m.textType != 0) {
      return null;
    }
    if (isSafetyTraffic(m.body) || isAutomated(m.body)) return null;
    final sentAt = DateTime.fromMillisecondsSinceEpoch(m.sentAt * 1000);
    if (now.difference(sentAt) > botMaxAge) return null;
    final isChannel = m.kind == MessageKind.channel;
    // Only a full key can be replied to directly.
    if (!isChannel && m.thread.length != 2 + 64) return null;
    if (!_budget.hasRoom(now)) return null;

    if (settings.commands && m.body.trimLeft().startsWith('!')) {
      final slot = isChannel ? int.tryParse(m.thread.substring(2)) : null;
      if (isChannel &&
          !(settings.commandChannels[m.radioKey]?.contains(slot) ?? false)) {
        return null;
      }
      final key = 'cmd:${m.thread}';
      final last = _lastSent[key];
      final wait = isChannel ? botChannelCommandCooldown : botDirectCooldown;
      if (last != null && now.difference(last) < wait) return null;
      final reply = botCommandReply(
        m.body,
        pathLength: m.pathLength,
        snr: m.snr,
        now: now,
        position: position,
        random: random,
      );
      if (reply == null || utf8.encode(reply).length > maxDirectTextBytes) {
        return null;
      }
      _lastSent[key] = now;
      _budget.note(now);
      return reply;
    }

    for (final rule in settings.rules) {
      if (rule.isAway ? isChannel : isChannel && !rule.onChannels) continue;
      final trigger = rule.trigger.trim().toLowerCase();
      if (!rule.isAway && !m.body.toLowerCase().contains(trigger)) continue;
      final key = '${rule.id}:${m.thread}';
      final wait = rule.isAway
          ? botAwayCooldown
          : isChannel
          ? botChannelCooldown
          : botDirectCooldown;
      final last = _lastSent[key];
      if (last != null && now.difference(last) < wait) continue;
      final text = _fill(rule.reply, senderName, now);
      if (text.isEmpty) continue;
      _lastSent[key] = now;
      _budget.note(now);
      return text;
    }
    return null;
  }

  String _fill(String reply, String name, DateTime now) {
    String two(int n) => n.toString().padLeft(2, '0');
    return reply
        .replaceAll('{name}', name)
        .replaceAll('{time}', '${two(now.hour)}:${two(now.minute)}')
        .trim();
  }
}

/// The saved settings.
class Bots extends AsyncNotifier<BotSettings> {
  @override
  Future<BotSettings> build() async {
    await ref.read(slotSettingsMovedProvider.future);
    return BotSettings.fromJson(
      await ref.read(storeProvider).setting(botSetting),
    );
  }

  Future<void> _save(BotSettings s) async {
    await ref.read(storeProvider).saveSetting(botSetting, s.toJson());
    state = AsyncData(s);
  }

  Future<void> setEnabled(bool on) async =>
      _save((await future).copyWith(enabled: on));

  Future<void> setCommands(bool on) async =>
      _save((await future).copyWith(commands: on));

  Future<void> setCommandChannel(String radioKey, int slot, bool on) async {
    final s = await future;
    final slots = {...?s.commandChannels[radioKey]};
    on ? slots.add(slot) : slots.remove(slot);
    await _save(
      s.copyWith(
        commandChannels: {
          for (final MapEntry(:key, :value) in s.commandChannels.entries)
            if (key != radioKey) key: value,
          if (slots.isNotEmpty) radioKey: slots,
        },
      ),
    );
  }

  Future<void> addRule({
    required String trigger,
    required String reply,
    required bool onChannels,
  }) async {
    final s = await future;
    await _save(
      s.copyWith(
        rules: [
          ...s.rules,
          BotRule(
            id: ref.read(safetyClockProvider)().microsecondsSinceEpoch,
            trigger: trigger.trim(),
            reply: reply.trim(),
            onChannels: onChannels && trigger.trim().isNotEmpty,
          ),
        ],
      ),
    );
  }

  Future<void> removeRule(int id) async {
    final s = await future;
    await _save(
      s.copyWith(
        rules: [
          for (final r in s.rules)
            if (r.id != id) r,
        ],
      ),
    );
  }
}

final botsProvider = AsyncNotifierProvider<Bots, BotSettings>(Bots.new);

/// How long an answer waits while the radio is on another network.
const botAnswerWait = Duration(minutes: 10);

/// Answers incoming messages while a radio is connected.
final botRunnerProvider = Provider<void>((ref) {
  final engine = BotEngine(ref.read(autoSendBudgetProvider));
  StreamSubscription<Message>? incoming;

  Future<void> handle(Connected state, Message m) async {
    final settings = await ref.read(botsProvider.future);
    // Under the cover the app sends nothing by itself.
    if (!settings.enabled || ref.read(coverModeProvider)) return;
    if (await autoSendHold(ref) == AutoSendHold.sos) return;
    // An answer can't keep to the limit the person chose for this chat.
    if (ref.read(chatLimitedProvider(m.thread))) return;
    final store = ref.read(storeProvider);
    final blocks = await readBlockList(store);
    final name = m.kind == MessageKind.channel
        ? m.senderName ?? 'there'
        : (await chatLinkFor(store, state.radio.key, m.thread)).title;
    await ref.read(autoSendBudgetProvider).loaded;
    final reply = engine.decide(
      settings,
      m,
      senderName: name,
      blocked: blocks.blocks(m) || hiddenReason(m) != null,
      now: ref.read(safetyClockProvider)(),
      position: switch ((
        state.radio.self.latitude,
        state.radio.self.longitude,
      )) {
        (final double lat, final double lon) when lat != 0 || lon != 0 => (
          lat: lat,
          lon: lon,
        ),
        _ => null,
      },
    );
    if (reply == null) return;
    try {
      // A late answer is no use, so it waits only this long for a scan.
      if (!await state.sync.session.untilHome(botAnswerWait)) return;
      // Always marked as automatic, or it would be taken for a person's.
      final marked = await shortenedToFit(
        store,
        m.thread,
        reply,
        taggedAutomatic,
        radioKey: state.radio.key,
        radioName: state.radio.self.name,
      );
      if (marked == null) return;
      if (await autoSendHold(ref) != null) return;
      if (ref.read(coverModeProvider)) return;
      if (ref.read(chatLimitedProvider(m.thread))) return;
      await sendToThread(state, store, m.thread, marked);
    } on Object catch (e) {
      ref.read(connectionLogProvider).add('auto-reply: $e');
    }
  }

  void listenTo(RadioConnectionState state) {
    unawaited(incoming?.cancel());
    incoming = state is Connected
        ? state.sync.incoming.listen((m) => unawaited(handle(state, m)))
        : null;
  }

  ref.onDispose(() => unawaited(incoming?.cancel()));
  listenTo(ref.read(connectionProvider));
  ref.listen(connectionProvider, (_, next) => listenTo(next));
});
