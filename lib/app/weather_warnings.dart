/// Official weather warnings for the place of the connected radio, from the
/// weather service of the United States: a notification on this phone, and
/// when the person also wants that, a post on one channel.
///
/// Off until the person switches it on. Posting has a switch of its own,
/// needs a channel picked for it, and counts as an automatic message.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import 'about.dart' show releasesUrl;
import 'area_messages.dart' show chatLimitedProvider;
import 'auto_send.dart';
import 'automated_text.dart';
import 'bot_commands.dart' show cutToBytes;
import 'calls_for_help.dart';
import 'capped_fetch.dart';
import 'chat_send.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'language.dart' show appL10nProvider;
import 'mesh_links.dart' show publicChannelSecret;
import 'notifications.dart';
import 'region_tag.dart' show channelMark;
import 'safety.dart' show safetyClockProvider;

/// Settings key for what the person chose.
const weatherWarningsSetting = 'weather_warnings';

/// Settings key for the warnings already told, until they end.
const weatherToldSetting = 'weather_warnings_told';

/// How often the service is asked.
const weatherLookEvery = Duration(minutes: 10);

/// How long a warning may wait for its turn: until the next look, which has
/// newer ones.
const warningPostWait = weatherLookEvery;

/// How long the service gets for one answer.
const weatherLookTimeout = Duration(seconds: 15);

/// The most one look may tell, here and on the channel each.
const maxWarningsPerLook = 3;

/// The longest post, in bytes.
const maxWarningBytes = 140;

/// The most an answer may hold. Warnings come with long texts and outlines.
const _maxReplyBytes = 1024 * 1024;

/// The most warnings read from one answer, and remembered as told.
const _maxWarnings = 100;

/// A warning that says it lasts longer than this is a mistake.
const _longest = Duration(days: 30);

/// How serious a warning is.
enum WarningLevel { extreme, severe, moderate }

/// One official warning.
typedef WeatherWarning = ({
  String event,
  String area,
  WarningLevel level,

  /// When it was given out.
  DateTime sent,
  DateTime ends,
});

/// The channel warnings are posted to on one radio, known by the mark of its
/// key, as its place in the radio can change.
typedef WarningChannel = ({String mark, String name});

/// What the person chose.
final class WeatherWarningSettings {
  const WeatherWarningSettings({
    this.on = false,
    this.moderate = false,
    this.post = false,
    this.channels = const {},
  });

  /// Reads what [toJson] made. Anything unreadable is off.
  factory WeatherWarningSettings.fromJson(String? raw) {
    try {
      final map = jsonDecode(raw ?? '{}') as Map;
      return WeatherWarningSettings(
        on: map['on'] == true,
        moderate: map['moderate'] == true,
        post: map['post'] == true,
        channels: {
          if (map['channels'] case final Map all)
            for (final e in all.entries)
              if (e.value case {
                'mark': final String mark,
                'name': final String name,
              })
                '${e.key}': (mark: mark, name: name),
        },
      );
    } on Object {
      return const WeatherWarningSettings();
    }
  }

  /// Whether the service is asked and this phone tells.
  final bool on;

  /// Whether moderate warnings count too.
  final bool moderate;

  /// Whether warnings are also posted.
  final bool post;

  /// The channel for each radio, by the radio's key.
  final Map<String, WarningChannel> channels;

  WeatherWarningSettings copyWith({
    bool? on,
    bool? moderate,
    bool? post,
    Map<String, WarningChannel>? channels,
  }) => WeatherWarningSettings(
    on: on ?? this.on,
    moderate: moderate ?? this.moderate,
    post: post ?? this.post,
    channels: channels ?? this.channels,
  );

  String toJson() => jsonEncode({
    'on': on,
    'moderate': moderate,
    'post': post,
    'channels': {
      for (final e in channels.entries)
        e.key: {'mark': e.value.mark, 'name': e.value.name},
    },
  });
}

/// What the person chose, as it changes.
final weatherWarningSettingsProvider = StreamProvider<WeatherWarningSettings>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(weatherWarningsSetting)
      .map((m) => m[''])
      .distinct()
      .map(WeatherWarningSettings.fromJson),
);

/// Changes what the person chose.
Future<void> changeWeatherWarnings(
  MeshStore store,
  WeatherWarningSettings Function(WeatherWarningSettings now) change,
) => store.changeSetting(
  weatherWarningsSetting,
  (raw) => change(WeatherWarningSettings.fromJson(raw)).toJson(),
);

