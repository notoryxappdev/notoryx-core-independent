/// Wardriving: while moving, ping the repeaters within one hop and record
/// which answered, how well each way, and where the phone was.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' show sha256;
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/protocol/discover.dart';
import '../radio/protocol/region_scope.dart' show channelPostTime;
import '../radio/radio.dart';
import 'channel_directory.dart' show channelCode;
import 'channel_regions.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'heard_twice.dart';
import 'language.dart';
import 'mesh_links.dart' show publicChannelSecret;
import 'network_scan.dart' show networkScanProvider;
import 'network_stats_share.dart' show OwnRadio, isOwnPacket, readHeard;
import 'node_journal.dart' show advertIn;
import 'quiet_call.dart';
import 'safety.dart';
import 'wardrive_log.dart';

export 'wardrive_log.dart';

/// How long to wait for answers after each ping. Repeaters add a random
/// delay so they don't all answer at once.
const wardriveListen = Duration(seconds: 8);

/// The same during a drive, where the phone moves on meanwhile.
const wardriveDriveListen = Duration(seconds: 6);

const wardriveIntervals = [
  Duration(seconds: 20),
  Duration(seconds: 30),
  Duration(minutes: 1),
  Duration(minutes: 2),
];

/// The channel used for channel pings unless the person picks another.
const wardriveChannelName = '#wardriving';

/// What a channel ping says. It goes on the air, so it stays English and
/// says nothing about who sends it or with what.
const wardrivePingText = 'wardrive ping';

/// A timed ping is held back closer than this to the last one, in metres.
const wardriveMinMove = 25.0;

/// The squares a repeater must not have been heard in lately, in metres.
const wardriveSquare = 300;

/// One passive point per repeater in each square of this size, in metres.
const wardrivePassiveSquare = 100;

/// How long a square counts as known, in days. 0 is never.
const wardriveQuietDays = [0, 1, 7, 14, 30];

/// Signals this strong or stronger, in dBm, come from right beside the
/// radio and say nothing about coverage.
const wardriveTooStrong = -30;

/// How old a phone position may be while moving.
const wardriveMaxFixAge = Duration(minutes: 2);

/// A phone position rougher than this, in metres, isn't used.
const wardriveMaxAccuracy = 200.0;

/// How often the radio is asked for its noise, and the least time between
/// two kept readings.
const wardriveNoiseEvery = Duration(seconds: 10);
const wardriveNoiseApart = Duration(seconds: 5);

/// A repeater that answered a ping.
typedef WardriveHit = ({
  String publicKey,
  double heardUs,
  double weHeard,
  int rssi,
});

/// Sends one discover ping and collects the answers.
Future<List<WardriveHit>> pingRepeaters(
  RadioSession session, {
  math.Random? random,
  Duration listen = wardriveListen,
}) async {
  final tag = (random ?? math.Random()).nextInt(0x7FFFFFFF) + 1;
  final hits = <String, WardriveHit>{};
  final sub = session.pushes.listen((p) {
    if (p is! ControlData) return;
    final a = parseDiscoverAnswer(p.payload);
    if (a == null || a.tag != tag) return;
    hits[a.publicKey] = (
      publicKey: a.publicKey,
      heardUs: a.heardUs,
      weHeard: p.snr,
      rssi: p.rssi,
    );
  });
  try {
    await session.run(SendControlData(discoverRequest(tag)));
    await Future<void>.delayed(listen);
  } finally {
    await sub.cancel();
  }
  return hits.values.toList();
}

/// Sends a trace to repeater [key] and back, and collects its answer. The
/// answer itself doesn't say how strong it came in, so that is taken from
/// the radio's report of the same packet.
Future<List<WardriveReply>> traceRepeater(
  RadioSession session,
  String key, {
  math.Random? random,
  Duration listen = wardriveDriveListen,
}) async {
  final tag = (random ?? math.Random()).nextInt(0x7FFFFFFF) + 1;
  TraceData? answer;
  int? rssi;
  final sub = session.pushes.listen((p) {
    switch (p) {
      case TraceData(tag: final t) when t == tag:
        answer = p;
      case RxLog(:final packet):
        if (tracePacketTag(packet) == tag) rssi = p.rssi;
      default:
    }
  });
  try {
    await session.request<SentReply>(
      SendTracePath(tag: tag, hops: [fromHex(key).sublist(0, 4)], hashBytes: 4),
    );
    await Future<void>.delayed(listen);
  } finally {
    await sub.cancel();
  }
  final trace = answer;
  if (trace == null || trace.snrs.isEmpty) return const [];
  return [
    WardriveReply(
      repeater: key,
      there: trace.snrs.first,
      here: trace.finalSnr,
      rssi: rssi,
    ),
  ];
}

