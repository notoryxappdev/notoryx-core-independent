import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/contact_groups.dart';
import 'package:notoryx_core/app/node_routes.dart';
import 'package:notoryx_core/app/node_sort.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/contact_cleanup_screen.dart';
import 'package:notoryx_core/screens/contact_groups_screen.dart';
import 'package:notoryx_core/screens/nodes_tab.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

String _key(int byte) => PublicKey(List.filled(32, byte)).hex;

/// A contact as the radio reports it, last heard [ago].
List<int> _contact(
  String name,
  int keyByte, {
  Duration? ago,
  int hops = pathUnknown,
  bool favourite = false,
  NodeType type = NodeType.chat,
}) {
  final heard = ago == null
      ? 0
      : DateTime.now().subtract(ago).millisecondsSinceEpoch ~/ 1000;
  return contactFrame(
      name,
      keyByte: keyByte,
      type: type,
      lastAdvert: heard,
      lastModified: heard == 0 ? 1 : heard,
    )
    ..[34] = favourite ? 1 : 0
    ..[35] = hops;
}

void main() {
  /// The Nodes tab with [contacts] on the radio.
  Future<ConnectedApp> open(
    WidgetTester tester,
    List<List<int>> contacts, {
    Future<void> Function(ConnectedApp app)? before,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) => ConnectedApp.open(
    tester,
    home: (app) => Scaffold(body: NodesTab(radioKey: app.radioKey)),
    prepare: (radio) => radio.contacts
      ..clear()
      ..addAll(contacts),
    before: before,
    locale: locale,
    textScale: textScale,
  );

  /// The names in the list, from the top.
  List<String> names(WidgetTester tester) => [
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
      (tile.title! as Text).data!,
  ];

  Future<void> pick(ConnectedApp app, String choice) async {
    await app.tap(find.byKey(const ValueKey('nodes-menu')));
    await app.tap(
      find.ancestor(
        of: find.text(choice),
        matching: find.byWidgetPredicate((w) => w is PopupMenuItem),
      ),
    );
  }

  testWidgets('a group shows only the people in it', (tester) async {
    final app = await open(
      tester,
      [
        _contact('Ann', 1),
        _contact('Bo', 2, favourite: true),
        _contact('Ridge', 3, type: NodeType.repeater),
      ],
      before: (app) async {
        final groups = GroupEditor(app.store, app.radioKey);
        await groups.add('Family', members: {_key(1), _key(2)});
        await groups.add('Boat', members: {_key(9)});
        await app.store.saveDiscovered(
          app.radioKey,
          RadioContact(
            publicKey: PublicKey(List.filled(32, 7)),
            type: NodeType.chat,
            flags: 0,
            outPathLength: pathUnknown,
            outPath: const [],
            name: 'Passer by',
            lastAdvert: 0,
            latitude: null,
            longitude: null,
            lastModified: 0,
          ),
        );
      },
    );
    Finder chip(String name) => find.widgetWithText(ChoiceChip, name);
    bool lit(String name) => tester.widget<ChoiceChip>(chip(name)).selected;
    expect(names(tester), ['Bo', 'Ann', 'Ridge', 'Passer by']);
    expect(lit('All'), isTrue);

    await app.tap(chip('Family'));
    expect(names(tester), ['Bo', 'Ann']);
    expect((lit('All'), lit('Family'), lit('Boat')), (false, true, false));
    await app.tap(find.byKey(const Key('favourites-only')));
    expect(names(tester), ['Bo']);
    await app.tap(find.byKey(const Key('favourites-only')));

    // A kind of node and a group are one choice.
    await app.tap(chip('Repeaters'));
    expect(names(tester), ['Ridge']);
    expect(lit('Family'), isFalse);

    // Its only member isn't on this radio.
    await app.tap(chip('Boat'));
    expect(names(tester), isEmpty);
    expect(find.text('Nobody on this radio is in this group.'), findsOneWidget);
    await app.tap(find.text('Choose contacts'));
    expect(find.byType(ContactGroupScreen), findsOneWidget);
    await app.tap(find.text('Ridge'));
    await app.tap(find.byTooltip('Back'));
    await app.settle();
    expect(names(tester), ['Ridge']);

    // Everyone is back when the group goes.
    await tester.runAsync(() async {
      final groups = GroupEditor(app.store, app.radioKey);
      final boat = await app.store.setting('contact_groups:${app.radioKey}');
      final id = RegExp(r'"id":"(\d+)","name":"Boat"').firstMatch(boat!)!;
      await groups.remove(id.group(1)!);
    });
    await app.settle();
    expect(chip('Boat'), findsNothing);
    expect(lit('All'), isTrue);
    expect(names(tester), hasLength(4));
    await app.close();
  });

  Future<void> hear(ConnectedApp app, String name, int keyByte) =>
      app.store.saveDiscovered(
        app.radioKey,
        RadioContact(
          publicKey: PublicKey(List.filled(32, keyByte)),
          type: NodeType.chat,
          flags: 0,
          outPathLength: pathUnknown,
          outPath: const [],
          name: name,
          lastAdvert: 0,
          latitude: null,
          longitude: null,
          lastModified: 0,
        ),
      );

  testWidgets('a heard node just added can be taken back', (tester) async {
    final app = await open(tester, [
      _contact('Ann', 1),
    ], before: (app) => hear(app, 'Passer by', 7));
    await app.tap(find.widgetWithText(TextButton, 'Add'));
    expect(app.radio.contacts, hasLength(2));
    await app.tap(find.text('Undo'));
    expect(app.radio.contacts, hasLength(1));
    final heard = await app.run(() => app.store.discoveredNow(app.radioKey));
    expect(heard.single.name, 'Passer by');
    expect(names(tester), ['Ann', 'Passer by']);
    await app.close();
  });

  testWidgets('all heard nodes can be deleted, and brought back', (
    tester,
  ) async {
    final app = await open(
      tester,
      [_contact('Ann', 1)],
      before: (app) async {
        await hear(app, 'Passer by', 7);
        await hear(app, 'Stranger', 8);
      },
    );
    final button = find.byKey(const ValueKey('heard-delete-all'));
    await app.tap(button);
    expect(find.textContaining('(2)'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(names(tester), hasLength(3));

    await app.tap(button);
    await app.tap(find.text('Delete'));
    expect(names(tester), ['Ann']);
    expect(button, findsNothing);
    await app.tap(find.text('Undo'));
    expect(names(tester), hasLength(3));
    await app.close();
  });

  testWidgets('without groups there is nothing extra to see', (tester) async {
    final app = await open(tester, [_contact('Ann', 1)]);
    expect(find.byType(ChoiceChip), findsNWidgets(NodeFilter.values.length));
    await pick(app, 'Groups');
    expect(find.byType(ContactGroupsScreen), findsOneWidget);
    await app.close();
  });

  testWidgets('the order is chosen from the menu and remembered', (
    tester,
  ) async {
    final contacts = [
      _contact('Ann', 1, hops: 3),
      _contact('Bo', 2, ago: const Duration(days: 3), hops: 0),
      _contact('Cy', 3, ago: const Duration(hours: 2)),
      _contact('Di', 4, ago: const Duration(days: 9), favourite: true),
    ];
    final app = await open(tester, contacts);
    expect(names(tester), ['Di', 'Ann', 'Bo', 'Cy']);
    expect(find.text('heard 2 h ago'), findsNothing);

    await pick(app, 'Last heard');
    expect(names(tester), ['Di', 'Cy', 'Bo', 'Ann']);
    expect(find.text('heard 2 h ago'), findsOneWidget);
    expect(find.text('stale · 3 days ago'), findsOneWidget);

    await pick(app, 'Fewest hops');
    expect(names(tester), ['Di', 'Bo', 'Ann', 'Cy']);
    await app.tap(find.byKey(const ValueKey('nodes-menu')));
    for (final item in tester.widgetList<CheckedPopupMenuItem<void>>(
      find.byWidgetPredicate((w) => w is CheckedPopupMenuItem),
    )) {
      expect(item.checked, (item.child! as Text).data == 'Fewest hops');
    }
    await app.close();

    final later = await open(
      tester,
      contacts,
      before: (app) => setNodeSort(app.store, NodeSort.hops),
    );
    expect(names(tester), ['Di', 'Bo', 'Ann', 'Cy']);
    await later.close();
  });

  testWidgets('a name like a favourite is marked', (tester) async {
    final app = await open(tester, [
      _contact('Ann Hill', 1, favourite: true),
      _contact('Ann Hi1l', 2),
      _contact('Bo', 3),
    ]);
    final mark = find.byTooltip('Check who this is');
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Ann Hi1l'),
        matching: mark,
      ),
      findsOneWidget,
    );
    expect(mark, findsOneWidget, reason: 'and nobody else');

    await app.tap(mark);
    expect(find.textContaining('your favourite Ann Hill'), findsOneWidget);
    await app.tap(find.text('I know them'));
    expect(find.textContaining('your favourite Ann Hill'), findsNothing);
    expect(mark, findsNothing);
    await app.close();
  });

  testWidgets('the menu leads to making room', (tester) async {
    final app = await open(tester, [_contact('Ann', 1)]);
    await pick(app, 'Make room for contacts');
    expect(find.byType(ContactCleanupScreen), findsOneWidget);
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
        [
          _contact('Repeater above the lake', 1, favourite: true, hops: 0),
          _contact(
            'Repeater above the 1ake',
            2,
            ago: const Duration(days: 4),
            hops: 12,
          ),
          _contact('Bo', 3, ago: const Duration(hours: 1)),
        ],
        before: (app) async {
          await setNodeSort(app.store, NodeSort.heard);
          await GroupEditor(
            app.store,
            app.radioKey,
          ).add('Repeaters along the northern ridge trail');
        },
        locale: Locale(language),
        textScale: 2,
      );
      await app.scrollTo(find.byIcon(Icons.people_alt_outlined));
      Future<void> scrollThrough() async {
        for (var i = 0; i < 4; i++) {
          expect(tester.takeException(), isNull);
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -300),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.takeException(), isNull);
      }

      await scrollThrough();
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
      await app.settle();
      await app.tap(find.byKey(const ValueKey('nodes-menu')));
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(5, 600));
      await app.settle();
      // The chip is wider than the screen, so its middle is out of sight.
      final chip = find.text('Repeaters along the northern ridge trail');
      await tester.ensureVisible(chip);
      await app.settle(2);
      await tester.tapAt(tester.getTopLeft(chip) + const Offset(20, 10));
      await app.settle();
      expect(find.byType(TextButton), findsOneWidget);
      await scrollThrough();
      await app.close();
    });
  }

  testWidgets('all routes can be forgotten, after a question', (tester) async {
    final app = await open(
      tester,
      [_contact('Ann', 1, hops: 1), _contact('Bo', 2, hops: 2)],
      before: (app) => setNodeRoute(
        app.store,
        app.radioKey,
        _key(2),
        const NodeRoute.keep([7, 8], hashBytes: 1),
      ),
    );
    await pick(app, 'Forget all routes');
    await app.tap(find.text('Cancel'));
    expect(app.radio.pathResets, 0);

    await pick(app, 'Forget all routes');
    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const ValueKey('forget-kept-too')),
          )
          .value,
      isFalse,
    );
    await app.tap(find.text('Forget'));
    await app.settle();
    expect(app.radio.pathResets, 1);
    expect(find.text('1 route forgotten'), findsOneWidget);
    await app.close();
  });

  testWidgets('the contacts can be read from the radio again', (tester) async {
    final app = await open(tester, [_contact('Ann', 1)]);
    app.radio.contacts.add(_contact('Cy', 3));
    await pick(app, 'Read contacts from the radio again');
    await app.settle();
    expect(app.radio.getContactsSince.last, isNull);
    expect(names(tester), contains('Cy'));
    expect(find.text('Contacts read from the radio: 2'), findsOneWidget);

    await app.setConnected(false);
    await app.tap(find.byKey(const ValueKey('nodes-menu')));
    expect(find.text('Read contacts from the radio again'), findsNothing);
    expect(find.text('Forget all routes'), findsNothing);
    await app.close();
  });
}
