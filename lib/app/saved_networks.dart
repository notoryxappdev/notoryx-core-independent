/// Networks the person saved, and where networks were heard.
///
/// A network here is a name and the LoRa settings a radio needs to hear it.
/// Channels and keys aren't part of it.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../presets/area_preset.dart';
import 'connection.dart';
import 'cover_mode.dart';

const savedNetworksSetting = 'networks.saved';
const sightingsSetting = 'networks.sightings';

/// How many networks, and how many sightings, are kept.
const maxSavedNetworks = 50;
const maxSightings = 1000;

/// How many of the nodes heard one sighting names.
const maxSightingNodes = 40;

/// How long a network's name may be.
const maxNetworkName = 40;

bool sameSettings(RadioSettings a, RadioSettings b) =>
    (a.frequencyMhz - b.frequencyMhz).abs() < 0.001 &&
    (a.bandwidthKhz - b.bandwidthKhz).abs() < 0.05 &&
    a.spreadingFactor == b.spreadingFactor &&
    a.codingRate == b.codingRate;

/// Whether a radio can be set to [s] at all.
bool validSettings(RadioSettings s) =>
    s.frequencyMhz >= 150 &&
    s.frequencyMhz <= 2500 &&
    s.bandwidthKhz >= 7 &&
    s.bandwidthKhz <= 500 &&
    s.spreadingFactor >= 5 &&
    s.spreadingFactor <= 12 &&
    s.codingRate >= 5 &&
    s.codingRate <= 8;

/// "910.525 MHz · BW 62.5 · SF7 · CR 4/5"
String settingsSummary(RadioSettings s) {
  final bw = s.bandwidthKhz;
  final khz = bw == bw.roundToDouble()
      ? bw.round().toString()
      : bw.toString();
  return '${s.frequencyMhz.toStringAsFixed(3)} MHz · BW $khz · '
      'SF${s.spreadingFactor} · CR 4/${s.codingRate}';
}

Map<String, Object?> settingsJson(RadioSettings s) => {
  'f': s.frequencyMhz,
  'bw': s.bandwidthKhz,
  'sf': s.spreadingFactor,
  'cr': s.codingRate,
};

/// What [settingsJson] wrote, or null when it can't be read.
RadioSettings? settingsFromJson(Object? json) => switch (json) {
  {
    'f': final num f,
    'bw': final num bw,
    'sf': final int sf,
    'cr': final int cr,
  } =>
    (
      frequencyMhz: f.toDouble(),
      bandwidthKhz: bw.toDouble(),
      spreadingFactor: sf,
      codingRate: cr,
    ),
  _ => null,
};

/// A network the person gave a name.
@immutable
final class SavedNetwork {
  const SavedNetwork({required this.name, required this.settings});

  final String name;
  final RadioSettings settings;
}

/// [name] tidied up and cut to [maxNetworkName].
String cleanNetworkName(String name) {
  final tidy = name.trim().replaceAll(RegExp(r'\s+'), ' ');
  final letters = tidy.runes.toList();
  return letters.length <= maxNetworkName
      ? tidy
      : String.fromCharCodes(letters.take(maxNetworkName)).trim();
}

String encodeNetworks(List<SavedNetwork> networks) => jsonEncode([
  for (final n in networks) {'name': n.name, ...settingsJson(n.settings)},
]);

List<SavedNetwork> decodeNetworks(String? raw) {
  if (raw == null) return const [];
  try {
    final list = jsonDecode(raw);
    return [
      if (list is List)
        for (final j in list)
          if (j case {'name': final String name})
            if (settingsFromJson(j) case final s? when validSettings(s))
              SavedNetwork(name: name, settings: s),
    ];
  } on FormatException {
    return const [];
  }
}

/// How saving a network went.
enum NetworkSaved {
  added,

  /// One with the same settings was there and has the new name now.
  renamed,

  /// Settings no radio takes, or no name.
  invalid,

  /// [maxSavedNetworks] are saved.
  full,
}

/// Saves [name] for [settings]. The same settings are the same network, so
/// saving those again only changes the name.
Future<NetworkSaved> saveNetwork(
  MeshStore store,
  String name,
  RadioSettings settings,
) async {
  final clean = cleanNetworkName(name);
  if (clean.isEmpty || !validSettings(settings)) return NetworkSaved.invalid;
  var result = NetworkSaved.added;
  await store.changeSetting(savedNetworksSetting, (raw) {
    final networks = [...decodeNetworks(raw)];
    final entry = SavedNetwork(name: clean, settings: settings);
    final at = networks.indexWhere((n) => sameSettings(n.settings, settings));
    if (at >= 0) {
      networks[at] = entry;
      result = NetworkSaved.renamed;
    } else if (networks.length >= maxSavedNetworks) {
      result = NetworkSaved.full;
      return raw;
    } else {
      networks.add(entry);
    }
    return encodeNetworks(networks);
  });
  return result;
}

Future<void> removeNetwork(MeshStore store, RadioSettings settings) =>
    store.changeSetting(savedNetworksSetting, (raw) {
      final left = [
        for (final n in decodeNetworks(raw))
          if (!sameSettings(n.settings, settings)) n,
      ];
      return left.isEmpty ? null : encodeNetworks(left);
    });

final savedNetworksProvider = StreamProvider<List<SavedNetwork>>(
  (ref) => uncovered(
    ref,
    const [],
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(savedNetworksSetting)
        .map((s) => decodeNetworks(s[''])),
  ),
);

/// One time a network was heard during a scan.
@immutable
final class NetworkSighting {
  const NetworkSighting({
    required this.name,
    required this.settings,
    required this.at,
    required this.packets,
    this.bestSnr,
    this.bestRssi,
    this.latitude,
    this.longitude,
    this.nodes = const [],
  });