/// The tag of trace packet [raw], or null for any other packet.
int? tracePacketTag(Uint8List raw) {
  final header = PacketHeader.parse(raw);
  if (header == null ||
      header.payload != PayloadKind.trace ||
      header.payloadLength < 4) {
    return null;
  }
  return ByteData.sublistView(
    raw,
    raw.length - header.payloadLength,
  ).getUint32(0, Endian.little);
}

/// Which repeater the echo [heard] of our own channel post names: the first
/// one to pass it on, which heard this radio directly. Null when it isn't
/// that post. Our own signal readings only count for that repeater when
/// nobody else passed it on in between.
WardriveReply? channelEcho(
  RxLog heard, {
  required Uint8List secret,
  required int sentAt,
  required OwnRadio own,
}) {
  final header = PacketHeader.parse(heard.packet);
  if (header == null ||
      header.payload != PayloadKind.groupText ||
      header.hopCount == 0 ||
      header.route == RouteKind.direct ||
      header.route == RouteKind.transportDirect ||
      header.channelHash != channelCode(secret)) {
    return null;
  }
  final payload = Uint8List.sublistView(
    heard.packet,
    heard.packet.length - header.payloadLength,
  );
  if (channelPostTime(payload, secret) != sentAt) return null;
  final packet = readHeard(heard.packet);
  if (packet == null || !isOwnPacket(packet, own)) return null;
  final alone = header.hopCount == 1;
  return WardriveReply(
    repeater: header.hops.first.toLowerCase(),
    here: alone ? heard.snr : null,
    rssi: alone ? heard.rssi : null,
  );
}

/// The repeater [heard] came from directly, or null when that can't be
/// told: the last one on a flood's path, or a repeater's own advert that
/// nobody passed on.
String? heardDirectly(RxLog heard) {
  final header = PacketHeader.parse(heard.packet);
  if (header == null ||
      header.route == RouteKind.direct ||
      header.route == RouteKind.transportDirect) {
    return null;
  }
  if (header.hopCount > 0) return header.hops.last.toLowerCase();
  final advert = advertIn(heard)?.advert;
  return advert != null && advert.type == NodeType.repeater.value
      ? advert.publicKey.toLowerCase()
      : null;
}

// ---------------------------------------------------------------------------
// What the person chose.

/// How a drive finds repeaters.
enum WardriveMode { discovery, trace, channel, hybrid }

/// The person's choices for drives.
@immutable
final class WardriveSettings {
  const WardriveSettings({
    this.mode = WardriveMode.discovery,
    this.every = const Duration(seconds: 30),
    this.traceKey,
    this.channel = wardriveChannelName,
    this.agreedChannel,
    this.quietDays = 14,
    this.passive = true,
    this.carKey,
    this.ignoreStrong = true,
    this.noise = true,
    this.screenOff = false,
    this.square = wardriveSquare,
  });

  final WardriveMode mode;
  final Duration every;

  /// The repeater to trace, its key in hex.
  final String? traceKey;

  /// The channel for channel pings, by name.
  final String channel;

  /// The channel the person agreed to post in, as [pingAgreement] writes
  /// it, after being told that everyone in it hears it. Another channel, or
  /// one of the same name with another key, asks again.
  final String? agreedChannel;

  /// A square a repeater was heard in within this many days isn't pinged
  /// again by the timer. 0 for always pinging.
  final int quietDays;

  /// Whether repeaters heard in passing are recorded too.
  final bool passive;

  /// A repeater carried along, which is left out.
  final String? carKey;

  /// Whether signals of [wardriveTooStrong] and up are left out.
  final bool ignoreStrong;

  /// Whether the radio's noise is recorded.
  final bool noise;

  /// Whether GPS goes on with the screen off.
  final bool screenOff;

  /// The size of the squares on the map, in metres.
  final int square;

  static const key = 'wardrive.settings';
  static const squares = [100, 300];

  WardriveSettings copyWith({
    WardriveMode? mode,
    Duration? every,
    String? traceKey,
    String? channel,
    String? agreedChannel,
    int? quietDays,
    bool? passive,
    String? Function()? carKey,
    bool? ignoreStrong,
    bool? noise,
    bool? screenOff,
    int? square,
  }) => WardriveSettings(
    mode: mode ?? this.mode,
    every: every ?? this.every,
    traceKey: traceKey ?? this.traceKey,
    channel: channel ?? this.channel,
    agreedChannel: agreedChannel ?? this.agreedChannel,
    quietDays: quietDays ?? this.quietDays,
    passive: passive ?? this.passive,
    carKey: carKey == null ? this.carKey : carKey(),
    ignoreStrong: ignoreStrong ?? this.ignoreStrong,
    noise: noise ?? this.noise,
    screenOff: screenOff ?? this.screenOff,
    square: square ?? this.square,
  );

  String encode() => jsonEncode({
    'mode': mode.name,
    'every': every.inSeconds,
    'trace': ?traceKey,
    'channel': channel,
    'agreed': ?agreedChannel,
    'days': quietDays,
    'passive': passive,
    'car': ?carKey,
    'strong': ignoreStrong,
    'noise': noise,
    'screenOff': screenOff,
    'square': square,
  });