/// Whether warnings may be posted on the channel with this [secret]. Not on
/// the one every radio comes with: it is everyone's, far and wide.
bool mayPostWarnings(List<int> secret) =>
    !listEquals(secret, publicChannelSecret);

/// Roughly where the service has warnings: the states and the territories.
/// The edges take in some of the neighbours.
const _covered = [
  (south: 24.0, west: -125.5, north: 49.6, east: -66.5),
  (south: 51.0, west: -180.0, north: 71.8, east: -129.5),
  (south: 51.0, west: 172.0, north: 54.0, east: 180.0),
  (south: 18.5, west: -161.0, north: 22.7, east: -154.3),
  (south: 17.3, west: -68.2, north: 18.8, east: -64.3),
  (south: 13.0, west: 144.3, north: 20.9, east: 146.4),
  (south: -14.8, west: -171.3, north: -10.8, east: -168.0),
];

/// Whether the service can have warnings for [at]. Elsewhere it isn't asked.
bool hasOfficialWarnings(LatLng at) => _covered.any(
  (b) =>
      at.latitude >= b.south &&
      at.latitude <= b.north &&
      at.longitude >= b.west &&
      at.longitude <= b.east,
);

/// The question for the warnings at [at], to about a kilometre.
Uri weatherWarningsUri(LatLng at) =>
    Uri.parse('https://api.weather.gov/alerts/active').replace(
      queryParameters: {
        'point':
            '${at.latitude.toStringAsFixed(2)},'
            '${at.longitude.toStringAsFixed(2)}',
      },
    );

/// Nothing but plain words: no marks, links, commands or hidden characters.
final _odd = RegExp(r"[^\p{L}\p{N} ,;.()'’/&-]+", unicode: true);

String _plain(Object? text, int most) {
  if (text is! String) return '';
  // Cut first, so a huge text costs nothing.
  final some = text.length > 2000 ? text.substring(0, 2000) : text;
  final words = some
      .replaceAll(_odd, ' ')
      .replaceAll(RegExp(' {2,}'), ' ')
      .trim();
  return words.length > most ? words.substring(0, most).trim() : words;
}

DateTime? _time(Object? text) =>
    text is String && text.length < 40 ? DateTime.tryParse(text) : null;

final _testWord = RegExp(r'\btest\b', caseSensitive: false);

/// The warnings in an answer's [body] that hold at [now], worst first, or
/// null when it isn't such an answer. Leaves out tests, exercises and
/// warnings taken back.
List<WeatherWarning>? parseWeatherWarnings(String body, DateTime now) {
  final List<Object?> features;
  try {
    if (jsonDecode(body) case {'features': final List<Object?> list}) {
      features = list;
    } else {
      return null;
    }
  } on FormatException {
    return null;
  }
  final found = <WeatherWarning>[];
  for (final feature in features.take(_maxWarnings)) {
    if (feature case {'properties': final Map<Object?, Object?> p}) {
      if (p['status'] != 'Actual' || p['response'] == 'AllClear') continue;
      if (p['messageType'] != 'Alert' && p['messageType'] != 'Update') {
        continue;
      }
      final level = switch (p['severity']) {
        'Extreme' => WarningLevel.extreme,
        'Severe' => WarningLevel.severe,
        'Moderate' => WarningLevel.moderate,
        _ => null,
      };
      final event = _plain(p['event'], 60);
      final ends = _time(p['ends']) ?? _time(p['expires']);
      if (level == null ||
          event.isEmpty ||
          _testWord.hasMatch(event) ||
          ends == null ||
          !ends.isAfter(now) ||
          ends.difference(now) > _longest) {
        continue;
      }
      found.add((
        event: event,
        area: _plain(p['areaDesc'], 200),
        level: level,
        sent: _time(p['sent']) ?? now,
        ends: ends,
      ));
    }
  }
  return found..sort((a, b) {
    final worst = a.level.index.compareTo(b.level.index);
    return worst != 0 ? worst : a.ends.compareTo(b.ends);
  });
}

/// What a warning is remembered by: what it is and when it ends. One that is
/// made longer is told again.
String warningKey(WeatherWarning w) =>
    '${w.event}|${w.ends.millisecondsSinceEpoch ~/ 1000}';

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "6:30 PM", or "Jan 2, 6:30 PM" on another day than [now], in the phone's
/// time and as it is written where these warnings are.
String warningTime(DateTime at, DateTime now) {
  final t = at.toLocal();
  final n = now.toLocal();
  final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final time =
      '$hour:${t.minute.toString().padLeft(2, '0')} '
      '${t.hour < 12 ? 'AM' : 'PM'}';
  return t.year == n.year && t.month == n.month && t.day == n.day
      ? time
      : '${_months[t.month - 1]} ${t.day}, $time';
}

