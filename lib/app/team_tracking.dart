/// Team tracking: sharing your own position with a team on a private
/// channel, and reading the positions others share that way.
///
/// A shared position is an ordinary channel post, in English so every app
/// reads it the same way:
///
/// ```text
/// m:<latitude>,<longitude>|<label>|t
/// ```
///
/// Latitude and longitude have five decimals. The label is the sender's
/// radio name with any `|` turned into `/`. The `t` at the end marks the
/// post as a tracked position rather than a place someone pointed out.
library;

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'position.dart';
import 'range_rings.dart' show metresBetween;
import 'team_bundle.dart' show isOpenChannel;

/// The waits between shared positions a person can pick, in minutes.
const teamIntervals = [10, 15, 30, 60];

/// The wait used until another is picked.
const teamIntervalDefault = 15;

/// Tracking turns itself off this long after it was switched on.
const teamTrackingLength = Duration(hours: 12);

/// A position is only sent again once you have moved this far, in metres.
const teamMinMoveMetres = 25.0;

/// Standing still, a position is sent anyway after this many waits.
const teamStillIntervals = 3;

/// A shared position older than this is shown faded, with its age.
const teamStaleAfter = Duration(minutes: 45);

/// Points kept in one person's trail.
const teamTrailPoints = 200;

/// How far back the live team view looks.
const teamTrailLength = Duration(hours: 24);

/// Setting keys.
const teamTrackingSetting = 'team_tracking';
const teamIntervalSetting = 'team_tracking.interval';
const teamLayerSetting = 'map.teamLayer';

/// The channel post that shares [at] under [label].
String teamPostText(LatLng at, String label) =>
    'm:${at.latitude.toStringAsFixed(5)},${at.longitude.toStringAsFixed(5)}'
    '|${label.replaceAll('|', '/')}|t';

final _post = RegExp(r'^m:(-?\d{1,2}(?:\.\d+)?),(-?\d{1,3}(?:\.\d+)?)$');

/// The tracked position in a channel post, or null when [body] isn't one.
/// Only posts flagged `t` count.
({LatLng at, String label})? parseTeamPost(String body) {
  final parts = body.trim().split('|');
  if (parts.length < 3 || !parts.last.contains('t')) return null;
  final m = _post.firstMatch(parts.first);
  if (m == null) return null;
  final lat = double.parse(m.group(1)!), lon = double.parse(m.group(2)!);
  if (lat.abs() > 90 || lon.abs() > 180) return null;
  return (
    at: LatLng(lat, lon),
    label: parts.sublist(1, parts.length - 1).join('|').trim(),
  );
}

/// One place someone was, and when.
typedef TeamFix = ({DateTime at, LatLng where});

/// One person on one channel: where they are now and where they were.
final class TeamMember {
  const TeamMember({
    required this.name,
    required this.thread,
    required this.mine,
    required this.trail,
  });

  /// The name they post under.
  final String name;

  /// The channel's chat, such as `c:2`.
  final String thread;

  /// Whether this is your own radio.
  final bool mine;

  /// Oldest first; never empty.
  final List<TeamFix> trail;

  TeamFix get latest => trail.last;

  /// Tells one person on one channel from every other.
  String get id => '$thread:${mine ? '' : name}';
}

/// Whether a position shared at [at] is old enough to show faded.
bool teamFixIsStale(DateTime at, DateTime now) =>
    now.difference(at) >= teamStaleAfter;

/// How far behind this phone's clock a sender's may be and still be
/// believed.
const teamClockTolerance = Duration(minutes: 5);

/// When a stored post says its sender was there. The sender's clock is
/// used only when it is at most [teamClockTolerance] behind the moment the
/// post arrived here, and not ahead of it. A radio whose clock is wrong
/// would otherwise look hours old the moment it shares.
DateTime teamPostTime(Message m) {
  final sent = m.sentAt * 1000;
  final believed =
      sent <= m.storedAt &&
      sent >= m.storedAt - teamClockTolerance.inMilliseconds;
  return DateTime.fromMillisecondsSinceEpoch(believed ? sent : m.storedAt);
}