  static WardriveSettings decode(String? raw) {
    const standard = WardriveSettings();
    if (raw == null) return standard;
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return standard;
      String? hexKey(Object? v) =>
          v is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(v) ? v : null;
      String? text(Object? v) => v is String && v.isNotEmpty ? v : null;
      return WardriveSettings(
        mode: WardriveMode.values.asNameMap()[j['mode']] ?? standard.mode,
        every: wardriveIntervals.firstWhere(
          (d) => d.inSeconds == j['every'],
          orElse: () => standard.every,
        ),
        traceKey: hexKey(j['trace']),
        channel: text(j['channel']) ?? standard.channel,
        agreedChannel: text(j['agreed']),
        quietDays: wardriveQuietDays.firstWhere(
          (d) => d == j['days'],
          orElse: () => standard.quietDays,
        ),
        passive: j['passive'] != false,
        carKey: hexKey(j['car']),
        ignoreStrong: j['strong'] != false,
        noise: j['noise'] != false,
        screenOff: j['screenOff'] == true,
        square: squares.firstWhere(
          (s) => s == j['square'],
          orElse: () => standard.square,
        ),
      );
    } on FormatException {
      return standard;
    }
  }
}

final wardriveSettingsProvider =
    AsyncNotifierProvider<WardriveSettingsNotifier, WardriveSettings>(
      WardriveSettingsNotifier.new,
    );

class WardriveSettingsNotifier extends AsyncNotifier<WardriveSettings> {
  @override
  Future<WardriveSettings> build() async => WardriveSettings.decode(
    await ref.read(storeProvider).setting(WardriveSettings.key),
  );

  Future<void> save(WardriveSettings settings) async {
    await future; // or reading the old ones would undo this
    state = AsyncData(settings);
    await ref
        .read(storeProvider)
        .saveSetting(WardriveSettings.key, settings.encode());
  }
}

/// The one of [channels] called [name], or null. The first channel, and any
/// other everyone is in, is never used for pings.
Channel? wardriveChannel(List<Channel> channels, String name) =>
    channels.where((c) => channelForPings(c) && c.name == name).firstOrNull;

/// Whether pings may go to [c] when the person picks it.
bool channelForPings(Channel c) =>
    c.slot != 0 &&
    c.name.isNotEmpty &&
    c.name.toLowerCase() != 'public' &&
    !listEquals(c.secret, publicChannelSecret);

/// How agreeing to pings in [c] is kept: its name and a hash of its key,
/// since anyone can call a channel anything.
String pingAgreement(Channel c) =>
    '${c.name}|${sha256.convert(c.secret).toString().substring(0, 16)}';

// ---------------------------------------------------------------------------
// Rules for when to ping and what to leave out.

/// Why a timed ping was held back.
enum HoldReason { notMoved, knownSquare }

/// Decides whether a timed ping goes out.
class HoldingRules {
  HoldingRules({Map<MapSquare, int>? heardAt}) : _heardAt = {...?heardAt};

  /// Starts from when each square was last heard in on [drives]. Someone
  /// else's drives don't count, nor what is later than [now]: the clock was
  /// wrong then.
  factory HoldingRules.from(
    Iterable<DriveData> drives, {
    required DateTime now,
  }) {
    final rules = HoldingRules();
    final latest = now.millisecondsSinceEpoch;
    for (final d in drives) {
      if (d.meta?.imported ?? false) continue;
      for (final r in d.records) {
        if (r.kind.sent && r.replies.isNotEmpty && r.at <= latest) {
          rules._note(r.place, r.at);
        }
      }
    }
    return rules;
  }

  /// When each square was last heard in, Unix milliseconds.
  final Map<MapSquare, int> _heardAt;
  LatLng? _lastPing;
  LatLng? _lastSkip;
  static const _distance = Distance(roundResult: false);

  void _note(LatLng p, int at) {
    final square = squareOf(p, wardriveSquare);
    _heardAt[square] = math.max(_heardAt[square] ?? 0, at);
  }

  /// Why a timed ping at [here] should wait, or null to send it.
  HoldReason? hold(LatLng here, DateTime now, {required int quietDays}) {
    if (_lastPing case final last?
        when _distance(last, here) < wardriveMinMove) {
      return HoldReason.notMoved;
    }
    final heard = _heardAt[squareOf(here, wardriveSquare)];
    if (quietDays > 0 && heard != null) {
      final age = now.millisecondsSinceEpoch - heard;
      if (age >= 0 && age < Duration(days: quietDays).inMilliseconds) {
        return HoldReason.knownSquare;
      }
    }
    return null;
  }