/// [w] as posted, marked as automatic and short enough for one message.
/// Stays English, like the warning itself.
String warningPost(WeatherWarning w, DateTime now) => cutToBytes(
  taggedAutomatic(
    '${w.event} until ${warningTime(w.ends, now)}'
    '${w.area.isEmpty ? '' : ': ${w.area}'}',
  ),
  maxWarningBytes,
);

/// Words that may stand before the name of a warning without being part of a
/// longer name, as "Flash" is in "Flash Flood Warning".
const _leadIns = {'a', 'an', 'the', 'new', 'nws', 'alert'};

/// Whether [text], in lower case, names [event] itself and not a warning with
/// a longer name that ends the same.
bool _names(String text, String event) {
  for (final found in RegExp(
    '(?<![\\p{L}\\p{N}])${RegExp.escape(event)}(?![\\p{L}\\p{N}])',
    unicode: true,
  ).allMatches(text)) {
    final word = RegExp(
      r'([\p{L}\p{N}]+)[\s/-]+$',
      unicode: true,
    ).firstMatch(text.substring(0, found.start));
    if (word == null || _leadIns.contains(word[1])) return true;
  }
  return false;
}

final _untilWord = RegExp(r'\b(?:until|till?|through|thru|expires?|ends?)\b');
final _clockTime = RegExp(
  r'\b(\d{1,2}):(\d{2})(?:\s*([ap])\.?m\b)?|\b(\d{1,2})\s*([ap])\.?m\b',
);
final _dayOfMonth = RegExp(
  '\\b(${_months.join('|').toLowerCase()})[a-z]*\\.? (\\d{1,2})\\b',
);

/// Whether [text], in lower case and posted at [posted], gives the time
/// [ends]. Null when it says no time it lasts until.
bool? _endsAt(String text, DateTime ends, DateTime posted) {
  final word = _untilWord.firstMatch(text);
  if (word == null) return null;
  final rest = text.substring(word.end);
  final time = _clockTime.firstMatch(
    rest.length > 40 ? rest.substring(0, 40) : rest,
  );
  if (time == null) return null;
  final end = ends.toLocal();
  final hour = int.parse(time[1] ?? time[4]!);
  final half = time[3] ?? time[5];
  if (int.parse(time[2] ?? '0') != end.minute) return false;
  if (half == null
      ? hour != end.hour
      : hour % 12 + (half == 'p' ? 12 : 0) != end.hour) {
    return false;
  }
  final day = _dayOfMonth.firstMatch(rest.substring(0, time.start));
  if (day != null) {
    return day[1] == _months[end.month - 1].toLowerCase() &&
        int.parse(day[2]!) == end.day;
  }
  // Without a day it is the next time the clock says so.
  return ends.difference(posted) <= const Duration(hours: 24);
}

/// Whether [body], posted at [posted], is a post about [w] made by somebody's
/// app or program. One without a time counts only since [w] was given out.
bool tellsOf(String body, WeatherWarning w, DateTime posted) {
  final text = body.toLowerCase();
  if (!_names(text, w.event.toLowerCase())) return false;
  return _endsAt(text, w.ends, posted) ??
      (isAutomated(body) && !posted.isBefore(w.sent));
}

/// What was told about one warning.
typedef WarningTold = ({DateTime ends, bool here, Set<String> posted});

/// Reads the warnings already told that haven't ended at [now].
Map<String, WarningTold> decodeWarningsTold(String? raw, DateTime now) {
  try {
    final found = <String, WarningTold>{};
    for (final e in (jsonDecode(raw ?? '{}') as Map).entries) {
      if (e.value case {
        'ends': final int ends,
        'here': final bool here,
        'posted': final List<Object?> posted,
      }) {
        final at = DateTime.fromMillisecondsSinceEpoch(ends);
        if (!at.isAfter(now)) continue;
        found['${e.key}'] = (
          ends: at,
          here: here,
          posted: {...posted.whereType<String>()},
        );
      }
    }
    return found;
  } on Object {
    return {};
  }
}

