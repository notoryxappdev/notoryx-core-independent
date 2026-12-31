/// Coverage hexagons: records what the radio hears where the phone is, on a
/// wardrive that is shared or when the person switches recording on, and
/// keeps it on the phone for a week. Also the opt-in sharing with the
/// NOTORYX coverage map and other maps, which sends readings when the chosen
/// privacy allows, and the signed report made from them.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:h3_flutter/h3_flutter.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../radio/protocol/discover.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'coverage_report.dart';
import 'coverage_share.dart';
import 'coverage_targets.dart';
import 'node_journal.dart' show advertIn;
import 'safety.dart';
import 'wardrive.dart';

export 'coverage_share.dart'
    show CoveragePrivacy, coverageMapUrl, coverageMaxAccuracy;

const _settingsKey = 'coverage_share';

/// Where the signing key's seed was kept before it moved to secure storage.
const _oldSeedKey = 'coverage_key_seed';
const _logKey = 'coverage_share_log';

/// How often waiting readings are checked and sent.
const coverageUploadEvery = Duration(minutes: 5);

/// How often readings past their week are dropped, shared or not.
const coverageExpireEvery = Duration(minutes: 30);

/// How often a recording checks that GPS still answers. Standing still can
/// mean no new positions arrive by themselves, so one is asked for.
const coverageProbeEvery = Duration(seconds: 12);

/// The user's choices.
@immutable
class CoverageShareSettings {
  const CoverageShareSettings({
    this.enabled = false,
    this.privacy = CoveragePrivacy.delayed,
    this.wifiOnly = true,
    this.hideEnds = true,
    this.mapper = '',
    this.targets = const [],
  });

  factory CoverageShareSettings.fromJson(Map<String, Object?> j) {
    final privacy = CoveragePrivacy.values.asNameMap()[j['privacy']];
    return CoverageShareSettings(
      // Off when it can't be told what was agreed to.
      enabled: j['enabled'] == true && privacy != null,
      privacy: privacy ?? CoveragePrivacy.delayed,
      wifiOnly: j['wifiOnly'] != false,
      hideEnds: j['hideEnds'] != false,
      mapper: j['mapper'] is String ? j['mapper']! as String : '',
      targets: [
        if (j['targets'] case final List<Object?> list)
          for (final t in list.take(coverageTargetsMax))
            ?CoverageTarget.fromJson(t),
      ],
    );
  }

  /// The user agreed and sharing is on.
  final bool enabled;
  final CoveragePrivacy privacy;
  final bool wifiOnly;

  /// Keep the first and last hexagons of every drive private.
  final bool hideEnds;

  /// Name shown to coverage map members. Never sent anonymously.
  final String mapper;

  /// Other maps readings may go to.
  final List<CoverageTarget> targets;

  /// Whether readings go to any map at all.
  bool get shares => enabled || targets.any((t) => t.enabled);

  CoverageShareSettings copyWith({
    bool? enabled,
    CoveragePrivacy? privacy,
    bool? wifiOnly,
    bool? hideEnds,
    String? mapper,
    List<CoverageTarget>? targets,
  }) => CoverageShareSettings(
    enabled: enabled ?? this.enabled,
    privacy: privacy ?? this.privacy,
    wifiOnly: wifiOnly ?? this.wifiOnly,
    hideEnds: hideEnds ?? this.hideEnds,
    mapper: mapper ?? this.mapper,
    targets: targets ?? this.targets,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'privacy': privacy.name,
    'wifiOnly': wifiOnly,
    'hideEnds': hideEnds,
    'mapper': mapper,
    if (targets.isNotEmpty) 'targets': [for (final t in targets) t.toJson()],
  };
}

/// How placing what the radio hears is going.
enum CoverageFixStatus {
  /// Nothing is being recorded.
  off,

  /// No radio is connected, so nothing is heard.
  noRadio,

  /// No position from the phone, or none for a while.
  waiting,

  /// The phone's position is too rough to pick a hexagon.
  rough,

  /// What the radio hears is being recorded.
  recording,
}

/// What came of switching recording on.
enum CoverageStart { started, noRadio, noLocation }

/// One hexagon for the map: everything heard there in the last week.
typedef CoverageHexagon = ({
  String cell,
  int count,
  int samples,
  double? bestSnr,
  int? bestRssi,
  int repeaters,
});

/// What the sharing screen shows.
@immutable
class CoverageShareState {
  const CoverageShareState({
    this.settings = const CoverageShareSettings(),
    this.loaded = false,
    this.waiting = 0,
    this.sentTotal = 0,
    this.lastSent,
    this.lastError,
    this.recording = false,
    this.fixStatus = CoverageFixStatus.off,
    this.accuracy,
    this.position,
    this.targetStatus = const {},
    this.revision = 0,
  });

  final CoverageShareSettings settings;
  final bool loaded;

  /// Hexagon readings kept and not yet sent (private ones left out).
  final int waiting;