  /// Notes a ping sent at [here], and whether anyone answered.
  void pinged(LatLng here, DateTime now, {required bool answered}) {
    _lastPing = here;
    if (answered) {
      _heardAt[squareOf(here, wardriveSquare)] = now.millisecondsSinceEpoch;
    }
  }

  /// Whether to leave a skipped mark at [here]: only one per
  /// [wardriveMinMove] metres.
  bool markSkipped(LatLng here) {
    if (_lastSkip case final last?
        when _distance(last, here) < wardriveMinMove) {
      return false;
    }
    _lastSkip = here;
    return true;
  }
}

/// Whether a repeater's answer says something about coverage: not the
/// repeater carried along, and not one right beside the radio.
bool keepReply(WardriveReply r, WardriveSettings s) =>
    !(s.carKey != null && sameRepeater(s.carKey!, r.repeater)) &&
    !(s.ignoreStrong && r.rssi != null && r.rssi! >= wardriveTooStrong);

// ---------------------------------------------------------------------------
// Where the phone is.

/// A phone position during a drive.
typedef WardriveFix = ({
  double latitude,
  double longitude,
  double accuracy,
  DateTime at,

  /// Metres a second, 0 when standing still.
  double speed,
});

/// The phone's positions during a drive. With [ask] it may ask for
/// permission; with [screenOff] it goes on while the screen is off, where
/// the phone can do that. Tests replace this.
final wardriveFixesProvider =
    Provider<
      Stream<WardriveFix> Function({required bool ask, required bool screenOff})
    >(
      (ref) => ({required ask, required screenOff}) async* {
        if (!await Geolocator.isLocationServiceEnabled()) {
          throw const WardriveNoLocation();
        }
        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied && ask) {
          permission = await Geolocator.requestPermission();
        }
        if (permission != LocationPermission.whileInUse &&
            permission != LocationPermission.always) {
          throw const WardriveNoLocation();
        }
        final l10n = ref.read(appL10nProvider);
        final LocationSettings settings = Platform.isAndroid
            ? AndroidSettings(
                accuracy: LocationAccuracy.high,
                foregroundNotificationConfig: screenOff
                    ? ForegroundNotificationConfig(
                        notificationTitle: l10n.wardrive,
                        notificationText: l10n.wdScreenOffNotice,
                        enableWakeLock: true,
                      )
                    : null,
              )
            : const LocationSettings(accuracy: LocationAccuracy.high);
        yield* Geolocator.getPositionStream(locationSettings: settings).map(
          (p) => (
            latitude: p.latitude,
            longitude: p.longitude,
            accuracy: p.accuracy,
            at: p.timestamp,
            speed: p.speed,
          ),
        );
      },
    );

/// Whether this phone can go on with GPS while the screen is off. Tests
/// replace this.
final wardriveScreenOffProvider = Provider<bool>((ref) => Platform.isAndroid);

/// Location is off or not allowed.
final class WardriveNoLocation implements Exception {
  const WardriveNoLocation();

  @override
  String toString() => 'location is off or not allowed';
}

/// Above this speed, in metres a second, the last fix means driving.
const _movingSpeed = 1.5;

/// The place to give a point: the phone's if [fix] is recent, or when it
/// stood still then and GPS still says so. That takes a position, however
/// rough, that came in lately ([lastCame]), and none since [fix] that shows
/// it [moved]. Otherwise the radio's own, marked as such.
({LatLng at, double? accuracy, bool fromRadio})? wardrivePlace({
  required WardriveFix? fix,
  required bool gpsRuns,
  required DateTime now,
  required LatLng? radio,
  DateTime? lastCame,
  bool moved = false,
}) {
  if (fix != null) {
    bool recent(DateTime at) => now.difference(at).abs() <= wardriveMaxFixAge;
    final still =
        gpsRuns &&
        !moved &&
        fix.speed < _movingSpeed &&
        lastCame != null &&
        recent(lastCame);
    if (recent(fix.at) || still) {
      return (
        at: LatLng(fix.latitude, fix.longitude),
        accuracy: fix.accuracy,
        fromRadio: false,
      );
    }
  }
  return radio == null ? null : (at: radio, accuracy: null, fromRadio: true);
}

/// Whether [rough] can't be where [good] was, even with both off by as much
/// as they say they may be.
bool showsMovement(WardriveFix good, WardriveFix rough) =>
    const Distance(roundResult: false)(
      LatLng(good.latitude, good.longitude),
      LatLng(rough.latitude, rough.longitude),
    ) >
    good.accuracy + rough.accuracy;

// ---------------------------------------------------------------------------
// Recording.

/// How starting a drive went.
enum WardriveStart {
  started,

  /// One is being recorded already, or is about to be.
  running,
  noRadio,

  /// The radio is on other networks for a scan, or not yet back from one.
  scanning,

  /// Trace mode with no repeater picked.
  noRepeater,

  /// Channel mode, and the radio isn't in the channel.
  noChannel,