String _encodeTold(Map<String, WarningTold> told) => jsonEncode({
  for (final e in told.entries.skip(
    told.length > _maxWarnings ? told.length - _maxWarnings : 0,
  ))
    e.key: {
      'ends': e.value.ends.millisecondsSinceEpoch,
      'here': e.value.here,
      'posted': [...e.value.posted],
    },
});

/// How the last look went.
enum WarningLook { ok, noPosition, noCoverage, unreachable }

/// Why warnings couldn't be posted.
enum WarningPostProblem {
  /// None is picked for this radio.
  noChannel,

  /// The one picked isn't on this radio any more.
  channelGone,

  /// Only some people in that chat get the messages, which nothing automatic
  /// can keep to.
  limited,

  /// The app sent as many automatic messages as it may in an hour.
  hourFull,

  /// The radio didn't take it. It is tried again.
  notSent,
}

/// What the page shows about the looks.
typedef WarningStatus = ({
  /// The last try, and how it went.
  DateTime? at,
  WarningLook? look,

  /// The last time the service answered, and the warnings it had.
  DateTime? answeredAt,
  List<WeatherWarning> warnings,

  /// Tries in a row that got no answer.
  int failures,
  WarningPostProblem? problem,
});

const WarningStatus _noLook = (
  at: null,
  look: null,
  answeredAt: null,
  warnings: [],
  failures: 0,
  problem: null,
);

/// Makes the client for a request. Tests and the demo replace it.
final weatherWarningsClientProvider = Provider<http.Client Function()>(
  (ref) => http.Client.new,
);

/// How often to check whether it is time for a look.
final weatherCheckEveryProvider = Provider<Duration>(
  (ref) => const Duration(minutes: 1),
);

/// Looks for warnings while that is switched on, and holds how it went.
final weatherWarningsProvider =
    NotifierProvider<WeatherWarnings, WarningStatus>(WeatherWarnings.new);

class WeatherWarnings extends Notifier<WarningStatus> {
  bool _looking = false;

  /// Whether the person asked for a look before it is time.
  bool _asked = false;

  /// The posts the radio refused, by channel and warning: how often in a row,
  /// and when to try again.
  final _refused = <String, ({int times, DateTime again})>{};

  @override
  WarningStatus build() {
    final on = ref.watch(
      weatherWarningSettingsProvider.select((s) => s.value?.on ?? false),
    );
    if (!on) return _noLook;
    final timer = Timer.periodic(
      ref.watch(weatherCheckEveryProvider),
      (_) => unawaited(check()),
    );
    ref.onDispose(timer.cancel);
    unawaited(Future(check));
    return _noLook;
  }

  /// Looks at once because the person asked, though not again and again.
  Future<void> lookNow() async {
    final last = state.at;
    final now = ref.read(safetyClockProvider)();
    if (last != null &&
        now.difference(last).abs() < const Duration(seconds: 30)) {
      return;
    }
    _asked = true;
    await check();
  }

  /// Looks when the last look is long enough ago and nothing else comes
  /// first. What was held up is made good at the next check.
  Future<void> check() async {
    if (_looking || !ref.mounted) return;
    if (!(ref.read(weatherWarningSettingsProvider).value?.on ?? false)) return;
    _looking = true;
    try {
      await _check();
    } on Object catch (e) {
      if (ref.mounted) {
        ref.read(connectionLogProvider).add('weather warnings: $e');
      }
    } finally {
      _looking = false;
    }
  }

  /// Whether everything must be still: an SOS, a scan, or the cover.
  Future<bool> _held() async =>
      await autoSendHold(ref) != null ||
      !ref.mounted ||
      ref.read(coverModeProvider);

