/// The region that questions to one repeater or room go out in when they
/// flood. Kept on this phone, for each radio and node. People never have
/// one: a direct message to a person goes through the whole mesh.
library;

import 'dart:convert';

import '../data/mesh_store.dart';
import 'region_tag.dart';

/// Start of the settings with each radio's choices.
const nodeRegionPrefix = 'node_region:';

/// The most repeaters and rooms a region is kept for, on each radio.
const maxNodeRegions = 1000;

/// Reads the stored choices: the region by public key in lower case hex.
Map<String, String> decodeNodeRegions(String? raw) {
  if (raw == null) return const {};
  Object? json;
  try {
    json = jsonDecode(raw);
  } on FormatException {
    return const {};
  }
  return {
    if (json is Map<String, Object?>)
      for (final MapEntry(:key, :value) in json.entries)
        if (value is String && myRegionNameProblem(value) == null)
          key: cleanMyRegionName(value),
  };
}

String? _encode(Map<String, String> all) =>
    all.isEmpty ? null : jsonEncode(all);

/// The region chosen for [node] on [radioKey], or null for the radio's own
/// setting.
Future<String?> nodeRegion(
  MeshStore store,
  String radioKey,
  String node,
) async => decodeNodeRegions(
  await store.setting('$nodeRegionPrefix$radioKey'),
)[node.toLowerCase()];

/// Chooses [region] for [node]; null goes back to the radio's own setting.
Future<void> setNodeRegion(
  MeshStore store,
  String radioKey,
  String node,
  String? region,
) => store.changeSetting('$nodeRegionPrefix$radioKey', (raw) {
  final all = {...decodeNodeRegions(raw)}..remove(node.toLowerCase());
  if (region != null && myRegionNameProblem(region) == null) {
    all[node.toLowerCase()] = cleanMyRegionName(region);
  }
  while (all.length > maxNodeRegions) {
    all.remove(all.keys.first);
  }
  return _encode(all);
});

/// Takes [region] away from every repeater and room that used it, on every
/// radio.
Future<void> dropNodeRegion(MeshStore store, String region) async {
  final clean = cleanMyRegionName(region);
  final radios = await store.watchSettingsWithPrefix(nodeRegionPrefix).first;
  for (final radio in radios.keys) {
    await store.changeSetting(
      '$nodeRegionPrefix$radio',
      (raw) => _encode(
        {...decodeNodeRegions(raw)}..removeWhere((_, r) => r == clean),
      ),
    );
  }
}

/// How many repeaters and rooms, over all radios, use [region].
Future<int> nodesUsingRegion(MeshStore store, String region) async {
  final clean = cleanMyRegionName(region);
  final radios = await store.watchSettingsWithPrefix(nodeRegionPrefix).first;
  return radios.values
      .expand((raw) => decodeNodeRegions(raw).values)
      .where((r) => r == clean)
      .length;
}
