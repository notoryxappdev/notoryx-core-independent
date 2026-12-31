/// Team setup: one encrypted code that carries radio settings, channels
/// with their keys, and saved places, so a whole team can be set up the
/// same way from a QR code or a file.
///
/// The code is the text `notoryx-team:1:` followed by URL-safe base64 of
///
/// ```text
/// salt        16 bytes
/// nonce       12 bytes
/// tag         16 bytes  AES-256-GCM authentication tag
/// ciphertext  rest
/// ```
///
/// The key is PBKDF2-HMAC-SHA256 of the passphrase (UTF-8) and the salt,
/// 310,000 rounds, 32 bytes. The associated data is the ASCII text
/// `notoryx-team`. The plaintext is gzip of this JSON:
///
/// ```text
/// {"r": [frequency, bandwidth, spreading factor, coding rate, power],
///  "c": [[name, base64 of the 16-byte key], ...],
///  "w": [[name, latitude, longitude, elevation or null, note], ...],
///  "p": [[name, [[latitude, longitude], ...]], ...]}
/// ```
///
/// Units in `r` are the ones the radio settings page uses: frequency in
/// MHz, bandwidth in kHz, spreading factor 5 to 12, coding rate 5 to 8
/// (meaning 4/5 to 4/8) and transmit power in dBm. Latitude and longitude
/// are decimal degrees, elevation is metres. A part that was left out when
/// sharing has no key at all. When reading, waypoints and routes may also
/// be objects with `name`, `lat`, `lon`, `ele`, `note` and `points` keys.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pointycastle/export.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'channel_directory.dart' show channelDirectory;
import 'mesh_links.dart';
import 'places.dart';
import 'team_places_store.dart';

/// What every team setup code starts with.
const teamBundlePrefix = 'notoryx-team:1:';

/// PBKDF2 rounds the format fixes.
const teamBundleRounds = 310000;

/// Codes and files larger than this are refused unread.
const teamBundleMaxBytes = 1024 * 1024;

/// The longest code that is still shown as a QR code.
const teamBundleQrLimit = 1800;

/// The shortest passphrase a new code may have.
const teamPassphraseMin = 12;

/// The name a saved code gets.
const teamBundleFileName = 'team-setup.notoryx';

/// Most plaintext a code may unpack to, so a tiny file can't fill memory.
const _maxPlainBytes = 16 * 1024 * 1024;

final _associated = Uint8List.fromList(ascii.encode('notoryx-team'));

/// LoRa settings in a bundle: MHz, kHz, spreading factor, coding rate
/// (5 to 8) and transmit power in dBm.
typedef TeamRadio = ({
  double frequencyMhz,
  double bandwidthKhz,
  int spreadingFactor,
  int codingRate,
  int powerDbm,
});

/// A named channel and its 16-byte key.
typedef TeamChannel = ({String name, Uint8List key});

/// A saved place: decimal degrees, metres above sea level when known.
typedef TeamWaypoint = ({
  String name,
  double lat,
  double lon,
  double? ele,
  String note,
});

/// A named line of points, in decimal degrees.
typedef TeamRoute = ({String name, List<({double lat, double lon})> points});

/// The saved places a bundle carries and receives. The app's own waypoint
/// and route store is connected here.
abstract interface class TeamPlaces {
  /// Every waypoint and route there is to share.
  Future<({List<TeamWaypoint> waypoints, List<TeamRoute> routes})> read();

  /// Saves places from a bundle and returns how many were new.
  Future<int> add({
    required List<TeamWaypoint> waypoints,
    required List<TeamRoute> routes,
  });
}

/// Has no places and saves none.
final class NoTeamPlaces implements TeamPlaces {
  const NoTeamPlaces();

  @override
  Future<({List<TeamWaypoint> waypoints, List<TeamRoute> routes})>
  read() async =>
      (waypoints: const <TeamWaypoint>[], routes: const <TeamRoute>[]);

  @override
  Future<int> add({
    required List<TeamWaypoint> waypoints,
    required List<TeamRoute> routes,
  }) async => 0;
}

/// Where team setup reads and saves waypoints and routes.
final teamPlacesProvider = Provider<TeamPlaces>(
  (ref) => SavedTeamPlaces(ref.watch(placesEditorProvider)),
);

/// Why a team setup code couldn't be made or read.
enum TeamBundleProblem {
  /// The text isn't a team setup code at all.
  notACode,

  /// Over [teamBundleMaxBytes].
  tooBig,