  /// The person hasn't agreed to post in the channel yet.
  askChannel,

  /// As many drives as fit are saved, so the oldest have to go first.
  full,
}

/// How long to listen after each ping of a drive. Tests make it short.
final wardriveListenProvider = Provider<Duration>((ref) => wardriveDriveListen);

/// The drive being recorded, or null.
final wardriveProvider = NotifierProvider<Wardrive, int?>(Wardrive.new);

class Wardrive extends Notifier<int?> {
  Timer? _timer;
  Timer? _noiseTimer;
  bool _busy = false;
  bool _starting = false;
  bool _channelTurn = false;
  WardriveSettings _settings = const WardriveSettings();
  WardriveLogWriter? _log;
  HoldingRules _rules = HoldingRules();
  final _passiveSeen = <(String, MapSquare)>{};
  int _pings = 0, _passive = 0, _skipped = 0, _noiseCount = 0;

  StreamSubscription<WardriveFix>? _fixes;
  StreamSubscription<RxLog>? _heard;
  ProviderSubscription<RadioConnectionState>? _connection;
  WardriveFix? _fix;

  /// When the last position came in, a rough one too, and whether one has
  /// shown since [_fix] that the phone is somewhere else.
  DateTime? _fixCame;
  bool _moved = false;

  bool _placedAny = false;
  NoiseReading? _noise;
  bool _askingNoise = false;
  late Future<void> _recovered;

  /// What the last ping found, for the screen.
  String? lastResult;

  /// A drive under the cover: it runs like any other, but there is no saved
  /// drive for it, so the state stays null.
  bool _unsaved = false;

  /// Whether a drive is going on, a saved one or not.
  bool get going => state != null || _unsaved;

  /// The channel the person was last asked about, as [pingAgreement].
  String? _asked;

  /// Where to save, or null under the cover.
  WardriveLogWriter? get _saveTo => ref.read(coverModeProvider) ? null : _log;

  @override
  int? build() {
    ref.onDispose(_stopListening);
    _recovered = _recover();
    return null;
  }

  MeshDatabase get _db => ref.read(databaseProvider);
  DateTime _now() => ref.read(safetyClockProvider)();
  AppLocalizations get _l10n => ref.read(appL10nProvider);

  /// Ends a drive the app closed in the middle of. Its points are all there.
  Future<void> _recover() async {
    final log = ref.read(connectionLogProvider);
    try {
      final ended = await endCutShortDrives(_db);
      if (ended > 0) log.add('wardrive: $ended cut short, kept');
    } on Object catch (e) {
      log.add('wardrive recovery: $e');
    }
  }

  void _say(String? text) {
    lastResult = text;
    if (ref.mounted) ref.notifyListeners();
  }

  /// Starts recording with the person's settings. With [makeRoom] the
  /// oldest drives are deleted when as many as fit are saved; ask first.
  ///
  /// Under the cover nothing is saved or deleted, and it only asks nearby
  /// repeaters, so no channel or repeater gets named.
  Future<WardriveStart> start({bool makeRoom = false}) async {
    if (going || _starting) return WardriveStart.running;
    _starting = true;
    try {
      await _recovered;
      await ref.read(safetyProvider.future);
      final chosen = await ref.read(wardriveSettingsProvider.future);
      final covered = ref.read(coverModeProvider);
      final settings = covered
          ? chosen.copyWith(mode: WardriveMode.discovery)
          : chosen;
      final connection = ref.read(connectionProvider);
      if (connection is! Connected) return WardriveStart.noRadio;
      if (ref.read(networkScanProvider).running ||
          connection.sync.session.away != null) {
        return WardriveStart.scanning;
      }
      if (settings.mode == WardriveMode.trace && settings.traceKey == null) {
        return WardriveStart.noRepeater;
      }
      if (settings.mode == WardriveMode.channel ||
          settings.mode == WardriveMode.hybrid) {
        final channel = await _channel(connection, settings.channel);
        if (channel == null) return WardriveStart.noChannel;
        if (settings.agreedChannel != pingAgreement(channel)) {
          _asked = pingAgreement(channel);
          return WardriveStart.askChannel;
        }
      }
      if (covered) {
        _log = null;
        _rules = HoldingRules();
        _unsaved = true;
        _begin(settings);
        return WardriveStart.started;
      }
      final saved = await loadDrives(_db);
      final over = saved.length - (maxDrives - 1);
      if (over > 0) {
        if (!makeRoom) return WardriveStart.full;
        for (final d in saved.reversed.take(over)) {
          await deleteWardrive(_db, d.id);
        }
      }
      final now = _now();
      final id = await _db
          .into(_db.wardrives)
          .insert(
            WardrivesCompanion.insert(
              name: _l10n.driveNamed(driveTime(now)),
              startedAt: now.millisecondsSinceEpoch,
            ),
          );
      final store = ref.read(storeProvider);
      await store.saveSetting(
        wardriveMetaSetting(id),
        WardriveMeta(id: newDriveId()).encode(),
      );
      _log = WardriveLogWriter(store, id);
      _rules = HoldingRules.from(saved, now: now);
      state = id;
      _begin(settings);
      return WardriveStart.started;
    } finally {
      _starting = false;
    }
  }

