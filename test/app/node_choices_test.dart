import 'dart:typed_data';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/node_choices.dart';
import 'package:notoryx_core/app/node_region.dart';
import 'package:notoryx_core/app/node_routes.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

final _ann = '42'.padRight(64, '0');

Contact _contact({List<int> path = const [0x11, 0x22]}) => Contact(
  radioKey: 'r',
  publicKey: _ann,
  name: 'Ann',
  type: NodeType.chat.value,
  flags: 0,
  outPathLength: path.length,
  outPath: Uint8List.fromList([...path, ...List.filled(64 - path.length, 0)]),
  lastAdvert: 0,
  lastModified: 0,
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late MeshDatabase db;
  late MeshStore store;
  setUp(() {
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
  });
  tearDown(() => db.close());

  Future<void> heard(String hops, {int count = 20, double snr = 9}) => db
      .into(db.heardPaths)
      .insert(
        HeardPathsCompanion.insert(
          radioKey: 'r',
          hops: hops,
          hashBytes: 1,
          count: count,
          lastSnr: Value(snr),
          lastAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );

  test('another route is one that was heard and ends at the same repeater, '
      'never the one that just failed', () async {
    expect(await nextBestRoute(db, _contact()), isNull);
    await heard('55>66');
    expect(await nextBestRoute(db, _contact()), isNull);
    await heard('22>11');
    expect(await nextBestRoute(db, _contact()), isNull);
    await heard('22>33');
    expect((await nextBestRoute(db, _contact()))!.path, [0x33, 0x22]);
  });

  test(
    'a choice is kept for each radio and contact, and automatic is none',
    () async {
      await setNodeRoute(store, 'r', _ann, const NodeRoute.flood());
      await setNodeRoute(
        store,
        'r2',
        _ann.toUpperCase(),
        const NodeRoute.keep([1, 2, 3, 4], hashBytes: 2),
      );
      expect((await nodeRoute(store, 'r', _ann)).mode, RouteMode.flood);
      final kept = await nodeRoute(store, 'r2', _ann);
      expect(kept.path, [1, 2, 3, 4]);
      expect(kept.encodedLength, 0x42);
      expect(kept.matches(0x42, [1, 2, 3, 4, 0]), isTrue);
      expect(kept.matches(0x42, [1, 2, 3, 5, 0]), isFalse);
      expect(kept.matches(pathUnknown, const []), isFalse);
      await setNodeRoute(store, 'r', _ann, const NodeRoute.automatic());
      expect(await store.setting('${nodeRoutePrefix}r'), isNull);
    },
  );

  test('a direct neighbour can be kept to as well', () {
    const near = NodeRoute.keep([], hashBytes: 1);
    expect(near.matches(0, const []), isTrue);
    expect(near.matches(1, const [7]), isFalse);
    expect(near.matches(pathUnknown, const []), isFalse);
  });

  test('the cover shows no choice', () async {
    await setNodeRoute(store, 'r', _ann, const NodeRoute.flood());
    await setNodeRegion(store, 'r', _ann, 'ny');
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    container
      ..listen(nodeRoutesProvider('r'), (_, _) {})
      ..listen(nodeRegionsProvider('r'), (_, _) {});
    expect(await container.read(nodeRoutesProvider('r').future), hasLength(1));
    expect(await container.read(nodeRegionsProvider('r').future), {_ann: 'ny'});
    container.read(coverModeProvider.notifier).raise();
    expect(await container.read(nodeRoutesProvider('r').future), isEmpty);
    expect(await container.read(nodeRegionsProvider('r').future), isEmpty);
  });
}
