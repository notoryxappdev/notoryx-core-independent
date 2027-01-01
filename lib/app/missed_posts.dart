/// Asking the analyzer server for posts in the person's channels that their
/// radio missed. Off until switched on, and only for an area they chose.
///
/// The packets come still locked and are opened on this phone, so neither
/// the channels nor which posts could be read are told to anyone. What is
/// found is kept with the other posts from the internet (internet_posts.dart):
/// marked, silent and never counted as unread.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../data/data.dart';
import '../radio/radio.dart';
import 'analyzer_server.dart';
import 'calls_for_help.dart' show isCallForHelp;
import 'capped_fetch.dart' show CancelSwitch;
import 'connection.dart';
import 'cover_mode.dart';
import 'demo_mode.dart';
import 'internet_posts.dart';
import 'mqtt_packets.dart' show tidyStranger;
import 'network_stats_share.dart' show readHeard;
import 'observer_reach.dart';
import 'safety.dart' show safetyClockProvider;

const missedPostsSetting = 'missed_posts';
const _paceSetting = 'missed_posts_pace';
String _placeSetting(String radioKey) => 'missed_posts_at:$radioKey';
String _clearedSetting(String radioKey) => 'missed_posts_cleared:$radioKey';
String _deletedSetting(String radioKey) => 'missed_posts_deleted:$radioKey';

/// How far back it looks at most.
const missedPostsWindow = Duration(hours: 6);

/// The least time between two looks, and the longest after errors.
const missedPostsPace = Duration(minutes: 2);
const _slowestPace = Duration(minutes: 15);

/// The longest it stays away because the server asked it to.
const missedPostsLongestWait = Duration(hours: 6);

/// How many packets a page has, and how many pages one look reads.
const missedPostsPage = 200;
const missedPostsPages = 5;
const _maxBytes = 2 * 1024 * 1024;

/// The most codes an area can have.
const missedPostsMaxCodes = 5;

/// The area in what the person typed, as the server takes it: one to five
/// codes of three or four letters. Null when it isn't that.
String? readMissedArea(String typed) {
  if (typed.length > 100) return null;
  final codes = {
    for (final c in typed.toUpperCase().split(RegExp(r'[\s,;]+')))
      if (c.isNotEmpty) c,
  };
  if (codes.isEmpty || codes.length > missedPostsMaxCodes) return null;
  final code = RegExp(r'^[A-Z]{3,4}$');
  return codes.every(code.hasMatch) ? codes.join(',') : null;
}

final class MissedPosts {
  const MissedPosts({this.on = false, this.area});

  final bool on;

  /// Codes with commas between them, or null when none was chosen.
  final String? area;

  /// The area to ask about now, or null when nothing may be asked.
  String? get asks => on ? area : null;

  static MissedPosts decode(String? raw) {
    if (_map(raw) case final json?) {
      final area = json['area'];
      return MissedPosts(
        on: json['on'] == true,
        area: area is String ? readMissedArea(area) : null,
      );
    }
    return const MissedPosts();
  }

  String encode() => jsonEncode({'on': on, 'area': area});

  @override
  bool operator ==(Object other) =>
      other is MissedPosts && other.on == on && other.area == area;

  @override
  int get hashCode => Object.hash(on, area);
}

Map<String, Object?>? _map(String? raw) {
  if (raw == null) return null;
  try {
    final json = jsonDecode(raw);
    return json is Map<String, Object?> ? json : null;
  } on FormatException {
    return null;
  }
}

Stream<String?> _watch(MeshStore store, String setting) =>
    store.watchSettingsWithPrefix(setting).map((s) => s['']).distinct();

final missedPostsProvider = StreamProvider<MissedPosts>(
  (ref) => _watch(
    ref.watch(storeProvider),
    missedPostsSetting,
  ).map(MissedPosts.decode),
);

/// Saves [settings]. It can't be on without an area.
Future<void> saveMissedPosts(MeshStore store, MissedPosts settings) =>
    store.saveSetting(
      missedPostsSetting,
      MissedPosts(
        on: settings.on && settings.area != null,
        area: settings.area,
      ).encode(),
    );

/// How asking went, and when it may be done again. One for all radios, so
/// changing between them doesn't ask more often. What went wrong counts only
/// for the server it went wrong on.
final class MissedPostsPace {
  const MissedPostsPace({
    this.server,
    this.triedAt,
    this.okAt,
    this.fails = 0,
    this.wait,
  });

  /// Whom it asked.
  final String? server;

  final DateTime? triedAt;
  final DateTime? okAt;