  /// Hexagon readings sent since the app started.
  final int sentTotal;
  final DateTime? lastSent;
  final String? lastError;

  /// The person switched recording on. Off again after every launch.
  final bool recording;
  final CoverageFixStatus fixStatus;

  /// How good the phone's position is, in metres, while recording.
  final double? accuracy;

  /// Where the phone was last while recording.
  final LatLng? position;

  /// The other maps' uploads, by their ids.
  final Map<String, CoverageTargetStatus> targetStatus;

  /// Goes up whenever the readings kept change.
  final int revision;

  CoverageShareState copyWith({
    CoverageShareSettings? settings,
    bool? loaded,
    int? waiting,
    int? sentTotal,
    DateTime? lastSent,
    String? lastError,
    bool clearError = false,
    bool? recording,
    ({CoverageFixStatus status, double? accuracy})? fix,
    LatLng? position,
    Map<String, CoverageTargetStatus>? targetStatus,
    int? revision,
  }) => CoverageShareState(
    settings: settings ?? this.settings,
    loaded: loaded ?? this.loaded,
    waiting: waiting ?? this.waiting,
    sentTotal: sentTotal ?? this.sentTotal,
    lastSent: lastSent ?? this.lastSent,
    lastError: clearError ? null : (lastError ?? this.lastError),
    recording: recording ?? this.recording,
    fixStatus: fix == null ? fixStatus : fix.status,
    accuracy: fix == null ? accuracy : fix.accuracy,
    position: position ?? this.position,
    targetStatus: targetStatus ?? this.targetStatus,
    revision: revision ?? this.revision,
  );
}

/// A phone position with how good and how old it is.
typedef CoverageFix = ({
  double latitude,
  double longitude,
  double accuracy,
  DateTime time,
});

/// The phone's positions while mapping. Tests replace this.
final coverageFixesProvider = Provider<Stream<CoverageFix> Function()>(
  (ref) =>
      () => Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      ).map(_fixFrom),
);

CoverageFix _fixFrom(Position p) => (
  latitude: p.latitude,
  longitude: p.longitude,
  accuracy: p.accuracy,
  time: p.timestamp,
);

/// Asks GPS for a position right now, to be sure it still runs while the
/// phone stands still. Null when none comes. Tests replace this.
final coverageFixNowProvider = Provider<Future<CoverageFix?> Function()>(
  (ref) => () async {
    try {
      return _fixFrom(
        await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 10),
          ),
        ),
      );
    } on Object {
      return null;
    }
  },
);

/// Whether the phone's position may be used, asking the person if they were
/// never asked. Tests replace this.
final coverageLocationAllowedProvider = Provider<Future<bool> Function()>(
  (ref) => () async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return false;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      return permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always;
    } on Object {
      return false;
    }
  },
);

H3? _h3;

/// The H3 resolution-8 hexagon holding a point, or null if H3 isn't
/// available. Tests replace this.
final coverageCellOfProvider = Provider<String? Function(double, double)>(
  (ref) => (lat, lon) {
    try {
      final h3 = _h3 ??= const H3Factory().load();
      return h3
          .geoToCell(GeoCoord(lat: lat, lon: lon), coverageResolution)
          .toRadixString(16);
    } on Object {
      return null;
    }
  },
);

/// A hexagon's centre and corners, or null if it isn't one or H3 isn't
/// available. Tests replace this.
final coverageCellShapeProvider =
    Provider<({LatLng centre, List<LatLng> corners})? Function(String)>(
      (ref) => (cell) {
        try {
          final h3 = _h3 ??= const H3Factory().load();
          final index = BigInt.parse(cell, radix: 16);
          if (!h3.isValidCell(index)) return null;
          final centre = h3.cellToGeo(index);
          return (
            centre: LatLng(centre.lat, centre.lon),
            corners: [
              for (final c in h3.cellToBoundary(index)) LatLng(c.lat, c.lon),
            ],
          );
        } on Object {
          return null;
        }
      },
    );

/// Whether the phone is on Wi-Fi (or a cable). Tests replace this.
final coverageOnWifiProvider = Provider<Future<bool> Function()>(
  (ref) => () async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.any,
      );
      return onWifiOrCable([
        for (final i in interfaces)
          (
            name: i.name,
            usable: i.addresses.any((a) => !a.isLoopback && !a.isLinkLocal),
          ),
      ]);
    } on Object {
      return false;
    }
  },
);

/// Whether any of [interfaces] with a usable address is Wi-Fi or a cable,
/// going by the names the systems give them: `wlan*` on Android, `en*` on
/// iOS and macOS, `eth*` for cables. Mobile data shows up as `rmnet*`,
/// `ccmni*` or `pdp_ip*` and doesn't count. Windows uses names like
/// `Wi-Fi` and `Ethernet`.
bool onWifiOrCable(Iterable<({String name, bool usable})> interfaces) =>
    interfaces.any((i) => i.usable && _wifiOrCable.hasMatch(i.name));

