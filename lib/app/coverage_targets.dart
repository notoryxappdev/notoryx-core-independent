/// Other coverage maps the person sends readings to, besides the project's
/// own: where each is, which of two formats it takes, and how private the
/// readings are. Also where the secrets for uploads are kept.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:latlong2/latlong.dart';

import 'coverage_share.dart';

// Secrets

/// Where the coverage signing key and the keys of other maps are kept.
/// Tests replace this through [coverageVaultProvider].
abstract interface class CoverageVault {
  Future<String?> read(String name);

  Future<void> write(String name, String value);

  Future<void> delete(String name);
}

/// The platform's secure storage.
final class SecureCoverageVault implements CoverageVault {
  const SecureCoverageVault();

  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read(String name) => _storage.read(key: name);

  @override
  Future<void> write(String name, String value) =>
      _storage.write(key: name, value: value);

  @override
  Future<void> delete(String name) => _storage.delete(key: name);
}

final coverageVaultProvider = Provider<CoverageVault>(
  (ref) => const SecureCoverageVault(),
);

/// The name of the signing key's seed in the vault.
const coverageSeedName = 'notoryx_coverage_seed_v1';

/// The name of the API key for the map with this [id].
String coverageApiKeyName(String id) => 'notoryx_coverage_api_v1_$id';

// Other maps

/// The most other maps kept.
const coverageTargetsMax = 10;

/// How a map takes its readings.
enum CoverageTargetFormat {
  /// Hexagons, the same as the project's own map.
  hexagons,

  /// The other common upload format: one point per repeater heard.
  points,
}

/// A map to send readings to. Its API key, if any, is in the vault.
@immutable
final class CoverageTarget {
  const CoverageTarget({
    required this.id,
    required this.name,
    required this.url,
    this.format = CoverageTargetFormat.hexagons,
    this.privacy = CoveragePrivacy.delayed,
    this.enabled = true,
  });

  /// Reads a saved map, or gives null if [j] isn't a usable one.
  static CoverageTarget? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], name = j['name'], url = j['url'];
    if (id is! String || name is! String || url is! String) return null;
    if (coverageTargetUrl(url) == null) return null;
    final format = CoverageTargetFormat.values.asNameMap()[j['format']];
    final privacy = CoveragePrivacy.values.asNameMap()[j['privacy']];
    return CoverageTarget(
      id: id,
      name: name,
      url: url,
      format: format ?? CoverageTargetFormat.hexagons,
      privacy: privacy ?? CoveragePrivacy.delayed,
      // Off when it can't be told what was agreed to.
      enabled: j['enabled'] == true && format != null && privacy != null,
    );
  }

  final String id;
  final String name;
  final String url;
  final CoverageTargetFormat format;
  final CoveragePrivacy privacy;
  final bool enabled;

  CoverageTarget withEnabled(bool on) => CoverageTarget(
    id: id,
    name: name,
    url: url,
    format: format,
    privacy: privacy,
    enabled: on,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'format': format.name,
    'privacy': privacy.name,
    'enabled': enabled,
  };
}

/// [text] as an address readings may be sent to, or null. Only https is
/// taken, so nobody on the way can read or change them.
Uri? coverageTargetUrl(String text) {
  final url = Uri.tryParse(text.trim());
  if (url == null ||
      url.scheme != 'https' ||
      url.host.isEmpty ||
      url.userInfo.isNotEmpty ||
      url.hasFragment) {
    return null;
  }
  return url;
}

/// Whether two addresses are on the same server, so that a key for one may be
/// sent to the other.
bool sameCoverageServer(String a, String b) =>
    Uri.parse(a).origin == Uri.parse(b).origin;

/// How the last upload to one map went.
typedef CoverageTargetStatus = ({
  int waiting,
  DateTime? lastSent,
  String? lastError,
});

/// The body for the other common upload format: one entry for each repeater
/// of each hexagon, at the hexagon's centre. Null when [cells] name no
/// repeater, or none can be placed.
String? pointsUploadBody(
  List<Map<String, Object?>> cells,
  LatLng? Function(String cell) centreOf,
) {
  final data = <Map<String, Object?>>[];
  for (final c in cells) {
    final centre = centreOf(c['cell']! as String);
    if (centre == null) continue;
    final at = DateTime.parse(c['time']! as String);
    for (final r in c['repeaters']! as List<Object?>) {
      final heard = r! as Map<String, Object?>;
      final id = heard['id']! as String;
      final snr = heard['snr']! as num;
      data.add({
        'type': 'RX',
        'lat': centre.latitude,
        'lon': centre.longitude,
        'timestamp': at.millisecondsSinceEpoch ~/ 1000,
        'external_antenna': false,
        'noisefloor': null,
        'power': null,
        'heard_repeats': '${id.toUpperCase()}(${snr.toStringAsFixed(2)})',
      });
    }
  }
  return data.isEmpty ? null : jsonEncode({'data': data});
}

/// Sends what's due from [log] to [target], [coverageCellsPerUpload]
/// hexagons at a time, and marks what was taken. Any 2xx answer counts as
/// taken. Gives how many hexagons were sent; stops at the first failure,
/// which it throws, and as soon as [still] says no, which is asked right
/// before each request.
Future<int> uploadToTarget({
  required CoverageLog log,
  required CoverageTarget target,
  required CoveragePost post,
  required DateTime now,
  required LatLng? Function(String cell) centreOf,
  CoverageKey? key,
  String? apiKey,
  bool Function()? still,
}) async {
  final signer = target.privacy == CoveragePrivacy.anonymous ? null : key;
  final url = Uri.parse(target.url);
  var sent = 0;
  while (still?.call() ?? true) {
    final chunk = uploadCells(
      log.due(now, target.privacy, target: target.id),
      target.privacy,
      key: signer,
      most: coverageCellsPerUpload,
    );
    if (chunk.isEmpty) break;
    final json = [for (final c in chunk) c.json];
    final hexagons = target.format == CoverageTargetFormat.hexagons;
    final body = hexagons
        ? uploadBody(cells: json, created: now, key: signer)
        : pointsUploadBody(json, centreOf);
    if (body != null) {
      final res = await post(url, body, {
        'Content-Type': 'application/json',
        if (apiKey != null && apiKey.isNotEmpty) 'X-API-Key': apiKey,
        if (hexagons && signer != null) ...signedHeaders(body, signer),
      });
      if (res.status < 200 || res.status > 299) {
        throw CoverageServerException(
          res.status,
          res.body.length > 200 ? res.body.substring(0, 200) : res.body,
        );
      }
      sent += chunk.length;
    }
    for (final c in chunk) {
      for (final b in c.from) {
        b.markDone(target.id);
      }
    }
  }
  return sent;
}
