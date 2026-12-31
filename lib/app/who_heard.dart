/// Asking the analyzer server which listening stations heard one message.
/// Nothing is sent until the person asks, and then only the message's ID.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'analyzer_server.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'demo_mode.dart';
import 'message_paths.dart';
import 'mqtt_packets.dart' show tidyStranger;
import 'observer_reach.dart';

/// The server the person has agreed to send IDs to. Another server is asked
/// about again.
const whoHeardAgreedSetting = 'who_heard_agreed';

/// The most stations listed.
const whoHeardMaxStations = 200;

const _maxBytes = 1024 * 1024;

/// A station that heard the message.
typedef HeardStation = ({String name, int? hops, double? snr});

sealed class WhoHeard {
  const WhoHeard();
}

/// Heard by [stations], the best signal first.
final class HeardByStations extends WhoHeard {
  const HeardByStations(this.stations);

  final List<HeardStation> stations;

  int? get mostHops => stations
      .map((s) => s.hops)
      .nonNulls
      .fold(null, (a, b) => a == null || b > a ? b : a);

  double? get bestSnr => stations
      .map((s) => s.snr)
      .nonNulls
      .fold(null, (a, b) => a == null || b > a ? b : a);
}

/// No station has reported it yet.
final class HeardByNobody extends WhoHeard {
  const HeardByNobody();
}

final class WhoHeardFailed extends WhoHeard {
  const WhoHeardFailed({this.tooMany = false});

  /// Whether the server had too many requests.
  final bool tooMany;
}

/// The address that knows about the packet [id] on [server].
Uri whoHeardUri(String server, String id) =>
    Uri.parse(server)
        .replace(path: '/api/traces/${id.toLowerCase()}', query: null);

/// Reads the server's answer, each station once with its best signal. Null
/// when it isn't one. All of it is from strangers.
List<HeardStation>? readTraces(Object? json) {
  if (json is! Map<String, Object?>) return null;
  final traces = json['traces'];
  if (traces is! List<Object?>) return null;
  final best = <String, HeardStation>{};
  for (final t in traces) {
    if (t is! Map<String, Object?>) continue;
    final id = tidyStranger(t['observer'], 64);
    final name = tidyStranger(t['observer_name'], 32);
    if (id.isEmpty && name.isEmpty) continue;
    final key = id.isEmpty ? name : id.toLowerCase();
    if (!best.containsKey(key) && best.length >= whoHeardMaxStations) continue;
    final station = (
      name: name.isNotEmpty
          ? name
          : String.fromCharCodes(id.runes.take(8)).toUpperCase(),
      hops: _hops(t['path_json']),
      snr: switch (t['snr']) {
        final num n when n.isFinite && n.abs() <= 100 => n.toDouble(),
        _ => null,
      },
    );
    final old = best[key];
    if (old == null || (station.snr ?? -999) > (old.snr ?? -999)) {
      best[key] = station;
    }
  }
  return best.values.toList()
    ..sort((a, b) => (b.snr ?? -999).compareTo(a.snr ?? -999));
}

/// How many repeaters a path names. It comes as a list written in a text.
int? _hops(Object? path) {
  if (path is! String || path.length > 2000) return null;
  try {
    final list = jsonDecode(path);
    return list is List<Object?> && list.length <= 64 ? list.length : null;
  } on FormatException {
    return null;
  }
}

/// The ID the server would know [message] by, or null when asking can't be
/// offered: it isn't known here, it isn't a channel post, or this is the
/// demo or the cover.
Future<String?> whoHeardId(WidgetRef ref, Message message) async {
  if (ref.read(demoModeProvider) || ref.read(coverModeProvider)) return null;
  final radioName = ref.read(radioNameProvider) ?? '';
  return copiesOf(
    message,
    await readMessageCopies(ref.read(storeProvider), message.radioKey),
    radioName: radioName,
  )?.packetId;
}

final whoHeardProvider = Provider<WhoHeardAsker>(WhoHeardAsker.new);

class WhoHeardAsker {
  WhoHeardAsker(this._ref);

  final Ref _ref;

  /// The server to ask, as it is saved.
  Future<String> server() async => ReachSettings.decode(
    await _ref.read(storeProvider).setting(observerReachSetting),
  ).server;

  /// Whether the person has agreed to ask [server].
  Future<bool> agreed(String server) async =>
      await _ref.read(storeProvider).setting(whoHeardAgreedSetting) == server;

  /// Remembers that they did.
  Future<void> agree(String server) =>
      _ref.read(storeProvider).saveSetting(whoHeardAgreedSetting, server);

  /// Asks [server] who heard the packet [id].
  Future<WhoHeard> ask(String server, String id) async {
    if (_ref.read(demoModeProvider) ||
        _ref.read(coverModeProvider) ||
        validServer(server) == null ||
        !RegExp(r'^[0-9a-f]{16}$').hasMatch(id)) {
      return const WhoHeardFailed();
    }
    final client = _ref.read(analyzerClientProvider)();
    try {
      final json = await askAnalyzer(
        client,
        whoHeardUri(server, id),
        maxBytes: _maxBytes,
      );
      if (json == null) return const HeardByNobody();
      final stations = readTraces(json);
      if (stations == null) return const WhoHeardFailed();
      return stations.isEmpty
          ? const HeardByNobody()
          : HeardByStations(stations);
    } on AnalyzerException catch (e) {
      return WhoHeardFailed(tooMany: e.problem == AnalyzerProblem.tooMany);
    } finally {
      client.close();
    }
  }
}
