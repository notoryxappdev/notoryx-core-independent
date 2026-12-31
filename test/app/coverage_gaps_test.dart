import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/coverage_gaps.dart';

import '../support/connected_app.dart';
import '../support/coverage_rig.dart';

void main() {
  final now = DateTime.utc(2026, 12, 30, 12);
  final today = gapDay(now);

  test('counts add up by hexagon and day, and can be taken back', () {
    var gaps = countGap(const [], cell: 'a', day: 1, delivered: true);
    gaps = countGap(gaps, cell: 'a', day: 1, delivered: false);
    gaps = countGap(gaps, cell: 'a', day: 2, delivered: false);
    gaps = countGap(gaps, cell: 'b', day: 2, delivered: false);
    expect(gaps, hasLength(3));
    final a = gapCells(gaps).firstWhere((c) => c.cell == 'a');
    expect((a.delivered, a.failed, a.sends), (1, 2, 3));
    gaps = countGap(gaps, cell: 'b', day: 2, delivered: false, step: -1);
    expect(gapCells(gaps).map((c) => c.cell), ['a']);
  });

  test('the oldest days go when there are too many', () {
    final many = [
      for (var i = 0; i < gapEntriesMax; i++)
        GapDay(cell: 'c$i', day: i, failed: 1),
    ];
    final after = countGap(many, cell: 'new', day: 99999, delivered: true);
    expect(after, hasLength(gapEntriesMax));
    expect(after.any((g) => g.cell == 'c0'), isFalse);
    expect(after.last.cell, 'new');
  });

  test(
    'saved counts older than 30 days are dropped, and rubbish read as none',
    () {
      final raw =
          '[{"c":"a","d":$today,"ok":1,"no":0},'
          '{"c":"b","d":${today - 30},"ok":1,"no":0},{"x":1},5]';
      expect(readGaps(raw, now).map((g) => g.cell), ['a']);
      expect(readGaps('nonsense', now), isEmpty);
      expect(readGaps(null, now), isEmpty);
    },
  );

  test('levels need two messages, then go by how many failed', () {
    expect(const GapCell('a', 0, 1).level, GapLevel.unsure);
    expect(const GapCell('a', 5, 5).level, GapLevel.bad);
    expect(const GapCell('a', 8, 2).level, GapLevel.patchy);
    expect(const GapCell('a', 9, 2).level, GapLevel.good);
    expect(const GapCell('a', 2, 0).level, GapLevel.good);
  });

  test('the worst places come first, at most eight', () {
    final worst = worstGaps([
      const GapCell('fine', 5, 0),
      const GapCell('single', 0, 1),
      const GapCell('half', 2, 2),
      const GapCell('all', 0, 3),
      const GapCell('all more', 0, 6),
      for (var i = 0; i < 10; i++) GapCell('p$i', 9, 1),
    ]);
    expect(worst.take(3).map((c) => c.cell), ['all more', 'all', 'half']);
    expect(worst, hasLength(gapWorstMax));
  });

  group('recording', () {
    late CoverageRig rig;

    Future<(ConnectedApp, ProviderContainer)> open(WidgetTester tester) async {
      rig = CoverageRig();
      final app = await ConnectedApp.open(
        tester,
        home: (_) => const Placeholder(),
        clock: () => rig.now,
        overrides: rig.overrides,
      );
      final c = containerOf(tester, Placeholder);
      c.listen(gapRecorderProvider, (_, _) {});
      c.listen(coverageGapsProvider, (_, _) {});
      await app.settle();
      return (app, c);
    }

    Future<int> send(ConnectedApp app) async {
      final id = await app.run(
        () => app.store.saveOutgoing(
          app.radioKey,
          thread: 'd:${'01' * 32}',
          body: 'hello',
          sentAt: rig.now.millisecondsSinceEpoch ~/ 1000,
        ),
      );
      await app.run(() => app.store.markSent(id));
      return id;
    }

    testWidgets('counts for where it was sent, not where the answer came', (
      tester,
    ) async {
      final (app, c) = await open(tester);
      rig.lastKnown = rig.fix(46.503, 8.253);
      final id = await send(app);
      rig.lastKnown = rig.fix(47.003, 9.003);
      await app.run(() => app.store.markDeliveredById(id));
      final cell = c.read(coverageGapsProvider).requireValue.single;
      expect(cell.cell, testCell(46.503, 8.253));
      expect((cell.delivered, cell.failed), (1, 0));
      await app.close();
    });

    testWidgets('an answer after failing moves the count', (tester) async {
      final (app, c) = await open(tester);
      rig.lastKnown = rig.fix(46.503, 8.253);
      final id = await send(app);
      await app.run(() => app.store.markFailed(id));
      var cell = c.read(coverageGapsProvider).requireValue.single;
      expect((cell.delivered, cell.failed), (0, 1));
      await app.run(() => app.store.markDeliveredById(id));
      cell = c.read(coverageGapsProvider).requireValue.single;
      expect((cell.delivered, cell.failed), (1, 0));
      await app.close();
    });

    testWidgets('one the radio never sent, or with no place, is not counted', (
      tester,
    ) async {
      final (app, c) = await open(tester);
      rig.lastKnown = rig.fix(46.503, 8.253);
      final never = await app.run(
        () => app.store.saveOutgoing(
          app.radioKey,
          thread: 'd:${'01' * 32}',
          body: 'hello',
          sentAt: 1,
        ),
      );
      await app.run(() => app.store.markFailed(never));
      // Too old to say where the phone is now.
      rig.lastKnown = (
        latitude: 46.5,
        longitude: 8.25,
        accuracy: 5,
        time: rig.now.subtract(const Duration(minutes: 11)),
      );
      final id = await send(app);
      await app.run(() => app.store.markFailed(id));
      expect(c.read(coverageGapsProvider).requireValue, isEmpty);
      await app.close();
    });

    for (final (how, back) in [
      ('the link going', (ConnectedApp app, int id) => app.store.hold(id)),
      (
        'the radio refusing it',
        (ConnectedApp app, int id) => app.store.markFailed(id),
      ),
    ]) {
      testWidgets('sent again after $how, it counts for the new place', (
        tester,
      ) async {
        final (app, c) = await open(tester);
        rig.lastKnown = rig.fix(46.503, 8.253);
        final id = await app.run(
          () => app.store.saveOutgoing(
            app.radioKey,
            thread: 'd:${'01' * 32}',
            body: 'hello',
            sentAt: rig.now.millisecondsSinceEpoch ~/ 1000,
          ),
        );
        await app.run(() => back(app, id));
        rig.lastKnown = rig.fix(47.003, 9.003);
        await app.run(() => app.store.markPending(id));
        await app.run(() => app.store.markSent(id));
        await app.run(() => app.store.markFailed(id));
        final cell = c.read(coverageGapsProvider).requireValue.single;
        expect(cell.cell, testCell(47.003, 9.003));
        expect((cell.delivered, cell.failed), (0, 1));
        await app.close();
      });
    }

    testWidgets('the cover shows no gaps, and clearing forgets them', (
      tester,
    ) async {
      final (app, c) = await open(tester);
      rig.lastKnown = rig.fix(46.503, 8.253);
      final id = await send(app);
      await app.run(() => app.store.markFailed(id));
      c.read(coverModeProvider.notifier).raise();
      await app.settle();
      expect(c.read(coverageGapsProvider).requireValue, isEmpty);
      c.read(coverModeProvider.notifier).drop();
      await app.settle();
      expect(c.read(coverageGapsProvider).requireValue, hasLength(1));
      await app.run(() => clearCoverageGaps(app.store));
      expect(c.read(coverageGapsProvider).requireValue, isEmpty);
      await app.close();
    });
  });
}
