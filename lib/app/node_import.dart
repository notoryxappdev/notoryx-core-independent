/// Reading nodes from a file or the clipboard into the list of nodes heard
/// nearby. Nothing is written to the radio and nothing is sent.
library;

import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'language.dart';
import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'csv.dart';
import 'mesh_links.dart';
import 'mini_xml.dart';
import 'path_walk.dart' show usablePosition;

/// The largest file or pasted text that's read: 4 MB.
const maxNodeImportBytes = 4 * 1024 * 1024;

/// The most nodes read from one file. The rest are left out, and counted.
const maxNodeImportRows = 5000;

/// The most nodes the list of nodes heard nearby holds after an import.
const maxHeardNodes = 5000;

/// The longest name kept.
const _maxName = 64;

/// Text shorter than this is read where it is; longer text is read on
/// another isolate, because checking signatures takes a while.
const _readHereBelow = 16 * 1024;

/// What the signature on a node's own advert says.
enum NodeProof {
  /// The node signed it.
  signed,

  /// There was no advert with it, so nothing to check.
  missing,

  /// There was one, but the signature is wrong.
  wrong,
}

/// A node as a file gives it. What the file doesn't say is null.
typedef ImportedNode = ({
  String publicKey,
  String? name,

  /// Null when the file doesn't say, or says something unknown.
  NodeType? type,
  double? latitude,
  double? longitude,
  DateTime? lastSeen,
  NodeProof proof,
});

/// Why nothing could be read.
enum NodeImportProblem { tooBig, unknownFormat, broken, nothingFound }

/// What reading gave: [NodesRead] or [NodesNotRead].
sealed class NodeImportResult {
  const NodeImportResult();
}

final class NodesRead extends NodeImportResult {
  const NodesRead({
    required this.nodes,
    required this.unreadable,
    required this.leftOut,
  });

  /// Each node once.
  final List<ImportedNode> nodes;

  /// Rows without a usable key.
  final int unreadable;

  /// Rows past [maxNodeImportRows].
  final int leftOut;
}

final class NodesNotRead extends NodeImportResult {
  const NodesNotRead(this.problem);

  final NodeImportProblem problem;
}

/// Reads nodes from a file's [bytes].
Future<NodeImportResult> readNodeBytes(Uint8List bytes, {DateTime? now}) {
  if (bytes.length > maxNodeImportBytes) {
    return Future.value(const NodesNotRead(NodeImportProblem.tooBig));
  }
  return readNodesAway(utf8.decode(bytes, allowMalformed: true), now: now);
}

/// [readNodes] without holding up the screen when [text] is long.
Future<NodeImportResult> readNodesAway(String text, {DateTime? now}) {
  final time = now ?? DateTime.now();
  return text.length < _readHereBelow
      ? Future.value(readNodes(text, now: time))
      : Isolate.run(() => readNodes(text, now: time));
}

/// Reads JSON, CSV with a header, this app's own contact files, or text with
/// `meshcore://` links and bare keys in it. Never throws.
NodeImportResult readNodes(String text, {required DateTime now}) {
  if (text.length > maxNodeImportBytes) {
    return const NodesNotRead(NodeImportProblem.tooBig);
  }
  final clean = text.startsWith('\uFEFF') ? text.substring(1) : text;
  final body = clean.trim();
  if (body.isEmpty) {
    return const NodesNotRead(NodeImportProblem.nothingFound);
  }
  final found = _Found(now);
  try {
    if (body.startsWith('{') || body.startsWith('[')) {
      final Object? json;
      try {
        json = jsonDecode(body);
      } on FormatException {
        return const NodesNotRead(NodeImportProblem.broken);
      }
      final rows = _jsonRows(json);
      if (rows == null) {
        return const NodesNotRead(NodeImportProblem.unknownFormat);
      }
      for (final row in rows) {
        found.row(() => _fromJson(row, now));
      }
    } else if (body.startsWith('<')) {
      final document = parseXml(body);
      if (document.children.firstOrNull?.name != 'gpx') {
        return const NodesNotRead(NodeImportProblem.unknownFormat);
      }
      for (final point in document.descendants) {
        if (point.name == 'wpt') found.row(() => _fromWaypoint(point, now));
      }
    } else if (!_readCsv(body, found, now)) {
      for (final match in _linkOrKey.allMatches(body)) {
        found.row(() => _fromLink(match[0]!, now));
      }
    }
    // Whatever goes wrong inside, the person gets a plain answer.
  } on Object {
    return const NodesNotRead(NodeImportProblem.broken);
  }
  if (found.nodes.isEmpty) {
    return const NodesNotRead(NodeImportProblem.nothingFound);
  }
  return NodesRead(
    nodes: found.nodes.values.toList(),
    unreadable: found.unreadable,
    leftOut: found.leftOut,
  );
}