  /// The person agrees to post in the channel [start] asked about.
  Future<void> agreeToChannel() async {
    final asked = _asked;
    if (asked == null) return;
    final settings = await ref.read(wardriveSettingsProvider.future);
    await ref
        .read(wardriveSettingsProvider.notifier)
        .save(settings.copyWith(agreedChannel: asked));
  }

  /// Starts looking for the place and pinging, from nothing.
  void _begin(WardriveSettings settings) {
    _settings = settings;
    _passiveSeen.clear();
    _pings = _passive = _skipped = _noiseCount = 0;
    _channelTurn = settings.mode == WardriveMode.channel;
    _fix = null;
    _fixCame = null;
    _moved = false;
    _noise = null;
    _placedAny = false;
    _say(_l10n.wdWaitingForGps);
    _connection = ref.listen(
      connectionProvider,
      (_, next) => _follow(next),
      fireImmediately: true,
    );
    _openGps(ask: true);
    _timer = Timer.periodic(settings.every, (_) => unawaited(ping()));
    if (settings.noise) {
      _noiseTimer = Timer.periodic(
        wardriveNoiseEvery,
        (_) => unawaited(_readNoise()),
      );
      unawaited(_readNoise());
    }
  }

  Future<void> stop() async {
    _stopListening();
    if (_unsaved) {
      _unsaved = false;
      _say(null);
      return;
    }
    final id = state;
    if (id == null) return;
    state = null;
    lastResult = null;
    await (_db.update(_db.wardrives)..where((d) => d.id.equals(id))).write(
      WardrivesCompanion(endedAt: Value(_now().millisecondsSinceEpoch)),
    );
  }

  void _stopListening() {
    _timer?.cancel();
    _noiseTimer?.cancel();
    unawaited(_fixes?.cancel());
    unawaited(_heard?.cancel());
    _connection?.close();
    _timer = _noiseTimer = null;
    _fixes = null;
    _heard = null;
    _connection = null;
  }

  void _follow(RadioConnectionState connection) {
    unawaited(_heard?.cancel());
    _heard = connection is Connected && _settings.passive
        ? connection.sync.heard.listen(_onHeard)
        : null;
  }

  void _openGps({bool ask = false}) {
    void drop() {
      unawaited(_fixes?.cancel());
      _fixes = null;
    }

    _fixes = ref
        .read(wardriveFixesProvider)(ask: ask, screenOff: _settings.screenOff)
        .listen(
          (fix) {
            _fixCame = _now();
            // A rough fix doesn't take the place of a good one, but it can
            // show that the good one is no longer true.
            if (fix.accuracy > wardriveMaxAccuracy) {
              if (_fix case final good? when showsMovement(good, fix)) {
                _moved = true;
              }
              return;
            }
            _fix = fix;
            _moved = false;
            if (!_placedAny) unawaited(ping());
          },
          onError: (Object e) {
            if (ref.mounted) {
              ref.read(connectionLogProvider).add('wardrive GPS: $e');
            }
            drop();
            if (!_placedAny) unawaited(ping());
          },
          onDone: drop,
          cancelOnError: true,
        );
  }

  ({LatLng at, double? accuracy, bool fromRadio})? _here(Connected radio) {
    final self = radio.radio.self;
    final (lat, lon) = (self.latitude, self.longitude);
    return wardrivePlace(
      fix: _fix,
      gpsRuns: _fixes != null,
      lastCame: _fixCame,
      moved: _moved,
      now: _now(),
      radio: lat == null || lon == null || (lat == 0 && lon == 0)
          ? null
          : LatLng(lat, lon),
    );
  }

  Future<Channel?> _channel(Connected connection, String name) async =>
      wardriveChannel(
        await ref.read(storeProvider).channels(connection.radio.key),
        name,
      );

  WardriveRecord _record(
    WardriveKind kind,
    ({LatLng at, double? accuracy, bool fromRadio}) here,
    DateTime at, [
    List<WardriveReply> replies = const [],
  ]) {
    final noise = _noise;
    return WardriveRecord(
      kind: kind,
      at: at.millisecondsSinceEpoch,
      latitude: here.at.latitude,
      longitude: here.at.longitude,
      accuracy: here.accuracy,
      fromRadio: here.fromRadio,
      noise:
          noise != null &&
              at.millisecondsSinceEpoch - noise.at <
                  wardriveNoiseEvery.inMilliseconds * 3
          ? noise.dbm
          : null,
      replies: replies,
    );
  }

