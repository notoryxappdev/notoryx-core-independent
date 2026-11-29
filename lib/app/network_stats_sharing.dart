/// The switch for opt-in network stats, and the part that listens to the
/// radio and sends summaries while it is on. Off by default: sending tells
/// the site this device's internet address.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'network_stats_share.dart';
import 'safety.dart';

/// Settings key: '1' while sharing is on, absent while it is off.
const networkStatsShareSetting = 'network_stats_share';

/// Whether sharing is on.
final networkStatsShareProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(networkStatsShareSetting)
      .map((s) => s[''] == '1'),
);

/// Turns sharing on or off.
Future<void> setNetworkStatsShare(MeshStore store, {required bool on}) => on
    ? store.saveSetting(networkStatsShareSetting, '1')
    : store.removeSetting(networkStatsShareSetting);

/// How long after the first packet a summary goes out. Tests replace this.
final networkStatsEveryProvider = Provider<Duration>(
  (ref) => networkStatsEvery,
);

/// Sends a summary to the site. Tests replace this.
final networkStatsPostProvider = Provider<NetworkStatsPost>((ref) => _ioPost);

Future<bool> _ioPost(Map<String, Object?> summary) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.postUrl(Uri.parse(networkStatsUrl));
    req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
    req.add(utf8.encode(jsonEncode(summary)));
    final res = await req.close().timeout(const Duration(seconds: 10));
    await res.drain<void>();
    return res.statusCode == HttpStatus.noContent;
  } on Object {
    return false;
  } finally {
    client.close(force: true);
  }
}

/// Counts what the connected radio hears and sends summaries, only while
/// sharing is on. Switching it off throws away anything not yet sent.
final networkStatsRunnerProvider = Provider<void>((ref) {
  final on = ref.watch(
    networkStatsShareProvider.select((v) => v.value ?? false),
  );
  if (!on) return;
  final store = ref.read(storeProvider);
  final sharer = NetworkStatsSharer(
    post: ref.read(networkStatsPostProvider),
    clock: ref.read(safetyClockProvider),
    every: ref.read(networkStatsEveryProvider),
  );
  StreamSubscription<RxLog>? heard;
  StreamSubscription<List<Channel>>? channels;

  void follow(RadioConnectionState connection) {
    unawaited(heard?.cancel());
    unawaited(channels?.cancel());
    heard = null;
    channels = null;
    // What was already heard still goes out after the radio disconnects.
    if (connection is! Connected) return;
    final self = connection.radio.self;
    OwnRadio own([List<Uint8List> secrets = const []]) => OwnRadio(
      key: self.publicKey.hex,
      name: self.name,
      channelSecrets: secrets,
    );
    sharer.own = own();
    channels = store
        .watchChannels(connection.radio.key)
        .listen(
          (list) => sharer.own = own([for (final c in list) c.secret]),
          onError: (Object _) {},
        );
    heard = connection.sync.heard.listen(
      (rx) => sharer.heard(rx.packet, rx.snr),
    );
  }

  follow(ref.read(connectionProvider));
  ref.listen(connectionProvider, (_, next) => follow(next));
  ref.onDispose(() {
    unawaited(heard?.cancel());
    unawaited(channels?.cancel());
    sharer.close();
  });
});