  /// The passphrase is wrong or the code was changed. The two can't be
  /// told apart, and aren't.
  cannotOpen,

  /// The passphrase is shorter than [teamPassphraseMin].
  shortPassphrase,
}

/// A team setup code that couldn't be made or read.
final class TeamBundleException implements Exception {
  const TeamBundleException(this.problem);

  final TeamBundleProblem problem;

  @override
  String toString() => 'TeamBundleException(${problem.name})';
}

/// What one team setup code holds. A part that wasn't shared is null.
final class TeamBundle {
  const TeamBundle({this.radio, this.channels, this.waypoints, this.routes});

  final TeamRadio? radio;
  final List<TeamChannel>? channels;
  final List<TeamWaypoint>? waypoints;
  final List<TeamRoute>? routes;

  /// Whether places were shared, even if there were none to share.
  bool get hasPlaces => waypoints != null || routes != null;

  /// How many waypoints and routes there are together.
  int get placeCount => (waypoints?.length ?? 0) + (routes?.length ?? 0);

  /// The JSON described at the top of this file.
  Map<String, Object?> toJson() => {
    if (radio case final r?)
      'r': [
        r.frequencyMhz,
        r.bandwidthKhz,
        r.spreadingFactor,
        r.codingRate,
        r.powerDbm,
      ],
    if (channels case final list?)
      'c': [
        for (final c in list) [c.name, base64.encode(c.key)],
      ],
    if (waypoints case final list?)
      'w': [
        for (final w in list) [w.name, w.lat, w.lon, w.ele, w.note],
      ],
    if (routes case final list?)
      'p': [
        for (final p in list)
          [
            p.name,
            [
              for (final at in p.points) [at.lat, at.lon],
            ],
          ],
      ],
  };

  /// Reads the JSON, leaving out anything that makes no sense rather than
  /// refusing the lot.
  factory TeamBundle.fromJson(Map<String, Object?> json) => TeamBundle(
    radio: _radio(json['r']),
    channels: switch (json['c']) {
      final List<Object?> list => [for (final entry in list) ?_channel(entry)],
      _ => null,
    },
    waypoints: switch (json['w']) {
      final List<Object?> list => [for (final entry in list) ?_waypoint(entry)],
      _ => null,
    },
    routes: switch (json['p']) {
      final List<Object?> list => [for (final entry in list) ?_route(entry)],
      _ => null,
    },
  );

  static TeamRadio? _radio(Object? raw) {
    if (raw is! List || raw.length < 5) return null;
    if (raw.take(5).any((v) => v is! num)) return null;
    final [frequency, bandwidth, sf, cr, power] = [
      for (final v in raw.take(5)) v as num,
    ];
    // The ranges the firmware takes.
    if (frequency < 150 || frequency > 2500) return null;
    if (bandwidth <= 0 || bandwidth > 1000) return null;
    if (sf < 5 || sf > 12 || cr < 5 || cr > 8) return null;
    if (power < -9 || power > 30) return null;
    return (
      frequencyMhz: frequency.toDouble(),
      bandwidthKhz: bandwidth.toDouble(),
      spreadingFactor: sf.round(),
      codingRate: cr.round(),
      powerDbm: power.round(),
    );
  }

  static TeamChannel? _channel(Object? raw) {
    final (Object? name, Object? key) = switch (raw) {
      [final name, final key, ...] => (name, key),
      {'name': final name, 'key': final key} => (name, key),
      _ => (null, null),
    };
    if (name is! String || key is! String || name.trim().isEmpty) return null;
    final Uint8List bytes;
    try {
      bytes = base64.decode(base64.normalize(key.trim()));
    } on FormatException {
      return null;
    }
    if (bytes.length != 16 || bytes.every((b) => b == 0)) return null;
    return (name: name.trim(), key: bytes);
  }

  static double? _degrees(Object? raw, double limit) =>
      raw is num && raw.isFinite && raw.abs() <= limit ? raw.toDouble() : null;