final _linkOrKey = RegExp(
  r'meshcore://[^\s"<>]+|(?<![0-9a-fA-F])[0-9a-fA-F]{64}(?![0-9a-fA-F])',
);

final class _Found {
  _Found(this.now);

  final DateTime now;
  final nodes = <String, ImportedNode>{};
  var _rows = 0;
  var unreadable = 0;
  var leftOut = 0;

  void row(ImportedNode? Function() read) {
    if (_rows >= maxNodeImportRows) {
      leftOut++;
      return;
    }
    _rows++;
    final node = read();
    if (node == null) {
      unreadable++;
      return;
    }
    final old = nodes[node.publicKey];
    nodes[node.publicKey] = old == null ? node : _combine(old, node);
  }
}

/// The same node twice in one file: the signed one wins, then the newer,
/// and the other fills its gaps. The node didn't sign what an unsigned one
/// fills in, so then the whole no longer counts as signed.
ImportedNode _combine(ImportedNode a, ImportedNode b) {
  final bool second;
  if ((a.proof == NodeProof.signed) != (b.proof == NodeProof.signed)) {
    second = b.proof == NodeProof.signed;
  } else {
    second = (b.lastSeen ?? DateTime(0)).isAfter(a.lastSeen ?? DateTime(0));
  }
  final (best, other) = second ? (b, a) : (a, b);
  final filled =
      (best.name == null && other.name != null) ||
      (best.type == null && other.type != null) ||
      (best.latitude == null && other.latitude != null) ||
      (best.lastSeen == null && other.lastSeen != null);
  return (
    publicKey: best.publicKey,
    name: best.name ?? other.name,
    type: best.type ?? other.type,
    latitude: best.latitude ?? other.latitude,
    longitude: best.latitude == null ? other.longitude : best.longitude,
    lastSeen: best.lastSeen ?? other.lastSeen,
    proof: filled && best.proof == NodeProof.signed
        ? switch (other.proof) {
            NodeProof.signed => NodeProof.signed,
            _ => NodeProof.missing,
          }
        : best.proof,
  );
}

// Fields

/// Column and property names, lower case with everything but letters gone.
const _keyNames = ['publickey', 'pubkey', 'key'];
const _nameNames = ['name', 'advname', 'nodename'];
const _typeNames = ['type', 'nodetype', 'advtype', 'role'];
const _latNames = ['latitude', 'lat', 'advlat'];
const _lonNames = ['longitude', 'lon', 'lng', 'long', 'advlon'];
const _seenNames = [
  'lastseen',
  'lastadvert',
  'lastheard',
  'lastseenat',
  'timestamp',
];
const _linkNames = ['link', 'advert', 'card', 'url'];

String _plainName(String name) =>
    name.toLowerCase().replaceAll(RegExp('[^a-z]'), '');

Object? _field(Map<String, Object?> row, List<String> names) {
  for (final name in names) {
    final value = row[name];
    if (value != null && '$value'.trim().isNotEmpty) return value;
  }
  return null;
}

final _hexKey = RegExp(r'^[0-9a-fA-F]{64}$');

/// A 32 byte key written in hex or base64, as hex, or null.
String? readNodeKey(Object? value) {
  if (value is! String) return null;
  final text = value.trim();
  if (_hexKey.hasMatch(text)) return text.toLowerCase();
  // 32 bytes take 43 letters, and an = that some leave out.
  if (text.length != 43 && text.length != 44) return null;
  try {
    final bytes = base64.decode(
      base64.normalize(text.replaceAll('-', '+').replaceAll('_', '/')),
    );
    return bytes.length == 32 ? toHex(bytes) : null;
  } on FormatException {
    return null;
  }
}

NodeType? _type(Object? value) {
  final number = value is num ? value.toInt() : int.tryParse('$value'.trim());
  if (number != null) {
    return number >= 1 && number <= 4 ? NodeType.fromByte(number) : null;
  }
  return switch (_plainName('$value')) {
    'chat' || 'companion' || 'client' || 'person' || 'user' => NodeType.chat,
    'repeater' || 'relay' => NodeType.repeater,
    'room' || 'roomserver' => NodeType.room,
    'sensor' => NodeType.sensor,
    _ => null,
  };
}

