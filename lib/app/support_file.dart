/// The support file: what someone helping needs to know about the app, the
/// radio and the connection, with everything private taken out. It is made
/// on this device and goes nowhere by itself.
library;

import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'about.dart';
import 'connection.dart';
import 'connection_history.dart';
import 'mesh_health.dart';
import 'packet_log.dart';
import 'radio_features.dart';
import 'safety.dart' show safetyClockProvider;
import 'support_redact.dart';

/// Lets the person choose where the file goes. False when they changed
/// their mind; throws when it couldn't be written. Tests replace this.
final supportFileSaverProvider =
    Provider<Future<bool> Function(String fileName, String text)>(
      (ref) => (fileName, text) async {
        final bytes = Uint8List.fromList(utf8.encode(text));
        return await FilePicker.saveFile(fileName: fileName, bytes: bytes) !=
            null;
      },
    );

/// Names a node, a person, a channel or a place can be stored under.
final _nameKey = RegExp(
  r'(name|label|title|callsign|nick|alias|owner|channel)s?$',
  caseSensitive: false,
);

/// Where a server is, or who signs in to it.
final _secretKey = RegExp(
  r'(host|server|url|address|user|username|password|topic|token|secret|pin)$',
  caseSensitive: false,
);

/// Every name and private word this app has stored, for all radios. They
/// are read from the store itself, so that they are complete.
Future<({Set<String> names, Set<String> secrets})> privateWords(
  MeshDatabase db,
) async {
  final names = <String>{
    for (final r in await db.select(db.radios).get()) r.name,
    for (final c in await db.select(db.contacts).get()) c.name,
    for (final d in await db.select(db.discovered).get()) d.name,
    for (final c in await db.select(db.channels).get()) c.name,
    for (final n in await db.select(db.journalNodes).get()) n.name,
    for (final t in await db.select(db.tracks).get()) t.name,
  };
  final secrets = <String>{};
  void look(String key, Object? value) {
    switch (value) {
      case final String s when s.length <= 200:
        if (_secretKey.hasMatch(key)) {
          secrets.add(s);
        } else if (_nameKey.hasMatch(key)) {
          names.add(s);
        }
      case final List<Object?> list:
        for (final v in list) {
          look(key, v);
        }
      case final Map<Object?, Object?> map:
        map.forEach((k, v) => look('$k', v));
      default:
    }
  }

  for (final row in await db.select(db.settings).get()) {
    if (row.key == 'connection_log' || row.key == 'area_presets_cache') {
      continue;
    }
    try {
      look(row.key, jsonDecode(row.value));
    } on FormatException {
      look(row.key, row.value);
    }
  }
  return (names: names, secrets: secrets);
}