  /// One ping, stored with where it was sent. Skipped without a radio or a
  /// position, since a point with no place is no use on a map. The timer's
  /// pings also follow the holding rules; one the person asks for with
  /// [now] always goes out.
  Future<void> ping({bool now = false}) async {
    final drive = state;
    final connection = ref.read(connectionProvider);
    if (!going || _busy || connection is! Connected) return;
    // The radio's airtime belongs to the SOS, and pings on another network
    // would mean nothing.
    // With one that the cover hides the drive goes on, as its standstill
    // would tell of it. The SOS still goes first at the radio.
    final sos = ref.read(safetyProvider).value?.sosActive ?? false;
    final hidden =
        ref.read(coverModeProvider) && !ref.read(shownSafetyProvider).sosActive;
    if (sos && !hidden ||
        ref.read(networkScanProvider).running ||
        connection.sync.session.away != null) {
      _say(_l10n.wdPaused);
      return;
    }
    _busy = true;
    try {
      if (_fixes == null) _openGps();
      final here = _here(connection);
      if (here == null) {
        _say(_l10n.wardriveNoGps);
        return;
      }
      _placedAny = true;
      final at = _now();
      if (!now) {
        final hold = _rules.hold(here.at, at, quietDays: _settings.quietDays);
        if (hold != null) {
          if (_rules.markSkipped(here.at) && _skipped < maxDriveSkipped) {
            _skipped++;
            await _saveTo?.addRecord(_record(WardriveKind.skipped, here, at));
          }
          _say(switch (hold) {
            HoldReason.notMoved => _l10n.wdHeldNotMoved,
            HoldReason.knownSquare => _l10n.wdHeldKnown,
          });
          return;
        }
      }
      final (kind, heard) = await _send(connection);
      // With the link gone nobody could be heard, which says nothing about
      // this place.
      if (connection.sync.session.isClosed) throw const RadioDisconnected();
      final replies = [
        for (final r in heard)
          if (keepReply(r, _settings)) r,
      ];
      if (!ref.mounted || !going || state != drive) return;
      _rules.pinged(here.at, at, answered: replies.isNotEmpty);
      if (_saveTo case final log?) {
        await saveWardriveRecord(_db, log, _record(kind, here, at, replies));
      }
      _pings++;
      _say(
        replies.isEmpty
            ? _l10n.wardriveNoRepeater
            : _l10n.wardriveRepeatersAnswered(replies.length),
      );
      if (_pings >= maxDrivePings) {
        await stop();
        _say(_l10n.wdDriveFull);
      }
    } on Object catch (e) {
      if (!ref.mounted) return;
      ref.read(connectionLogProvider).add('wardrive ping: $e');
      _say(_l10n.wdPingFailed);
    } finally {
      _busy = false;
    }
  }

  /// Sends what the mode asks for and waits for answers.
  Future<(WardriveKind, List<WardriveReply>)> _send(
    Connected connection,
  ) async {
    final session = connection.sync.session;
    final listen = ref.read(wardriveListenProvider);
    if (_settings.mode == WardriveMode.trace) {
      return (
        WardriveKind.trace,
        await traceRepeater(session, _settings.traceKey!, listen: listen),
      );
    }
    if (_channelTurn) {
      final channel = await _channel(connection, _settings.channel);
      // Never without having agreed to this very channel.
      if (channel != null &&
          _settings.agreedChannel == pingAgreement(channel)) {
        _channelTurn = _settings.mode == WardriveMode.channel;
        return (
          WardriveKind.channel,
          await _postAndListen(connection, channel, listen),
        );
      }
      if (_settings.mode == WardriveMode.channel) {
        throw StateError('the channel is gone from the radio');
      }
    }
    _channelTurn = _settings.mode == WardriveMode.hybrid;
    return (
      WardriveKind.discovery,
      [
        for (final h in await pingRepeaters(session, listen: listen))
          WardriveReply(
            repeater: h.publicKey.toLowerCase(),
            there: h.heardUs,
            here: h.weHeard,
            rssi: h.rssi,
          ),
      ],
    );
  }

  Future<List<WardriveReply>> _postAndListen(
    Connected connection,
    Channel channel,
    Duration listen,
  ) async {
    final heard = <RxLog>[];
    final sub = connection.sync.heard.listen(heard.add);
    final int sentAt;
    final now = DateTime.now();
    // The person's other radios will hear it, and shouldn't show it.
    ref
        .read(heardTwiceProvider)
        .notePing(
          channel.secret,
          now.millisecondsSinceEpoch ~/ 1000,
          wardrivePingText,
        );
    try {
      sentAt = await connection.sync.postPing(
        channel.slot,
        wardrivePingText,
        region: await sendRegionFor(
          ref.read(storeProvider),
          connection.radio.key,
          channel.slot,
        ),
        now: now,
      );
      await Future<void>.delayed(listen);
    } finally {
      await sub.cancel();
    }
    final own = OwnRadio(
      key: connection.radio.key,
      name: connection.radio.self.name,
      channelSecrets: [channel.secret],
    );
    final replies = <String, WardriveReply>{};
    for (final rx in heard) {
      final echo = channelEcho(
        rx,
        secret: channel.secret,
        sentAt: sentAt,
        own: own,
      );
      if (echo == null) continue;
      final before = replies[echo.repeater];
      if (before?.here == null) replies[echo.repeater] = echo;
    }
    return replies.values.toList();
  }

