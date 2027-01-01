import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/coverage_capture.dart';
import 'package:notoryx_core/app/coverage_gaps.dart';
import 'package:notoryx_core/app/coverage_report.dart';
import 'package:notoryx_core/app/coverage_share.dart'
    show CoverageKey, CoverageLog;
import 'package:notoryx_core/app/coverage_sharing.dart';
import 'package:notoryx_core/app/coverage_targets.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart' show NodeType;
import 'package:notoryx_core/screens/antenna_hunt_screen.dart';
import 'package:notoryx_core/screens/coverage_capture_details.dart';
import 'package:notoryx_core/screens/coverage_capture_screen.dart';
import 'package:notoryx_core/screens/coverage_compare_screen.dart';
import 'package:notoryx_core/screens/coverage_gaps_screen.dart';
import 'package:notoryx_core/screens/coverage_hunt_screen.dart';
import 'package:notoryx_core/screens/coverage_page.dart';
import 'package:notoryx_core/screens/coverage_report_screen.dart';
import 'package:notoryx_core/screens/coverage_share_screen.dart';
import 'package:notoryx_core/screens/hexagons_screen.dart';
import 'package:notoryx_core/screens/wardrive_screen.dart';

import '../support/connected_app.dart';
import '../support/coverage_rig.dart';
import '../support/radio_frames.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  late CoverageRig rig;

  Future<ConnectedApp> open(
    WidgetTester tester,
    Widget home, {
    Future<void> Function(ConnectedApp app)? before,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) {
    rig = CoverageRig();
    return ConnectedApp.open(
      tester,
      home: (_) => home,
      clock: () => rig.now,
      locale: locale,
      textScale: textScale,
      prepare: (radio) => radio.contacts.add(
        contactFrame(
          'Ridge Relay',
          keyByte: 7,
          type: NodeType.repeater,
          lastModified: 20,
        ),
      ),
      before: before,
      overrides: rig.overrides,
    );
  }

  CaptureObservation seen(String key, String name, double lat, double snr) =>
      CaptureObservation(
        at: DateTime.utc(2026, 12, 29, 9),
        nodeKey: key * 32,
        nodeName: name,
        nodeType: 'repeater',
        pathLength: 0,
        pathHex: '',
        recorderLatitude: lat,
        recorderLongitude: 8.25,
        rssi: -90,
        snr: snr,
        transport: 'bluetooth',
      );

  /// Two saved captures.
  Future<void> twoCaptures(ConnectedApp app) async {
    final day = DateTime.utc(2026, 12, 29).millisecondsSinceEpoch;
    final data = {
      'one': [
        seen('aa', 'Ridge Relay', 46.5, 2),
        seen('bb', 'Old Mill', 46.5, 1),
      ],
      'two': [seen('aa', 'Ridge Relay', 46.6, 7.5)],
    };
    await app.store.saveSetting(
      captureIndexKey,
      jsonEncode([
        for (final (i, MapEntry(:key, :value)) in data.entries.indexed)
          {
            'id': key,
            'start': day + i * 3600000,
            'end': day + i * 3600000 + 605000,
            'count': value.length,
            'nodes': value.length,
          },
      ]),
    );
    for (final MapEntry(:key, :value) in data.entries) {
      await app.store.saveSetting(
        '$captureDataPrefix$key',
        jsonEncode([for (final o in value) o.toJson()]),
      );
    }
  }

  Finder key(String name) => find.byKey(ValueKey(name));

  group('the joined page', () {
    testWidgets('holds the five tools and remembers the last', (tester) async {
      final app = await open(tester, const CoveragePage());
      expect(find.byType(CoverageCaptureScreen), findsOneWidget);
      // The others are not built before they are opened.
      expect(find.byType(WardriveScreen, skipOffstage: false), findsNothing);
      for (final (tool, screen) in [
        ('wardrive', WardriveScreen),
        ('hexagons', HexagonsScreen),
        ('hunt', CoverageHuntScreen),
        ('gaps', CoverageGapsScreen),
      ]) {
        await app.tap(key('coverage-$tool'));
        expect(find.byType(screen), findsOneWidget, reason: tool);
      }
      // Kept alive behind the one that shows.
      expect(
        find.byType(CoverageCaptureScreen, skipOffstage: false),
        findsOneWidget,
      );
      expect(await app.run(() => app.store.setting(coveragePageKey)), 'gaps');
      await app.close();
    });

    testWidgets('opens on the tool used last', (tester) async {
      final app = await open(
        tester,
        const CoveragePage(),
        before: (app) => app.store.saveSetting(coveragePageKey, 'hexagons'),
      );
      expect(find.byType(HexagonsScreen), findsOneWidget);
      expect(
        find.byType(CoverageCaptureScreen, skipOffstage: false),
        findsNothing,
      );
      // From the hexagons to the gaps, on the same page.
      await app.scrollTo(find.text(en.gapTitle));
      await app.tap(find.text(en.gapTitle));
      expect(find.byType(CoverageGapsScreen), findsOneWidget);
      await app.close();
    });

    testWidgets('a capture goes on in other tools, and leaving asks', (
      tester,
    ) async {
      final app = await open(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const CoveragePage()),
            ),
            child: const Text('go'),
          ),
        ),
      );
      final c = ProviderScope.containerOf(tester.element(find.text('go')));
      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await app.settle();
      }

      await app.tap(find.text('go'));
      await app.tap(key('capture-start'));
      await app.tap(key('coverage-gaps'));
      expect(find.text(en.captureRunning), findsOneWidget);
      await app.hear(nodeAdvert(at: 100, key: 7));
      expect(c.read(coverageCaptureProvider)!.observations, hasLength(1));

      await back();
      expect(find.text(en.captureLeaveTitle), findsOneWidget);
      await app.tap(find.text(en.captureLeaveStay));
      expect(find.byType(CoveragePage), findsOneWidget);

      await back();
      await app.tap(find.text(en.captureLeaveKeep));
      await app.settle(16);
      expect(find.byType(CoveragePage), findsNothing);
      expect(c.read(coverageCaptureProvider), isNotNull);

      await app.tap(find.text('go'));
      await back();
      await app.tap(find.text(en.captureLeaveStop));
      await app.settle(16);
      expect(find.byType(CoveragePage), findsNothing);
      expect(c.read(coverageCaptureProvider), isNull);
      // Nothing runs any more, so leaving doesn't ask.
      await app.tap(find.text('go'));
      await back();
      await app.settle(16);
      expect(find.byType(CoveragePage), findsNothing);
      await app.close();
    });

    testWidgets('fits a small phone with large German text', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await open(
        tester,
        const CoveragePage(),
        before: twoCaptures,
        locale: const Locale('de'),
        textScale: 2,
      );
      for (final tool in CoverageTool.values) {
        await app.tap(key('coverage-${tool.name}'));
        expect(tester.takeException(), isNull, reason: tool.name);
      }
      await app.close();
    });
  });

  group('hexagons', () {
    testWidgets('records, shows the map, and a tap says what was heard', (
      tester,
    ) async {
      final app = await open(tester, const HexagonsScreen());
      expect(find.text(en.covRecordOff), findsOneWidget);
      expect(find.text(en.covNothingYet), findsOneWidget);
      await app.tap(key('hexagons-record'));
      expect(find.text(en.covStatusWaiting), findsOneWidget);
      rig.fixes.add(rig.fix(46.503, 8.253));
      await app.settle(2);
      expect(find.text(en.covStatusRecording('8 m')), findsOneWidget);
      await app.hear(nodeAdvert(at: 100, key: 7, snr: 6));
      expect(find.text(en.covCounts(1, 1)), findsOneWidget);

      final layer = tester.widget<PolygonLayer>(find.byType(PolygonLayer));
      expect(
        layer.polygons.single.points,
        testShape(testCell(46.503, 8.253))!.corners,
      );
      expect(layer.polygons.single.borderColor, hexagonColor(6));
      await app.tap(find.byType(FlutterMap));
      // A single tap waits to see whether it becomes a double one.
      await app.settle();
      expect(find.text(en.covHexPackets(1)), findsOneWidget);
      expect(find.text(en.covHexBest('6.0', -90)), findsOneWidget);
      expect(find.text(en.covHexRepeaters(1)), findsOneWidget);

      ProviderScope.containerOf(tester.element(find.byType(HexagonsScreen)))
          .read(coverModeProvider.notifier)
          .raise();
      await app.settle();
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.text(en.covCounts(0, 0)), findsOneWidget);
      await app.close();
    });

    test('colours follow the legend', () {
      expect(hexagonColor(-4.9), isNot(hexagonColor(-5)));
      expect(hexagonColor(-5), hexagonColor(-11.9));
      expect(hexagonColor(-12), isNot(hexagonColor(-11.9)));
      expect(hexagonColor(null), isNot(hexagonColor(-20)));
    });

    testWidgets('sharing this recording is asked, not assumed', (tester) async {
      final app = await open(tester, const HexagonsScreen());
      final sharing = containerOf(
        tester,
        HexagonsScreen,
      ).read(coverageSharingProvider.notifier);
      await app.act(sharing.agreeAndStart);
      await app.tap(key('hexagons-record'));
      expect(find.text(en.covShareAskTitle), findsOneWidget);
      await app.tap(find.text(en.cancel));
      expect(sharing.state.recording, isFalse);
      await app.tap(key('hexagons-record'));
      await app.tap(find.text(en.covShareAskKeep));
      expect(sharing.state.recording, isTrue);
      rig.fixes.add(rig.fix(46.503, 8.253));
      await app.settle(2);
      await app.hear(nodeAdvert(at: 100, key: 7));
      expect(sharing.hexagons(), hasLength(1));
      expect(sharing.state.waiting, 0);
      await app.close();
    });

    testWidgets('says why it can’t start', (tester) async {
      final app = await open(tester, const HexagonsScreen());
      rig.allowed = false;
      await app.tap(key('hexagons-record'));
      expect(find.text(en.covNoLocation), findsOneWidget);
      await app.close();
    });
  });

  group('reports', () {
    testWidgets('one is saved, and checks out when pasted back', (
      tester,
    ) async {
      final app = await open(tester, const CoverageReportScreen());
      expect(find.text(en.covNoFingerprint), findsOneWidget);
      expect(
        tester.widget<ButtonStyleButton>(key('report-save')).onPressed,
        isNull,
      );
      final sharing = containerOf(
        tester,
        CoverageReportScreen,
      ).read(coverageSharingProvider.notifier);
      await app.act(() => sharing.setHideEnds(false));
      await app.act(sharing.startRecording);
      rig.fixes.add(rig.fix(46.503, 8.253));
      await app.settle(2);
      await app.hear(nodeAdvert(at: 100, key: 7));

      await app.tap(key('report-save'));
      final file = rig.saved.single;
      expect(file.name, coverageReportFileName);
      expect(find.text(en.placesFileSaved), findsOneWidget);
      expect(find.text(en.covNoFingerprint), findsNothing);

      await app.scrollTo(key('report-text'));
      await tester.enterText(key('report-text'), file.text);
      await app.settle();
      // The bar that says it was saved covers the button for a while.
      await tester.pump(const Duration(seconds: 5));
      await app.settle(16);
      await app.scrollTo(key('report-check'));
      await app.tap(key('report-check'));
      await app.scrollTo(find.text(en.covCheckWholeGood));
      expect(find.text(en.covCheckAccepted(1)), findsOneWidget);
      expect(find.text(en.covCheckOwn), findsOneWidget);
      await app.close();
    });

    testWidgets('a changed file is turned down, with the reason', (
      tester,
    ) async {
      final app = await open(tester, const CoverageReportScreen());
      final log = CoverageLog()
        ..hear(
          cell: testCell(46.503, 8.253),
          at: rig.now.subtract(const Duration(hours: 1)),
          session: 1,
          hideEnds: false,
          snr: 5,
          rssi: -90,
        );
      final report = makeCoverageReport(
        log.reportable,
        key: CoverageKey.generate(),
        created: rig.now,
      );
      rig.picked = report.replaceFirst('"count":1', '"count":9');
      await app.scrollTo(key('report-open'));
      await app.tap(key('report-open'));
      await app.scrollTo(find.text(en.covCheckWholeBad));
      expect(find.text(en.covCheckRejected(1)), findsOneWidget);
      expect(find.text(en.covRejectSignature(1)), findsOneWidget);
      expect(find.text(en.covCheckOwn), findsNothing);
      // It says it is busy while it checks, and takes nothing else.
      rig.picked = 'hello';
      rig.workGate = Completer<void>();
      await app.tap(key('report-open'));
      expect(key('report-busy'), findsOneWidget);
      expect(
        tester.widget<ButtonStyleButton>(key('report-open')).onPressed,
        isNull,
      );
      rig.workGate!.complete();
      await app.settle();
      expect(key('report-busy'), findsNothing);
      expect(find.text(en.covCheckNotReport), findsOneWidget);
      await app.close();
    });
  });

  group('gaps', () {
    Future<void> counts(ConnectedApp app) => app.store.saveSetting(
      coverageGapsKey,
      jsonEncode([
        for (final (lat, ok, no) in [(46.503, 1, 3), (46.703, 2, 1)])
          GapDay(
            cell: testCell(lat, 8.253),
            day: gapDay(DateTime.utc(2026, 12, 30)),
            delivered: ok,
            failed: no,
          ).toJson(),
      ]),
    );

    testWidgets('lists the worst places, and a tap moves the map there', (
      tester,
    ) async {
      final app = await open(
        tester,
        const CoverageGapsScreen(),
        before: counts,
      );
      final layer = tester.widget<PolygonLayer>(find.byType(PolygonLayer));
      expect(layer.polygons, hasLength(2));
      MapCamera camera() =>
          MapCamera.of(tester.element(find.byType(PolygonLayer)));
      expect(camera().center.latitude, closeTo(46.505, 1e-6));
      final second = key('gap-${testCell(46.703, 8.253)}');
      await app.scrollTo(second);
      expect(find.text(en.gapCellFailed(1, 3)), findsOneWidget);
      await app.tap(second);
      expect(camera().center.latitude, closeTo(46.705, 1e-6));
      await app.close();
    });

    testWidgets('clearing asks first', (tester) async {
      final app = await open(
        tester,
        const CoverageGapsScreen(),
        before: counts,
      );
      await app.tap(find.byTooltip(en.gapClear));
      await app.tap(find.text(en.cancel));
      expect(find.byType(FlutterMap), findsOneWidget);
      await app.tap(find.byTooltip(en.gapClear));
      await app.tap(find.text(en.clear));
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.text(en.gapEmpty), findsOneWidget);
      await app.close();
    });
  });

  group('capture', () {
    testWidgets('runs, shows what it hears, and goes to the history', (
      tester,
    ) async {
      final app = await open(tester, const CoverageCaptureScreen());
      expect(find.text(en.captureHistoryEmpty), findsOneWidget);
      await app.tap(key('capture-start'));
      expect(find.text(en.captureNothingYet), findsOneWidget);
      rig.fixes.add(rig.fix(46.503, 8.253));
      await app.settle(2);
      await app.hear(nodeAdvert(at: 100, key: 9, name: 'Far Hut'));
      expect(find.text(en.captureCounts(1, 1)), findsOneWidget);
      rig.now = rig.now.add(const Duration(seconds: 65));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(en.captureElapsed('1:05')), findsOneWidget);
      await app.scrollTo(find.text('Far Hut'));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
      await app.settle();
      await app.tap(key('capture-stop'));
      expect(find.text(en.captureHistoryEmpty), findsNothing);
      expect(find.text(en.captureCounts(1, 1)), findsOneWidget);
      await app.close();
    });

    testWidgets('a saved one is exported and deleted', (tester) async {
      final app = await open(
        tester,
        const CoverageCaptureScreen(),
        before: twoCaptures,
      );
      await app.tap(key('capture-one'));
      expect(find.byType(CaptureDetailScreen), findsOneWidget);
      await app.tap(key('capture-csv'));
      await app.tap(key('capture-json'));
      expect(rig.saved.map((f) => f.name), [
        'notoryx-coverage-2026-12-29T00-00-00.csv',
        'notoryx-coverage-2026-12-29T00-00-00.json',
      ]);
      expect(rig.saved.first.text, contains('Old Mill'));
      await app.tap(key('capture-delete'));
      await app.tap(find.text(en.delete).last);
      await app.settle(16);
      expect(find.byType(CaptureDetailScreen), findsNothing);
      expect(key('capture-one'), findsNothing);
      expect(key('capture-two'), findsOneWidget);
      // One left: nothing to compare it with.
      await app.scrollTo(find.text(en.captureCompareNeedTwo));
      await app.close();
    });

    testWidgets('comparing refuses the same capture twice', (tester) async {
      final app = await open(
        tester,
        const CoverageCompareScreen(),
        before: twoCaptures,
      );
      expect(find.text(en.captureCompareSame), findsOneWidget);
      DropdownButton<String> list(String name) => tester.widget(
        find.descendant(
          of: key(name),
          matching: find.byType(DropdownButton<String>),
        ),
      );
      list('compare-a').onChanged!('one');
      await app.settle();
      // The one chosen can't be chosen again, whichever way it is tried.
      expect(
        list('compare-b').items!.singleWhere((i) => i.value == 'one').enabled,
        isFalse,
      );
      list('compare-b').onChanged!('one');
      await app.settle();
      expect(list('compare-b').value, isNull);
      expect(find.text(en.captureCompareSame), findsOneWidget);

      list('compare-b').onChanged!('two');
      await app.settle();
      expect(find.text(en.captureCompareSame), findsNothing);
      expect(find.textContaining(en.captureCompareNodes(2, 1)), findsOneWidget);
      // Every point is on the map from the start.
      final camera = MapCamera.of(
        tester.element(find.byType(CircleLayer).first),
      );
      for (final layer in tester.widgetList<CircleLayer>(
        find.byType(CircleLayer),
      )) {
        for (final c in layer.circles) {
          expect(camera.visibleBounds.contains(c.point), isTrue);
        }
      }
      await app.scrollTo(find.text(en.captureOnlySecond(0)));
      expect(find.text(en.captureOnlyFirst(1)), findsOneWidget);
      await app.tap(find.text(en.captureBoth(1)));
      expect(find.text(en.capturePairSnr('2.0', '7.5')), findsOneWidget);
      await app.close();
    });

    testWidgets('the cover shows no history', (tester) async {
      final app = await open(
        tester,
        const CoverageCaptureScreen(),
        before: twoCaptures,
      );
      expect(key('capture-one'), findsOneWidget);
      containerOf(
        tester,
        CoverageCaptureScreen,
      ).read(coverModeProvider.notifier).raise();
      await app.settle();
      expect(key('capture-one'), findsNothing);
      expect(find.text(en.captureHistoryEmpty), findsOneWidget);
      await app.close();
    });
  });

  testWidgets('the hunt lists only repeaters and opens one', (tester) async {
    final app = await open(tester, const CoverageHuntScreen());
    expect(find.text('Alice'), findsNothing);
    await app.tap(find.text('Ridge Relay'));
    expect(find.byType(AntennaHuntScreen), findsOneWidget);
    await app.close();
  });

  group('sharing', () {
    testWidgets('another map is added, checked and turned off', (tester) async {
      final app = await open(tester, const CoverageShareScreen());
      final c = containerOf(tester, CoverageShareScreen);
      await app.scrollTo(key('coverage-map-add'));
      await app.tap(key('coverage-map-add'));
      await app.tap(key('coverage-map-save'));
      expect(find.text(en.covMapNameBad), findsOneWidget);
      expect(find.text(en.covMapUrlBad), findsOneWidget);
      await tester.enterText(key('coverage-map-name'), 'Valley map');
      await tester.enterText(
        key('coverage-map-url'),
        'https://maps.example/upload',
      );
      await tester.enterText(key('coverage-map-key'), 'secret');
      FocusManager.instance.primaryFocus?.unfocus();
      await app.settle();
      await app.tap(find.text(en.covMapFormatPoints));
      await app.tap(key('coverage-map-save'));
      final map = c.read(coverageSharingProvider).settings.targets.single;
      expect(map.format, CoverageTargetFormat.points);
      expect(map.enabled, isTrue);
      expect(rig.vault.values[coverageApiKeyName(map.id)], 'secret');

      await app.tap(find.byType(Switch).last);
      expect(
        c.read(coverageSharingProvider).settings.targets.single.enabled,
        isFalse,
      );
      await app.tap(find.text('Valley map'));
      expect(find.text(en.covMapKeyKept), findsOneWidget);
      await tester.enterText(key('coverage-map-url'), 'https://other.example/');
      await app.settle();
      expect(find.text(en.covMapKeyKept), findsNothing);
      expect(find.text(en.covMapKeyAgain), findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      await app.settle();
      await app.tap(key('coverage-map-remove'));
      await app.tap(find.text(en.remove).last);
      expect(c.read(coverageSharingProvider).settings.targets, isEmpty);
      expect(rig.vault.values, isNot(contains(coverageApiKeyName(map.id))));
      await app.close();
    });

    testWidgets('the way in names the other maps', (tester) async {
      final app = await open(tester, const Scaffold(body: CoverageShareTile()));
      final c = containerOf(tester, CoverageShareTile);
      final sharing = c.read(coverageSharingProvider.notifier);
      expect(find.text(en.coverageShareOff), findsOneWidget);
      const map = CoverageTarget(
        id: '1',
        name: 'Valley map',
        url: 'https://maps.example/upload',
      );
      await app.act(() => sharing.saveTarget(map));
      await app.settle();
      expect(find.text(en.covShareOthers('Valley map')), findsOneWidget);
      await app.act(sharing.agreeAndStart);
      await app.settle();
      expect(
        find.text(
          '${en.coverageShareOn(en.coveragePrivacyDelayed)}\n'
          '${en.covShareOthers('Valley map')}',
        ),
        findsOneWidget,
      );
      c.read(coverModeProvider.notifier).raise();
      await app.settle();
      expect(find.textContaining('Valley map'), findsNothing);
      await app.close();
    });

    testWidgets('erasing also asks whether to stop sharing', (tester) async {
      final app = await open(tester, const CoverageShareScreen());
      final sharing = containerOf(
        tester,
        CoverageShareScreen,
      ).read(coverageSharingProvider.notifier);
      rig.answers[Uri.parse(coverageMapUrl).host] = (
        status: 200,
        body: '{"erased":3}',
      );
      await app.act(sharing.agreeAndStart);

      Future<void> erase(String answer) async {
        await app.scrollTo(find.text(en.coverageErase));
        await app.tap(find.text(en.coverageErase));
        await app.tap(find.byType(FilledButton).last);
        expect(find.text(en.covEraseAsk), findsOneWidget);
        await app.tap(find.text(answer));
        await app.settle();
      }

      await erase(en.cancel);
      expect(rig.posts, isEmpty);
      await erase(en.covEraseKeep);
      expect(rig.posts.single.url.path, '/v1/erase');
      expect(sharing.state.settings.enabled, isTrue);
      await erase(en.covEraseStop);
      expect(rig.posts, hasLength(2));
      expect(sharing.state.settings.enabled, isFalse);
      await app.close();
    });
  });
}
