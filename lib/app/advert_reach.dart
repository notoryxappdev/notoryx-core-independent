/// Who passed on your advert: sends it across the mesh, then listens for
/// repeaters sending it on.
library;

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../radio/radio.dart';
import 'connection.dart';
import 'safety.dart';

/// How long to listen after sending. An advert passed on several times takes
/// a while to come back.
const advertListenTime = Duration(seconds: 30);

/// How long to wait before sending again, so nobody floods the mesh.
const advertWaitTime = Duration(seconds: 60);

/// One way the advert came back: the repeaters that passed it on, in order.
/// The last is the one this radio heard, and [snr] its best signal in dB.
typedef AdvertPath = ({List<String> hops, double snr});

/// Picks the copies of one advert out of everything a radio hears.
class AdvertCopies {
  AdvertCopies({required this.ownKey, required this.sentAt});

  /// The key of the radio that sent it, in hex.
  final String ownKey;

  /// What that radio's clock read just before sending, in Unix seconds. An
  /// advert dated earlier is an older one that is still going round.
  final int sentAt;

  /// The date in the first copy heard, which the others must share.
  int? _timestamp;
  final _paths = <String, AdvertPath>{};

  /// The ways it came back so far, each once.
  List<AdvertPath> get paths => [..._paths.values];

  /// Takes in one packet. True if it was a copy that adds a path or a
  /// better signal.
  bool add(RxLog heard) {
    final packet = heard.packet;
    final header = PacketHeader.parse(packet);
    if (header == null || header.advertKey != ownKey) return false;
    // Only a flooded packet names the repeaters that passed it on.
    final flooded =
        header.route == RouteKind.flood ||
        header.route == RouteKind.transportFlood;
    if (!flooded || header.hopCount == 0) return false;
    final advert = parseAdvertPayload(
      Uint8List.sublistView(packet, packet.length - header.payloadLength),
    );
    if (advert == null || advert.timestamp < sentAt) return false;
    _timestamp ??= advert.timestamp;
    if (advert.timestamp != _timestamp) return false;
    final path = header.hops.join('>');
    final best = _paths[path]?.snr;
    if (best != null && best >= heard.snr) return false;
    _paths[path] = (hops: header.hops, snr: heard.snr);
    return true;
  }
}

/// A repeater that passed the advert on.
typedef AdvertRelay = ({
  String hash,

  /// Its best signal in dB, or null if this radio didn't hear it itself.
  double? snr,

  /// The paths that ended with it.
  List<List<String>> paths,
});

/// Every repeater in [paths]: first the ones this radio heard itself, the
/// best signal on top, then the ones before them on the way.
List<AdvertRelay> relaysIn(List<AdvertPath> paths) {
  final best = <String, double>{};
  for (final p in paths) {
    best[p.hops.last] = max(p.snr, best[p.hops.last] ?? p.snr);
  }
  final heard = best.keys.toList()
    ..sort((a, b) => best[b]!.compareTo(best[a]!));
  return [
    for (final hash in {...heard, for (final p in paths) ...p.hops})
      (
        hash: hash,
        snr: best[hash],
        paths: [
          for (final p in paths)
            if (p.hops.last == hash) p.hops,
        ],
      ),
  ];
}

/// The whole seconds left of [time] since [start]. None if it never
/// started, is over, or the phone's clock was set back.
int secondsLeft(DateTime? start, Duration time, DateTime now) {
  if (start == null || now.isBefore(start)) return 0;
  final left = time - now.difference(start);
  return left.isNegative ? 0 : (left.inMilliseconds / 1000).ceil();
}

/// How far a send has got. [cutShort] means the radio disconnected while
/// the app was listening.
enum AdvertReachStage { notSent, listening, done, cutShort }

typedef AdvertReachState = ({
  AdvertReachStage stage,

  /// When this radio's advert was last sent from this page, if it was.
  DateTime? sentAt,

  /// The ways it came back so far.
  List<AdvertPath> paths,
});

/// When each radio's advert was last sent, by the radio's key. It outlives
/// the page, so leaving and coming back doesn't end the wait.
final _lastSentProvider = Provider((ref) => <String, DateTime>{});

final advertReachProvider =
    NotifierProvider.autoDispose<AdvertReach, AdvertReachState>(
      AdvertReach.new,
    );

/// Sends the advert and listens for it, for as long as its page is open.
class AdvertReach extends Notifier<AdvertReachState> {
  StreamSubscription<RxLog>? _heard;
  Timer? _end;

  @override
  AdvertReachState build() {
    ref.onDispose(_stopListening);
    return (
      stage: AdvertReachStage.notSent,
      sentAt: ref.watch(_lastSentProvider)[ref.watch(radioKeyProvider)],
      paths: const [],
    );
  }

  /// Does nothing without a radio, while listening, or too soon after the
  /// last one. When the radio won't send it, throws a
  /// [RadioRequestException] and leaves the earlier result as it was.
  Future<void> send() async {
    final ref = this.ref;
    final connection = ref.read(connectionProvider);
    if (connection is! Connected) return;
    if (state.stage == AdvertReachStage.listening) return;
    final key = connection.radio.key;
    final lastSent = ref.read(_lastSentProvider);
    final clock = ref.read(safetyClockProvider);
    if (secondsLeft(lastSent[key], advertWaitTime, clock()) > 0) return;

    // The radio dates its adverts by its own clock, not the phone's.
    final sync = connection.sync;
    final radioClock = await sync.session.request<CurrentTime>(
      const GetDeviceTime(),
    );
    if (!ref.mounted) return;
    final copies = AdvertCopies(ownKey: key, sentAt: radioClock.unixSeconds);
    _heard = sync.heard.listen(
      (packet) {
        if (copies.add(packet) && state.stage == AdvertReachStage.listening) {
          state = (
            stage: state.stage,
            sentAt: state.sentAt,
            paths: copies.paths,
          );
        }
      },
      onDone: () {
        if (state.stage == AdvertReachStage.listening) {
          _finish(AdvertReachStage.cutShort);
        }
      },
    );
    try {
      await sync.sendAdvert(flood: true);
    } on RadioRequestException {
      _stopListening();
      rethrow;
    }
    final sentAt = lastSent[key] = clock();
    if (!ref.mounted) return;
    state = (
      stage: AdvertReachStage.listening,
      sentAt: sentAt,
      paths: copies.paths,
    );
    _end = Timer(advertListenTime, () => _finish(AdvertReachStage.done));
  }

  void _finish(AdvertReachStage stage) {
    _stopListening();
    state = (stage: stage, sentAt: state.sentAt, paths: state.paths);
  }

  void _stopListening() {
    _heard?.cancel();
    _end?.cancel();
  }
}
