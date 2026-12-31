import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/demo.dart';
import 'package:notoryx_core/app/map_download.dart';
import 'package:notoryx_core/app/map_packs.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/coverage_share_screen.dart';
import 'package:notoryx_core/screens/demo_gate.dart';
import 'package:notoryx_core/screens/demo_layer.dart';
import 'package:notoryx_core/screens/hexagons_screen.dart';
import 'package:notoryx_core/screens/map_tab.dart';
import 'package:notoryx_core/screens/ota_update_screen.dart';
import 'package:notoryx_core/screens/rule_edit_screen.dart';
import 'package:notoryx_core/screens/sarneg/sarneg_ui.dart';
import 'package:notoryx_core/screens/tools_screen.dart';
import 'package:notoryx_core/screens/trip_brief_screen.dart';
import 'package:notoryx_core/screens/trip_plan_screen.dart';

/// Fails the test when the real code words are asked for.
class _Untouched implements SarnegStorage {
  int asked = 0;

  @override
  Future<String?> read() async {
    asked++;
    return null;
  }

  @override
  Future<void> write(String? json) async => asked++;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late ProviderContainer demo;

  setUp(() {
    db = MeshDatabase.inMemory();
    demo = ProviderContainer(overrides: demoOverrides(db, leave: () {}));
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> show(
    WidgetTester tester,
    Widget page, {
    Brightness brightness = Brightness.light,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: demo,
        child: MaterialApp(
          theme: ThemeData(brightness: brightness),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: page,
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    expect(tester.takeException(), isNull);
    demo.dispose();
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  final pages = <String, Widget Function()>{
    for (final tool in allTools)
      if (demoHiddenTools.contains(tool.id)) tool.id: tool.page,
    // Opened from those, or from a page that is part of the demo.
    'coverage sharing': () => const CoverageShareScreen(),
    'hexagons': () => const HexagonsScreen(),
    'rule': () => const RuleEditScreen(),
    'trip plan': () => const TripPlanScreen(radioKey: 'aa'),
    'trip brief': () => const TripBriefScreen(),
    'code word import': () => const SarnegImportScreen(),
    'radio update': () => const OtaUpdateScreen(
      deviceId: 'aa',
      deviceName: 'x',
      firmwareVersionCode: 99,
    ),
  };
  test('every hidden tool has a page to check', () {
    expect(pages.keys, containsAll(demoHiddenTools));
  });
  for (final MapEntry(key: name, value: page) in pages.entries) {
    testWidgets('$name refuses in the demo, however it is opened', (
      tester,
    ) async {
      await show(tester, page());
      expect(
        name == 'connection'
            ? find.byType(DemoConnectionPage)
            : find.byType(DemoGate),
        findsOneWidget,
      );
      expect(find.byType(Scaffold), findsOneWidget);
      await close(tester);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('a ${brightness.name} map says why it has no background', (
      tester,
    ) async {
      await show(
        tester,
        const Scaffold(body: MapTab(radioKey: 'aa')),
        brightness: brightness,
      );
      expect(
        find.text('No map background: the demo downloads nothing.'),
        findsOneWidget,
      );
      expect(find.byType(TileLayer), findsNothing);
      expect(
        find.ancestor(
          of: find.byType(DemoMapNote),
          matching: find.byType(ColorFiltered),
        ),
        findsNothing,
      );
      await close(tester);
    });
  }

  testWidgets('chats never touch the real code words', (tester) async {
    final real = SarnegKeys.instance;
    final storage = _Untouched();
    SarnegKeys.instance = SarnegKeys(storage: storage);
    addTearDown(() => SarnegKeys.instance = real);
    final text = TextEditingController();
    addTearDown(text.dispose);
    late BuildContext inside;
    await show(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) {
            inside = context;
            return Column(
              children: [
                SarnegComposeButton(controller: text),
                SarnegDecodeLine(text: '[SARNEG] ABCD', at: DateTime(2026)),
              ],
            );
          },
        ),
      ),
    );
    expect(find.byType(IconButton), findsNothing);
    expect(await showSarnegComposeSheet(inside), isNull);
    expect(storage.asked, 0);
    await close(tester);
  });

  testWidgets('map files are not deleted from the demo', (tester) async {
    // Even if a real folder were handed out.
    final real = Directory.systemTemp.createTempSync('demo_gate');
    addTearDown(() => real.deleteSync(recursive: true));
    final map = File('${real.path}/x.mbtiles')..writeAsBytesSync([1]);
    demo.dispose();
    demo = ProviderContainer(
      overrides: [
        demoModeProvider.overrideWithValue(true),
        databaseProvider.overrideWithValue(db),
        mapPackDirProvider.overrideWith((ref) => real),
        mapAreaDirProvider.overrideWith((ref) => real),
      ],
    );
    late WidgetRef ref;
    await show(
      tester,
      Consumer(
        builder: (_, r, _) {
          ref = r;
          return const SizedBox();
        },
      ),
    );
    await tester.runAsync(() async {
      for (final delete in [deleteMapPack, deleteMapArea]) {
        await expectLater(
          delete(ref, 'x.mbtiles').timeout(const Duration(seconds: 2)),
          throwsA(isA<NotInDemo>()),
        );
      }
    });
    expect(map.existsSync(), isTrue);
    await close(tester);
  });
}