double? _number(Object? value) => switch (value) {
  final num n => n.toDouble(),
  final String s => double.tryParse(s.trim().replaceAll(',', '.')),
  _ => null,
};

/// A time in seconds, milliseconds or ISO form. Null for none, one more
/// than a day ahead, or nonsense. One a little ahead counts as [now].
DateTime? readNodeTime(Object? value, DateTime now) {
  if (value == null) return null;
  final number = value is num ? value : num.tryParse('$value'.trim());
  final DateTime? time;
  if (number != null) {
    if (!number.isFinite || number <= 0 || number > 8e15) return null;
    time = DateTime.fromMillisecondsSinceEpoch(
      (number < 1e11 ? number * 1000 : number).round(),
    );
  } else {
    time = DateTime.tryParse('$value'.trim());
  }
  if (time == null || time.year < 2015) return null;
  if (time.isAfter(now.add(const Duration(days: 1)))) return null;
  return time.isAfter(now) ? now : time;
}

String? _name(Object? value) {
  if (value == null) return null;
  final text = '$value'.replaceAll(RegExp(r'[\x00-\x1F\x7F]+'), ' ').trim();
  if (text.isEmpty) return null;
  return String.fromCharCodes(text.runes.take(_maxName));
}

ImportedNode? _fromFields(Map<String, Object?> row, DateTime now) {
  final linked = switch (_field(row, _linkNames)) {
    final String link => _fromLink(link, now),
    _ => null,
  };
  final key = readNodeKey(_field(row, _keyNames)) ?? linked?.publicKey;
  if (key == null) return null;
  final at = usablePosition(
    _number(_field(row, _latNames)),
    _number(_field(row, _lonNames)),
  );
  final ImportedNode node = (
    publicKey: key,
    name: _name(_field(row, _nameNames)),
    type: _type(_field(row, _typeNames)),
    latitude: at?.latitude,
    longitude: at?.longitude,
    lastSeen: readNodeTime(_field(row, _seenNames), now),
    proof: NodeProof.missing,
  );
  // A card for some other node proves nothing about this one.
  if (linked == null || linked.publicKey != key) return node;
  if (linked.proof == NodeProof.signed) return _combine(linked, node);
  final both = _combine(node, linked);
  return linked.proof == NodeProof.wrong
      ? (
          publicKey: both.publicKey,
          name: both.name,
          type: both.type,
          latitude: both.latitude,
          longitude: both.longitude,
          lastSeen: both.lastSeen,
          proof: NodeProof.wrong,
        )
      : both;
}

// JSON

List<Object?>? _jsonRows(Object? json) => switch (json) {
  final List<Object?> list => list,
  {'nodes': final List<Object?> list} => list,
  {'contacts': final List<Object?> list} => list,
  {'discovered': final List<Object?> list} => list,
  {'data': final List<Object?> list} => list,
  _ => null,
};

ImportedNode? _fromJson(Object? row, DateTime now) => switch (row) {
  final String text => _fromLink(text, now),
  final Map<String, Object?> map => _fromFields({
    for (final MapEntry(:key, :value) in map.entries) _plainName(key): value,
  }, now),
  _ => null,
};

// CSV

/// Reads [text] as CSV if its first line is a header with a key in it.
bool _readCsv(String text, _Found found, DateTime now) {
  final end = text.indexOf(RegExp('[\r\n]'));
  final first = end < 0 ? text : text.substring(0, end);
  final separator = first.contains(';') ? ';' : ',';
  final header = [
    for (final h in csvRows(first, separator).firstOrNull ?? const <String>[])
      _plainName(h),
  ];
  if (!header.any((h) => _keyNames.contains(h) || _linkNames.contains(h))) {
    return false;
  }
  var top = true;
  for (final cells in csvRows(text, separator)) {
    if (top) {
      top = false;
      continue;
    }
    if (cells.every((c) => c.trim().isEmpty)) continue;
    found.row(
      () => _fromFields({
        for (var i = 0; i < math.min(header.length, cells.length); i++)
          header[i]: csvOriginal(cells[i]),
      }, now),
    );
  }
  return true;
}

// GPX, as this app writes it

