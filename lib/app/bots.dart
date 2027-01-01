/// Automatic replies. Off until you turn them on, and held back hard,
/// because every reply takes airtime on a mesh other people share.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/protocol/emergency_text.dart';
import '../radio/radio.dart';
import 'auto_send.dart';
import 'automated_text.dart';
import 'blocking.dart';
import 'battery_level.dart';
import 'bot_commands.dart';
import 'bot_log.dart';
import 'bot_weather.dart';
import 'area_messages.dart';
import 'calls_for_help.dart';
import 'chat_send.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'language.dart' show appL10nProvider;
import 'message_filters.dart';
import 'message_paths.dart' show keyOfMessage, pathInPacket;
import 'notifications.dart';
import 'region_tag.dart' show channelMark;
import 'safety.dart';
import 'slot_settings.dart';
import 'text_folding.dart';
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

/// The most rules, and the most people in the list of who may ask.
const maxBotRules = 50;
const maxBotPeople = 50;

/// The longest text for `!about` and `!checkin`, in bytes, which leaves room
/// for the mark that it is automatic.
const maxBotTextBytes = maxBotAnswerBytes;

/// The waits and hourly limits a person can pick. The app's own are the
/// least, so these only ever make the bot quieter.
const botWaitChoices = [
  Duration.zero,
  Duration(minutes: 5),
  Duration(minutes: 15),
  Duration(hours: 1),
];
const botHourChoices = [botHourlyLimit, 10, 5, 2];

/// Someone picked from the contacts. In a channel people are only known by
/// the name they write, which anyone can use.
typedef BotPerson = ({String key, String name});

BotPerson? _personOf(Object? json) => switch (json) {
  {'key': final String key, 'name': final String name} => (
    key: key,
    name: name,
  ),
  _ => null,
};

Map<String, String> _personJson(BotPerson p) => {'key': p.key, 'name': p.name};

/// Whether [m] is from [person], as far as the message tells.
bool _isFrom(Message m, BotPerson person) => m.kind == MessageKind.channel
    ? m.senderName == person.name
    : m.thread == Threads.direct(person.key);

/// When a message contains [trigger], send [reply].
final class BotRule {
  const BotRule({
    required this.id,
    required this.trigger,
    required this.reply,
    this.onChannels = false,
    this.on = true,
    this.whole = false,
    this.from,
  });

  factory BotRule.fromJson(Map<String, Object?> json) => BotRule(
    id: json['id']! as int,
    trigger: json['trigger']! as String,
    reply: json['reply']! as String,
    onChannels: json['channels'] == true,
    on: json['on'] != false,
    whole: json['whole'] == true,
    from: _personOf(json['from']),
  );

  final int id;

  /// Matched anywhere in the message, ignoring case. Empty means every
  /// direct message, which is an away message.
  final String trigger;

  /// May use `{name}` and `{time}`.
  final String reply;

  /// Also answers on channels. An away message never does.
  final bool onChannels;

  final bool on;

  /// Whether the message has to be [trigger] and nothing else.
  final bool whole;

  /// The only one it answers, or null for everyone.
  final BotPerson? from;

  bool get isAway => trigger.trim().isEmpty;

  /// Whether [m] is one it answers.
  bool fits(Message m) {
    final isChannel = m.kind == MessageKind.channel;
    if (!on || (isChannel && (isAway || !onChannels))) return false;
    if (from case final person? when !_isFrom(m, person)) return false;
    return isAway ||
        (whole
            ? foldText(m.body) == foldText(trigger)
            : hasWords(m.body, trigger));
  }

  BotRule switched({required bool on}) => BotRule(
    id: id,
    trigger: trigger,
    reply: reply,
    onChannels: onChannels,
    on: on,
    whole: whole,
    from: from,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'trigger': trigger,
    'reply': reply,
    'channels': onChannels,
    if (!on) 'on': false,
    if (whole) 'whole': true,
    'from': ?(from == null ? null : _personJson(from!)),
  };
}

final class BotSettings {
  const BotSettings({
    this.enabled = false,
    this.rules = const [],
    this.commands = false,
    this.commandChannels = const {},
    this.channelMarks = const {},
    this.answered = usualBotCommands,
    this.people = const [],
    this.about = '',
    this.checkIn = '',
    this.ownLanguage = false,
    this.perHour = botHourlyLimit,
    this.directWait = Duration.zero,
    this.channelWait = Duration.zero,
  });