final _wifiOrCable = RegExp(r'^(wlan|wl|en|eth|wi-?fi)', caseSensitive: false);

/// Sends to the coverage server. Tests replace this.
final coveragePostProvider = Provider<CoveragePost>((ref) => coverageHttpPost);

/// How long one request may take from start to end.
const coveragePostLimit = Duration(seconds: 30);

/// The most bytes of a reply that are read. The rest is left.
const coverageReplyMaxBytes = 64 * 1024;

/// One HTTP POST. Any address can be asked, so a server that answers slowly
/// or without end is cut off after [limit] or [coverageReplyMaxBytes].
@visibleForTesting
Future<({int status, String body})> coverageHttpPost(
  Uri url,
  String body,
  Map<String, String> headers, {
  Duration limit = coveragePostLimit,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  Future<({int status, String body})> ask() async {
    final req = await client.postUrl(url);
    headers.forEach(req.headers.set);
    req.add(utf8.encode(body));
    final res = await req.close();
    final bytes = <int>[];
    await for (final chunk in res) {
      bytes.addAll(chunk.take(coverageReplyMaxBytes - bytes.length));
      if (bytes.length >= coverageReplyMaxBytes) break;
    }
    return (
      status: res.statusCode,
      body: utf8.decode(bytes, allowMalformed: true),
    );
  }

  try {
    return await ask().timeout(limit);
  } finally {
    client.close(force: true);
  }
}

final coverageSharingProvider =
    NotifierProvider<CoverageSharing, CoverageShareState>(CoverageSharing.new);

/// The hexagons recorded in the last week, for the map. Empty under the
/// cover.
final coverageHexagonsProvider = Provider<List<CoverageHexagon>>((ref) {
  if (ref.watch(coverModeProvider)) return const [];
  ref.watch(coverageSharingProvider.select((s) => s.revision));
  return ref.read(coverageSharingProvider.notifier).hexagons();
});

/// Records what the radio hears by hexagon, and shares it where the person
/// agreed to.
class CoverageSharing extends Notifier<CoverageShareState> {
  CoverageLog _log = CoverageLog();
  CoverageKey? _key;
  CoverageFix? _fix;
  StreamSubscription<RxLog>? _heard;
  StreamSubscription<PushFrame>? _pushes;
  StreamSubscription<CoverageFix>? _fixes;
  DateTime? _fixTried;
  Timer? _timer;
  Timer? _expire;
  Timer? _probe;
  bool _probing = false;

  /// The recording going on, by its id in the log, and what it is for: a
  /// drive that is shared, or the switch.
  int? _session;
  ({int? drive, bool local})? _purpose;

  /// The switch's recording stays on this phone.
  bool _switchLocal = true;
  Timer? _saveSoon;
  bool _uploading = false;

  /// The upload request waiting for its answer, if one is. Never fails.
  Future<void>? _inFlight;

  /// No upload goes out while the server is asked to erase.
  bool _erasing = false;

  /// Maps being changed right now; nothing goes to them meanwhile.
  final _changing = <String>{};
  late final Future<void> _ready;

  @override
  CoverageShareState build() {
    // Ref can't be used while disposing, so the store is kept from here.
    final store = ref.read(storeProvider);
    ref.onDispose(() {
      unawaited(_heard?.cancel());
      unawaited(_pushes?.cancel());
      unawaited(_fixes?.cancel());
      _timer?.cancel();
      _expire?.cancel();
      _probe?.cancel();
      if (_saveSoon?.isActive ?? false) {
        _saveSoon!.cancel();
        unawaited(
          store
              .saveSetting(_logKey, jsonEncode(_log.toJson()))
              .then<void>((_) {}, onError: (Object _) {}),
        );
      }
    });
    _ready = _load();
    ref.listen(connectionProvider, (_, next) => _follow(next));
    ref.listen(wardriveProvider, (before, now) => _driveChanged(before, now));
    return const CoverageShareState();
  }

  DateTime _now() => ref.read(safetyClockProvider)().toUtc();
  MeshStore get _store => ref.read(storeProvider);

  Future<void> _load() async {
    /// What's saved under [key], or [fresh] when it is missing or damaged.
    /// Read one by one, so damage to one doesn't lose the other.
    Future<T> read<T>(
      String key,
      T fresh,
      T Function(Map<String, Object?> json) parse,
    ) async {
      final raw = await _store.setting(key);
      if (raw == null) return fresh;
      try {
        return parse((jsonDecode(raw) as Map).cast<String, Object?>());
      } on Object catch (e) {
        if (ref.mounted) {
          ref.read(connectionLogProvider).add('coverage: $key is damaged: $e');
        }
        return fresh;
      }
    }

    try {
      final settings = await read(
        _settingsKey,
        const CoverageShareSettings(),
        CoverageShareSettings.fromJson,
      );
      final log = await read(_logKey, CoverageLog(), CoverageLog.fromJson);
      if (!ref.mounted) return;
      _log = log;
      // A drive left open by the app closing ends here, so its last
      // hexagons stay private.
      _log
        ..closeOpenSessions()
        ..trim(_now());
      state = state.copyWith(
        settings: settings,
        loaded: true,
        waiting: _log.waiting,
        targetStatus: _targetStatus(settings),
        revision: state.revision + 1,
      );
      _expire = Timer.periodic(coverageExpireEvery, (_) {
        if (_log.trim(_now())) _changed(saveNow: true);
      });
      _restart();
    } on Object catch (e) {
      if (!ref.mounted) return;
      ref.read(connectionLogProvider).add('coverage sharing load: $e');
      state = state.copyWith(loaded: true);
    }
  }

  /// Starts or stops listening and the upload timer to match the settings.
  void _restart() {
    _timer?.cancel();
    _timer = null;
    _follow(ref.read(connectionProvider));
    _syncSession();
    if (state.settings.shares) {
      _timer = Timer.periodic(coverageUploadEvery, (_) => unawaited(upload()));
      unawaited(upload());
    }
  }

  /// Starts, ends or swaps the recording to match the drive, the switch and
  /// the settings. With [renew] a recording going on ends and a new one
  /// starts, so what came before stays apart.
  void _syncSession({bool renew = false}) {
    final drive = ref.read(wardriveProvider);
    final want = drive != null && state.settings.shares
        ? (drive: drive, local: false)
        : state.recording
        ? (drive: null, local: _switchLocal)
        : null;
    if (want != _purpose || (renew && want != null)) {
      if (_session case final old?) {
        _log.closeSession(old);
        _changed(saveNow: true);
      }
      _purpose = want;
      _session = want == null
          ? null
          : _log.freshSession(want.drive ?? _now().millisecondsSinceEpoch);
    }
    _followFixes();
    _updateFixStatus();
  }

  void _updateFixStatus() {
    final f = _fix;
    final fresh =
        f != null && _now().difference(f.time.toUtc()) <= coverageMaxFixAge;
    final status = _session == null
        ? CoverageFixStatus.off
        : ref.read(connectionProvider) is! Connected
        ? CoverageFixStatus.noRadio
        : !fresh
        ? CoverageFixStatus.waiting
        : f.accuracy > coverageMaxAccuracy
        ? CoverageFixStatus.rough
        : CoverageFixStatus.recording;
    final accuracy = _session != null && fresh ? f.accuracy : null;
    if (status != state.fixStatus || accuracy != state.accuracy) {
      state = state.copyWith(fix: (status: status, accuracy: accuracy));
    }
  }

  void _takeFix(CoverageFix f) {
    _fix = f;
    lastFix = f;
    state = state.copyWith(position: LatLng(f.latitude, f.longitude));
    _updateFixStatus();
  }

  /// The last position a recording got, with its time.
  CoverageFix? lastFix;

  /// Makes sure GPS still answers, and notices when it stopped.
  Future<void> _probeGps() async {
    if (_probing) return;
    final f = _fix;
    if (f == null || _now().difference(f.time.toUtc()) >= coverageProbeEvery) {
      _probing = true;
      try {
        final now = await ref.read(coverageFixNowProvider)();
        if (!ref.mounted) return;
        if (now != null && _session != null) _takeFix(now);
      } finally {
        _probing = false;
      }
    }
    _updateFixStatus();
  }

  void _follow(RadioConnectionState connection) {
    unawaited(_heard?.cancel());
    unawaited(_pushes?.cancel());
    _heard = null;
    _pushes = null;
    _updateFixStatus();
    if (!(state.settings.shares || state.recording) ||
        connection is! Connected) {
      return;
    }
    _heard = connection.sync.heard.listen(_onHeard);
    _pushes = connection.sync.session.pushes.listen(_onPush);
  }

  void _followFixes() {
    if (_session == null) {
      _probe?.cancel();
      _probe = null;
      unawaited(_fixes?.cancel());
      _fixes = null;
      _fix = null;
      return;
    }
    _probe ??= Timer.periodic(
      coverageProbeEvery,
      (_) => unawaited(_probeGps()),
    );
    if (_fixes != null) return;
    _fixTried = _now();
    // A stream that fails (say location wasn't allowed yet) is dropped, and
    // opened again the next time the radio hears something.
    void drop() {
      unawaited(_fixes?.cancel());
      _fixes = null;
    }

    try {
      _fixes = ref
          .read(coverageFixesProvider)()
          .listen(
            _takeFix,
            onError: (Object e) {
              ref.read(connectionLogProvider).add('coverage GPS: $e');
              drop();
            },
            onDone: drop,
            cancelOnError: true,
          );
    } on Object catch (e) {
      ref.read(connectionLogProvider).add('coverage GPS: $e');
      _fixes = null;
    }
  }

  void _driveChanged(int? before, int? now) {
    _syncSession();
    if (before != null && before != now) unawaited(upload());
  }

  /// Where the phone is, if the fix is good and fresh enough.
  String? _cellNow() {
    if (_fixes == null &&
        (_fixTried == null ||
            _now().difference(_fixTried!) > coverageMaxFixAge)) {
      _followFixes();
    }
    final f = _fix;
    if (f == null || f.accuracy > coverageMaxAccuracy) return null;
    if (_now().difference(f.time.toUtc()) > coverageMaxFixAge) return null;
    return ref.read(coverageCellOfProvider)(f.latitude, f.longitude);
  }

  void _onHeard(RxLog log) {
    final session = _session;
    if (session == null) return;
    final cell = _cellNow();
    if (cell == null) return;
    final header = PacketHeader.parse(log.packet);
    // Its own advert coming back says nothing new about this place.
    final own = switch (ref.read(connectionProvider)) {
      Connected(:final radio) => radio.key,
      _ => null,
    };
    if (header?.advertKey != null && header!.advertKey == own) return;
    // On a flood the path's last hop is the repeater we heard directly.
    final isFlood =
        header != null &&
        (header.route == RouteKind.flood ||
            header.route == RouteKind.transportFlood);
    final hop = isFlood
        ? lastHopHash(header.path, header.hashBytes) ?? _advertHash(log)
        : _advertHash(log);
    _log.hear(
      cell: cell,
      at: _now(),
      session: session,
      hideEnds: state.settings.hideEnds,
      snr: log.snr,
      rssi: log.rssi,
      repeater: hop,
      local: _purpose?.local ?? false,
    );
    _changed();
  }

  /// The hop hash of a repeater heard straight from itself: an advert that
  /// nobody passed on yet, from a repeater and no other kind of node.
  static String? _advertHash(RxLog log) {
    final heard = advertIn(log);
    if (heard == null ||
        heard.header.path.isNotEmpty ||
        heard.advert.type != NodeType.repeater.value) {
      return null;
    }
    final bytes = heard.header.hashBytes.clamp(1, 3);
    return heard.advert.publicKey.substring(0, bytes * 2);
  }

  /// A repeater answering a wardrive ping was heard directly.
  void _onPush(PushFrame p) {
    if (p is! ControlData) return;
    final session = _session;
    if (session == null) return;
    final answer = parseDiscoverAnswer(p.payload);
    if (answer == null || answer.publicKey.length < 2) return;
    final cell = _cellNow();
    if (cell == null) return;
    _log.hear(
      cell: cell,
      at: _now(),
      session: session,
      hideEnds: state.settings.hideEnds,
      snr: p.snr,
      rssi: p.rssi,
      repeater: answer.publicKey.substring(0, 2),
      packet: false,
      local: _purpose?.local ?? false,
    );
    _changed();
  }

  void _changed({bool saveNow = false}) {
    state = state.copyWith(
      waiting: _log.waiting,
      targetStatus: _targetStatus(state.settings),
      revision: state.revision + 1,
    );
    if (saveNow) {
      _saveSoon?.cancel();
      unawaited(_saveLog());
      return;
    }
    if (_saveSoon?.isActive ?? false) return;
    _saveSoon = Timer(const Duration(seconds: 10), () => unawaited(_saveLog()));
  }

  Future<void> _saveLog() async {
    try {
      await _store.saveSetting(_logKey, jsonEncode(_log.toJson()));
    } on Object catch (e) {
      ref.read(connectionLogProvider).add('coverage sharing save: $e');
    }
  }

  Map<String, CoverageTargetStatus> _targetStatus(CoverageShareSettings s) => {
    for (final t in s.targets)
      t.id: (
        waiting: t.enabled ? _log.waitingFor(t.id) : 0,
        lastSent: state.targetStatus[t.id]?.lastSent,
        lastError: state.targetStatus[t.id]?.lastError,
      ),
  };

  void _setTargetStatus(String id, {DateTime? lastSent, String? lastError}) {
    final old = state.targetStatus[id];
    state = state.copyWith(
      targetStatus: {
        ...state.targetStatus,
        id: (
          waiting: _log.waitingFor(id),
          lastSent: lastSent ?? old?.lastSent,
          lastError: lastError,
        ),
      },
    );
  }

  Future<void> _saveSettings(CoverageShareSettings s) async {
    state = state.copyWith(settings: s, targetStatus: _targetStatus(s));
    await _store.saveSetting(_settingsKey, jsonEncode(s.toJson()));
    _restart();
  }

  /// Sends one upload request, and remembers that it is on its way.
  Future<({int status, String body})> _post(
    Uri url,
    String body,
    Map<String, String> headers,
  ) {
    final sending = ref.read(coveragePostProvider)(url, body, headers);
    _inFlight = sending.then<void>((_) {}, onError: (Object _) {});
    return sending;
  }

  /// Waits for the request on its way, at most [coveragePostLimit]. After a
  /// choice was changed and this is done, nothing goes out under the old one.
  Future<void> _postDone() async => _inFlight;

  /// Nothing is sent while the duress cover is up. What is heard meanwhile
  /// is kept, and goes out later.
  bool get _covered => ref.read(coverModeProvider);

  /// Whether what was agreed to with [then] still holds for the project's
  /// own map.
  bool _stillOwn(CoverageShareSettings then) {
    if (!ref.mounted || _erasing || _covered) return false;
    final now = state.settings;
    return now.enabled &&
        now.privacy == then.privacy &&
        now.mapper == then.mapper &&
        (then.wifiOnly || !now.wifiOnly);
  }

  /// The same for another map, as it was [then].
  bool _stillOther(CoverageTarget then, {required bool wifiOnly}) {
    if (!ref.mounted || _erasing || _covered) return false;
    if (_changing.contains(then.id)) return false;
    final now = state.settings.targets
        .where((t) => t.id == then.id)
        .firstOrNull;
    return now != null &&
        now.enabled &&
        now.url == then.url &&
        now.privacy == then.privacy &&
        now.format == then.format &&
        (wifiOnly || !state.settings.wifiOnly);
  }

  /// The saved seed, moving one kept in the settings by an earlier version
  /// to secure storage.
  Future<String?> _savedSeed() async {
    final vault = ref.read(coverageVaultProvider);
    final old = await _store.setting(_oldSeedKey);
    if (old == null) return vault.read(coverageSeedName);
    var seed = await vault.read(coverageSeedName);
    if (seed == null) {
      await vault.write(coverageSeedName, old);
      seed = old;
    }
    await _store.removeSetting(_oldSeedKey);
    return seed;
  }

  static CoverageKey? _keyFrom(String? seed) {
    if (seed == null) return null;
    try {
      final bytes = base64.decode(seed);
      return bytes.length == 32 ? CoverageKey.fromSeed(bytes) : null;
    } on FormatException {
      return null;
    }
  }

  /// The coverage key, made the first time it's needed. Throws when the
  /// phone has nowhere safe to keep it.
  Future<CoverageKey> _coverageKey() async {
    if (_key case final k?) return k;
    if (_keyFrom(await _savedSeed()) case final saved?) return _key = saved;
    final key = CoverageKey.generate();
    await ref
        .read(coverageVaultProvider)
        .write(coverageSeedName, base64.encode(key.seed));
    return _key = key;
  }

  /// The coverage key's public half, to show the user. Null before the
  /// first upload, report or erase.
  Future<String?> publicKey() async {
    try {
      return (_key ?? _keyFrom(await _savedSeed()))?.publicBase64;
    } on Object {
      return null; // no secure storage on this device
    }
  }

  // -------------------------------------------------------------------------
  // What the screen calls

  /// Turns sharing on, after the user agreed to what's sent.
  Future<void> agreeAndStart() async {
    await _ready;
    await _coverageKey();
    // A drive already running counts from now, as a new drive. What was
    // recorded before was not agreed to, so it is never sent.
    if (!state.settings.enabled) _log.settle(null);
    await _saveSettings(state.settings.copyWith(enabled: true));
    _syncSession(renew: true);
  }

  /// Switches recording on: everything the radio hears counts for the
  /// hexagon the phone is in, until it is switched off or the app closes.
  /// With [share] it also goes to the maps the person shares with.
  Future<CoverageStart> startRecording({bool share = false}) async {
    await _ready;
    if (state.recording) return CoverageStart.started;
    if (ref.read(connectionProvider) is! Connected) {
      return CoverageStart.noRadio;
    }
    if (!await ref.read(coverageLocationAllowedProvider)()) {
      return CoverageStart.noLocation;
    }
    if (!ref.mounted) return CoverageStart.noLocation;
    _switchLocal = !(share && state.settings.shares);
    state = state.copyWith(recording: true);
    _follow(ref.read(connectionProvider));
    _syncSession();
    return CoverageStart.started;
  }

  void stopRecording() {
    if (!state.recording) return;
    state = state.copyWith(recording: false);
    _syncSession();
    _follow(ref.read(connectionProvider));
    unawaited(upload());
  }

  /// The hexagons kept, each with everything heard there.
  List<CoverageHexagon> hexagons() {
    final cells = <String, List<CoverageBucket>>{};
    for (final b in _log.buckets) {
      (cells[b.cell] ??= []).add(b);
    }
    T? best<T extends num>(Iterable<T?> values) {
      T? top;
      for (final v in values) {
        if (v != null && (top == null || v > top)) top = v;
      }
      return top;
    }

    return [
      for (final MapEntry(:key, :value) in cells.entries)
        (
          cell: key,
          count: value.fold(0, (n, b) => n + b.count),
          samples: value.length,
          bestSnr: best(value.map((b) => b.bestSnr)),
          bestRssi: best(value.map((b) => b.bestRssi)),
          repeaters: {for (final b in value) ...b.repeaters.keys}.length,
        ),
    ];
  }

  /// A signed report of the hexagons kept, or null when there is none to
  /// share. The private starts and ends of drives are left out.
  Future<String?> signedReport() async {
    await _ready;
    final readings = _log.reportable;
    if (readings.isEmpty) return null;
    return makeCoverageReportAway(
      ref.read(coverageWorkProvider),
      readings,
      key: await _coverageKey(),
      created: _now(),
    );
  }

  /// Adds a map to send readings to, or changes the one with its id. A null
  /// [apiKey] leaves the key as it is, a blank one removes it. On another
  /// server the old key is forgotten, and another address counts as a new
  /// map. Done once nothing more goes out the old way.
  Future<void> saveTarget(CoverageTarget target, {String? apiKey}) async {
    await _ready;
    final targets = state.settings.targets;
    final at = targets.indexWhere((t) => t.id == target.id);
    if (at < 0 && targets.length >= coverageTargetsMax) return;
    final old = at < 0 ? null : targets[at];
    _changing.add(target.id);
    try {
      final moved = old != null && !sameCoverageServer(old.url, target.url);
      if (apiKey != null || moved) {
        final key = apiKey?.trim() ?? '';
        final vault = ref.read(coverageVaultProvider);
        final name = coverageApiKeyName(target.id);
        await (key.isEmpty ? vault.delete(name) : vault.write(name, key));
      }
      if (target.enabled) await _coverageKey();
      // Only what is heard from now on goes to a map that was just turned on
      // or has another address.
      final fresh =
          target.enabled &&
          (old == null || !old.enabled || old.url != target.url);
      if (fresh) _log.settle(target.id);
      await _saveSettings(
        state.settings.copyWith(
          targets: [
            for (final t in state.settings.targets)
              t.id == target.id ? target : t,
            if (old == null) target,
          ],
        ),
      );
      if (fresh) _syncSession(renew: true);
    } finally {
      _changing.remove(target.id);
    }
    await _postDone();
  }

  /// Forgets another map and its key. Done once nothing more goes to it.
  Future<void> removeTarget(String id) async {
    await _ready;
    await _saveSettings(
      state.settings.copyWith(
        targets: [
          for (final t in state.settings.targets)
            if (t.id != id) t,
        ],
      ),
    );
    await _postDone();
    for (final b in _log.buckets) {
      b.doneFor.remove(id);
    }
    _changed(saveNow: true);
    await ref.read(coverageVaultProvider).delete(coverageApiKeyName(id));
  }

  /// Turns sharing with the project's own map off. Readings not sent yet are
  /// deleted from the phone, unless another map still waits for them; this
  /// map never gets them either way. Done once nothing more goes to it.
  Future<void> stop() async {
    await _ready;
    await _saveSettings(state.settings.copyWith(enabled: false));
    await _postDone();
    if (state.settings.enabled) return; // agreed to again meanwhile
    if (state.settings.targets.any((t) => t.enabled)) {
      _log.settle(null);
    } else {
      _log.dropUnsent();
    }
    await _saveLog();
    state = state.copyWith(
      waiting: 0,
      clearError: true,
      revision: state.revision + 1,
    );
  }

  Future<void> setPrivacy(CoveragePrivacy p) async {
    await _ready;
    await _saveSettings(state.settings.copyWith(privacy: p));
    await _postDone();
  }

  Future<void> setWifiOnly(bool on) async {
    await _ready;
    await _saveSettings(state.settings.copyWith(wifiOnly: on));
  }

  /// Whether the starts and ends of drives stay private. Switched on, it
  /// also covers the drive going on and everything kept so far; switched off,
  /// what was hidden stays hidden.
  Future<void> setHideEnds(bool on) async {
    await _ready;
    if (on) {
      _log.hideAllEnds();
      _changed(saveNow: true);
    }
    await _saveSettings(state.settings.copyWith(hideEnds: on));
  }

  Future<void> setMapper(String name) async {
    await _ready;
    final clean = name.replaceAll(RegExp(r'[\x00-\x1f\x7f<>]'), '').trim();
    await _saveSettings(
      state.settings.copyWith(
        mapper: clean.length > 32 ? clean.substring(0, 32) : clean,
      ),
    );
  }

  /// Deletes everything this phone's coverage key uploaded. Returns how many
  /// readings the server removed. Uploads stop first, and what was recorded
  /// before is never sent to that map again; with sharing still on, only what
  /// is heard after this goes there.
  Future<int> eraseMyUploads() async {
    await _ready;
    if (await _savedSeed() == null) return 0; // nothing was ever signed
    final key = await _coverageKey();
    _erasing = true;
    try {
      await _postDone();
      final erased = await eraseUploads(
        key: key,
        post: ref.read(coveragePostProvider),
        now: _now(),
      );
      if (ref.mounted) {
        _log.settle(null);
        _changed(saveNow: true);
        if (state.settings.enabled) _syncSession(renew: true);
      }
      return erased;
    } finally {
      _erasing = false;
    }
  }

  /// Sends whatever is due. Quietly does nothing when sharing is off, off
  /// Wi-Fi with Wi-Fi only on, or already sending.
  Future<void> upload() async {
    await _ready;
    if (!state.settings.shares || _uploading || _erasing || _covered) return;
    final now = _now();
    _log.trim(now);
    final settings = state.settings;
    final own = settings.enabled && _log.due(now, settings.privacy).isNotEmpty;
    final others = [
      for (final t in settings.targets)
        if (t.enabled && _log.due(now, t.privacy, target: t.id).isNotEmpty) t,
    ];
    if (!own && others.isEmpty) {
      _changed();
      return;
    }
    _uploading = true;
    try {
      if (settings.wifiOnly && !await ref.read(coverageOnWifiProvider)()) {
        return;
      }
      if (own) await _uploadOwn(now, settings);
      for (final t in others) {
        if (!ref.mounted) return;
        await _uploadOther(now, t, wifiOnly: settings.wifiOnly);
      }
    } on Object catch (e) {
      if (ref.mounted) {
        ref.read(connectionLogProvider).add('coverage upload: $e');
      }
    } finally {
      _uploading = false;
      if (ref.mounted) _changed(saveNow: true);
    }
  }

  Future<void> _uploadOwn(DateTime now, CoverageShareSettings settings) async {
    try {
      final anonymous = settings.privacy == CoveragePrivacy.anonymous;
      final sent = await uploadDue(
        log: _log,
        privacy: settings.privacy,
        key: await _coverageKey(),
        post: _post,
        still: () => _stillOwn(settings),
        now: now,
        mapper: anonymous ? null : settings.mapper,
        repeaters: anonymous ? const [] : await _directory(now),
      );
      if (!ref.mounted || (sent == 0 && !_stillOwn(settings))) return;
      state = state.copyWith(
        sentTotal: state.sentTotal + sent,
        lastSent: now,
        clearError: true,
      );
    } on Object catch (e) {
      if (!ref.mounted) return;
      ref.read(connectionLogProvider).add('coverage upload: $e');
      if (_stillOwn(settings)) state = state.copyWith(lastError: '$e');
    }
  }

  /// One map failing doesn't keep the others from getting theirs.
  Future<void> _uploadOther(
    DateTime now,
    CoverageTarget target, {
    required bool wifiOnly,
  }) async {
    bool still() => _stillOther(target, wifiOnly: wifiOnly);
    if (!still()) return;
    try {
      final shapeOf = ref.read(coverageCellShapeProvider);
      await uploadToTarget(
        log: _log,
        target: target,
        post: _post,
        still: still,
        now: now,
        centreOf: (cell) => shapeOf(cell)?.centre,
        key: await _coverageKey(),
        apiKey: await ref
            .read(coverageVaultProvider)
            .read(coverageApiKeyName(target.id)),
      );
      if (still()) _setTargetStatus(target.id, lastSent: now);
    } on Object catch (e) {
      if (!ref.mounted) return;
      ref.read(connectionLogProvider).add('coverage upload: $e');
      if (still()) _setTargetStatus(target.id, lastError: '$e');
    }
  }

  /// Repeaters this phone knows with an advertised position.
  Future<List<Map<String, Object?>>> _directory(DateTime now) async {
    final db = ref.read(databaseProvider);
    final repeater = NodeType.repeater.value;
    final contacts = await (db.select(
      db.contacts,
    )..where((c) => c.type.equals(repeater))).get();
    final heard = await (db.select(
      db.discovered,
    )..where((c) => c.type.equals(repeater))).get();
    DateTime when(int seconds) {
      final t = DateTime.fromMillisecondsSinceEpoch(
        seconds * 1000,
        isUtc: true,
      );
      return t.isAfter(now) ? now : t; // a node's clock can run ahead
    }

    final byKey = <String, KnownRepeater>{};
    void add(KnownRepeater r) {
      final old = byKey[r.publicKey];
      if (old == null || r.advert.isAfter(old.advert)) byKey[r.publicKey] = r;
    }

    for (final c in contacts) {
      add((
        publicKey: c.publicKey,
        name: c.name,
        latitude: c.latitude,
        longitude: c.longitude,
        advert: when(c.lastAdvert),
      ));
    }
    for (final c in heard) {
      add((
        publicKey: c.publicKey,
        name: c.name,
        latitude: c.latitude,
        longitude: c.longitude,
        advert: when(c.lastAdvert),
      ));
    }
    return repeaterDirectory(byKey.values);
  }
}
