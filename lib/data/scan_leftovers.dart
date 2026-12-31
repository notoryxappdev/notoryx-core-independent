/// What a network scan still has to put back on a radio.
///
/// It is kept as JSON in the settings table, by radio: the LoRa settings
/// under `f`, `bw`, `sf`, `cr` and `repeats`, and how contacts were added
/// under `manual`, `flags` and `hops`. Each part goes when it is back, or
/// when the person chooses something else, which counts more than what was
/// there before.
library;

import 'dart:convert';

import '../radio/radio.dart';
import 'mesh_store.dart';

/// Where an older version kept what to put back, for whichever radio.
const oldScanRestoreSetting = 'scan_restore';

/// What to put back on radio [radioKey] if a scan was cut short, as JSON.
String scanRestoreSetting(String radioKey) => 'scan_restore:$radioKey';

const _loraParts = ['f', 'bw', 'sf', 'cr', 'repeats'];

Map<String, Object?>? _parts(String? raw) {
  if (raw == null) return null;
  try {
    final j = jsonDecode(raw);
    return j is Map<String, Object?> ? j : null;
  } on FormatException {
    return null;
  }
}

/// Whether a radio with [raw] left to put back can be on another network.
bool leavesRadioAway(String? raw) => _parts(raw)?.containsKey('f') ?? false;

String? _without(String? raw, List<String> parts) {
  final left = _parts(raw);
  if (left == null) return null;
  parts.forEach(left.remove);
  return left.isEmpty ? null : jsonEncode(left);
}

/// [raw] without its LoRa settings, or null when nothing else is left.
String? withoutLora(String? raw) => _without(raw, _loraParts);

/// [raw] after the person had the radio take [command], when it added
/// contacts by hand or not as [manualNow] says just before.
String? afterChoice(
  String? raw,
  RadioCommand command, {
  required bool manualNow,
}) => switch (command) {
  SetRadioParams() => withoutLora(raw),
  SetAutoAddConfig() => _without(raw, const ['flags', 'hops']),
  // The rest of these preferences can be changed too, with this one sent
  // along as the scan left it.
  SetOtherParams(:final manualAddContacts)
      when manualAddContacts != manualNow =>
    _without(raw, const ['manual']),
  _ => raw,
};

/// Changes everything left to put back on radio [radioKey] with [change].
Future<void> changeScanLeftovers(
  MeshStore store,
  String radioKey,
  String? Function(String? raw) change,
) async {
  for (final key in [scanRestoreSetting(radioKey), oldScanRestoreSetting]) {
    await store.changeSetting(key, (raw) => raw == null ? null : change(raw));
  }
}

/// Whether radio [radioKey] may still be on another network.
Future<bool> radioMayBeAway(MeshStore store, String radioKey) async =>
    leavesRadioAway(await store.setting(scanRestoreSetting(radioKey))) ||
    leavesRadioAway(await store.setting(oldScanRestoreSetting));