  Future<void> _check() async {
    final now = ref.read(safetyClockProvider)();
    final last = state.at;
    if (!_asked &&
        last != null &&
        now.difference(last).abs() < weatherLookEvery) {
      return;
    }
    final connection = ref.read(connectionProvider);
    if (connection is! Connected || await _held()) return;
    _asked = false;
    LatLng? at(({double lat, double lon})? p) =>
        p == null ? null : LatLng(p.lat, p.lon);
    LatLng? here;
    try {
      here = at(await connection.sync.readPosition());
    } on Object {
      // Where it was when it connected, then.
    }
    if (!ref.mounted) return;
    here ??= at(MeshSync.positionOf(connection.radio.self));
    void show(WarningLook look) {
      if (!ref.mounted) return;
      state = (
        at: now,
        look: look,
        answeredAt: state.answeredAt,
        warnings: const [],
        failures: look == WarningLook.unreachable ? state.failures + 1 : 0,
        problem: null,
      );
    }

    if (here == null) return show(WarningLook.noPosition);
    if (!hasOfficialWarnings(here)) return show(WarningLook.noCoverage);
    final (:look, :warnings) = await _ask(here, now);
    if (!ref.mounted) return;
    if (look != WarningLook.ok) return show(look);
    // It may have been switched off, or an SOS begun, while it was asked.
    final settings = WeatherWarningSettings.fromJson(
      await ref.read(storeProvider).setting(weatherWarningsSetting),
    );
    if (!settings.on || await _held() || !ref.mounted) return;
    final wanted = [
      for (final w in warnings)
        if (settings.moderate || w.level != WarningLevel.moderate) w,
    ];
    state = (
      at: now,
      look: WarningLook.ok,
      answeredAt: now,
      warnings: wanted,
      failures: 0,
      problem: null,
    );
    await _tellHere(wanted);
    if (!settings.post) return;
    final problem = await _post(connection, settings, wanted);
    if (!ref.mounted) return;
    state = (
      at: state.at,
      look: state.look,
      answeredAt: state.answeredAt,
      warnings: state.warnings,
      failures: state.failures,
      problem: problem,
    );
  }

  Future<({WarningLook look, List<WeatherWarning> warnings})> _ask(
    LatLng here,
    DateTime now,
  ) async {
    final client = ref.read(weatherWarningsClientProvider)();
    try {
      final reply = await fetchCapped(
        client,
        http.Request('GET', weatherWarningsUri(here))
          ..followRedirects = false
          ..headers['User-Agent'] = 'NOTORYX Independent ($releasesUrl)'
          ..headers['Accept'] = 'application/geo+json',
        maxBytes: _maxReplyBytes,
        timeout: weatherLookTimeout,
        cancel: CancelSwitch(),
      );
      // It refuses places it has nothing to do with.
      if (reply.status == 400 || reply.status == 404) {
        return (look: WarningLook.noCoverage, warnings: <WeatherWarning>[]);
      }
      final found = reply.status != 200
          ? null
          : parseWeatherWarnings(
              utf8.decode(reply.bytes, allowMalformed: true),
              now,
            );
      return found == null
          ? (look: WarningLook.unreachable, warnings: <WeatherWarning>[])
          : (look: WarningLook.ok, warnings: found);
    } on FetchException {
      return (look: WarningLook.unreachable, warnings: <WeatherWarning>[]);
    } finally {
      client.close();
    }
  }

  Future<Map<String, WarningTold>> _told() async => decodeWarningsTold(
    await ref.read(storeProvider).setting(weatherToldSetting),
    ref.read(safetyClockProvider)(),
  );

  /// Remembers that [w] was told, [here] or on the channel with the mark
  /// [posted].
  Future<void> _remember(
    WeatherWarning w, {
    bool here = false,
    String? posted,
  }) {
    final now = ref.read(safetyClockProvider)();
    return ref.read(storeProvider).changeSetting(weatherToldSetting, (raw) {
      final told = decodeWarningsTold(raw, now);
      final before = told.remove(warningKey(w));
      told[warningKey(w)] = (
        ends: w.ends,
        here: here || (before?.here ?? false),
        posted: {...?before?.posted, ?posted},
      );
      return _encodeTold(told);
    });
  }

  Future<void> _tellHere(List<WeatherWarning> warnings) async {
    final told = await _told();
    final l10n = ref.read(appL10nProvider);
    final now = ref.read(safetyClockProvider)();
    for (final w
        in warnings
            .where((w) => !(told[warningKey(w)]?.here ?? false))
            .take(maxWarningsPerLook)) {
      if (!ref.mounted || ref.read(coverModeProvider)) return;
      final until = l10n.gautWarnUntil(warningTime(w.ends, now));
      await ref
          .read(messageNotifierProvider)
          .show(
            id: 'weather|${warningKey(w)}'.hashCode & 0x7fffffff,
            title: w.event,
            body: w.area.isEmpty ? until : '$until\n${w.area}',
            chat: (thread: '', title: '', isChannel: false),
            kind: AlertKind.weather,
          );
      await _remember(w, here: true);
    }
  }