/// Groups tracked positions in [posts] (channel posts, any order) by who
/// shared them and on which channel. Your own are named [myName]. Sorted
/// by name. Each trail keeps its newest [trailPoints]; null keeps them all.
/// Posts that arrived before [since] are left out.
List<TeamMember> teamMembers(
  List<Message> posts, {
  required String myName,
  int? trailPoints = teamTrailPoints,
  DateTime? since,
}) {
  final from = since?.millisecondsSinceEpoch;
  final found =
      <
        String,
        ({String name, String thread, bool mine, List<TeamFix> trail})
      >{};
  for (final m in posts) {
    if (from != null && m.storedAt < from) continue;
    final post = parseTeamPost(m.body);
    if (post == null) continue;
    if (m.outgoing &&
        (m.status == MessageStatus.failed ||
            m.status == MessageStatus.waiting ||
            m.status == MessageStatus.held)) {
      continue;
    }
    final name = m.outgoing
        ? myName
        : (m.senderName?.trim().isNotEmpty ?? false)
        ? m.senderName!.trim()
        : post.label;
    if (name.isEmpty) continue;
    final key = '${m.thread}:${m.outgoing ? '' : name}';
    (found[key] ??= (
      name: name,
      thread: m.thread,
      mine: m.outgoing,
      trail: [],
    )).trail.add((at: teamPostTime(m), where: post.at));
  }
  return [
    for (final f in found.values)
      TeamMember(
        name: f.name,
        thread: f.thread,
        mine: f.mine,
        trail: () {
          f.trail.sort((a, b) => a.at.compareTo(b.at));
          return trailPoints != null && f.trail.length > trailPoints
              ? f.trail.sublist(f.trail.length - trailPoints)
              : f.trail;
        }(),
      ),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// The clock team tracking runs on. Tests replace it.
final teamClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// How often tracking looks whether a position is due. Tests replace it.
final teamTickProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 30),
);

/// Stored channel posts on [radioKey] that share a tracked position and
/// that chats would show, oldest first, from [since] on.
Stream<List<Message>> watchTeamPosts(
  MeshDatabase db,
  String radioKey, {
  DateTime? since,
}) =>
    (db.select(db.messages)
          ..where(
            (m) =>
                m.radioKey.equals(radioKey) &
                m.kind.equalsValue(MessageKind.channel) &
                m.body.like('m:%|%') &
                m.storedAt.isBiggerOrEqualValue(
                  since?.millisecondsSinceEpoch ?? 0,
                ) &
                CustomExpression<bool>(MeshStore.shownSql('')),
          )
          ..orderBy([(m) => OrderingTerm.asc(m.id)]))
        .watch();

/// The block lists as stored, so the team is read again when they change.
final _blockListsProvider = StreamProvider<String>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix('blocked_')
      .map((m) => m.entries.map((e) => '${e.key}=${e.value}').join('\n')),
);

/// Everyone sharing a tracked position on [radioKey]'s channels in the
/// last day: the newest position of each with the ones before it.
final teamPositionsProvider = StreamProvider.family<List<TeamMember>, String>((
  ref,
  radioKey,
) {
  // Where the team is would give the cover away.
  if (ref.watch(coverModeProvider)) return Stream.value(const []);
  final db = ref.watch(databaseProvider);
  final myName = ref.watch(radioNameProvider) ?? '';
  ref.watch(_blockListsProvider);
  final clock = ref.read(teamClockProvider);
  // The day is counted back from now each time the posts are read again,
  // not from when the app was opened.
  return watchTeamPosts(
    db,
    radioKey,
    since: clock().subtract(teamTrailLength),
  ).map(
    (posts) => teamMembers(
      posts,
      myName: myName,
      since: clock().subtract(teamTrailLength),
    ),
  );
});

/// Whether the map shows the team. On unless turned off.
final teamLayerProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(teamLayerSetting)
      .map((m) => m[''] != '0'),
);

/// Shows or hides the team on the map.
Future<void> setTeamLayer(MeshStore store, bool on) =>
    store.saveSetting(teamLayerSetting, on ? '1' : '0');

/// The channels a radio could track on: ones with a key of their own.
/// The public channel and hashtag channels never are.
List<Channel> teamChannels(List<Channel> channels) => [
  for (final c in channels)
    if (c.name.trim().isNotEmpty && !isOpenChannel(c.name, c.secret)) c,
];

/// Why tracking last turned itself off.
enum TeamTrackingEnd { timeUp, channelGone }

/// Where team tracking stands.
final class TeamTrackingState {
  const TeamTrackingState({
    this.intervalMinutes = teamIntervalDefault,
    this.radioKey,
    this.channelKey,
    this.startedAt,
    this.lastSentAt,
    this.lastSent,
    this.waitingForPosition = false,
    this.ended,
  });

  /// Minutes between shared positions.
  final int intervalMinutes;

  /// The radio tracking was switched on with; null when it's off.
  final String? radioKey;

