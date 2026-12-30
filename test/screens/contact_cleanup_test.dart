import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/node_cleanup.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/contact_cleanup_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

const _title = 'Remove old contacts automatically';

/// A contact the radio last heard [daysAgo].
List<int> _contact(
  String name,
  int keyByte,
  int daysAgo, {
  bool favourite = false,
  NodeType type = NodeType.chat,
}) => contactFrame(
  name,
  keyByte: keyByte,
  type: type,
  lastModified:
      DateTime.now().subtract(Duration(days: daysAgo)).millisecondsSinceEpoch ~/
      1000,
)..[34] = favourite ? 1 : 0;

/// Two who are old enough to go, and two who stay.
List<List<int>> _contacts() => [
  _contact('Ann', 1, 0),
  _contact('Bo', 2, 45, favourite: true),
  _contact('Cy', 3, 41),
  _contact('Dam', 4, 62, type: NodeType.repeater),
];

DiscoveredData _gone(String name, int keyByte) => DiscoveredData(
  radioKey: '',
  publicKey: PublicKey(List.filled(32, keyByte)).hex,
  name: name,
  type: NodeType.chat.value,
  lastAdvert: 0,
  heardAt: 0,
);

void main() {
  Future<ConnectedApp> open(
    WidgetTester tester, {
    String? radioKey,
    void Function(ScriptedRadio radio)? prepare,
    Future<void> Function(ConnectedApp app)? before,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) => ConnectedApp.open(
    tester,
    home: (app) => ContactCleanupScreen(radioKey: radioKey ?? app.radioKey),
    prepare: (radio) {
      radio.contacts
        ..clear()
        ..addAll(_contacts());
      prepare?.call(radio);
    },
    before: before,
    locale: locale,
    textScale: textScale,
  );

  Future<void> choose(ConnectedApp app, String choice) async {
    await app.tap(find.text(_title));
    await app.tap(find.text(choice));
  }

  /// Who the radio has, by the first byte of their key.
  Set<int> onRadio(ConnectedApp app) => {
    for (final c in app.radio.contacts) c[1],
  };

  Future<CleanupState> saved(WidgetTester tester, ConnectedApp app) async =>
      CleanupState.decode(
        await tester.runAsync<String?>(
          () => app.store.setting('node_cleanup:${app.radioKey}'),
        ),
      );

  testWidgets('shows who goes and asks, before anyone goes', (tester) async {
    final app = await open(tester);
    expect(find.textContaining('Off\n'), findsOneWidget);
    await choose(app, 'After 30 days');

    final dialog = find.byType(AlertDialog);
    Finder shown(String text) =>
        find.descendant(of: dialog, matching: find.text(text));
    expect(shown('Remove contacts not heard for 30 days?'), findsOneWidget);
    expect(shown('2 contacts are removed now:'), findsOneWidget);
    expect(shown('Dam'), findsOneWidget);
    expect(shown('not heard for 62 days'), findsOneWidget);
    expect(shown('Cy'), findsOneWidget);
    expect(shown('not heard for 41 days'), findsOneWidget);
    expect(shown('Ann'), findsNothing);
    expect(shown('Bo'), findsNothing);

    await app.tap(find.text('Cancel'));
    expect(onRadio(app), {1, 2, 3, 4});
    expect((await saved(tester, app)).days, 0);
    expect(find.textContaining('Off\n'), findsOneWidget);

    await choose(app, 'After 30 days');
    await app.tap(find.text('Turn on'));
    await app.settle();
    expect(onRadio(app), {1, 2});
    expect((await saved(tester, app)).days, 30);
    expect(find.textContaining('After 30 days\n'), findsOneWidget);
    expect(find.text('Last checked just now'), findsOneWidget);
    await app.close();
  });

  testWidgets('says so when nobody goes yet', (tester) async {
    final app = await open(tester);
    await choose(app, 'After 90 days');
    expect(find.text('Nobody is removed now.'), findsOneWidget);
    await app.tap(find.text('Turn on'));
    expect(onRadio(app), {1, 2, 3, 4});
    expect(find.textContaining('After 90 days\n'), findsOneWidget);
    expect(find.text('Removed automatically'), findsNothing);
    await app.close();
  });

  testWidgets('someone who went can be added back', (tester) async {
    final app = await open(tester);
    await choose(app, 'After 30 days');
    await app.tap(find.text('Turn on'));
    await app.settle();

    expect(find.text('2 contacts'), findsOneWidget);
    await app.tap(find.text('Removed automatically'));
    expect(
      find.text(
        'Your radio can also add them again by itself when it next hears them.',
      ),
      findsOneWidget,
    );
    expect(find.text('Repeater · just now'), findsOneWidget);
    await app.tap(find.byTooltip('Add Cy'));
    expect(onRadio(app), {1, 2, 3});
    expect(find.byTooltip('Add Cy'), findsNothing);
    expect(find.byTooltip('Add Dam'), findsOneWidget);
    expect(find.text('1 contact'), findsOneWidget);
    await app.close();
  });

  testWidgets('a radio that does not add everyone says so', (tester) async {
    final app = await open(
      tester,
      prepare: (radio) => radio.manualAdd = true,
      before: (app) => app.store.saveSetting(
        'node_cleanup:${app.radioKey}',
        CleanupState(removed: [(node: _gone('Eve', 9), at: DateTime.now())])
            .encode(),
      ),
    );
    await app.tap(find.text('Removed automatically'));
    expect(
      find.textContaining('some only come back if you add them here'),
      findsOneWidget,
    );
    await app.close();
  });

  testWidgets('says so when the radio stops it', (tester) async {
    final app = await open(tester);
    final answer = app.radio.link.onSend!;
    app.radio.link.onSend = (frame) =>
        frame.first == CommandCode.removeContact && frame[1] == 3
        ? [errorFrame(RadioErrorCode.fileIo)]
        : answer(frame);
    await choose(app, 'After 30 days');
    await app.tap(find.text('Turn on'));
    await app.settle();
    expect(find.textContaining('didn’t remove them all'), findsOneWidget);
    expect(onRadio(app), {1, 2, 3}, reason: 'the one before it went');
    expect(find.textContaining('After 30 days\n'), findsOneWidget);
    expect(find.text('1 contact'), findsOneWidget);
    await app.close();
  });

  testWidgets('turning it off keeps the list', (tester) async {
    final app = await open(
      tester,
      before: (app) => app.store.saveSetting(
        'node_cleanup:${app.radioKey}',
        CleanupState(
          days: 14,
          checked: DateTime.now(),
          since: DateTime.now(),
          removed: [(node: _gone('Eve', 9), at: DateTime.now())],
        ).encode(),
      ),
    );
    expect(
      find.textContaining('Nobody else is removed before'),
      findsOneWidget,
    );
    await choose(app, 'Off');
    expect(find.textContaining('Off\n'), findsOneWidget);
    expect(find.textContaining('Nobody else is removed before'), findsNothing);
    expect(find.textContaining('Last checked'), findsNothing);
    expect(find.text('Removed automatically'), findsOneWidget);
    expect((await saved(tester, app)).days, 0);
    await app.close();
  });

  testWidgets('needs the radio it is about', (tester) async {
    final app = await open(tester, radioKey: 'ab' * 32);
    await choose(app, 'After 7 days');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Connect to the radio first.'), findsOneWidget);
    await app.close();
  });

  testWidgets('picking who to remove by hand still works', (tester) async {
    final app = await open(tester);
    await app.scrollTo(find.text('Pick oldest 10'));
    await app.tap(find.text('Pick oldest 10'));
    await app.scrollTo(find.widgetWithText(CheckboxListTile, 'Ann'));
    await app.tap(find.widgetWithText(CheckboxListTile, 'Ann'));
    await app.tap(find.text('Remove 2'));
    await app.tap(find.text('Remove'));
    expect(onRadio(app), {1, 2});
    expect(find.text('Removed 2.'), findsOneWidget);
    expect(find.text('Removed automatically'), findsNothing);
    await app.close();
  });

  for (final language in ['en', 'de', 'fi']) {
    testWidgets('fits a narrow phone with large text in $language', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await open(
        tester,
        prepare: (radio) =>
            radio.contacts.add(_contact('Repeater above the long lake', 5, 80)),
        before: (app) => app.store.saveSetting(
          'node_cleanup:${app.radioKey}',
          CleanupState(
            days: 14,
            checked: DateTime.now(),
            since: DateTime.now(),
            removed: [
              (
                node: _gone('Weather station on the hill', 9),
                at: DateTime.now(),
              ),
            ],
          ).encode(),
        ),
        locale: Locale(language),
        textScale: 2,
      );
      Future<void> scrollThrough(Finder scrollable) async {
        for (var i = 0; i < 8; i++) {
          expect(tester.takeException(), isNull);
          await tester.drag(scrollable, const Offset(0, -250));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.takeException(), isNull);
      }

      final page = find.byType(Scrollable).first;
      await app.scrollTo(find.byType(ExpansionTile));
      await app.tap(find.byType(ExpansionTile));
      await scrollThrough(page);
      await tester.drag(page, const Offset(0, 5000));
      await app.settle();
      await app.tap(find.byIcon(Icons.expand_more).first);
      await scrollThrough(find.byType(Scrollable).last);
      // The last choice: 90 days.
      await app.tap(find.byIcon(Icons.radio_button_unchecked).last);
      await scrollThrough(find.byType(Scrollable).last);
      expect(find.byType(FilledButton), findsWidgets);
      await app.close();
    });
  }
}