/// Cleans [log], whose lines begin with their time. Only names that are in
/// it are looked for, which keeps this quick with thousands of nodes.
List<String> cleanLog(
  List<String> log, {
  Iterable<String> names = const [],
  Iterable<String> secrets = const [],
}) {
  String flat(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final all = flat(log.join('\n'));
  final redactor = SupportRedactor(
    names: names.where((n) => all.contains(flat(n.trim()))),
    secrets: secrets.where((s) => all.contains(flat(s.trim()))),
  );
  final time = RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d  ');
  return [
    for (final line in log)
      if (time.stringMatch(line) case final at?)
        '$at${redactor.clean(line.substring(at.length))}'
      else
        redactor.clean(line),
  ];
}

/// The text of the support file. It is in English, for whoever helps.
final supportFileProvider = FutureProvider.autoDispose<String>((ref) async {
  // Read once, so the text doesn't change while someone is reading it.
  final now = ref.read(safetyClockProvider)();
  final connection = ref.read(connectionProvider);
  final health = ref.read(meshHealthProvider);
  final packets = ref.read(packetLogProvider).length;
  final db = ref.read(databaseProvider);
  final key = ref.read(radioKeyProvider);
  final platform = ref.read(platformDescriptionProvider);
  final log = ref.read(connectionLogProvider);

  final app = await ref.read(appVersionProvider.future);
  final features = connection is Connected
      ? await askRadioFeatures(connection.sync)
      : null;
  final battery = connection is Connected
      ? await _batteryOf(connection.sync)
      : null;
  await log.load();
  final private = await privateWords(db);
  Future<int> count(Future<List<Object>> rows) async => (await rows).length;
  final contacts = key == null
      ? 0
      : await count(
          (db.select(db.contacts)..where((c) => c.radioKey.equals(key))).get(),
        );
  final nodes = key == null
      ? 0
      : await count(
          (db.select(
            db.journalNodes,
          )..where((n) => n.radioKey.equals(key))).get(),
        );
  final channels = key == null
      ? 0
      : await count(
          (db.select(db.channels)..where((c) => c.radioKey.equals(key))).get(),
        );

  String two(int n) => '$n'.padLeft(2, '0');
  String stamp(DateTime t) =>
      '${t.year}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  final events = connectionHistory(log.entries);
  final lines = <String>[
    'NOTORYX Independent support file',
    'Made: ${stamp(now.toLocal())}',
    'Names, keys, places, addresses, passwords and message text are hidden '
        'as well as the app can. Read it before you share it.',
    '',
    'APP',
    reportDetails(app: app, platform: platform, connection: connection),
    'Connection: ${switch (connection) {
      Connected() => 'connected',
      Connecting() => 'connecting',
      Reconnecting(:final attempt) => 'getting the radio back, try ${attempt + 1}',
      ViewingSaved() => 'looking at saved chats',
      Disconnected() => 'not connected',
    }}',
    '',
    'MESH HEALTH',
    if (health == null)
      'Not known: no radio connected'
    else ...[
      'Score: ${health.score} of 100 (${health.level.name})',
      'Weakest part: ${health.weakest?.name ?? 'none'}',
      'Repeaters heard in a day: ${health.inputs.repeatersHeard}',
      'Messages delivered in a day: ${health.inputs.delivered}',
      'Messages failed in a day: ${health.inputs.failed}',
    ],
    '',
    'COUNTS',
    'Contacts: $contacts',
    'Channels: $channels',
    'Nodes ever heard: $nodes',
    'Packets heard since the app started: $packets',
    '',
    'RADIO',
    if (connection is Connected)
      ..._radioFacts(connection.radio, battery)
    else
      'Not connected',
    '',
    'RADIO FEATURES',
    if (features == null)
      'Not known: no radio connected'
    else
      for (final MapEntry(key: feature, value: support) in features.entries)
        '${_featureName(feature)}: ${switch (support) {
          FeatureSupport.supported => 'supported',
          FeatureSupport.unsupported => 'not supported',
          FeatureSupport.unknown => 'not known, the radio gave no answer',
        }}',
    '',
    'CONNECTION HISTORY',
    if (events.isEmpty) 'Nothing yet',
    for (final e
        in events.length > 30 ? events.sublist(events.length - 30) : events)
      '${stamp(e.at)}  ${e.change.name}${switch (e.cause) {
        LinkCause.person => ' (asked for)',
        LinkCause.dropped => ' (the link was lost)',
        LinkCause.automatic => ' (by itself)',
        LinkCause.failed => ' (it did not work)',
        LinkCause.unknown => '',
      }}',
    '',
    'CONNECTION LOG',
    ...cleanLog(log.entries, names: private.names, secrets: private.secrets),
  ];
  return '${lines.join('\n')}\n';
});

Future<BatteryAndStorage?> _batteryOf(MeshSync sync) async {
  try {
    return await sync.batteryAndStorage();
  } on RadioRequestException {
    return null;
  }
}

String _featureName(RadioFeature f) => switch (f) {
  RadioFeature.stats => 'Radio figures',
  RadioFeature.autoAdd => 'Choosing which nodes to add',
  RadioFeature.repeat => 'Repeating for others',
  RadioFeature.pathIdSize => 'Path ID size',
  RadioFeature.gps => 'GPS',
  RadioFeature.commandLine => 'Command line',
  RadioFeature.areaMessages => 'Area messages',
  RadioFeature.hopping => 'Frequency hopping',
};

/// The radio's settings. Its place is only said to be set or not.
List<String> _radioFacts(ConnectedRadio radio, BatteryAndStorage? battery) {
  final self = radio.self;
  final device = radio.device;
  return [
    'Built: ${device.buildDate ?? 'not known'}',
    'Frequency: ${self.frequencyMhz.toStringAsFixed(3)} MHz',
    'Bandwidth: ${self.bandwidthKhz} kHz',
    'Spreading factor: ${self.spreadingFactor}',
    'Coding rate: 4/${self.codingRate}',
    'Transmit power: ${self.txPowerDbm} dBm',
    'Position: ${self.latitude == null ? 'not set' : 'set'}',
    'Room for contacts: ${device.maxContacts ?? 'not known'}',
    'Room for channels: ${device.maxChannels ?? 'not known'}',
    if (battery != null) 'Battery: ${battery.millivolts} mV',
  ];
}