  /// How many tries in a row failed.
  final int fails;

  /// How long the server asked to be left alone.
  final Duration? wait;

  /// What of it counts for [now], the server to ask next: after another one
  /// only when that was asked.
  MissedPostsPace on(String now) =>
      now == server ? this : MissedPostsPace(server: now, triedAt: triedAt);

  /// How long from [now] until it may be asked again.
  Duration dueIn(DateTime now) {
    final tried = triedAt;
    // The clock was set back.
    if (tried == null || tried.isAfter(now)) return Duration.zero;
    var pace = missedPostsPace * (1 << fails.clamp(0, 3));
    if (pace > _slowestPace) pace = _slowestPace;
    if (wait case final wait? when wait > pace) pace = wait;
    final left = tried.add(pace).difference(now);
    return left.isNegative ? Duration.zero : left;
  }

  static MissedPostsPace decode(String? raw) {
    final json = _map(raw) ?? const {};
    DateTime? time(Object? v) => v is int && v >= 0 && v < 1 << 52
        ? DateTime.fromMillisecondsSinceEpoch(v)
        : null;
    final fails = json['fails'];
    final wait = json['wait'];
    final server = json['server'];
    return MissedPostsPace(
      server: server is String ? server : null,
      triedAt: time(json['tried']),
      okAt: time(json['ok']),
      fails: fails is int && fails > 0 ? fails : 0,
      wait: wait is int && wait > 0
          ? Duration(seconds: wait.clamp(0, missedPostsLongestWait.inSeconds))
          : null,
    );
  }

  String encode() => jsonEncode({
    'server': ?server,
    'tried': ?triedAt?.millisecondsSinceEpoch,
    'ok': ?okAt?.millisecondsSinceEpoch,
    'fails': fails,
    'wait': ?wait?.inSeconds,
  });
}

final missedPostsPaceProvider = StreamProvider.autoDispose<MissedPostsPace>(
  (ref) => _watch(
    ref.watch(storeProvider),
    _paceSetting,
  ).map(MissedPostsPace.decode),
);

/// How far one radio's posts were read, on one server and for one area.
typedef _Place = ({DateTime from, Set<String> seen});

_Place? _readPlace(String? raw, String server, String area) {
  final json = _map(raw);
  if (json == null || json['server'] != server || json['area'] != area) {
    return null;
  }
  final from = json['from'];
  final seen = json['seen'];
  if (from is! int || from < 0 || from >= 1 << 52) return null;
  return (
    from: DateTime.fromMillisecondsSinceEpoch(from, isUtc: true),
    seen: {...?(seen is List<Object?> ? seen.whereType<String>() : null)},
  );
}

/// Notes that the channel with [mark] was cleared, so what was on it before
/// doesn't come back from the internet.
Future<void> noteChannelCleared(
  MeshStore store,
  String radioKey,
  String mark,
  DateTime at,
) => store.changeSetting(_clearedSetting(radioKey), (raw) {
  final all = {...?_map(raw)}..remove(mark);
  while (all.length >= 64) {
    all.remove(all.keys.first);
  }
  return jsonEncode({...all, mark: at.millisecondsSinceEpoch});
});

/// Tells a post apart without keeping its words.
String _postMark(String channel, int sentAt, String body) => sha256
    .convert(utf8.encode('$channel $sentAt ${tidyStranger(body, 200)}'))
    .toString()
    .substring(0, 16);

/// Notes that the person deleted a post from the channel with the mark
/// [channel], so it doesn't come back from the internet.
Future<void> notePostDeleted(
  MeshStore store,
  String radioKey, {
  required String channel,
  required int sentAt,
  required String body,
}) => store.changeSetting(_deletedSetting(radioKey), (raw) {
  final all = {..._list(raw), _postMark(channel, sentAt, body)}.toList();
  return jsonEncode(all.skip(all.length > 300 ? all.length - 300 : 0).toList());
});

Set<String> _list(String? raw) {
  if (raw == null) return const {};
  try {
    final json = jsonDecode(raw);
    return {...?(json is List<Object?> ? json.whereType<String>() : null)};
  } on FormatException {
    return const {};
  }
}

/// Says which posts the person removed, from what is noted of the channels
/// they cleared and the posts they deleted.
bool Function(InternetPost post) _removed(List<String?> noted) {
  final cleared = _map(noted[0]) ?? const {};
  final deleted = _list(noted[1]);
  return (post) {
    final at = cleared[post.channel];
    return (at is int && post.gotAt * 1000 <= at) ||
        deleted.contains(_postMark(post.channel, post.sentAt, post.body));
  };
}