  factory BotSettings.fromJson(String? raw) {
    if (raw == null) return const BotSettings();
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      final commands = json['commands'] == true;
      Duration wait(String key) => switch (json[key]) {
        final int m when m > 0 && m <= 24 * 60 => Duration(minutes: m),
        _ => Duration.zero,
      };
      return BotSettings(
        enabled: json['enabled'] == true,
        rules: [
          for (final r in json['rules']! as List<Object?>)
            BotRule.fromJson(r! as Map<String, Object?>),
        ],
        commands: commands,
        commandChannels: _channelsOf(json),
        channelMarks: {
          for (final MapEntry(:key, :value)
              in ((json['channelMarks'] as Map?) ?? const {}).entries)
            if (value is String) '$key': value,
        },
        answered: switch (json['answered']) {
          final List<Object?> names => {
            for (final n in names) ?BotCommand.of('$n'),
          },
          // From before each had its own switch: what was on stays on.
          _ => commands ? firstBotCommands : usualBotCommands,
        },
        people: [
          for (final p in (json['people'] as List?) ?? const []) ?_personOf(p),
        ],
        about: json['about'] as String? ?? '',
        checkIn: json['checkIn'] as String? ?? '',
        ownLanguage: json['ownLanguage'] == true,
        perHour: switch (json['perHour']) {
          final int n => n.clamp(1, botHourlyLimit),
          _ => botHourlyLimit,
        },
        directWait: wait('directWait'),
        channelWait: wait('channelWait'),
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

  /// Which channel was in a slot when it was ticked, by [_slotId]: another
  /// one in its place was never agreed to. Older choices have none.
  final Map<String, String> channelMarks;

  /// The commands that get an answer.
  final Set<BotCommand> answered;

  /// The only people commands are answered for. Everyone when it's empty.
  final List<BotPerson> people;

  /// What `!about` and `!checkin` say.
  final String about, checkIn;

  /// Whether answers are in the app's language, and not in English.
  final bool ownLanguage;

  /// The person's own limits, which count beside the app's.
  final int perHour;
  final Duration directWait, channelWait;

  static String _slotId(String radioKey, int slot) => '$radioKey:$slot';

  /// Whether commands are answered in [slot] of the radio [radioKey], which
  /// holds the channel with [mark] now.
  bool answersIn(String radioKey, int? slot, String? mark) {
    if (slot == null) return false;
    if (!(commandChannels[radioKey]?.contains(slot) ?? false)) return false;
    final ticked = channelMarks[_slotId(radioKey, slot)];
    return ticked == null || ticked == mark;
  }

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
    Map<String, String>? channelMarks,
    Set<BotCommand>? answered,
    List<BotPerson>? people,
    String? about,
    String? checkIn,
    bool? ownLanguage,
    int? perHour,
    Duration? directWait,
    Duration? channelWait,
  }) => BotSettings(
    enabled: enabled ?? this.enabled,
    rules: rules ?? this.rules,
    commands: commands ?? this.commands,
    commandChannels: commandChannels ?? this.commandChannels,
    channelMarks: channelMarks ?? this.channelMarks,
    answered: answered ?? this.answered,
    people: people ?? this.people,
    about: about ?? this.about,
    checkIn: checkIn ?? this.checkIn,
    ownLanguage: ownLanguage ?? this.ownLanguage,
    perHour: perHour ?? this.perHour,
    directWait: directWait ?? this.directWait,
    channelWait: channelWait ?? this.channelWait,
  );