ImportedNode? _fromWaypoint(XmlNode point, DateTime now) {
  final extra = point.child('extensions');
  return _fromFields({
    'publickey': extra?.childText('publickey'),
    'link': extra?.childText('card'),
    'name': point.childText('name'),
    'type': point.childText('type'),
    'latitude': point.attributes['lat'],
    'longitude': point.attributes['lon'],
    'lastseen': point.childText('time'),
  }, now);
}

// Links

ImportedNode? _fromLink(String text, DateTime now) {
  final MeshLink? link;
  try {
    link = MeshLink.parse(text);
  } on Object {
    return null;
  }
  switch (link) {
    case ContactLink(:final name, :final publicKey, :final type):
      final bare = !text.contains('://');
      return (
        publicKey: publicKey.hex,
        // A bare key comes without a name or a kind.
        name: bare ? null : _name(name),
        type: bare || type == NodeType.unknown || type == NodeType.none
            ? null
            : type,
        latitude: null,
        longitude: null,
        lastSeen: null,
        proof: NodeProof.missing,
      );
    case AdvertLink(:final packet):
      final header = PacketHeader.parse(packet);
      if (header == null || header.payload != PayloadKind.advert) return null;
      final payload = Uint8List.sublistView(
        packet,
        packet.length - header.payloadLength,
      );
      final advert = parseAdvertPayload(payload);
      if (advert == null) return null;
      final at = usablePosition(advert.latitude, advert.longitude);
      return (
        publicKey: advert.publicKey,
        name: _name(advert.name),
        type: _type(advert.type),
        latitude: at?.latitude,
        longitude: at?.longitude,
        lastSeen: readNodeTime(advert.timestamp, now),
        proof: advertSignatureValid(payload)
            ? NodeProof.signed
            : NodeProof.wrong,
      );
    case ChannelLink() || null:
      return null;
  }
}

// Putting them in the list

/// What an import will do.
typedef NodeImportPlan = ({
  /// Rows to write.
  List<DiscoveredData> rows,
  int added,
  int updated,

  /// Already contacts on the radio, or the radio itself.
  int onRadio,

  /// In the list already, with nothing new to say.
  int unchanged,

  /// The ones in [rows] that hold something no signature vouches for.
  List<String> unproven,

  /// Of [unproven], the ones whose signature is wrong.
  int wrong,
});

/// The name shown for a node whose file gives none.
String unnamedNode(String publicKey) =>
    'Node ${publicKey.substring(0, 8).toUpperCase()}';

/// Works out what to do with [nodes]. The ones in [contactKeys] are on the
/// radio already. Nodes in the [known] list only get their gaps filled and
/// a later time, so a file can't rename what the radio really heard.
NodeImportPlan planNodeImport(
  List<ImportedNode> nodes, {
  required String radioKey,
  required Set<String> contactKeys,
  required List<DiscoveredData> known,
}) {
  final before = {for (final d in known) d.publicKey.toLowerCase(): d};
  final rows = <DiscoveredData>[];
  final unproven = <String>[];
  var added = 0, updated = 0, onRadio = 0, unchanged = 0, wrong = 0;
  for (final n in nodes) {
    if (n.publicKey == radioKey.toLowerCase() ||
        contactKeys.contains(n.publicKey)) {
      onRadio++;
      continue;
    }
    final seconds = (n.lastSeen?.millisecondsSinceEpoch ?? 0) ~/ 1000;
    final old = before[n.publicKey];
    if (old == null) {
      added++;
      if (n.proof != NodeProof.signed) unproven.add(n.publicKey);
      if (n.proof == NodeProof.wrong) wrong++;
      rows.add(
        DiscoveredData(
          radioKey: radioKey,
          publicKey: n.publicKey,
          name: n.name ?? unnamedNode(n.publicKey),
          type: (n.type ?? NodeType.none).value,
          latitude: n.latitude,
          longitude: n.longitude,
          lastAdvert: seconds,
          // This phone never heard it, so the file's time has to do.
          heardAt: seconds * 1000,
        ),
      );
      continue;
    }
    final nameless =
        old.name.trim().isEmpty || old.name == unnamedNode(old.publicKey);
    final next = DiscoveredData(
      radioKey: old.radioKey,
      publicKey: old.publicKey,
      name: nameless ? n.name ?? old.name : old.name,
      type: old.type == NodeType.none.value
          ? (n.type ?? NodeType.none).value
          : old.type,
      latitude: old.latitude ?? n.latitude,
      longitude: old.latitude == null ? n.longitude : old.longitude,
      lastAdvert: math.max(old.lastAdvert, seconds),
      heardAt: old.heardAt,
    );
    if (next == old) {
      unchanged++;
    } else {
      updated++;
      // A later time alone says nothing about who it is or where.
      final filled =
          next.name != old.name ||
          next.type != old.type ||
          next.latitude != old.latitude;
      if (filled && n.proof != NodeProof.signed) {
        unproven.add(next.publicKey);
        if (n.proof == NodeProof.wrong) wrong++;
      }
      rows.add(next);
    }
  }
  return (
    rows: rows,
    added: added,
    updated: updated,
    onRadio: onRadio,
    unchanged: unchanged,
    unproven: unproven,
    wrong: wrong,
  );
}

