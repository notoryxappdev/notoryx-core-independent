import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/coverage_report.dart';
import 'package:notoryx_core/app/coverage_sharing.dart';

import '../support/connected_app.dart';
import '../support/coverage_rig.dart';

void main() {
  late CoverageRig rig;

  Future<(ConnectedApp, ProviderContainer, CoverageSharing)> open(
    WidgetTester tester,
  ) async {
    rig = CoverageRig();
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const Placeholder(),
      clock: () => rig.now,
      overrides: rig.overrides,
    );
    final c = containerOf(tester, Placeholder);
    c.listen(coverageSharingProvider, (_, _) {});
    await app.settle();
    return (app, c, c.read(coverageSharingProvider.notifier));
  }

  Future<void> at(ConnectedApp app, double lat, double lon) async {
    rig.fixes.add(rig.fix(lat, lon));
    await app.settle(2);
  }

  testWidgets('the switch records hexagons without a wardrive', (tester) async {
    final (app, c, sharing) = await open(tester);
    expect(await app.act(sharing.startRecording), CoverageStart.started);
    expect(
      c.read(coverageSharingProvider).fixStatus,
      CoverageFixStatus.waiting,
    );
    // Heard before there is a position: nowhere to put it.
    await app.hear(nodeAdvert(at: 99, key: 7));
    expect(sharing.hexagons(), isEmpty);

    await at(app, 46.503, 8.253);
    expect(
      c.read(coverageSharingProvider).fixStatus,
      CoverageFixStatus.recording,
    );
    await app.hear(nodeAdvert(at: 100, key: 7, snr: -3));
    await app.hear(nodeAdvert(at: 101, key: 8, snr: 6, type: 1));
    await at(app, 46.603, 8.253);
    await app.hear(nodeAdvert(at: 102, key: 9, snr: -14));

    final all = c.read(coverageHexagonsProvider);
    expect(all.map((h) => h.cell), [
      testCell(46.503, 8.253),
      testCell(46.603, 8.253),
    ]);
    expect(
      (all.first.count, all.first.bestSnr, all.first.bestRssi),
      (2, 6.0, -90),
    );
    // The chat node counts as heard, but not as a repeater.
    expect(all.first.repeaters, 1);

    sharing.stopRecording();
    await app.hear(nodeAdvert(at: 103, key: 9));
    expect(sharing.hexagons().last.count, 1);
    // Kept on this phone, and never offered to a map.
    await app.act(sharing.agreeAndStart);
    rig.now = rig.now.add(const Duration(days: 2));
    await app.act(sharing.upload);
    expect(rig.posts, isEmpty);

    c.read(coverModeProvider.notifier).raise();
    expect(c.read(coverageHexagonsProvider), isEmpty);
    await app.close();
  });

  testWidgets('standing still goes on while GPS answers, and stops when not', (
    tester,
  ) async {
    final (app, c, sharing) = await open(tester);
    await app.act(sharing.startRecording);
    await at(app, 46.503, 8.253);
    // A minute and more passes without a new position by itself.
    for (var i = 0; i < 6; i++) {
      rig.now = rig.now.add(coverageProbeEvery);
      rig.probe = rig.fix(46.503, 8.253);
      await tester.pump(coverageProbeEvery);
      await app.settle(1);
    }
    expect(rig.probes, greaterThan(3));
    await app.hear(nodeAdvert(at: 100, key: 7));
    expect(sharing.hexagons().single.count, 1);

    rig.probe = null; // in a tunnel
    for (var i = 0; i < 4; i++) {
      rig.now = rig.now.add(coverageProbeEvery);
      await tester.pump(coverageProbeEvery);
      await app.settle(1);
    }
    expect(
      c.read(coverageSharingProvider).fixStatus,
      CoverageFixStatus.waiting,
    );
    await app.hear(nodeAdvert(at: 101, key: 7));
    expect(sharing.hexagons().single.count, 1);
    await app.close();
  });

  testWidgets('a rough position is not used', (tester) async {
    final (app, c, sharing) = await open(tester);
    await app.act(sharing.startRecording);
    rig.fixes.add(rig.fix(46.503, 8.253, accuracy: 900));
    await app.settle(2);
    expect(c.read(coverageSharingProvider).fixStatus, CoverageFixStatus.rough);
    await app.hear(nodeAdvert(at: 100, key: 7));
    expect(sharing.hexagons(), isEmpty);
    await app.close();
  });

  testWidgets('it needs a radio and permission', (tester) async {
    final (app, c, sharing) = await open(tester);
    rig.allowed = false;
    expect(await app.act(sharing.startRecording), CoverageStart.noLocation);
    await app.setConnected(false);
    expect(await app.act(sharing.startRecording), CoverageStart.noRadio);
    expect(c.read(coverageSharingProvider).recording, isFalse);
    await app.close();
  });

  testWidgets('old hexagons expire on a timer with nothing shared', (
    tester,
  ) async {
    final (app, _, sharing) = await open(tester);
    await app.act(sharing.startRecording);
    await at(app, 46.503, 8.253);
    await app.hear(nodeAdvert(at: 100, key: 7));
    sharing.stopRecording();
    await app.settle();
    expect(sharing.hexagons(), hasLength(1));
    rig.now = rig.now.add(const Duration(days: 8));
    await tester.pump(coverageExpireEvery);
    await app.settle(2);
    expect(sharing.hexagons(), isEmpty);
    expect(rig.posts, isEmpty);
    await app.close();
  });

  testWidgets('hiding ends midway covers the drive already going on', (
    tester,
  ) async {
    final (app, _, sharing) = await open(tester);
    await app.act(sharing.agreeAndStart);
    await app.act(() => sharing.setHideEnds(false));

    // One drive over and done, one still going on.
    Future<void> drive(double lon, int from) async {
      for (var i = 0; i < 6; i++) {
        await at(app, 46.503 + i / 100, lon);
        await app.hear(nodeAdvert(at: from + i, key: 7));
      }
    }

    rig.wifi = false; // nothing leaves yet
    await app.act(() => sharing.startRecording(share: true));
    await drive(8.253, 100);
    sharing.stopRecording();
    rig.now = rig.now.add(const Duration(minutes: 1));
    await app.act(() => sharing.startRecording(share: true));
    await drive(9.253, 200);
    await app.act(() => sharing.setHideEnds(true));
    // Off again doesn't give away what was hidden.
    await app.act(() => sharing.setHideEnds(false));
    sharing.stopRecording();
    await app.settle();

    rig.wifi = true;
    rig.now = rig.now.add(const Duration(hours: 4));
    await app.act(sharing.upload);
    final sent = rig.posts.single.body;
    for (final lon in [8.253, 9.253]) {
      for (final (lat, goes) in [
        (46.503, false),
        (46.513, false),
        (46.523, true),
        (46.533, true),
        (46.543, false),
        (46.553, false),
      ]) {
        expect(sent.contains(testCell(lat, lon)), goes, reason: '$lat $lon');
      }
    }
    await app.close();
  });

  testWidgets('shared recordings go out, with hidden ends left out', (
    tester,
  ) async {
    final (app, _, sharing) = await open(tester);
    await app.act(sharing.agreeAndStart);
    await app.act(() => sharing.startRecording(share: true));
    for (var i = 0; i < 6; i++) {
      await at(app, 46.503 + i / 100, 8.253);
      await app.hear(nodeAdvert(at: 100 + i, key: 7));
    }
    final report = await app.act(sharing.signedReport);
    final check = checkCoverageReport(report!, rig.now).check!;
    expect((check.accepted, check.whole), (2, true));

    sharing.stopRecording();
    rig.now = rig.now.add(const Duration(hours: 4));
    await app.act(sharing.upload);
    final sent = rig.posts.single.body;
    expect(sent, contains(testCell(46.523, 8.253)));
    expect(sent, contains(testCell(46.533, 8.253)));
    expect(sent, isNot(contains(testCell(46.503, 8.253))));
    expect(sent, isNot(contains(testCell(46.553, 8.253))));
    await app.close();
  });
}
