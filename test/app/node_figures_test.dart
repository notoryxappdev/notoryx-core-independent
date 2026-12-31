// The figures over every node the app remembers: which nodes there are,
// which IDs are in use, and the field statistics.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/field_stats.dart';
import 'package:notoryx_core/app/remembered_nodes.dart';
import 'package:notoryx_core/app/repeater_ids.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

final _now = DateTime(2026, 12, 29, 12);

String _key(String start) => start.padRight(64, '0');

RememberedNode _node(
  String start, {
  String? name,
  NodeType type = NodeType.repeater,
  Duration? ago,
  LatLng? position,
  int? hops,
  bool favourite = false,
}) => RememberedNode(
  publicKey: _key(start),
  name: name ?? start,
  type: type,
  heardAt: ago == null ? null : _now.subtract(ago),
  position: position,
  hops: hops,
  favourite: favourite,
);

Contact _contact(
  String start, {
  String name = 'Ridge Relay',
  int type = 2,
  int flags = 0,
  int route = pathUnknown,
  double? latitude,
  double? longitude,
  int lastAdvert = 0,
}) => Contact(
  radioKey: 'r',
  publicKey: _key(start),
  type: type,
  flags: flags,
  outPathLength: route,
  outPath: Uint8List(0),
  name: name,
  lastAdvert: lastAdvert,
  latitude: latitude,
  longitude: longitude,
  lastModified: 0,
);

