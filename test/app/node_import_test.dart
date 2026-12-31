import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/contacts_export.dart';
import 'package:notoryx_core/app/csv.dart';
import 'package:notoryx_core/app/mini_xml.dart';
import 'package:notoryx_core/app/node_import.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/mesh_packets.dart';

final now = DateTime.utc(2026, 12, 30, 12);
final seenAt = now.subtract(const Duration(hours: 3));
String key(String start) => start.padRight(64, '0');

List<ImportedNode> nodesIn(String text) =>
    (readNodes(text, now: now) as NodesRead).nodes;

NodeImportProblem problem(String text) =>
    (readNodes(text, now: now) as NodesNotRead).problem;

Contact contact(
  String name,
  String publicKey, {
  NodeType type = NodeType.repeater,
  double? latitude,
  double? longitude,
  int lastAdvert = 0,
}) => Contact(
  radioKey: 'r',
  publicKey: publicKey,
  name: name,
  type: type.value,
  flags: 0,
  outPathLength: pathUnknown,
  outPath: Uint8List(64),
  latitude: latitude,
  longitude: longitude,
  lastAdvert: lastAdvert,
  lastModified: 0,
);

DiscoveredData known(
  String publicKey, {
  String name = 'Barn',
  double? latitude,
  int lastAdvert = 50,
}) => DiscoveredData(
  radioKey: 'r',
  publicKey: publicKey,
  name: name,
  type: 2,
  latitude: latitude,
  longitude: latitude,
  lastAdvert: lastAdvert,
  heardAt: 99,
);

NodeImportPlan plan(
  List<ImportedNode> nodes, {
  List<DiscoveredData> list = const [],
  Set<String> contacts = const {},
}) => planNodeImport(nodes, radioKey: 'r', contactKeys: contacts, known: list);