  static TeamWaypoint? _waypoint(Object? raw) {
    final (
      Object? name,
      Object? lat,
      Object? lon,
      Object? ele,
      Object? note,
    ) = switch (raw) {
      [final name, final lat, final lon, ...final rest] => (
        name,
        lat,
        lon,
        rest.isEmpty ? null : rest[0],
        rest.length < 2 ? null : rest[1],
      ),
      final Map<Object?, Object?> m => (
        m['name'],
        m['lat'],
        m['lon'],
        m['ele'],
        m['note'],
      ),
      _ => (null, null, null, null, null),
    };
    final latitude = _degrees(lat, 90), longitude = _degrees(lon, 180);
    if (latitude == null || longitude == null) return null;
    return (
      name: name is String ? name.trim() : '',
      lat: latitude,
      lon: longitude,
      ele: ele is num && ele.isFinite ? ele.toDouble() : null,
      note: note is String ? note : '',
    );
  }

  static TeamRoute? _route(Object? raw) {
    final (Object? name, Object? points) = switch (raw) {
      [final name, final points, ...] => (name, points),
      final Map<Object?, Object?> m => (m['name'], m['points']),
      _ => (null, null),
    };
    if (points is! List) return null;
    final line = <({double lat, double lon})>[];
    for (final point in points) {
      final (Object? lat, Object? lon) = switch (point) {
        [final lat, final lon, ...] => (lat, lon),
        final Map<Object?, Object?> m => (m['lat'], m['lon']),
        _ => (null, null),
      };
      final latitude = _degrees(lat, 90), longitude = _degrees(lon, 180);
      if (latitude != null && longitude != null) {
        line.add((lat: latitude, lon: longitude));
      }
    }
    if (line.isEmpty) return null;
    return (name: name is String ? name.trim() : '', points: line);
  }
}

/// Whether [text] looks like a team setup code. Says nothing about whether
/// it opens.
bool looksLikeTeamBundle(String text) =>
    text.trim().startsWith(teamBundlePrefix);

/// PBKDF2-HMAC-SHA256 of [passphrase] and [salt], 32 bytes. [onProgress]
/// hears how far it is, from 0 to 1, about a hundred times.
Uint8List deriveTeamKey(
  String passphrase,
  List<int> salt, {
  int rounds = teamBundleRounds,
  void Function(double done)? onProgress,
}) {
  final mac = HMac(SHA256Digest(), 64)
    ..init(KeyParameter(Uint8List.fromList(utf8.encode(passphrase))));
  // One 32-byte block is the whole key, so this is block 1 only.
  final first = Uint8List.fromList([...salt, 0, 0, 0, 1]);
  var u = Uint8List(32);
  mac
    ..update(first, 0, first.length)
    ..doFinal(u, 0);
  final key = Uint8List.fromList(u);
  final step = max(1, rounds ~/ 100);
  for (var i = 1; i < rounds; i++) {
    final next = Uint8List(32);
    mac
      ..update(u, 0, 32)
      ..doFinal(next, 0);
    u = next;
    for (var b = 0; b < 32; b++) {
      key[b] ^= u[b];
    }
    if (onProgress != null && i % step == 0) onProgress(i / rounds);
  }
  onProgress?.call(1);
  return key;
}

/// Packs [bundle] into a code locked with [passphrase]. [salt] and [nonce]
/// are random unless given, and [rounds] is the format's unless given
/// (both for tests). Throws [TeamBundleException] for a passphrase that is
/// too short or a bundle that is too big.
String sealTeamBundle(
  TeamBundle bundle,
  String passphrase, {
  int rounds = teamBundleRounds,
  List<int>? salt,
  List<int>? nonce,
  void Function(double done)? onProgress,
}) {
  if (passphrase.length < teamPassphraseMin) {
    throw const TeamBundleException(TeamBundleProblem.shortPassphrase);
  }
  final random = Random.secure();
  List<int> bytes(int n) => [for (var i = 0; i < n; i++) random.nextInt(256)];
  final s = Uint8List.fromList(salt ?? bytes(16));
  final iv = Uint8List.fromList(nonce ?? bytes(12));
  final plain = gzip.encode(utf8.encode(jsonEncode(bundle.toJson())));
  final key = deriveTeamKey(
    passphrase,
    s,
    rounds: rounds,
    onProgress: onProgress,
  );
  final cipher = GCMBlockCipher(AESEngine())
    ..init(true, AEADParameters(KeyParameter(key), 128, iv, _associated));
  // The cipher gives the text then the tag; the format wants the tag first.
  final sealed = cipher.process(Uint8List.fromList(plain));
  final text = sealed.sublist(0, sealed.length - 16);
  final tag = sealed.sublist(sealed.length - 16);
  final out = BytesBuilder()
    ..add(s)
    ..add(iv)
    ..add(tag)
    ..add(text);
  final code = '$teamBundlePrefix${base64Url.encode(out.toBytes())}';
  if (code.length > teamBundleMaxBytes) {
    throw const TeamBundleException(TeamBundleProblem.tooBig);
  }
  return code;
}