  String toJson() => jsonEncode({
    'enabled': enabled,
    'rules': [for (final r in rules) r.toJson()],
    'commands': commands,
    'commandChannelsOf': {
      for (final MapEntry(:key, :value) in commandChannels.entries)
        key: [...value],
    },
    'channelMarks': channelMarks,
    'answered': [for (final c in answered) c.name],
    'people': [for (final p in people) _personJson(p)],
    'about': about,
    'checkIn': checkIn,
    'ownLanguage': ownLanguage,
    'perHour': perHour,
    'directWait': directWait.inMinutes,
    'channelWait': channelWait.inMinutes,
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
    EmergencyText.isOne(text);

/// A message that asks for something the bot answers.
final class BotMatch {
  const BotMatch._(
    this._waitKey, {
    this.command,
    this.arg = '',
    this.rule,
    this.held,
  });

  /// Either a command and the word after it, or a rule.
  final BotCommand? command;
  final String arg;
  final BotRule? rule;

  /// Why it gets no answer now, or null when it does.
  final BotOutcome? held;

  final String _waitKey;

  /// What was asked, for the list of answers.
  String get what => switch (command) {
    final c? => '!${c.name}',
    null => rule!.trigger.trim(),
  };
}

/// Decides what to reply, and remembers what it has sent.
final class BotEngine {
  BotEngine([AutoSendBudget? budget]) : _budget = budget ?? AutoSendBudget();

  final AutoSendBudget _budget;
  final _lastSent = <String, DateTime>{};

  /// What [m] asks for, or null when it isn't for the bot. [mark] says which
  /// channel it came in on.
  BotMatch? match(
    BotSettings settings,
    Message m, {
    required bool blocked,
    required DateTime now,
    String? mark,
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
    final full =
        !_budget.hasRoom(now) ||
        _budget.sentIn(const Duration(hours: 1), now) >= settings.perHour;
    final chosen = isChannel ? settings.channelWait : settings.directWait;
    BotOutcome? held(String key, Duration least) {
      if (full) return BotOutcome.limit;
      final last = _lastSent[key];
      final wait = chosen > least ? chosen : least;
      return last != null && now.difference(last) < wait
          ? BotOutcome.tooSoon
          : null;
    }

    final asked = settings.commands ? readBotCommand(m.body) : null;
    // Meant as a command, so it is nothing for the rules or an away message.
    if (settings.commands &&
        asked == null &&
        m.body.trimLeft().startsWith('!')) {
      return null;
    }
    if (asked != null) {
      final command = asked.command;
      if (!settings.answered.contains(command)) return null;
      if (isChannel &&
          !settings.answersIn(
            m.radioKey,
            int.tryParse(m.thread.substring(2)),
            mark,
          )) {
        return null;
      }
      // Posts in a room come from one contact, but everyone there reads them.
      if (command.tellsPlace && (isChannel || m.authorPrefix != null)) {
        return null;
      }
      final key = 'cmd:${m.thread}';
      final allowed =
          settings.people.isEmpty ||
          (m.authorPrefix == null && settings.people.any((p) => _isFrom(m, p)));
      return BotMatch._(
        key,
        command: command,
        arg: asked.arg,
        held: !allowed
            ? BotOutcome.notAllowed
            : held(
                key,
                isChannel ? botChannelCommandCooldown : botDirectCooldown,
              ),
      );
    }

    BotMatch? waiting;
    for (final rule in settings.rules) {
      if (!rule.fits(m)) continue;
      final key = '${rule.id}:${m.thread}';
      final why = held(
        key,
        rule.isAway
            ? botAwayCooldown
            : isChannel
            ? botChannelCooldown
            : botDirectCooldown,
      );
      final found = BotMatch._(key, rule: rule, held: why);
      if (why == null) return found;
      waiting ??= found;
    }
    return waiting;
  }

  /// The answer to [match], or null for none. One that isn't null counts as
  /// sent.
  String? answer(
    BotMatch match, {
    required String senderName,
    required DateTime now,
    required BotFacts facts,
    AppLocalizations? l10n,
  }) {
    if (match.held != null) return null;
    final text = switch (match.command) {
      final command? => botCommandAnswer(
        command,
        match.arg,
        facts,
        l10n ?? englishTexts,
      ),
      null => _fill(match.rule!.reply, senderName, now),
    };
    if (text == null || text.isEmpty) return null;
    _lastSent[match._waitKey] = now;
    _budget.note(now);
    return text;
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

  /// Changes what is saved, in one step.
  Future<void> change(BotSettings Function(BotSettings now) change) async {
    await future;
    late BotSettings next;
    await ref.read(storeProvider).changeSetting(botSetting, (raw) {
      next = change(BotSettings.fromJson(raw));
      return next.toJson();
    });
    if (ref.mounted) state = AsyncData(next);
  }

  Future<void> setEnabled(bool on) => change((s) => s.copyWith(enabled: on));

  Future<void> setCommands(bool on) => change((s) => s.copyWith(commands: on));

  Future<void> setAnswered(BotCommand command, bool on) => change(
    (s) => s.copyWith(
      answered: on
          ? {...s.answered, command}
          : ({...s.answered}..remove(command)),
    ),
  );

  /// Answers commands in [slot], or stops. [mark] says which channel that is.
  Future<void> setCommandChannel(
    String radioKey,
    int slot,
    bool on, {
    String? mark,
  }) => change((s) {
    final slots = {...?s.commandChannels[radioKey]};
    final marks = {...s.channelMarks};
    final id = BotSettings._slotId(radioKey, slot);
    on ? slots.add(slot) : slots.remove(slot);
    on && mark != null ? marks[id] = mark : marks.remove(id);
    return s.copyWith(
      channelMarks: marks,
      commandChannels: {
        for (final MapEntry(:key, :value) in s.commandChannels.entries)
          if (key != radioKey) key: value,
        if (slots.isNotEmpty) radioKey: slots,
      },
    );
  });

  /// Binds the slots ticked without a mark to the channels in them now, and
  /// forgets those with none. [channels] are all that [radioKey] has. After
  /// that no other channel can come into a slot and get answers.
  Future<void> bindOldTicks(String radioKey, List<Channel> channels) async {
    if (channels.isEmpty) return;
    bool isOld(BotSettings s, int slot) =>
        !s.channelMarks.containsKey(BotSettings._slotId(radioKey, slot));
    final now = await future;
    final ticked = now.commandChannels[radioKey] ?? const {};
    if (!ticked.any((slot) => isOld(now, slot))) return;
    final marks = {for (final c in channels) c.slot: channelMark(c.secret)};
    await change((s) {
      final slots = s.commandChannels[radioKey] ?? const {};
      final kept = {
        for (final slot in slots)
          if (!isOld(s, slot) || marks.containsKey(slot)) slot,
      };
      return s.copyWith(
        commandChannels: {
          for (final MapEntry(:key, :value) in s.commandChannels.entries)
            if (key != radioKey) key: value,
          if (kept.isNotEmpty) radioKey: kept,
        },
        channelMarks: {
          for (final slot in kept)
            BotSettings._slotId(radioKey, slot): ?marks[slot],
          ...s.channelMarks,
        },
      );
    });
  }

  /// Lets [person] ask, or not any more.
  Future<void> setPerson(BotPerson person, bool on) => change((s) {
    final others = [
      for (final p in s.people)
        if (p.key != person.key) p,
    ];
    return s.copyWith(
      people: on && others.length < maxBotPeople ? [...others, person] : others,
    );
  });

  /// Saves a new rule, or with [id] the one that has it.
  Future<void> saveRule({
    int? id,
    required String trigger,
    required String reply,
    required bool onChannels,
    bool whole = false,
    BotPerson? from,
  }) => change((s) {
    final away = trigger.trim().isEmpty;
    BotRule made(int id, {bool on = true}) => BotRule(
      id: id,
      trigger: trigger.trim(),
      reply: reply.trim(),
      onChannels: onChannels && !away,
      on: on,
      whole: whole && !away,
      from: from,
    );
    if (id != null) {
      return s.copyWith(
        rules: [for (final r in s.rules) r.id == id ? made(id, on: r.on) : r],
      );
    }
    if (s.rules.length >= maxBotRules) return s;
    return s.copyWith(
      rules: [
        ...s.rules,
        made(ref.read(safetyClockProvider)().microsecondsSinceEpoch),
      ],
    );
  });

  Future<void> removeRule(int id) => change(
    (s) => s.copyWith(
      rules: [
        for (final r in s.rules)
          if (r.id != id) r,
      ],
    ),
  );

  Future<void> switchRule(int id, {required bool on}) => change(
    (s) => s.copyWith(
      rules: [for (final r in s.rules) r.id == id ? r.switched(on: on) : r],
    ),
  );

  /// Moves a rule [by] places: the first that fits is the one that answers.
  Future<void> moveRule(int id, int by) => change((s) {
    final rules = [...s.rules];
    final from = rules.indexWhere((r) => r.id == id);
    final to = from + by;
    if (from < 0 || to < 0 || to >= rules.length) return s;
    rules.insert(to, rules.removeAt(from));
    return s.copyWith(rules: rules);
  });
}

final botsProvider = AsyncNotifierProvider<Bots, BotSettings>(Bots.new);

/// How long an answer waits while the radio is on another network.
const botAnswerWait = Duration(minutes: 10);

/// How many packets are looked through for the way a question came.
const _packetsKept = 24;

/// Answers incoming messages while a radio is connected.
final botRunnerProvider = Provider<void>((ref) {
  final engine = BotEngine(ref.read(autoSendBudgetProvider));
  StreamSubscription<Message>? incoming;
  StreamSubscription<RxLog>? packets;
  var heard = <RxLog>[];

  /// Done once the channels ticked long ago are tied to this radio's.
  Future<void> bound = Future.value();

  /// The repeaters a channel message came through, if its packet was heard.
  List<String> wayOf(Message m, List<Channel> channels) {
    final key = keyOfMessage(m, radioName: '');
    if (key == null) return const [];
    for (final rx in heard.reversed) {
      final found = pathInPacket(rx.packet, channels);
      if (found?.key == key) return found!.hops;
    }
    return const [];
  }

  Future<BotFacts> factsFor(
    Connected state,
    Message m,
    BotMatch match,
    BotSettings settings,
    DateTime now,
  ) async {
    final command = match.command;
    final store = ref.read(storeProvider);
    final radioKey = state.radio.key;
    LatLng? at(({double lat, double lon})? p) =>
        p == null ? null : LatLng(p.lat, p.lon);
    var here = at(MeshSync.positionOf(state.radio.self));
    if (command != null && command.tellsPlace) {
      // It may have moved since connecting. The radio tells this by itself.
      try {
        here = at(await state.sync.readPosition()) ?? here;
      } on Object {
        // The last one known, then.
      }
    }
    double? volts;
    int? percent;
    if (command == BotCommand.battery) {
      try {
        final battery = await state.sync.session.request<BatteryAndStorage>(
          const GetBatteryAndStorage(),
        );
        if (battery.millivolts > 0) volts = battery.millivolts / 1000;
      } on Object {
        // No answer: it says so.
      }
      if (volts != null) {
        percent = batteryPercent(
          volts,
          BatteryChemistry.tryFrom(
            await store.setting(ownBatteryTypeSetting(radioKey)),
          ),
        );
      }
    }
    final contacts =
        command == BotCommand.nodes || command == BotCommand.distance
        ? await store.watchContacts(radioKey).first
        : const <Contact>[];
    int count(NodeType type) =>
        contacts.where((c) => c.type == type.value).length;
    final asker = contacts
        .where((c) => Threads.direct(c.publicKey) == m.thread)
        .firstOrNull;
    final isChannel = m.kind == MessageKind.channel;
    final weather = command == BotCommand.weather && here != null
        ? await ref.read(botWeatherProvider).now(here)
        : null;
    var bothDegrees = false;
    if (weather != null) {
      final text = weatherText(
        weather,
        now,
        settings.ownLanguage ? ref.read(appL10nProvider) : englishTexts,
        both: true,
      );
      bothDegrees =
          utf8.encode(text).length <= maxBotAnswerBytes &&
          await fitsOneMessage(
            store,
            m.thread,
            taggedAutomatic(text),
            radioKey: radioKey,
            radioName: (state.sync.radio ?? state.radio).self.name,
          );
    }
    return BotFacts(
      now: now,
      pathLength: m.pathLength,
      snr: m.snr,
      hops: command == BotCommand.trace && isChannel
          ? wayOf(m, await store.watchChannels(radioKey).first)
          : const [],
      position: here,
      askerPosition: switch ((asker?.latitude, asker?.longitude)) {
        (final double lat, final double lon)
            when (lat != 0 || lon != 0) &&
                lat.abs() <= 90 &&
                lon.abs() <= 180 =>
          LatLng(lat, lon),
        _ => null,
      },
      batteryVolts: volts,
      batteryPercent: percent,
      people: count(NodeType.chat),
      repeaters: count(NodeType.repeater),
      weather: weather,
      bothDegrees: bothDegrees,
      about: settings.about,
      checkIn: settings.checkIn,
      commands: {
        for (final c in settings.answered)
          if (!c.tellsPlace || (!isChannel && m.authorPrefix == null)) c,
      },
    );
  }

  Future<void> bind(String radioKey) async {
    try {
      await ref
          .read(botsProvider.notifier)
          .bindOldTicks(
            radioKey,
            await ref.read(storeProvider).watchChannels(radioKey).first,
          );
    } on Object catch (e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('auto-reply: $e');
    }
  }

  Future<void> handle(Connected state, Message m) async {
    await bound;
    final settings = await ref.read(botsProvider.future);
    // Under the cover the app sends nothing by itself.
    if (!settings.enabled || ref.read(coverModeProvider)) return;
    final store = ref.read(storeProvider);
    final isChannel = m.kind == MessageKind.channel;
    final clock = ref.read(safetyClockProvider);
    await ref.read(autoSendBudgetProvider).loaded;
    final blocked =
        (await readBlockList(store)).blocks(m) || hiddenReason(m) != null;
    final mark = !isChannel
        ? null
        : switch ((await store.watchChannels(state.radio.key).first)
              .where((c) => Threads.channel(c.slot) == m.thread)
              .firstOrNull) {
            final c? => channelMark(c.secret),
            null => null,
          };
    BotMatch? matched() =>
        engine.match(settings, m, blocked: blocked, now: clock(), mark: mark);
    final first = matched();
    if (first == null) return;
    final name = isChannel
        ? m.senderName ?? 'there'
        : (await chatLinkFor(store, state.radio.key, m.thread)).title;
    Future<void> note(BotOutcome outcome) async {
      if (ref.read(coverModeProvider)) return;
      await addBotLog(store, (
        at: clock(),
        who: name,
        what: first.what,
        outcome: outcome,
      ));
    }

    /// Why it can't go out at this moment.
    Future<BotOutcome?> stopped({bool waits = false}) async =>
        switch (await autoSendHold(ref)) {
          AutoSendHold.sos => BotOutcome.sos,
          AutoSendHold.busy when !waits => BotOutcome.busy,
          // An answer can't keep to the limit the person chose for this chat.
          _
              when ref.read(
                chatLimitedProvider((radioKey: m.radioKey, thread: m.thread)),
              ) =>
            BotOutcome.area,
          _ => null,
        };
    if (first.held ?? await stopped(waits: true) case final why?) {
      return note(why);
    }
    final facts = await factsFor(state, m, first, settings, clock());
    // Another one may have been answered while these were gathered.
    final match = matched();
    if (match == null) return;
    if (match.held case final why?) return note(why);
    final reply = engine.answer(
      match,
      senderName: name,
      now: clock(),
      facts: facts,
      l10n: settings.ownLanguage ? ref.read(appL10nProvider) : null,
    );
    if (reply == null) return;
    try {
      // A late answer is no use, so it waits only this long: for a scan, and
      // then for its turn.
      final since = clock();
      if (!await state.sync.session.untilHome(botAnswerWait)) {
        return await note(BotOutcome.busy);
      }
      // Always marked as automatic, or it would be taken for a person's.
      final marked = await shortenedToFit(
        store,
        m.thread,
        reply,
        taggedAutomatic,
        radioKey: state.radio.key,
        radioName: (state.sync.radio ?? state.radio).self.name,
      );
      if (marked == null) return await note(BotOutcome.failed);
      if (await stopped() case final why?) return await note(why);
      if (ref.read(coverModeProvider)) return;
      final left = botAnswerWait - clock().difference(since);
      if (left <= Duration.zero) return await note(BotOutcome.busy);
      await sendToThread(
        state,
        store,
        m.thread,
        marked,
        automatic: true,
        usefulFor: left,
      );
      await note(BotOutcome.sent);
    } on Object catch (e) {
      ref.read(connectionLogProvider).add('auto-reply: $e');
      await note(BotOutcome.failed);
    }
  }

  void listenTo(RadioConnectionState state) {
    unawaited(incoming?.cancel());
    unawaited(packets?.cancel());
    heard = [];
    incoming = null;
    packets = null;
    if (state is! Connected) return;
    bound = bind(state.radio.key);
    incoming = state.sync.incoming.listen(
      (m) => unawaited(
        handle(state, m).catchError((Object e) {
          if (ref.mounted) {
            ref.read(connectionLogProvider).add('auto-reply: $e');
          }
        }),
      ),
    );
    packets = state.sync.heard.listen((rx) {
      heard.add(rx);
      if (heard.length > _packetsKept) heard.removeAt(0);
    });
  }

  ref.onDispose(() {
    unawaited(incoming?.cancel());
    unawaited(packets?.cancel());
  });
  listenTo(ref.read(connectionProvider));
  ref.listen(connectionProvider, (_, next) => listenTo(next));
});