/// The address that lists the channel posts heard in [area] from [from] on.
Uri missedPostsUri(String server, String area, DateTime from) =>
    Uri.parse(server).replace(
      path: '/api/packets',
      queryParameters: {
        'type': '${PayloadKind.groupText.value}',
        'since': from.toUtc().toIso8601String(),
        'order': 'asc',
        'limit': '$missedPostsPage',
        'region': area,
      },
    );

/// A packet as the server lists it.
typedef ListedPacket = ({String id, Uint8List raw, DateTime at});

/// Reads the server's answer. Null when it isn't one; [rows] counts also
/// what can't be read. All of it is from strangers.
({List<ListedPacket> packets, int rows})? readPacketList(Object? json) {
  if (json is! Map<String, Object?>) return null;
  final list = json['packets'];
  if (list is! List<Object?>) return null;
  final packets = <ListedPacket>[];
  for (final p in list.take(missedPostsPage)) {
    if (p case {'raw_hex': final String hex, 'first_seen': final String seen}
        when hex.length <= 600 && seen.length <= 40) {
      final raw = _bytes(hex);
      var at = DateTime.tryParse(seen);
      if (raw == null || at == null) continue;
      // Without a zone it is still UTC.
      if (!at.isUtc) at = DateTime.tryParse('${seen}Z') ?? at.toUtc();
      final id = p['hash'];
      packets.add((
        id: id is String && id.isNotEmpty && id.length <= 64 ? id : hex,
        raw: raw,
        at: at,
      ));
    }
  }
  return (packets: packets, rows: list.length);
}