  /// Posts what wasn't posted yet, and says what stood in the way.
  Future<WarningPostProblem?> _post(
    Connected connection,
    WeatherWarningSettings settings,
    List<WeatherWarning> warnings,
  ) async {
    final store = ref.read(storeProvider);
    final radioKey = connection.radio.key;
    final picked = settings.channels[radioKey];
    if (picked == null) return WarningPostProblem.noChannel;
    Future<Channel?> find() async => (await store.watchChannels(radioKey).first)
        .where(
          (c) =>
              channelMark(c.secret) == picked.mark && mayPostWarnings(c.secret),
        )
        .firstOrNull;
    if (await find() == null) return WarningPostProblem.channelGone;
    final told = await _told();
    final budget = ref.read(autoSendBudgetProvider);
    await budget.loaded;
    // What failed is forgotten once its warning is over.
    final current = {for (final w in warnings) _refusedId(picked.mark, w)};
    _refused.removeWhere((id, _) => !current.contains(id));
    var posted = 0;
    WarningPostProblem? problem;
    for (final w in warnings) {
      if (posted >= maxWarningsPerLook) break;
      if (told[warningKey(w)]?.posted.contains(picked.mark) ?? false) continue;
      final now = ref.read(safetyClockProvider)();
      final id = _refusedId(picked.mark, w);
      final refused = _refused[id];
      if (refused != null && now.isBefore(refused.again)) {
        // The others still get their turn.
        problem = WarningPostProblem.notSent;
        continue;
      }
      // It can have moved, or gone, since the last one went out.
      final channel = await find();
      if (channel == null) return WarningPostProblem.channelGone;
      final thread = Threads.channel(channel.slot);
      if (await _isKnown(radioKey, thread, w, now)) {
        await _remember(w, posted: picked.mark);
        continue;
      }
      // A long radio name leaves less room in a channel.
      final text = await shortenedToFit(
        store,
        thread,
        warningPost(w, now),
        (text) => text,
        radioKey: radioKey,
        // As it is called now.
        radioName: (connection.sync.radio ?? connection.radio).self.name,
      );
      // Nothing from a server may pass for a person in trouble.
      if (text == null || isCallForHelp(text)) continue;
      if (await _held() || connection.sync.session.isClosed) return null;
      if (ref.read(chatLimitedProvider((radioKey: radioKey, thread: thread)))) {
        return WarningPostProblem.limited;
      }
      if (!budget.hasRoom(now)) return WarningPostProblem.hourFull;
      budget.note(now);
      posted++;
      try {
        await sendToThread(
          connection,
          store,
          thread,
          text,
          automatic: true,
          usefulFor: warningPostWait,
        );
      } on Object catch (e) {
        // Not remembered, so a later look tries it again: the next one, and
        // then less and less often, as each try takes one from the budget.
        final times = (refused?.times ?? 0) + 1;
        _refused[id] = (
          times: times,
          again: now.add(weatherLookEvery * (1 << math.min(times - 1, 5))),
        );
        problem = WarningPostProblem.notSent;
        if (ref.mounted) {
          ref.read(connectionLogProvider).add('weather warnings: $e');
        }
        await _removeFailed(radioKey, thread, text);
        if (!ref.mounted) return null;
        continue;
      }
      _refused.remove(id);
      await _remember(w, posted: picked.mark);
      if (!ref.mounted) return null;
    }
    return problem;
  }

  static String _refusedId(String mark, WeatherWarning w) =>
      '$mark|${warningKey(w)}';

  /// Takes a post the radio refused out of the chat, as it is tried again.
  Future<void> _removeFailed(
    String radioKey,
    String thread,
    String text,
  ) async {
    if (!ref.mounted) return;
    final store = ref.read(storeProvider);
    final latest = await store.watchThread(radioKey, thread, newest: 20).first;
    await store.deleteMessages([
      for (final m in latest)
        if (m.outgoing && m.status == MessageStatus.failed && m.body == text)
          m.id,
    ]);
  }

  /// Whether somebody else posted [w] on [thread] lately. That may have been
  /// before the service gave it out again, with the same end.
  Future<bool> _isKnown(
    String radioKey,
    String thread,
    WeatherWarning w,
    DateTime now,
  ) async {
    final posts = await ref
        .read(storeProvider)
        .channelPosts(
          radioKey: radioKey,
          thread: thread,
          since: now.subtract(const Duration(hours: 12)),
          limit: 500,
        );
    return posts.any(
      (m) =>
          tellsOf(m.body, w, DateTime.fromMillisecondsSinceEpoch(m.storedAt)),
    );
  }
}