/// The bytes inside a code, or a [TeamBundleException] when [text] isn't
/// one or is too big. Costs nothing, so it's checked before the passphrase
/// is asked for.
Uint8List teamBundleBytes(String text) {
  final code = text.trim();
  if (code.length > teamBundleMaxBytes) {
    throw const TeamBundleException(TeamBundleProblem.tooBig);
  }
  if (!code.startsWith(teamBundlePrefix)) {
    throw const TeamBundleException(TeamBundleProblem.notACode);
  }
  final Uint8List raw;
  try {
    raw = base64Url.decode(
      base64Url.normalize(
        code.substring(teamBundlePrefix.length).replaceAll(RegExp(r'\s'), ''),
      ),
    );
  } on FormatException {
    throw const TeamBundleException(TeamBundleProblem.notACode);
  }
  if (raw.length < 16 + 12 + 16 + 1) {
    throw const TeamBundleException(TeamBundleProblem.notACode);
  }
  return raw;
}

/// Opens a code with [passphrase]. Throws [TeamBundleException]: a wrong
/// passphrase and a damaged code are the same problem.
TeamBundle openTeamBundle(
  String text,
  String passphrase, {
  int rounds = teamBundleRounds,
  void Function(double done)? onProgress,
}) => TeamBundle.fromJson(
  _plainJson(text, passphrase, rounds: rounds, onProgress: onProgress),
);

Map<String, Object?> _plainJson(
  String text,
  String passphrase, {
  required int rounds,
  void Function(double done)? onProgress,
}) {
  final raw = teamBundleBytes(text);
  final salt = raw.sublist(0, 16);
  final iv = raw.sublist(16, 28);
  final tag = raw.sublist(28, 44);
  final sealed = raw.sublist(44);
  final key = deriveTeamKey(
    passphrase,
    salt,
    rounds: rounds,
    onProgress: onProgress,
  );
  const failed = TeamBundleException(TeamBundleProblem.cannotOpen);
  final cipher = GCMBlockCipher(AESEngine())
    ..init(false, AEADParameters(KeyParameter(key), 128, iv, _associated));
  final Uint8List packed;
  try {
    packed = cipher.process(Uint8List.fromList([...sealed, ...tag]));
  } on InvalidCipherTextException {
    throw failed;
  }
  try {
    final decoded = jsonDecode(utf8.decode(_gunzip(packed)));
    if (decoded is Map<String, Object?>) return decoded;
  } on FormatException {
    // Falls through to the one answer for anything unreadable.
  } on IOException {
    // Not gzip.
  } on _TooMuch {
    throw const TeamBundleException(TeamBundleProblem.tooBig);
  }
  throw failed;
}

final class _TooMuch implements Exception {
  const _TooMuch();
}

/// Unpacks gzip, giving up once it passes [_maxPlainBytes].
Uint8List _gunzip(List<int> packed) {
  final out = BytesBuilder(copy: false);
  final sink = ByteConversionSink.withCallback((_) {});
  final input = gzip.decoder.startChunkedConversion(
    _Counting(out, sink, _maxPlainBytes),
  );
  // Fed in pieces so a file that unpacks to far too much stops early.
  const piece = 64 * 1024;
  for (var at = 0; at < packed.length; at += piece) {
    input.add(packed.sublist(at, min(packed.length, at + piece)));
  }
  input.close();
  return out.toBytes();
}

final class _Counting implements Sink<List<int>> {
  _Counting(this._out, this._done, this._limit);

  final BytesBuilder _out;
  final Sink<List<int>> _done;
  final int _limit;

  @override
  void add(List<int> data) {
    if (_out.length + data.length > _limit) throw const _TooMuch();
    _out.add(data);
  }

  @override
  void close() => _done.close();
}

/// How good a passphrase is, as far as its length and variety show.
enum PassphraseStrength { tooShort, weak, fair, strong }

