import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/path_days.dart';
import 'package:notoryx_core/app/path_flow.dart';
import 'package:notoryx_core/app/path_graph.dart';
import 'package:notoryx_core/data/data.dart';

HeardPathRow _path(String hops, int count) => HeardPathRow(
  id: 0,
  radioKey: 'r',
  hops: hops,
  hashBytes: 1,
  count: count,
  lastSnr: null,
  lastAt: 0,
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final monday = DateTime(2026, 3, 30, 9);

  PathDays heard(PathDays days, String hops, DateTime at) =>
      days.withHeard(hops, hashBytes: 1, snr: 3, now: at);
  Map<String, int> counts(PathDays days, PathPeriod period, DateTime now) => {
    for (final r in days.rows('r', period, now)) r.hops: r.count,
  };

  test('today and the week are added up from their own days', () {
    var days = heard(const PathDays(), 'a1>b2', monday);
    days = heard(days, 'a1>b2', monday);
    final thursday = monday.add(const Duration(days: 3));
    days = heard(days, 'a1>b2', thursday);
    days = heard(days, 'b2', thursday);
    days = PathDays.fromJson(days.toJson());
    expect(counts(days, PathPeriod.today, thursday), {'a1>b2': 1, 'b2': 1});
    expect(counts(days, PathPeriod.week, thursday), {'a1>b2': 3, 'b2': 1});
    final later = monday.add(const Duration(days: 7));
    expect(counts(days, PathPeriod.week, later), {'a1>b2': 1, 'b2': 1});
    // Days that are over are dropped with the next packet.
    days = heard(days, 'c3', later);
    expect(days.days, hasLength(2));
    expect(days.since, '2026-03-30');
    expect(days.startsLate(PathPeriod.week, thursday), '2026-03-30');
    expect(days.startsLate(PathPeriod.today, thursday), isNull);
    expect(days.startsLate(PathPeriod.week, later), isNull);
  });

  test('a day keeps the paths heard most when there are too many', () {
    var days = heard(const PathDays(), 'often', monday);
    days = heard(days, 'often', monday);
    for (var i = 0; i < maxPathsPerDay + 5; i++) {
      days = heard(days, 'p$i', monday);
    }
    final now = counts(days, PathPeriod.today, monday);
    expect(now, hasLength(maxPathsPerDay));
    expect(now['often'], 2);
    expect(now, contains('p${maxPathsPerDay + 4}'));
  });

  test('unreadable counts start over', () {
    expect(PathDays.fromJson('nope').days, isEmpty);
    expect(PathDays.fromJson('{"since":1}').days, isEmpty);
    expect(
      PathDays.fromJson('{"since":"2026-03-30","days":{"x":{"a":[1]}}}')
          .days['x'],
      isEmpty,
    );
  });

  test('it is saved once in a while, and cleared for good', () async {
    final db = MeshDatabase.inMemory();
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(db.close);
    addTearDown(container.dispose);
    final keeper = container.read(pathDaysProvider('r').notifier);
    Future<void> hear(DateTime at) =>
        keeper.heard('a1', hashBytes: 1, snr: 1, now: at);
    Future<int?> saved() async => counts(
      PathDays.fromJson(await MeshStore(db).setting('${pathDaysPrefix}r')),
      PathPeriod.today,
      monday,
    )['a1'];
    await hear(monday);
    await hear(monday.add(const Duration(seconds: 5)));
    expect(await saved(), 1);
    await hear(monday.add(pathDaysSaveEvery));
    expect(await saved(), 3);
    await keeper.clear();
    expect(await MeshStore(db).setting('${pathDaysPrefix}r'), isNull);
    expect(container.read(pathDaysProvider('r')).value!.days, isEmpty);
  });

  test('what went through a repeater, and where from and to', () {
    final paths = [
      _path('a1>b2>c3', 5),
      _path('b2>c3', 2),
      _path('a1>b2', 4),
      _path('d4', 9),
      _path('b2>a1>b2', 1),
    ];
    expect(busiest(paths), [
      (hash: 'b2', passed: 12),
      (hash: 'a1', passed: 10),
      (hash: 'd4', passed: 9),
      (hash: 'c3', passed: 7),
    ]);
    final flow = flowThrough('b2', paths);
    expect((flow.passed, flow.heard), (12, 21));
    expect(flow.before, [
      (hash: 'a1', passed: 9),
      (hash: networkSelf, passed: 3),
    ]);
    expect(flow.after, [
      (hash: 'c3', passed: 7),
      (hash: networkSelf, passed: 4),
      (hash: 'a1', passed: 1),
    ]);
    expect(flow.paths.first.hops, 'a1>b2>c3');
  });
}