void main() {
  group('JSON', () {
    test('a list, or an object holding one, with the usual names', () {
      final rows = jsonEncode([
        {
          'public_key': key('a1').toUpperCase(),
          'name': 'Ridge Relay',
          'type': 'Repeater',
          'latitude': 35.5,
          'longitude': '-80.25',
          'last_seen': seenAt.millisecondsSinceEpoch ~/ 1000,
        },
        {
          'pubKey': base64.encode(List.filled(32, 7)),
          'type': 3,
          'lat': 0,
          'lon': 0,
          'lastSeen': seenAt.toIso8601String(),
        },
        {'name': 'no key'},
        7,
      ]);
      for (final text in [rows, '{"nodes": $rows}', '\uFEFF{"data": $rows}']) {
        final read = readNodes(text, now: now) as NodesRead;
        expect(read.unreadable, 2);
        final [a, b] = read.nodes;
        expect(a.publicKey, key('a1'));
        expect((a.name, a.type), ('Ridge Relay', NodeType.repeater));
        expect((a.latitude, a.longitude), (35.5, -80.25));
        expect(a.lastSeen!.isAtSameMomentAs(seenAt), isTrue);
        expect(a.proof, NodeProof.missing);
        expect(b.publicKey, '07' * 32);
        expect((b.name, b.type, b.latitude), (null, NodeType.room, null));
        expect(b.lastSeen!.isAtSameMomentAs(seenAt), isTrue);
      }
    });

    test('an unknown kind stays unknown, never a person', () {
      final [a, b, c] = nodesIn(
        jsonEncode([
          {'key': key('a1'), 'type': 9},
          {'key': key('b2'), 'type': 'toaster'},
          {'key': key('c3')},
        ]),
      );
      expect([a.type, b.type, c.type], [null, null, null]);
      expect(plan([a]).rows.single.type, NodeType.none.value);
    });

    test('impossible places and times are dropped, the rest kept', () {
      final [n] = nodesIn(
        jsonEncode([
          {
            'key': key('a1'),
            'lat': 95,
            'lon': 10,
            'last_seen': now.millisecondsSinceEpoch + 90000000,
          },
        ]),
      );
      expect((n.latitude, n.lastSeen), (null, null));
      expect(readNodeTime(now.millisecondsSinceEpoch + 60000, now), now);
      expect(readNodeTime('garbage', now), isNull);
      expect(readNodeTime(-5, now), isNull);
      expect(readNodeTime(double.infinity, now), isNull);
    });

    test('says what is wrong with anything else', () {
      expect(problem('{"a": 1}'), NodeImportProblem.unknownFormat);
      expect(problem('[{'), NodeImportProblem.broken);
      expect(problem('[]'), NodeImportProblem.nothingFound);
      expect(problem('   '), NodeImportProblem.nothingFound);
      expect(problem('hello there'), NodeImportProblem.nothingFound);
      expect(problem('<kml></kml>'), NodeImportProblem.unknownFormat);
      expect(problem('${'[' * 200000}1'), isA<NodeImportProblem>());
    });
  });

  test('CSV with commas or semicolons, and quoted names', () {
    final [a] = nodesIn(
      'Name,Public Key,Lat,Lon\r\n"Relay, ""North""",${key('a1')},35.5,-80\r\n',
    );
    expect((a.name, a.latitude), ('Relay, "North"', 35.5));
    final [b] = nodesIn('pubkey;name;lat;lon\n${key('b2')};Barn;35,5;-80,25');
    expect((b.latitude, b.longitude), (35.5, -80.25));
  });

  group('links', () {
    test('a signed advert is checked; bare keys and links are not', () {
      final good = signedAdvert('Ridge Relay', latitude: 35.5, longitude: -80);
      final bad = signedAdvert('Fake', seed: 2, forged: true);
      final nodes = nodesIn(
        'see meshcore://${toHex(good.packet)}\n'
        'meshcore://${toHex(bad.packet)}\n'
        '${key('c3')} and nothing else',
      );
      expect(
        [for (final n in nodes) n.proof],
        [NodeProof.signed, NodeProof.wrong, NodeProof.missing],
      );
      expect(nodes[0].publicKey, good.publicKey);
      expect(
        (nodes[0].name, nodes[0].type),
        ('Ridge Relay', NodeType.repeater),
      );
      expect(nodes[0].latitude, 35.5);
      expect(nodes[2].name, isNull);
    });

    test('a changed byte anywhere breaks the signature', () {
      final advert = signedAdvert('Ridge Relay').packet;
      final payload = advert.sublist(2);
      expect(advertSignatureValid(payload), isTrue);
      for (final at in [0, 33, 40, payload.length - 1]) {
        final changed = Uint8List.fromList(payload)..[at] ^= 1;
        expect(advertSignatureValid(changed), isFalse, reason: '$at');
      }
      expect(advertSignatureValid(Uint8List(100)), isFalse);
      expect(advertSignatureValid(Uint8List(0)), isFalse);
    });

    test("someone else's advert proves nothing about a row", () {
      final good = signedAdvert('Ridge Relay');
      final [n] = nodesIn(
        jsonEncode([
          {
            'key': key('a1'),
            'name': 'Impostor',
            'link': 'meshcore://${toHex(good.packet)}',
          },
        ]),
      );
      expect((n.publicKey, n.proof), (key('a1'), NodeProof.missing));
      // Beside its own advert, what the node signed wins.
      final [own] = nodesIn(
        jsonEncode([
          {
            'key': good.publicKey,
            'name': 'Renamed',
            'link': 'meshcore://${toHex(good.packet)}',
          },
        ]),
      );
      expect((own.name, own.proof), ('Ridge Relay', NodeProof.signed));
    });
  });

  test('size and rows are capped', () async {
    final big = await readNodeBytes(Uint8List(maxNodeImportBytes + 1));
    expect((big as NodesNotRead).problem, NodeImportProblem.tooBig);
    final rows = [
      for (var i = 0; i < maxNodeImportRows + 3; i++)
        '{"key":"${i.toRadixString(16).padLeft(64, '0')}"}',
    ];
    final read = await readNodeBytes(
      utf8.encode('[${rows.join(',')}]'),
      now: now,
    ) as NodesRead;
    expect(read.nodes, hasLength(maxNodeImportRows));
    expect(read.leftOut, 3);
  });

  group('the plan', () {
    ImportedNode node(
      String start, {
      String? name = 'New name',
      double? latitude = 10,
      NodeProof proof = NodeProof.missing,
      DateTime? lastSeen,
    }) => (
      publicKey: key(start),
      name: name,
      type: NodeType.repeater,
      latitude: latitude,
      longitude: latitude,
      lastSeen: lastSeen,
      proof: proof,
    );

    test('skips what is on the radio, fills gaps, never renames', () {
      final p = plan(
        [
          node('a1'),
          node('b2'),
          node('c3', lastSeen: DateTime.fromMillisecondsSinceEpoch(60000)),
          node('d4', latitude: null),
          node('e5', name: null, proof: NodeProof.wrong),
        ],
        contacts: {key('a1')},
        list: [known(key('c3')), known(key('d4')), known('ff')],
      );
      expect((p.added, p.updated, p.unchanged, p.onRadio), (2, 1, 1, 1));
      final c = p.rows.firstWhere((r) => r.publicKey == key('c3'));
      expect(
        (c.name, c.latitude, c.lastAdvert, c.heardAt),
        ('Barn', 10, 60, 99),
      );
      expect(p.unproven, [key('b2'), key('e5')]);
      expect(p.wrong, 1);
      expect(p.rows.last.name, 'Node E5000000');
    });

    test('is written with marks, and the stalest make room', () async {
      final db = MeshDatabase.inMemory();
      addTearDown(db.close);
      final store = MeshStore(db);
      await db.customStatement('PRAGMA foreign_keys = OFF');
      await applyNodeImport(
        store,
        'r',
        plan([
          node('a1', lastSeen: seenAt),
          node('b2', proof: NodeProof.signed),
        ]),
      );
      final list = await store.watchDiscovered('r').first;
      expect(list, hasLength(2));
      expect(await store.setting('unproven_nodes:r'), contains('a1'));
      expect(await store.setting('unproven_nodes:r'), isNot(contains('b2')));
      await store.mergeDiscovered('r', [known(key('c3'))], keep: 2);
      expect(
        {for (final d in await store.watchDiscovered('r').first) d.publicKey},
        {key('a1'), key('c3')},
      );
    });
  });

  group('export', () {
    final contacts = [
      contact(
        '=HYPERLINK("x") <Relay> & \'co\'',
        key('a1'),
        latitude: 35.5,
        longitude: -80.25,
        lastAdvert: seenAt.millisecondsSinceEpoch ~/ 1000,
      ),
      contact('Sam', key('b2'), type: NodeType.chat),
      contact('Hut', key('c3'), type: NodeType.room, latitude: 1, longitude: 2),
    ];

    test('GPX holds the ones with a place, CSV all of them', () {
      List<String> names(ExportWho who, ExportFormat format) => [
        for (final c in exportable(contacts, who, format)) c.publicKey[0],
      ];
      expect(names(ExportWho.all, ExportFormat.gpx), ['a', 'c']);
      expect(names(ExportWho.all, ExportFormat.csv), ['a', 'c', 'b']);
      expect(names(ExportWho.relays, ExportFormat.csv), ['a', 'c']);
      expect(names(ExportWho.people, ExportFormat.csv), ['b']);
    });

    test('GPX is escaped and comes back the same', () {
      final gpx = contactsGpx(contacts);
      expect(gpx, contains('&lt;Relay&gt; &amp; &apos;co&apos;'));
      final root = parseXml(gpx).children.single;
      expect(root.attributes['version'], '1.1');
      expect(root.childrenNamed('wpt'), hasLength(2));
      final [a, c] = nodesIn(gpx);
      expect(a.name, contacts[0].name);
      expect((a.latitude, a.longitude), (35.5, -80.25));
      expect(a.type, NodeType.repeater);
      expect(a.lastSeen!.isAtSameMomentAs(seenAt), isTrue);
      expect((c.publicKey, c.type), (key('c3'), NodeType.room));
    });

    test('CSV never holds a formula and comes back the same', () {
      final csv = contactsCsv(contacts);
      final cells = csvRows(csv, ',').toList();
      expect(cells[1][0], startsWith("'="));
      expect(cells[1][3], '35.500000');
      final [a, b, _] = nodesIn(csv);
      expect(a.name, contacts[0].name);
      expect((b.name, b.type, b.latitude), ('Sam', NodeType.chat, null));
    });

    test('a signed card goes along and is checked on the way back', () {
      final card = signedAdvert('Ridge Relay', latitude: 35.5, longitude: -80);
      final c = contact(
        'Ridge Relay',
        card.publicKey,
        latitude: 35.5,
        longitude: -80,
      );
      final cards = {card.publicKey: card.packet};
      for (final format in ExportFormat.values) {
        final file = contactsFile(format, [c], cards: cards);
        expect(nodesIn(utf8.decode(file)).single.proof, NodeProof.signed);
      }
    });
  });

  test('cells survive a round trip whatever they start with', () {
    for (final text in [
      'plain',
      '=1+1',
      '+1',
      '-1',
      '@x',
      '\tx',
      "'quoted",
      "'=x",
      "''=x",
      ' =x',
      'a,"b";c\nd',
      '',
    ]) {
      final cell = csvRows('${csvCell(text)},x', ',').first.first;
      expect(cell, isNot(matches(RegExp(r'^\s*[=+\-@]'))), reason: text);
      expect(csvOriginal(cell), text);
    }
  });
}
