// Finding the right person in a long list of contacts.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/screens/safety_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

void main() {
  Future<ConnectedApp> open(WidgetTester tester, {required int people}) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const SafetyScreen(),
      prepare: (radio) {
        for (var i = 2; i <= people; i++) {
          radio.contacts.add(
            contactFrame('Hiker $i', keyByte: i, lastModified: 10 + i),
          );
        }
      },
    );
    await app.tap(find.text('Add trip contact'));
    return app;
  }

  final search = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(TextField),
  );

  testWidgets('a long list can be searched', (tester) async {
    final app = await open(tester, people: 120);
    await tester.enterText(search, 'HIKER 77');
    await app.settle();
    expect(find.byType(SimpleDialogOption), findsOneWidget);
    await tester.enterText(search, 'nobody at all');
    await app.settle();
    expect(find.byType(SimpleDialogOption), findsNothing);
    expect(find.text('No matches'), findsOneWidget);
    await tester.enterText(search, 'hiker 77');
    await app.settle();
    await app.tap(find.byType(SimpleDialogOption));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Hiker 77'), findsOneWidget);
    final kept = await app.run(() => app.store.setting(tripContactsSetting));
    expect(kept, contains('4d' * 32));
    await app.close();
  });

  testWidgets('a short list has no search box', (tester) async {
    final app = await open(tester, people: 3);
    expect(search, findsNothing);
    expect(find.byType(SimpleDialogOption), findsNWidgets(3));
    await app.close();
  });

  testWidgets('it fits a small screen with large text and the keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await ConnectedApp.open(
      tester,
      textScale: 2,
      home: (_) => const SafetyScreen(),
      prepare: (radio) {
        for (var i = 2; i <= 30; i++) {
          radio.contacts.add(
            contactFrame('Hiker $i', keyByte: i, lastModified: 10 + i),
          );
        }
      },
    );
    await app.scrollTo(find.text('Add trip contact'));
    await app.tap(find.text('Add trip contact'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await app.settle();
    expect(tester.takeException(), isNull);
    await app.close();
  });
}