/// A rough guess at how hard [passphrase] is to guess. Length counts most.
PassphraseStrength passphraseStrength(String passphrase) {
  if (passphrase.length < teamPassphraseMin) return PassphraseStrength.tooShort;
  final different = passphrase.runes.toSet().length;
  var kinds = 0;
  if (passphrase.contains(RegExp('[a-z]'))) kinds++;
  if (passphrase.contains(RegExp('[A-Z]'))) kinds++;
  if (passphrase.contains(RegExp('[0-9]'))) kinds++;
  if (passphrase.contains(RegExp(r'[^A-Za-z0-9]'))) kinds++;
  if (different < 6 || (kinds == 1 && passphrase.length < 16)) {
    return PassphraseStrength.weak;
  }
  if (passphrase.length >= 20 || (passphrase.length >= 16 && kinds >= 3)) {
    return PassphraseStrength.strong;
  }
  return PassphraseStrength.fair;
}

/// Makes and opens codes without holding up the screen. Tests replace it.
typedef TeamCrypto = ({
  Future<String> Function(
    TeamBundle bundle,
    String passphrase,
    void Function(double done) onProgress,
  )
  seal,
  Future<TeamBundle> Function(
    String text,
    String passphrase,
    void Function(double done) onProgress,
  )
  open,
});

/// The slow key work, done on another isolate with its progress passed
/// back.
final teamCryptoProvider = Provider<TeamCrypto>(
  (ref) => (
    seal: (bundle, passphrase, onProgress) async => await _away(_sealAway, (
      jsonEncode(bundle.toJson()),
      passphrase,
    ), onProgress) as String,
    open: (text, passphrase, onProgress) async => TeamBundle.fromJson(
      jsonDecode(
        await _away(_openAway, (text, passphrase), onProgress) as String,
      ) as Map<String, Object?>,
    ),
  ),
);

typedef _Job = ((String, String) input, SendPort port);

/// Runs [work] on another isolate. It sends progress as doubles, then a
/// one-item list with the answer or a [TeamBundleProblem] name.
Future<Object?> _away(
  void Function(_Job job) work,
  (String, String) input,
  void Function(double done) onProgress,
) async {
  final port = ReceivePort();
  final done = Completer<Object?>();
  final listening = port.listen((message) {
    if (done.isCompleted) return;
    switch (message) {
      case final double progress:
        onProgress(progress);
      case [final String answer]:
        done.complete(answer);
      case final String problem:
        done.completeError(
          TeamBundleException(
            TeamBundleProblem.values.asNameMap()[problem] ??
                TeamBundleProblem.cannotOpen,
          ),
        );
      default:
        // The isolate ended without an answer.
        done.completeError(
          const TeamBundleException(TeamBundleProblem.cannotOpen),
        );
    }
  });
  try {
    await Isolate.spawn(
      work,
      (input, port.sendPort),
      onExit: port.sendPort,
      onError: port.sendPort,
    );
    return await done.future;
  } finally {
    await listening.cancel();
    port.close();
  }
}

void _sealAway(_Job job) {
  final ((json, passphrase), port) = job;
  try {
    port.send([
      sealTeamBundle(
        TeamBundle.fromJson(jsonDecode(json) as Map<String, Object?>),
        passphrase,
        onProgress: port.send,
      ),
    ]);
  } on TeamBundleException catch (e) {
    port.send(e.problem.name);
  }
}

void _openAway(_Job job) {
  final ((text, passphrase), port) = job;
  try {
    port.send([
      jsonEncode(
        _plainJson(
          text,
          passphrase,
          rounds: teamBundleRounds,
          onProgress: port.send,
        ),
      ),
    ]);
  } on TeamBundleException catch (e) {
    port.send(e.problem.name);
  }
}

/// Whether [channel] is the public channel or a hashtag channel, whose
/// keys anyone can work out. Those are never shared or tracked on.
///
/// A hashtag channel's key comes from its name, so one that was renamed
/// can't be told from a private channel by its name. The well-known
/// hashtag channels the app lists are still caught, whatever they are
/// called now.
bool isOpenChannel(String name, List<int> key) =>
    _same(key, publicChannelSecret) ||
    _same(key, hashtagSecret(name)) ||
    _knownHashtagKeys.any((known) => _same(key, known));

final _knownHashtagKeys = [
  for (final group in channelDirectory)
    for (final name in group.names) hashtagSecret(name),
];