  /// The tracked channel's key in hex, which stays the same if the channel
  /// moves to another slot.
  final String? channelKey;
  final DateTime? startedAt;
  final DateTime? lastSentAt;
  final LatLng? lastSent;

  /// Whether the last look found no position to send.
  final bool waitingForPosition;

  /// Why it turned itself off, until it's switched on again.
  final TeamTrackingEnd? ended;

  bool get on => startedAt != null && channelKey != null && radioKey != null;

  Duration get interval => Duration(minutes: intervalMinutes);

  /// When it turns itself off.
  DateTime? get endsAt => startedAt?.add(teamTrackingLength);
}

/// Whether a position is due: at once the first time, after [interval]
/// once you have moved [teamMinMoveMetres], and after [teamStillIntervals]
/// of them in any case.
bool teamPositionDue({
  required DateTime now,
  required Duration interval,
  required DateTime? lastSentAt,
  required LatLng? lastSent,
  required LatLng here,
}) {
  if (lastSentAt == null || lastSent == null) return true;
  final waited = now.difference(lastSentAt);
  if (waited >= interval * teamStillIntervals) return true;
  return waited >= interval &&
      metresBetween(lastSent, here) >= teamMinMoveMetres;
}

/// Team tracking's switch, channel and wait.
final teamTrackingProvider =
    AsyncNotifierProvider<TeamTracking, TeamTrackingState>(TeamTracking.new);

/// Turns team tracking on and off and sends the positions. What it was
/// doing is kept in settings, so it carries on after the app restarts.
class TeamTracking extends AsyncNotifier<TeamTrackingState> {
  MeshStore get _store => ref.read(storeProvider);
  DateTime get _now => ref.read(teamClockProvider)();
  bool _busy = false;

  @override
  Future<TeamTrackingState> build() async {
    final store = ref.read(storeProvider);
    final minutes = int.tryParse(
      await store.setting(teamIntervalSetting) ?? '',
    );
    final interval = teamIntervals.contains(minutes)
        ? minutes!
        : teamIntervalDefault;
    final saved = _decode(await store.setting(teamTrackingSetting), interval);
    if (saved == null) return TeamTrackingState(intervalMinutes: interval);
    if (!_now.isBefore(saved.endsAt!)) {
      await store.removeSetting(teamTrackingSetting);
      return TeamTrackingState(
        intervalMinutes: interval,
        ended: TeamTrackingEnd.timeUp,
      );
    }
    return saved;
  }

