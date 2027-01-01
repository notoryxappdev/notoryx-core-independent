import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/try_counts.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('are kept, and anything odd is the usual count', () async {
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    final store = MeshStore(db);
    Future<(int, int)> read() async {
      final p = await readTries(store);
      return (p.directAttempts, p.floodAttempts);
    }

    expect(await read(), (4, 4));
    await setTryCounts(store, (route: 1, flood: 2));
    expect(await read(), (1, 2));
    await store.saveSetting('tries_flood', '0');
    await store.saveSetting('tries_route', '99');
    expect(await read(), (4, 4));
    await setTryCounts(store, usualTries);
    expect(await store.watchSettingsWithPrefix('tries_').first, isEmpty);
  });

  test('tries of a long message are shared out, some for the flood', () {
    (int, int) shared(int route, int flood) {
      final p = RetryPolicy(directAttempts: route, floodAttempts: flood);
      return (p.forLong.directAttempts, p.forLong.floodAttempts);
    }

    expect(shared(4, 4), (2, 2));
    expect(shared(1, 4), (1, 3));
    expect(shared(4, 1), (3, 1));
    expect(shared(1, 1), (1, 1));
  });

  test('the wait follows the count', () {
    // 7 s for each, and pauses of 1, 2, 4 and then 8 s.
    expect(leastWait(8), const Duration(seconds: 56 + 39));
    expect(leastWait(2), const Duration(seconds: 15));
  });
}