void main() {
  group('remembered nodes', () {
    test('each node is there once, a contact winning over the others', () {
      final nodes = mergeNodes(
        contacts: [_contact('AB', flags: 1, route: 2)],
        discovered: [
          DiscoveredData(
            radioKey: 'r',
            publicKey: _key('ab'),
            type: 1,
            name: 'Old name',
            lastAdvert: 0,
            heardAt: _now
                .subtract(const Duration(minutes: 5))
                .millisecondsSinceEpoch,
          ),
        ],
        journal: [
          JournalNode(
            radioKey: 'r',
            nodeKey: _key('ab'),
            name: 'Older name',
            type: 1,
            heardCount: 1,
            firstHeard: 0,
            lastHeard: _now
                .subtract(const Duration(hours: 2))
                .millisecondsSinceEpoch,
            tags: '',
            note: '',
          ),
          JournalNode(
            radioKey: 'r',
            nodeKey: _key('cd'),
            name: 'Only in the journal',
            type: 77,
            heardCount: 1,
            firstHeard: 0,
            lastHeard: _now
                .subtract(const Duration(days: 3))
                .millisecondsSinceEpoch,
            tags: '',
            note: '',
          ),
        ],
        places: {_key('ab'): const LatLng(46, 7)},
        now: _now,
      );
      expect(nodes, hasLength(2));
      final first = nodes.first;
      expect(first.name, 'Ridge Relay');
      expect(first.type, NodeType.repeater);
      expect(first.hops, 2);
      expect(first.favourite, isTrue);
      expect(first.position, const LatLng(46, 7));
      expect(first.heardAt, _now.subtract(const Duration(minutes: 5)));
      expect(nodes.last.type, NodeType.unknown);
      expect(nodes.last.hops, isNull);
    });

    test('a wrong node clock does not count as heard just now', () {
      final [ahead, never] = mergeNodes(
        contacts: [
          _contact(
            'ab',
            lastAdvert:
                _now.add(const Duration(days: 400)).millisecondsSinceEpoch ~/
                1000,
          ),
          _contact('cd', latitude: 0, longitude: 0),
        ],
        discovered: const [],
        journal: const [],
        now: _now,
      );
      expect(ahead.heardAt, isNull);
      expect(never.heardAt, isNull);
      expect(never.position, isNull);
    });
  });

  group('repeater IDs', () {
    final nodes = [
      _node('a1b2c3'),
      _node('a1b2ff'),
      _node('a19999'),
      _node('77'),
      _node('00aa'),
    ];

    test('are counted by one, two and three bytes', () {
      expect(idsInUse(nodes, 1)['A1'], hasLength(3));
      expect(idsInUse(nodes, 2)['A1B2'], hasLength(2));
      expect(idsInUse(nodes, 3)['A1B2C3'], hasLength(1));
      expect(sharedIds(idsInUse(nodes, 3)), isEmpty);
    });

    test('shared ones come with the most crowded first', () {
      final more = [...nodes, _node('7711')];
      expect(
        [for (final e in sharedIds(idsInUse(more, 1))) e.key],
        ['A1', '77'],
      );
    });

    test('free ones never start with 00 or FF', () {
      final one = freeOneByteIds(idsInUse(nodes, 1));
      expect(one, hasLength(254 - 2));
      expect(one, isNot(anyOf(contains('00'), contains('FF'))));
      expect(one, isNot(contains('A1')));
      // 00 is in use here, but was never one to pick.
      expect(freeIdCount(idsInUse(nodes, 1), 1), 252);
      expect(freeIdCount(const {}, 2), 254 * 256);
      expect(freeIdCount(const {}, 3), 254 * 65536);
      for (final bytes in [1, 2, 3]) {
        for (var seed = 0; seed < 200; seed++) {
          final offered = suggestIds(
            idsInUse(nodes, bytes),
            bytes,
            random: math.Random(seed),
          );
          expect(offered, hasLength(12));
          expect(offered.toSet(), hasLength(12));
          for (final id in offered) {
            expect(id, hasLength(bytes * 2));
            expect(id.substring(0, 2), isNot(anyOf('00', 'FF')));
            expect(idsInUse(nodes, bytes), isNot(contains(id)));
          }
        }
      }
    });

    test('suggestions end when hardly any are left', () {
      final used = {
        for (var id = 1; id < 0xFD; id++)
          id.toRadixString(16).padLeft(2, '0').toUpperCase(): [_node('01')],
      };
      expect(suggestIds(used, 1), ['FD', 'FE']);
    });

    test('a look-up takes hex only and puts the newest heard first', () {
      expect(cleanIdQuery(' a1 b2 '), 'A1B2');
      expect(cleanIdQuery('xy'), isNull);
      expect(cleanIdQuery('A1B2C3D'), isNull);
      final found = nodesStarting([
        _node('a1', name: 'never'),
        _node('a122', name: 'old', ago: const Duration(days: 2)),
        _node('a133', name: 'new', ago: const Duration(minutes: 2)),
        _node('b1', name: 'other'),
      ], 'A1');
      expect([for (final n in found) n.name], ['new', 'old', 'never']);
    });
  });

  group('field statistics', () {
    final nodes = [
      _node('01', ago: const Duration(minutes: 15), hops: 0),
      _node('02', ago: const Duration(minutes: 16), hops: 1),
      _node('03', ago: const Duration(hours: 24), hops: 5),
      _node('04', ago: const Duration(days: 6), type: NodeType.chat),
      _node('05', type: NodeType.unknown, favourite: true),
    ];

    test('groups by age, with the limits on the near side', () {
      final heard = fieldStats(nodes, now: _now, range: FieldRange.day).heard;
      expect(
        {for (final e in heard.entries) e.key: e.value.length},
        {
          HeardGroup.quarter: 1,
          HeardGroup.hour: 1,
          HeardGroup.day: 1,
          HeardGroup.older: 1,
          HeardGroup.unknown: 1,
        },
      );
    });

    test('the time chosen decides what is counted', () {
      int count(FieldRange r) =>
          fieldStats(nodes, now: _now, range: r).nodes.length;
      expect([for (final r in FieldRange.values) count(r)], [2, 3, 4, 4, 5]);
    });

    test('every node heard in the time is in one bar', () {
      for (final r in FieldRange.values) {
        final stats = fieldStats(nodes, now: _now, range: r);
        expect(stats.bars, hasLength(r.bars));
        expect(
          stats.bars.fold(0, (sum, b) => sum + b.length),
          stats.nodes.where((n) => n.heardAt != null).length,
          reason: r.name,
        );
      }
      final day = fieldStats(nodes, now: _now, range: FieldRange.day).bars;
      expect(day.last, hasLength(2));
      expect(day.first, hasLength(1));
    });

    test('unknown kinds are counted, and routes by hops', () {
      final stats = fieldStats(nodes, now: _now, range: FieldRange.all);
      expect(stats.kinds[NodeType.unknown], hasLength(1));
      expect(
        stats.kinds.values.fold(0, (sum, l) => sum + l.length),
        nodes.length,
      );
      expect(stats.reach[ReachGroup.direct], hasLength(1));
      expect(stats.reach[ReachGroup.more], hasLength(1));
      expect(stats.reach[ReachGroup.none], hasLength(2));
      expect(stats.quietFavourites.single.name, '05');
    });

    test('nearest and farthest never name a node twice', () {
      const here = LatLng(46, 7);
      List<RememberedNode> north(int count) => [
        for (var i = 1; i <= count; i++)
          _node(
            '0$i',
            ago: const Duration(minutes: 1),
            position: LatLng(46 + i / 10, 7),
          ),
      ];
      FieldStats stats(int count) => fieldStats(
        north(count),
        now: _now,
        range: FieldRange.day,
        here: here,
      );
      expect(stats(5).nearest, hasLength(5));
      expect(stats(5).farthest, isEmpty);
      final many = stats(7);
      expect([for (final p in many.nearest!) p.node.name], ['01', '02', '03']);
      expect([for (final p in many.farthest) p.node.name], ['06', '07']);
      expect(many.nearest!.first.point, 0); // north
      expect(many.nearest!.first.metres, closeTo(11120, 50));
      expect(
        fieldStats(north(3), now: _now, range: FieldRange.day).nearest,
        isNull,
      );
    });

    test('the best repeaters are the strongest of the last half hour', () {
      DirectRepeater heard(String name, double snr, int minutes) => (
        node: _node('0a', name: name),
        snr: snr,
        at: _now.subtract(Duration(minutes: minutes)),
      );
      final best = bestDirect(
        [
          heard('old', 12, 31),
          heard('weak', -5, 1),
          heard('strong', 9, 20),
          heard('tie, newer', 3, 2),
          heard('tie, older', 3, 8),
        ],
        _now,
        count: 3,
      );
      expect(
        [for (final r in best) r.node.name],
        ['strong', 'tie, newer', 'tie, older'],
      );
    });

    test('a file is safe to open in a spreadsheet and gives no positions', () {
      final csv = fieldStatsCsv(
        fieldStats(
          [
            _node(
              '0a',
              name: '=HYPERLINK("x")',
              ago: const Duration(minutes: 1),
              position: const LatLng(46.123456, 7.654321),
              hops: 2,
            ),
          ],
          now: _now,
          range: FieldRange.day,
        ),
        here: const LatLng(46, 7),
      );
      final [head, line, end] = csv.split('\r\n');
      expect(head, startsWith('name,type,public_key'));
      expect(line, isNot(startsWith('=')));
      expect(line, isNot(startsWith('"=')));
      expect(line, contains(',repeater,'));
      expect(line, endsWith(',no'));
      expect(csv, isNot(contains('46.12')));
      expect(end, isEmpty);
    });
  });
}