Uint8List? _bytes(String hex) {
  if (hex.length.isOdd || !RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) {
    return null;
  }
  return Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

/// Looks for missed posts of one radio.
final class MissedPostsLooker {
  MissedPostsLooker({
    required this.store,
    required this.radioKey,
    required this.area,
    required this.clock,
    required this.client,
    this.radioName,
  });

  final MeshStore store;
  final String radioKey;
  final String area;
  final DateTime Function() clock;

  /// Makes the client one look uses.
  final http.Client Function() client;
  final String? Function()? radioName;
  final _stop = CancelSwitch();

  /// Stops at once, also in the middle of a look.
  void stop() => _stop.cancel();

  /// How long until it may look.
  Future<Duration> dueIn() async =>
      (await _pace(await _server())).dueIn(clock());

  Future<String> _server() async =>
      ReachSettings.decode(await store.setting(observerReachSetting)).server;

  Future<MissedPostsPace> _pace(String server) async =>
      MissedPostsPace.decode(await store.setting(_paceSetting)).on(server);

  /// Looks once if it is time to. Does nothing without channels.
  Future<void> look() async {
    if (_stop.isCancelled) return;
    final server = await _server();
    final before = await _pace(server);
    if (before.dueIn(clock()) > Duration.zero) return;
    final channels = await store.watchChannels(radioKey).first;
    if (channels.isEmpty || _stop.isCancelled) return;
    // Noted before asking, so that a crash can't make it ask over and over.
    await _savePace(
      MissedPostsPace(
        server: server,
        triedAt: clock(),
        okAt: before.okAt,
        fails: before.fails,
      ),
    );
    final keeper = InternetPostKeeper(
      store: store,
      radioKey: radioKey,
      clock: clock,
      leaveOut: (
        settings: [_clearedSetting(radioKey), _deletedSetting(radioKey)],
        reads: _removed,
      ),
    )..channels = channels;
    final connection = client();
    try {
      await _read(server, connection, keeper);
      if (_stop.isCancelled) return;
      await _savePace(
        MissedPostsPace(server: server, triedAt: clock(), okAt: clock()),
      );
    } on AnalyzerException catch (e) {
      if (_stop.isCancelled) return;
      await _savePace(
        MissedPostsPace(
          server: server,
          triedAt: clock(),
          okAt: before.okAt,
          fails: before.fails + 1,
          wait: e.retryAfter,
        ),
      );
    } finally {
      connection.close();
      await keeper.close();
    }
  }

  Future<void> _savePace(MissedPostsPace pace) =>
      store.saveSetting(_paceSetting, pace.encode());

  Future<void> _read(
    String server,
    http.Client connection,
    InternetPostKeeper keeper,
  ) async {
    final now = clock().toUtc();
    final start = now.subtract(missedPostsWindow);
    final place = _readPlace(
      await store.setting(_placeSetting(radioKey)),
      server,
      area,
    );
    final usable =
        place != null && place.from.isAfter(start) && !place.from.isAfter(now);
    var from = usable ? place.from : start;
    var seen = usable ? place.seen : const <String>{};
    final myName = radioName?.call();
    for (var page = 0; page < missedPostsPages; page++) {
      final answer = readPacketList(
        await askAnalyzer(
          connection,
          missedPostsUri(server, area, from),
          maxBytes: _maxBytes,
          cancel: _stop,
        ),
      );
      if (_stop.isCancelled) return;
      if (answer == null) {
        throw const AnalyzerException(AnalyzerProblem.unreachable);
      }
      var last = from;
      for (final p in answer.packets) {
        // A time that is still to come would make it miss the rest.
        if (!p.at.isAfter(now) && p.at.isAfter(last)) last = p.at;
        if (seen.contains(p.id)) continue;
        final packet = readHeard(p.raw);
        if (packet == null) continue;
        final at = p.at.isBefore(start)
            ? start
            : p.at.isAfter(now)
            ? now
            : p.at;
        keeper.heard(
          packet,
          at: at,
          // One's own, which the chat has already. A call for help is
          // never left out for the name it carries.
          skip: (post) => post.sender == myName && !isCallForHelp(post.body),
        );
      }
      final full = answer.rows >= missedPostsPage;
      if (last == from) {
        // A whole page from one moment: step over it, or it never ends.
        seen = {...seen, for (final p in answer.packets) p.id};
        if (full) {
          from = from.add(const Duration(milliseconds: 1));
          seen = const {};
        }
      } else {
        from = last;
        seen = {
          for (final p in answer.packets)
            if (p.at == last) p.id,
        };
      }
      // What was read is saved first: a crash then reads it twice, instead
      // of never.
      await keeper.save();
      await store.saveSetting(
        _placeSetting(radioKey),
        jsonEncode({
          'server': server,
          'area': area,
          'from': from.millisecondsSinceEpoch,
          'seen': [...seen.take(missedPostsPage)],
        }),
      );
      if (!full) return;
    }
  }
}

/// Whether the app is on the screen.
final appInFrontProvider = NotifierProvider<_InFront, bool>(_InFront.new);

class _InFront extends Notifier<bool> {
  @override
  bool build() {
    final listener = AppLifecycleListener(
      onStateChange: (s) => state = s == AppLifecycleState.resumed,
    );
    ref.onDispose(listener.dispose);
    final now = WidgetsBinding.instance.lifecycleState;
    return now == null || now == AppLifecycleState.resumed;
  }
}

/// Looks for missed posts of the radio whose chats are showing, while it is
/// switched on and the app is on the screen. The radio needn't be there.
/// Never in the demo or under the cover.
final missedPostsRunnerProvider = Provider<void>((ref) {
  if (ref.watch(demoModeProvider) || ref.watch(coverModeProvider)) return;
  final area = ref.watch(missedPostsProvider.select((s) => s.value?.asks));
  final radioKey = ref.watch(radioKeyProvider);
  if (area == null || radioKey == null) return;
  if (!ref.watch(appInFrontProvider)) return;
  final looker = MissedPostsLooker(
    store: ref.read(storeProvider),
    radioKey: radioKey,
    area: area,
    clock: ref.read(safetyClockProvider),
    client: ref.read(analyzerClientProvider),
    radioName: () => ref.mounted ? ref.read(radioNameProvider) : null,
  );
  final log = ref.read(connectionLogProvider);
  Timer? next;
  var over = false;
  var looking = false;
  var changed = false;

  Future<void> run() async {
    next?.cancel();
    looking = true;
    changed = false;
    var wait = missedPostsPace;
    try {
      await looker.look();
      final due = await looker.dueIn();
      // Without channels nothing was asked, so there is no pace to keep.
      if (due > Duration.zero) wait = due;
    } on Object catch (e) {
      log.add('missed posts: $e');
    }
    looking = false;
    if (over) return;
    if (changed) return run();
    next = Timer(wait, () => unawaited(run()));
  }

  unawaited(run());
  // Another server needn't wait for as long as the last one asked for.
  final servers = _watch(ref.read(storeProvider), observerReachSetting)
      .map((raw) => ReachSettings.decode(raw).server)
      .distinct()
      .skip(1)
      .listen((_) {
        changed = true;
        if (!looking) unawaited(run());
      });
  ref.onDispose(() {
    over = true;
    unawaited(servers.cancel());
    next?.cancel();
    looker.stop();
  });
});