  final String name;
  final RadioSettings settings;
  final DateTime at;

  /// How many packets came in.
  final int packets;
  final double? bestSnr;
  final int? bestRssi;

  /// Where the phone was, when known.
  final double? latitude;
  final double? longitude;

  /// Who was heard, by name or by the start of their key.
  final List<String> nodes;

  Map<String, Object?> _json() => {
    'name': name,
    ...settingsJson(settings),
    'at': at.millisecondsSinceEpoch,
    'packets': packets,
    'snr': ?bestSnr,
    'rssi': ?bestRssi,
    'lat': ?latitude,
    'lon': ?longitude,
    if (nodes.isNotEmpty) 'nodes': nodes,
  };

  static NetworkSighting? _decode(Object? j) {
    final settings = settingsFromJson(j);
    if (settings == null || j is! Map) return null;
    final (name, at, packets) = (j['name'], j['at'], j['packets']);
    if (name is! String || at is! int || packets is! int) return null;
    double? number(Object? v) => v is num ? v.toDouble() : null;
    return NetworkSighting(
      name: name,
      settings: settings,
      at: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
      packets: packets,
      bestSnr: number(j['snr']),
      bestRssi: number(j['rssi'])?.round(),
      latitude: number(j['lat']),
      longitude: number(j['lon']),
      nodes: [
        if (j['nodes'] case final List<Object?> nodes)
          ...nodes.whereType<String>(),
      ],
    );
  }
}

List<NetworkSighting> decodeSightings(String? raw) {
  if (raw == null) return const [];
  try {
    final list = jsonDecode(raw);
    return [
      if (list is List)
        for (final j in list) ?NetworkSighting._decode(j),
    ];
  } on FormatException {
    return const [];
  }
}

/// Adds [s], dropping the oldest over [maxSightings].
Future<void> addSighting(MeshStore store, NetworkSighting s) =>
    store.changeSetting(sightingsSetting, (raw) {
      final all = [...decodeSightings(raw), s];
      final kept = all.length > maxSightings
          ? all.sublist(all.length - maxSightings)
          : all;
      return jsonEncode([for (final k in kept) k._json()]);
    });

Future<void> clearSightings(MeshStore store) =>
    store.removeSetting(sightingsSetting);

/// Every sighting, the newest first.
final sightingsProvider = StreamProvider<List<NetworkSighting>>(
  (ref) => uncovered(
    ref,
    const [],
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(sightingsSetting)
        .map((s) => decodeSightings(s['']).reversed.toList()),
  ),
);

/// [text] as one CSV field. A spreadsheet would run something that starts
/// like a formula, so that gets an apostrophe in front.
String csvField(String text) {
  final safe = RegExp(r'^[=+\-@\t\r]').hasMatch(text) ? "'$text" : text;
  return RegExp('[",;\r\n]').hasMatch(safe)
      ? '"${safe.replaceAll('"', '""')}"'
      : safe;
}

/// [text] for use inside XML, without characters XML can't hold.
String xmlText(String text) =>
    const HtmlEscape(HtmlEscapeMode.attribute).convert(
      text.replaceAll(RegExp('[\u0000-\u0008\u000B\u000C\u000E-\u001F]'), ''),
    );

/// [sightings] as a CSV file, the oldest first, with times in UTC.
String sightingsCsv(List<NetworkSighting> sightings) {
  final out = StringBuffer(
    'time_utc,network,frequency_mhz,bandwidth_khz,sf,cr,latitude,longitude,'
    'packets,best_snr_db,best_rssi_dbm,nodes\r\n',
  );
  for (final s in _oldestFirst(sightings)) {
    out
      ..write(
        [
          s.at.toUtc().toIso8601String(),
          csvField(s.name),
          s.settings.frequencyMhz,
          s.settings.bandwidthKhz,
          s.settings.spreadingFactor,
          s.settings.codingRate,
          s.latitude ?? '',
          s.longitude ?? '',
          s.packets,
          s.bestSnr ?? '',
          s.bestRssi ?? '',
          csvField(s.nodes.map((n) => n.replaceAll(';', ',')).join(';')),
        ].join(','),
      )
      ..write('\r\n');
  }
  return out.toString();
}

/// The [sightings] with a place as GPX waypoints, the oldest first.
String sightingsGpx(List<NetworkSighting> sightings) {
  final out = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln(
      '<gpx version="1.1" creator="NOTORYX Independent" '
      'xmlns="http://www.topografix.com/GPX/1/1">',
    );
  for (final s in _oldestFirst(sightings)) {
    if (s.latitude == null || s.longitude == null) continue;
    final about = [
      settingsSummary(s.settings),
      '${s.packets} packets',
      if (s.bestSnr case final snr?) 'SNR $snr dB',
      if (s.bestRssi case final rssi?) 'RSSI $rssi dBm',
      if (s.nodes.isNotEmpty) s.nodes.join(', '),
    ].join(' · ');
    out
      ..writeln('  <wpt lat="${s.latitude}" lon="${s.longitude}">')
      ..writeln('    <time>${s.at.toUtc().toIso8601String()}</time>')
      ..writeln('    <name>${xmlText(s.name)}</name>')
      ..writeln('    <desc>${xmlText(about)}</desc>')
      ..writeln('  </wpt>');
  }
  out.writeln('</gpx>');
  return out.toString();
}

List<NetworkSighting> _oldestFirst(List<NetworkSighting> sightings) =>
    [...sightings]..sort((a, b) => a.at.compareTo(b.at));
