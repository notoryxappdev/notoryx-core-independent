// The share buttons beside the save buttons, and the coordinate sheet.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/map_app.dart';
import 'package:notoryx_core/app/sharing.dart';
import 'package:notoryx_core/widgets/share_button.dart';
import 'package:notoryx_core/screens/coordinates_view.dart';

import '../support/connected_app.dart';
import '../support/fake_share_sheet.dart';

void main() {
  late Directory cache;
  late FakeShareSheet sheet;

  setUp(() {
    cache = Directory.systemTemp.createTempSync('share_buttons');
    sheet = FakeShareSheet();
    addTearDown(() => cache.deleteSync(recursive: true));
  });

  group('a share button', () {
    late List<String> saved;
    late List<bool?> answers;

    Future<ConnectedApp> open(WidgetTester tester) {
      saved = [];
      answers = [];
      return ConnectedApp.open(
        tester,
        overrides: sheet.overrides(cache),
        home: (_) => Scaffold(
          body: Center(
            child: ShareButton(
              onShare: (from) async => answers.add(
                await handOver(
                  from,
                  (name, _) async {
                    saved.add(name);
                    return true;
                  },
                  'walk.csv',
                  utf8.encode('a,b'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Future<void> tapShare(WidgetTester tester, ConnectedApp app) async {
      await tester.runAsync(() async {
        await tester.tap(find.byType(ShareButton));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await app.settle();
    }

    testWidgets('hands the file over from where the button is', (tester) async {
      final app = await open(tester);
      final button = tester.getRect(find.byType(OutlinedButton));
      await tapShare(tester, app);
      expect(sheet.files.single.name, 'walk.csv');
      expect(utf8.decode(sheet.files.single.bytes), 'a,b');
      expect(sheet.files.single.anchor.overlaps(button), isTrue);
      expect(saved, isEmpty);
      expect(answers, [null]);
      await app.close();
    });

    testWidgets('closing the sheet saves nothing and says nothing', (
      tester,
    ) async {
      sheet.answer = ShareOutcome.cancelled;
      final app = await open(tester);
      await tapShare(tester, app);
      expect(saved, isEmpty);
      expect(answers, [null]);
      await app.close();
    });

    testWidgets('saves when the sheet can not open', (tester) async {
      sheet.answer = ShareOutcome.unavailable;
      final app = await open(tester);
      await tapShare(tester, app);
      expect(saved, ['walk.csv']);
      expect(answers, [true]);
      await app.close();
    });

    testWidgets('is not there on a device without a sheet', (tester) async {
      sheet.exists = false;
      final app = await open(tester);
      expect(find.byType(OutlinedButton), findsNothing);
      await app.close();
    });
  });

  group('the coordinate sheet', () {
    late List<Uri> opened;
    var works = true;

    Future<ConnectedApp> open(WidgetTester tester) async {
      opened = [];
      final app = await ConnectedApp.open(
        tester,
        overrides: [
          ...sheet.overrides(cache),
          mapAppLauncherProvider.overrideWithValue((uri) async {
            opened.add(uri);
            return works;
          }),
        ],
        home: (_) => Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showCoordinatesSheet(context, const LatLng(35.25, -80.5)),
              child: const Text('where'),
            ),
          ),
        ),
      );
      return app;
    }

    Future<void> openMap(WidgetTester tester, ConnectedApp app) async {
      await tester.tap(find.text('where'));
      await app.settle();
      final tile = find.byKey(const ValueKey('open-in-map-app'));
      await tester.ensureVisible(tile);
      await tester.pump();
      await tester.tap(tile);
      await app.settle();
    }

    testWidgets('warns once before the map app gets the place', (tester) async {
      works = true;
      final app = await open(tester);
      await openMap(tester, app);
      expect(opened, isEmpty);
      await tester.tap(find.text('Cancel'));
      await app.settle();
      expect(opened, isEmpty);
      await tester.tap(find.byKey(const ValueKey('open-in-map-app')));
      await app.settle();
      await tester.tap(find.byKey(const ValueKey('map-app-go')));
      await app.settle();
      expect(opened, hasLength(1));
      expect(find.byKey(const ValueKey('open-in-map-app')), findsNothing);
      await openMap(tester, app);
      expect(opened, hasLength(2));
      await app.close();
    });

    testWidgets('says when no app could open it', (tester) async {
      works = false;
      final app = await open(tester);
      await app.run(() => app.store.saveSetting(mapAppToldSetting, '1'));
      await openMap(tester, app);
      expect(find.text('No app could open the map.'), findsOneWidget);
      await app.close();
    });

    testWidgets('shares the place as text', (tester) async {
      final app = await open(tester);
      await tester.tap(find.text('where'));
      await app.settle();
      final tile = find.byKey(const ValueKey('share-coordinates'));
      await tester.ensureVisible(tile);
      await tester.pump();
      await tester.tap(tile);
      await app.settle();
      expect(sheet.texts.single, contains('35.25'));
      await app.close();
    });
  });
}