const _unproven = 'unproven_nodes:';

/// Nodes holding something from a file that no signature vouches for: the
/// first 16 digits of the key,
/// and the time the list held then. Once the radio hears one itself, that
/// time changes and the mark no longer counts.
Map<String, int> _decodeUnproven(String? raw) {
  if (raw == null) return const {};
  try {
    if (jsonDecode(raw) case final Map<String, Object?> json) {
      return {
        for (final MapEntry(:key, :value) in json.entries)
          if (value is int) key: value,
      };
    }
  } on FormatException {
    // Unreadable: nothing is marked.
  }
  return const {};
}

String _short(String key) => key.substring(0, math.min(16, key.length));

final _unprovenMarksProvider = StreamProvider.family<Map<String, int>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const {},
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix('$_unproven$radioKey')
        .map((s) => _decodeUnproven(s[''])),
  ),
);

/// Whether a node in the list came from a file without a valid signature,
/// and the radio hasn't heard it since.
final unprovenNodeProvider =
    Provider.family<bool Function(DiscoveredData node), String>((
      ref,
      radioKey,
    ) {
      final marks =
          ref.watch(_unprovenMarksProvider(radioKey)).value ?? const {};
      return (node) => marks[_short(node.publicKey)] == node.heardAt;
    });

/// The full keys of the nodes in the list that [unprovenNodeProvider] marks.
final unprovenKeysProvider = Provider.family<Set<String>, String>((
  ref,
  radioKey,
) {
  final unproven = ref.watch(unprovenNodeProvider(radioKey));
  return {
    for (final d in ref.watch(discoveredProvider(radioKey)).value ?? const [])
      if (unproven(d)) d.publicKey,
  };
});

/// Writes [nodes] into the list of nodes heard nearby, and says what it did.
///
/// What to do is worked out again here, from the list as it is now: the
/// radio may have heard some of them since the person was shown a plan, and
/// what it heard must not be written over.
Future<NodeImportPlan> applyNodeImport(
  MeshStore store,
  String radioKey,
  List<ImportedNode> nodes,
) => store.inOneStep(() async {
  final plan = planNodeImport(
    nodes,
    radioKey: radioKey,
    contactKeys: {
      for (final c in await store.contacts(radioKey)) c.publicKey.toLowerCase(),
    },
    known: await store.discoveredNow(radioKey),
  );
  final doubtful = plan.unproven.toSet();
  await store.mergeDiscovered(radioKey, plan.rows, keep: maxHeardNodes);
  final listed = await store.discoveredNow(radioKey);
  await store.changeSetting('$_unproven$radioKey', (raw) {
    final before = _decodeUnproven(raw);
    // Exactly the ones still in the list, however old the mark is.
    final marks = {
      for (final d in listed)
        if (doubtful.contains(d.publicKey) ||
            before[_short(d.publicKey)] == d.heardAt)
          _short(d.publicKey): d.heardAt,
    };
    return marks.isEmpty ? null : jsonEncode(marks);
  });
  return plan;
});

/// Asks for a file to read nodes from and gives its bytes, or null if the
/// person backed out. One that is too big comes back as one byte too many,
/// unread. Tests replace this.
final nodeFilePickerProvider = Provider<Future<Uint8List?> Function()>(
  (ref) => () async {
    final file = await FilePicker.pickFile(
      dialogTitle: ref.read(appL10nProvider).pdevChooseFile,
    );
    if (file == null) return null;
    if ((await file.length() ?? 0) > maxNodeImportBytes) {
      return Uint8List(maxNodeImportBytes + 1);
    }
    return file.readAsBytes();
  },
);
