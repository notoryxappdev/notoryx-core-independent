// Which nodes the map's filter lets through, and how it is saved.
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/map_filter.dart';
import 'package:notoryx_core/radio/radio.dart';

void main() {
  final now = DateTime(2026, 12, 29, 9);

  bool lets(
    MapFilter f, {
    NodeType type = NodeType.chat,
    Duration? ago = Duration.zero,
    bool contact = true,
    String key = 'a1b2',
    Duration? staleAfter = const Duration(days: 7),
  }) => f.lets(
    publicKey: key,
    type: type,
    lastAdvert: ago == null
        ? 0
        : now.subtract(ago).millisecondsSinceEpoch ~/ 1000,
    isContact: contact,
    now: now,
    staleAfter: staleAfter,
  );

  test('as new, nobody is hidden', () {
    const f = MapFilter();
    expect(f.hides, isFalse);
    for (final type in NodeType.values) {
      expect(lets(f, type: type, ago: null, contact: false), isTrue);
    }
  });

  test('by kind', () {
    const people = MapFilter(repeaters: false, others: false);
    expect(lets(people), isTrue);
    expect(lets(people, type: NodeType.repeater), isFalse);
    expect(lets(people, type: NodeType.room), isFalse);
    expect(lets(people, type: NodeType.sensor), isFalse);
    expect(lets(const MapFilter(people: false)), isFalse);
  });

  test('by when it was last heard', () {
    const hour = MapFilter(heard: MapHeard.hour);
    expect(lets(hour, ago: const Duration(minutes: 59)), isTrue);
    expect(lets(hour, ago: const Duration(minutes: 61)), isFalse);
    expect(lets(hour, ago: null), isFalse);
    const today = MapFilter(heard: MapHeard.today);
    expect(lets(today, ago: const Duration(hours: 8, minutes: 59)), isTrue);
    expect(lets(today, ago: const Duration(hours: 9, minutes: 1)), isFalse);
    const half = MapFilter(heard: MapHeard.halfYear);
    expect(lets(half, ago: const Duration(days: 181)), isTrue);
    expect(lets(half, ago: const Duration(days: 183)), isFalse);
  });

  test('stale goes by the person’s own limit', () {
    const f = MapFilter(heard: MapHeard.stale);
    expect(lets(f, ago: const Duration(days: 8)), isTrue);
    expect(lets(f, ago: const Duration(days: 6)), isFalse);
    expect(
      lets(
        f,
        ago: const Duration(days: 6),
        staleAfter: const Duration(days: 1),
      ),
      isTrue,
    );
  });

  test('heard but not added, and the start of a key', () {
    expect(lets(const MapFilter(unadded: false), contact: false), isFalse);
    expect(lets(const MapFilter(unadded: false)), isTrue);
    expect(lets(const MapFilter(keyStart: 'a1'), key: 'A1FF'), isTrue);
    expect(lets(const MapFilter(keyStart: 'a1'), key: 'A2FF'), isFalse);
  });

  test('all of it has to fit', () {
    const f = MapFilter(repeaters: false, keyStart: 'a1');
    expect(lets(f), isTrue);
    expect(lets(f, type: NodeType.repeater), isFalse);
    expect(lets(f, key: 'ff'), isFalse);
  });

  test('only hex digits start a key', () {
    expect(cleanKeyStart('A1 b2'), 'a1b2');
    expect(cleanKeyStart(''), '');
    expect(cleanKeyStart('xyz'), isNull);
    expect(cleanKeyStart('a-1'), isNull);
    expect(cleanKeyStart('a' * 65), isNull);
  });

  test('is saved and read back, and junk is as new', () {
    const f = MapFilter(
      people: false,
      unadded: false,
      heard: MapHeard.week,
      keyStart: 'a1',
      markSharedIds: true,
    );
    final back = MapFilter.decode(f.encode());
    expect(back.encode(), f.encode());
    expect(back.people, isFalse);
    expect(back.heard, MapHeard.week);
    for (final junk in [null, 'x', '[]', '{"heard":7,"key":"zz"}']) {
      expect(MapFilter.decode(junk).hides, isFalse, reason: junk);
    }
  });

  test('showing everyone keeps the marks', () {
    final all = const MapFilter(people: false, markSharedIds: true).showingAll;
    expect(all.hides, isFalse);
    expect(all.markSharedIds, isTrue);
  });
}