  void _onHeard(RxLog rx) {
    final log = _saveTo;
    final connection = ref.read(connectionProvider);
    if (state == null || log == null || connection is! Connected) return;
    if (_passive >= maxDrivePassive) return;
    final repeater = heardDirectly(rx);
    if (repeater == null) return;
    final reply = WardriveReply(
      repeater: repeater,
      here: rx.snr,
      rssi: rx.rssi,
    );
    if (!keepReply(reply, _settings)) return;
    final here = _here(connection);
    if (here == null) return;
    final square = squareOf(here.at, wardrivePassiveSquare);
    if (!_passiveSeen.add((repeater, square))) return;
    _passive++;
    unawaited(
      log
          .addRecord(_record(WardriveKind.passive, here, _now(), [reply]))
          .catchError(_logFailed),
    );
  }

  Future<void> _readNoise() async {
    final connection = ref.read(connectionProvider);
    if (!going || connection is! Connected) return;
    if (_askingNoise || _noiseCount >= maxDriveNoise) return;
    if (ref.read(networkScanProvider).running) return;
    _askingNoise = true;
    try {
      final stats = await connection.sync.session.request<RadioStats>(
        const GetRadioStats(),
      );
      if (!ref.mounted || !going) return;
      final at = _now().millisecondsSinceEpoch;
      if (_noise case final last?
          when at - last.at < wardriveNoiseApart.inMilliseconds) {
        return;
      }
      final reading = (at: at, dbm: stats.noiseFloor);
      _noise = reading;
      _noiseCount++;
      await _saveTo?.addNoise(reading);
    } on RadioRejected {
      // Firmware that can't tell.
      _noiseTimer?.cancel();
      _noiseTimer = null;
    } on RadioRequestException {
      // Busy or away; the next one may work.
    } on Object catch (e) {
      _logFailed(e);
    } finally {
      _askingNoise = false;
    }
  }

  void _logFailed(Object e) {
    if (ref.mounted) ref.read(connectionLogProvider).add('wardrive: $e');
  }
}

/// "12/30 09:05", for a drive's name.
String driveTime(DateTime t) =>
    '${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:'
    '${t.minute.toString().padLeft(2, '0')}';

/// A ping and the best two-way signal it got, for the map.
typedef WardrivePoint = ({
  double latitude,
  double longitude,
  int answers,
  double? best,
});

/// The weaker direction of the best link, since a link is only as good as
/// its worse side.
double? bestLink(Iterable<({double heardUs, double weHeard})> hits) {
  double? best;
  for (final h in hits) {
    final link = math.min(h.heardUs, h.weHeard);
    if (best == null || link > best) best = link;
  }
  return best;
}

final wardrivePointsProvider = StreamProvider.family<List<WardrivePoint>, int>((
  ref,
  drive,
) {
  if (ref.watch(coverModeProvider)) return Stream.value(const []);
  final db = ref.watch(databaseProvider);
  final pings = db.select(db.wardrivePings)
    ..where((p) => p.drive.equals(drive))
    ..orderBy([(p) => OrderingTerm.asc(p.id)]);
  return pings.watch().asyncMap((list) async {
    final out = <WardrivePoint>[];
    for (final p in list) {
      final hits = await (db.select(
        db.wardriveHits,
      )..where((h) => h.ping.equals(p.id))).get();
      out.add((
        latitude: p.latitude,
        longitude: p.longitude,
        answers: hits.length,
        best: bestLink([
          for (final h in hits) (heardUs: h.heardUs, weHeard: h.weHeard),
        ]),
      ));
    }
    return out;
  });
});

/// What is known about each saved drive as a whole, by its id.
final wardriveMetasProvider = StreamProvider<Map<int, WardriveMeta>>(
  (ref) => uncovered(
    ref,
    const {},
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix('wardrive.meta:')
        .map(
          (all) => {
            for (final MapEntry(:key, :value) in all.entries)
              if ((int.tryParse(key), WardriveMeta.decode(value)) case (
                final id?,
                final meta?,
              ))
                id: meta,
          },
        ),
  ),
);

final wardrivesProvider = StreamProvider<List<WardriveRow>>((ref) {
  if (ref.watch(coverModeProvider)) return Stream.value(const []);
  final db = ref.watch(databaseProvider);
  return (db.select(
    db.wardrives,
  )..orderBy([(d) => OrderingTerm.desc(d.id)])).watch();
});
