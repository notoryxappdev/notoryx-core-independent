import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/contact_groups.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/contact_groups_screen.dart';
import 'package:notoryx_core/screens/node_details.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

String _key(int byte) => PublicKey(List.filled(32, byte)).hex;

/// Opens the details of the contact whose key is made of [byte].
class _DetailsButton extends ConsumerWidget {
  const _DetailsButton(this.app, this.byte);

  final ConnectedApp app;
  final int byte;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: Center(
      child: TextButton(
        onPressed: () async {
          final contact = await app.store.contact(app.radioKey, _key(byte));
          if (!context.mounted) return;
          await showNodeDetails(context, ref, nodeFromContact(contact!));
        },
        child: const Text('open'),
      ),
    ),
  );
}

void main() {
  Future<ConnectedApp> open(
    WidgetTester tester, {
    Widget Function(ConnectedApp app)? home,
    Future<void> Function(ConnectedApp app)? before,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) => ConnectedApp.open(
    tester,
    home: home ?? (app) => ContactGroupsScreen(radioKey: app.radioKey),
    prepare: (radio) => radio.contacts.addAll([
      contactFrame('Bo', keyByte: 2, lastModified: 10),
      contactFrame(
        'Ridge',
        keyByte: 3,
        lastModified: 10,
        type: NodeType.repeater,
      ),
    ]),
    before: before,
    locale: locale,
    textScale: textScale,
  );

  Future<void> back(ConnectedApp app) async {
    await app.tap(find.byTooltip('Back'));
    await app.settle(); // until the page has gone
  }

  /// Each group's members, by its name.
  Future<Map<String, Set<String>>> saved(
    WidgetTester tester,
    ConnectedApp app,
  ) async {
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    final sub = container.listen(
      contactGroupsProvider(app.radioKey),
      (_, _) {},
    );
    await app.settle(2);
    final groups = sub.read().requireValue;
    sub.close();
    return {for (final g in groups) g.name: g.members};
  }

  testWidgets('make a group, choose who is in it, rename and remove it', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.textContaining('No groups yet'), findsOneWidget);

    await app.tap(find.text('New group'));
    await tester.enterText(find.byType(TextField), '  Family ');
    await app.tap(find.text('Save'));

    // Straight on to choosing who is in it.
    expect(find.widgetWithText(AppBar, 'Family'), findsOneWidget);
    await app.tap(find.text('Bo'));
    await tester.enterText(find.byType(TextField), 'ali');
    await app.settle(2);
    expect(find.text('Bo'), findsNothing);
    await app.tap(find.text('Alice'));
    expect(await saved(tester, app), {
      'Family': {_key(1), _key(2)},
    });
    await tester.enterText(find.byType(TextField), 'nobody');
    await app.settle(2);
    expect(find.text('No nodes match'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');
    await app.settle(2);
    await app.tap(find.text('Alice')); // and out again

    await app.tap(find.byTooltip('Rename group'));
    await tester.enterText(find.byType(TextField).last, 'Home');
    await app.tap(find.text('Save'));
    expect(find.widgetWithText(AppBar, 'Home'), findsOneWidget);

    await back(app);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('1 contact'), findsOneWidget);

    await app.tap(find.text('Home'));
    await app.tap(find.byTooltip('Remove group'));
    expect(find.text('Remove the group Home?'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(await saved(tester, app), {
      'Home': {_key(2)},
    });
    await app.tap(find.byTooltip('Remove group'));
    await app.tap(find.text('Remove'));
    expect(find.textContaining('No groups yet'), findsOneWidget);
    expect(await saved(tester, app), isEmpty);
    expect(app.radio.contacts, hasLength(3), reason: 'the contacts stay');
    await app.close();
  });

  testWidgets('a name that cannot be used stays to be changed', (tester) async {
    final app = await open(
      tester,
      before: (app) => GroupEditor(app.store, app.radioKey).add('Family'),
    );
    await app.tap(find.text('New group'));
    await app.tap(find.text('Save'));
    expect(find.text('Give the group a name.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'family');
    await app.settle(2);
    expect(find.text('Give the group a name.'), findsNothing);
    await app.tap(find.text('Save'));
    expect(
      find.text('You already have a group called family.'),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextField, 'family'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect((await saved(tester, app)).keys, ['Family']);
    await app.close();
  });

  testWidgets('someone who left the radio is in again when they are back', (
    tester,
  ) async {
    final app = await open(
      tester,
      before: (app) => GroupEditor(
        app.store,
        app.radioKey,
      ).add('Family', members: {_key(1), _key(2)}),
    );
    final bo = PublicKey(List.filled(32, 2));
    expect(find.text('2 contacts'), findsOneWidget);
    await tester.runAsync(() => app.sync.removeContact(bo));
    await app.settle();
    expect(find.text('1 contact'), findsOneWidget);

    // Changing the group meanwhile doesn't lose their place.
    await app.tap(find.text('Family'));
    expect(find.text('Bo'), findsNothing);
    await app.tap(find.text('Ridge'));
    await back(app);
    expect(find.text('2 contacts'), findsOneWidget);
    await tester.runAsync(
      () => app.sync.addContact(publicKey: bo, name: 'Bo', type: NodeType.chat),
    );
    await app.settle();
    expect(find.text('3 contacts'), findsOneWidget);
    await app.close();
  });

  testWidgets('from the details of a node', (tester) async {
    final app = await open(
      tester,
      home: (app) => _DetailsButton(app, 2),
      before: (app) => GroupEditor(app.store, app.radioKey).add('Trail'),
    );
    await app.tap(find.text('open'));
    expect(find.text('Not in a group'), findsOneWidget);

    await app.tap(find.text('Groups'));
    expect(find.text('Groups for Bo'), findsOneWidget);
    await app.tap(find.text('Trail'));
    await app.tap(find.text('New group'));
    await tester.enterText(find.byType(TextField), 'Family');
    await app.tap(find.text('Save'));
    final family = find.widgetWithText(CheckboxListTile, 'Family');
    expect(tester.widget<CheckboxListTile>(family).value, isTrue);
    await app.tap(find.text('Close'));
    expect(find.text('Family, Trail'), findsOneWidget);
    expect(await saved(tester, app), {
      'Family': {_key(2)},
      'Trail': {_key(2)},
    });

    await app.tap(find.text('Groups'));
    await app.tap(find.text('Trail').last);
    await app.tap(find.text('Close'));
    expect(find.text('Family'), findsOneWidget);
    await app.close();
  });

  for (final language in ['en', 'de']) {
    testWidgets('fits a narrow phone with large text in $language', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const long = 'Repeaters along the northern ridge trail';
      Future<void> fill(ConnectedApp app) async {
        final groups = GroupEditor(app.store, app.radioKey);
        await groups.add(long, members: {_key(1)});
        await groups.add('Family', members: {_key(1)});
      }

      Future<void> scrollThrough(Finder scrollable) async {
        for (var i = 0; i < 4; i++) {
          expect(tester.takeException(), isNull);
          await tester.drag(scrollable, const Offset(0, -300));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.takeException(), isNull);
      }

      final app = await open(
        tester,
        before: fill,
        locale: Locale(language),
        textScale: 2,
      );
      await app.tap(find.byType(FloatingActionButton));
      await tester.enterText(find.byType(TextField), long);
      await app.tap(find.byType(FilledButton)); // the name is taken
      await scrollThrough(find.byType(Scrollable).last);
      await app.tap(find.byType(TextButton));
      await app.tap(find.text(long));
      await scrollThrough(
        find
            .descendant(
              of: find.byType(ContactGroupScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await app.tap(find.byIcon(Icons.delete_outline));
      await scrollThrough(find.byType(Scrollable).last);
      await app.close();

      final details = await open(
        tester,
        home: (app) => _DetailsButton(app, 1),
        before: fill,
        locale: Locale(language),
        textScale: 2,
      );
      await details.tap(find.text('open'));
      await scrollThrough(find.byType(Scrollable).last);
      await details.tap(find.text('Family, $long'));
      await scrollThrough(find.byType(Scrollable).last);
      await details.close();
    });
  }
}