/// What [TeamBundle.fromJson] would drop from [bundle], and so what a code
/// made from it would be missing: the radio settings when they are outside
/// what a code carries, and the channels whose name or key can't go in.
({bool radio, List<String> channels}) teamBundleLeftOut(TeamBundle bundle) {
  final json = bundle.toJson();
  return (
    radio: bundle.radio != null && TeamBundle._radio(json['r']) == null,
    channels: [
      for (final c in bundle.channels ?? const <TeamChannel>[])
        if (TeamBundle._channel([c.name, base64.encode(c.key)]) == null) c.name,
    ],
  );
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// What a radio has to share: its settings when connected, and its named
/// channels other than slot 0.
Future<TeamBundle> collectTeamBundle({
  required bool radio,
  required bool channels,
  required bool places,
  required SelfInfo? self,
  required List<Channel> saved,
  required TeamPlaces teamPlaces,
}) async {
  final found = places ? await teamPlaces.read() : null;
  return TeamBundle(
    radio: radio && self != null
        ? (
            frequencyMhz: self.frequencyMhz,
            bandwidthKhz: self.bandwidthKhz,
            spreadingFactor: self.spreadingFactor,
            codingRate: self.codingRate,
            powerDbm: self.txPowerDbm,
          )
        : null,
    channels: channels
        ? [
            for (final c in saved)
              if (c.slot != 0 && c.name.trim().isNotEmpty)
                (name: c.name, key: Uint8List.fromList(c.secret)),
          ]
        : null,
    waypoints: found?.waypoints,
    routes: found?.routes,
  );
}

/// The step an apply was on.
enum TeamApplyStep { places, channels, radio }

/// What applying a bundle did.
typedef TeamApplyResult = ({
  /// Places that were new, or null when places weren't applied.
  int? placesAdded,

  /// Channels put on the radio.
  int channelsAdded,

  /// Channels the radio had already, by key.
  int channelsAlready,

  /// Channels there was no free slot for.
  int channelsLeftOut,

  /// Whether the radio settings were changed.
  bool radioChanged,

  /// The step that failed, after which nothing more was tried.
  TeamApplyStep? stoppedAt,
});

/// Applies the chosen parts of [bundle]: places first, then channels, and
/// radio settings last, since they can cut the link to the mesh. Channels
/// and radio settings need [sync]; places don't. Stops at the first step
/// that fails and says which.
Future<TeamApplyResult> applyTeamBundle(
  TeamBundle bundle, {
  required bool places,
  required bool channels,
  required bool radio,
  required TeamPlaces teamPlaces,
  required MeshStore store,
  MeshSync? sync,
}) async {
  int? placesAdded;
  var added = 0, already = 0, leftOut = 0;
  TeamApplyResult result({bool radioChanged = false, TeamApplyStep? at}) => (
    placesAdded: placesAdded,
    channelsAdded: added,
    channelsAlready: already,
    channelsLeftOut: leftOut,
    radioChanged: radioChanged,
    stoppedAt: at,
  );

  if (places && bundle.hasPlaces) {
    try {
      placesAdded = await teamPlaces.add(
        waypoints: bundle.waypoints ?? const [],
        routes: bundle.routes ?? const [],
      );
    } on Object {
      return result(at: TeamApplyStep.places);
    }
  }

  final wanted = channels ? bundle.channels ?? const <TeamChannel>[] : null;
  if (wanted != null && wanted.isNotEmpty) {
    final key = sync?.radio?.key;
    if (sync == null || key == null) {
      return result(at: TeamApplyStep.channels);
    }
    final have = [for (final c in await store.channels(key)) c.secret];
    var full = false;
    for (final channel in wanted) {
      if (have.any((k) => _same(k, channel.key))) {
        already++;
        continue;
      }
      if (full) {
        leftOut++;
        continue;
      }
      try {
        await sync.addChannel(channel.name, channel.key);
        have.add(channel.key);
        added++;
      } on ChannelsFull {
        full = true;
        leftOut++;
      } on Object {
        return result(at: TeamApplyStep.channels);
      }
    }
  }

  final settings = radio ? bundle.radio : null;
  if (settings == null) return result();
  final now = sync?.radio;
  if (sync == null || now == null) return result(at: TeamApplyStep.radio);
  try {
    await sync.changeRadio([
      SetRadioParams(
        frequencyMhz: settings.frequencyMhz,
        bandwidthKhz: settings.bandwidthKhz,
        spreadingFactor: settings.spreadingFactor,
        codingRate: settings.codingRate,
        // Whether this radio repeats is its own business, not the team's.
        clientRepeat: now.device.clientRepeat,
      ),
      SetTxPower(min(settings.powerDbm, now.self.maxTxPowerDbm)),
    ]);
  } on Object {
    return result(at: TeamApplyStep.radio);
  }
  return result(radioChanged: true);
}