  static TeamTrackingState? _decode(String? raw, int interval) {
    if (raw == null) return null;
    Object? stored;
    try {
      stored = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (stored case {
      'radio': final String radio,
      'channel': final String channel,
      'started': final int started,
    }) {
      final sent = stored['sent'];
      final lat = stored['lat'], lon = stored['lon'];
      return TeamTrackingState(
        intervalMinutes: interval,
        radioKey: radio,
        channelKey: channel,
        startedAt: DateTime.fromMillisecondsSinceEpoch(started),
        lastSentAt: sent is int
            ? DateTime.fromMillisecondsSinceEpoch(sent)
            : null,
        lastSent: lat is num && lon is num
            ? LatLng(lat.toDouble(), lon.toDouble())
            : null,
      );
    }
    return null;
  }

  Future<void> _save(TeamTrackingState s) async {
    state = AsyncData(s);
    if (!s.on) {
      await _store.removeSetting(teamTrackingSetting);
      return;
    }
    await _store.saveSetting(
      teamTrackingSetting,
      jsonEncode({
        'radio': s.radioKey,
        'channel': s.channelKey,
        'started': s.startedAt!.millisecondsSinceEpoch,
        if (s.lastSentAt case final at?) 'sent': at.millisecondsSinceEpoch,
        if (s.lastSent case final p?) ...{
          'lat': p.latitude,
          'lon': p.longitude,
        },
      }),
    );
  }

  /// Picks the wait between positions, and remembers it.
  Future<void> setInterval(int minutes) async {
    if (!teamIntervals.contains(minutes)) return;
    final s = await future;
    await _store.saveSetting(teamIntervalSetting, '$minutes');
    state = AsyncData(
      TeamTrackingState(
        intervalMinutes: minutes,
        radioKey: s.radioKey,
        channelKey: s.channelKey,
        startedAt: s.startedAt,
        lastSentAt: s.lastSentAt,
        lastSent: s.lastSent,
        waitingForPosition: s.waitingForPosition,
        ended: s.ended,
      ),
    );
  }

  /// Switches tracking on for the channel with [channelKey] (hex) on the
  /// connected radio, and shares a position at once. False when there is
  /// no radio or the channel isn't a private one on it.
  Future<bool> turnOn(String channelKey) async {
    final s = await future;
    final connection = ref.read(connectionProvider);
    if (connection is! Connected) return false;
    final channels = teamChannels(await _store.channels(connection.radio.key));
    if (!channels.any((c) => toHex(c.secret) == channelKey)) return false;
    await _save(
      TeamTrackingState(
        intervalMinutes: s.intervalMinutes,
        radioKey: connection.radio.key,
        channelKey: channelKey,
        startedAt: _now,
      ),
    );
    // Switching on is the person asking, so location may be asked for.
    await check(mayAsk: true);
    return true;
  }

  /// Switches tracking off.
  Future<void> turnOff() => _end(null);

  Future<void> _end(TeamTrackingEnd? why) async {
    final s = await future;
    await _save(
      TeamTrackingState(intervalMinutes: s.intervalMinutes, ended: why),
    );
  }

  /// Looks whether a position is due and sends it. Runs every
  /// [teamTickProvider] while the app is open. [mayAsk] lets the phone ask
  /// for location permission.
  Future<void> check({bool mayAsk = false}) async {
    if (_busy) return;
    _busy = true;
    try {
      await _check(mayAsk);
    } finally {
      _busy = false;
    }
  }

  Future<void> _check(bool mayAsk) async {
    final s = await future;
    if (!s.on) return;
    final now = _now;
    if (!now.isBefore(s.endsAt!)) return _end(TeamTrackingEnd.timeUp);
    final connection = ref.read(connectionProvider);
    // Another radio, or none: wait for the one it was switched on with.
    if (connection is! Connected || connection.radio.key != s.radioKey) return;
    // On someone else's network: the next look tries again.
    if (connection.sync.session.away != null) return;
    final channel = teamChannels(await _store.channels(connection.radio.key))
        .where((c) => toHex(c.secret) == s.channelKey)
        .firstOrNull;
    if (channel == null) return _end(TeamTrackingEnd.channelGone);

    LatLng? here;
    try {
      here = await ref.read(
        mayAsk ? phonePositionProvider : allowedPhonePositionProvider,
      )();
    } on Object {
      here = null;
    }
    if (!ref.mounted) return;
    final latest = state.value;
    // Switched off, or on again, while the position was being found.
    if (latest == null || !latest.on || latest.startedAt != s.startedAt) {
      return;
    }
    if (here == null) {
      if (!latest.waitingForPosition) _show(latest, waiting: true);
      return;
    }
    if (!teamPositionDue(
      now: now,
      interval: latest.interval,
      lastSentAt: latest.lastSentAt,
      lastSent: latest.lastSent,
      here: here,
    )) {
      if (latest.waitingForPosition) _show(latest, waiting: false);
      return;
    }
    try {
      await connection.sync.sendChannel(
        channel.slot,
        teamPostText(here, connection.radio.self.name),
        // Sent as written, so every app on the channel can read it.
        compress: false,
      );
    } on Object {
      // The radio didn't take it. The next look tries again.
      return;
    }
    if (!ref.mounted) return;
    final after = state.value;
    if (after == null || !after.on || after.startedAt != s.startedAt) return;
    await _save(
      TeamTrackingState(
        intervalMinutes: after.intervalMinutes,
        radioKey: after.radioKey,
        channelKey: after.channelKey,
        startedAt: after.startedAt,
        lastSentAt: now,
        lastSent: here,
      ),
    );
  }

  void _show(TeamTrackingState s, {required bool waiting}) => state = AsyncData(
    TeamTrackingState(
      intervalMinutes: s.intervalMinutes,
      radioKey: s.radioKey,
      channelKey: s.channelKey,
      startedAt: s.startedAt,
      lastSentAt: s.lastSentAt,
      lastSent: s.lastSent,
      waitingForPosition: waiting,
    ),
  );
}

/// Keeps team tracking going while the app is open: looks every
/// [teamTickProvider], and as soon as the radio comes back.
final teamTrackingRunnerProvider = Provider<void>((ref) {
  void look() => unawaited(
    ref.read(teamTrackingProvider.notifier).check().catchError((Object _) {
      // Storage went away under it, as when the app is closing.
    }),
  );
  final timer = Timer.periodic(ref.watch(teamTickProvider), (_) => look());
  ref
    ..onDispose(timer.cancel)
    ..listen(connectionProvider, (before, now) {
      if (now is Connected && before is! Connected) look();
    });
});
