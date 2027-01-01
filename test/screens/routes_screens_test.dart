import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/contacts_export.dart';
import 'package:notoryx_core/app/message_paths.dart';
import 'package:notoryx_core/app/node_import.dart';
import 'package:notoryx_core/app/route_history.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/contacts_export_screen.dart';
import 'package:notoryx_core/screens/corridor_preview_screen.dart';
import 'package:notoryx_core/screens/map_list_screen.dart';
import 'package:notoryx_core/screens/map_tab.dart' show mapTilesProvider;
import 'package:notoryx_core/screens/node_import_screen.dart';
import 'package:notoryx_core/screens/path_map_screen.dart';
import 'package:notoryx_core/screens/route_screen.dart';
import 'package:notoryx_core/screens/tools_screen.dart';
import 'package:notoryx_core/screens/trace_pick_screen.dart';
import 'package:notoryx_core/screens/node_page.dart';
import 'package:notoryx_core/screens/typed_trace_screen.dart';

import '../support/connected_app.dart';
import '../support/mesh_packets.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

final noTiles = mapTilesProvider.overrideWithValue(null);

/// A radio at a place, with one repeater near it and one that shares none.
void someRepeaters(ScriptedRadio radio) => radio
  ..latitude = 35.0
  ..longitude = -80.0
  ..contacts.addAll([
    contactFrame(
      'Ridge Relay',
      keyByte: 0xA1,
      type: NodeType.repeater,
      latitude: 35.1,
      longitude: -80.0,
      lastModified: 2,
    ),
    contactFrame(
      'Hill Relay',
      keyByte: 0xB2,
      type: NodeType.repeater,
      latitude: 35.1,
      longitude: -80.1,
      lastModified: 3,
    ),
    contactFrame(
      'Barn',
      keyByte: 0xC3,
      type: NodeType.repeater,
      lastModified: 4,
    ),
  ]);

/// The commands of [traces] without their tag: just the IDs.
List<String> ids(ScriptedRadio radio) => [
  for (final t in radio.traces) toHex(Uint8List.fromList(t.sublist(10))),
];

void main() {
  group('the path map', () {
    Future<ConnectedApp> open(
      WidgetTester tester, {
      List<List<String>> paths = const [
        ['a1', 'c3', 'd4'],
      ],
      bool still = false,
    }) => ConnectedApp.open(
      tester,
      prepare: someRepeaters,
      overrides: [noTiles],
      home: (app) => Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: PathMapScreen(
            radioKey: app.radioKey,
            title: 'Path',
            paths: paths,
            start: (label: 'You', at: const LatLng(35, -80)),
            end: (label: 'Sam', at: const LatLng(35.2, -80)),
          ),
        ),
      ),
    );
    bool at(WidgetTester tester, int stop) => tester
        .widgetList<ListTile>(
          find.byKey(ValueKey('anim-stop-$stop'), skipOffstage: false),
        )
        .single
        .selected;

    testWidgets('walks by itself once asked, and pauses', (tester) async {
      final app = await open(tester);
      expect(at(tester, 0), isTrue);
      await tester.pump(const Duration(seconds: 3));
      expect(at(tester, 0), isTrue, reason: 'nothing moves on opening');
      await tester.tap(find.byTooltip('Play'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1200));
      expect(at(tester, 1), isTrue);
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(at(tester, 1), isTrue);
      await tester.tap(find.byTooltip('Play again'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 9));
      expect(at(tester, 4), isTrue);
      expect(find.byTooltip('Play'), findsOneWidget, reason: 'stops itself');
      await app.close();
    });

    testWidgets('steps, and lists hops without a position', (tester) async {
      final app = await open(tester);
      await tester.tap(find.byTooltip('Next stop'));
      await tester.pump();
      await tester.tap(find.byTooltip('Next stop'));
      await tester.pump();
      expect(at(tester, 2), isTrue);
      final list = find.descendant(
        of: find.byKey(const ValueKey('anim-list')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.textContaining('Barn'),
        100,
        scrollable: list,
      );
      expect(find.text('2. Barn (C3)'), findsOneWidget);
      expect(find.textContaining('Shares no position'), findsWidgets);
      await tester.tap(find.byTooltip('Previous stop'));
      await tester.pump();
      expect(at(tester, 1), isTrue);
      await app.close();
    });

    testWidgets('reduced motion leaves only the steps', (tester) async {
      final app = await open(tester, still: true);
      expect(find.byTooltip('Play'), findsNothing);
      expect(find.byTooltip('Next stop'), findsOneWidget);
      expect(find.textContaining('set to reduce motion'), findsOneWidget);
      await app.close();
    });

    testWidgets('the moving dot can be turned off for good', (tester) async {
      final app = await open(tester);
      await app.tap(find.byKey(const ValueKey('anim-on')));
      expect(find.byTooltip('Play'), findsNothing);
      expect(await app.run(() => app.store.setting('path_animation_off')), '1');
      await app.close();
    });

    testWidgets('an unknown hop can be named', (tester) async {
      // Nobody has D4, and with one place there is no map, only the list.
      final app = await ConnectedApp.open(
        tester,
        overrides: [noTiles],
        home: (app) => PathMapScreen(
          radioKey: app.radioKey,
          title: 'Path',
          paths: const [
            ['d4'],
          ],
          start: (label: 'You', at: null),
          end: (label: 'Sam', at: null),
        ),
      );
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.textContaining('Too few of these stops'), findsOneWidget);
      await app.tap(find.text('1. D4'));
      await tester.enterText(find.byType(TextField), 'Water tower');
      await app.tap(find.text('Save'));
      expect(find.text('1. Water tower (D4)'), findsOneWidget);
      await app.close();
    });
  });

  testWidgets('a channel message shows every way it was heard', (tester) async {
    const at = 1700000000;
    const message = Message(
      id: 1,
      radioKey: '',
      kind: MessageKind.channel,
      thread: 'c:0',
      outgoing: false,
      body: 'hi',
      senderName: 'Sam',
      sentAt: at,
      storedAt: 0,
      status: MessageStatus.received,
      attempts: 0,
      textType: 0,
    );
    final app = await ConnectedApp.open(
      tester,
      prepare: someRepeaters,
      overrides: [noTiles],
      before: (app) => saveMessagePaths(app.store, app.radioKey, {
        messagePathKey(0, at, 'Sam'): [
          (hops: const ['b2', 'a1'], snr: -3, count: 2),
          (hops: const ['a1'], snr: 4, count: 1),
        ],
      }),
      home: (app) => MessagePathScreen(
        message: message.copyWith(radioKey: app.radioKey),
        sender: 'Sam',
      ),
    );
    expect(find.text('Paths heard: 2'), findsOneWidget);
    expect(find.text('Path 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('anim-path-all')), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('anim-path-all')));
    await app.tap(find.byKey(const ValueKey('anim-path-1')));
    expect(tester.takeException(), isNull);
    await app.close();
  });

  testWidgets('paths are noted from what the radio hears', (tester) async {
    final secret = List.generate(16, (i) => i + 1);
    final app = await ConnectedApp.open(
      tester,
      home: (_) => Consumer(
        builder: (_, ref, _) {
          ref.watch(messagePathRecorderProvider);
          return const SizedBox();
        },
      ),
    );
    await app.run(
      () => app.store.saveChannels(app.radioKey, [
        ChannelInfo(
          index: 4,
          name: '#trail',
          secret: Uint8List.fromList(secret),
        ),
      ]),
    );
    await app.settle();
    for (final path in [
      [0xA1],
      [0xB2, 0xA1],
      [0xA1],
    ]) {
      app.radio.link.emit([
        PushCode.rxLog,
        20,
        -90 & 0xFF,
        ...postPacket('Sam: hi', secret: secret, at: 1700000000, path: path),
      ]);
    }
    await app.settle();
    await tester.pump(const Duration(seconds: 4));
    await app.settle();
    final id = pathInPacket(
      postPacket('Sam: hi', secret: secret, at: 1700000000),
      [
        Channel(
          radioKey: app.radioKey,
          slot: 4,
          name: '#trail',
          secret: Uint8List.fromList(secret),
        ),
      ],
    )!.id;
    expect(
      await app.run(() => app.store.setting('message_paths:${app.radioKey}')),
      '{"${messagePathKey(4, 1700000000, 'Sam')}":'
      '[["a1",5.0,2],["b2>a1",5.0,1],{"id":"$id"}]}',
    );
    await app.close();
  });

  testWidgets('a message without a path says so', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (app) => MessagePathScreen(
        message: Message(
          id: 1,
          radioKey: app.radioKey,
          kind: MessageKind.channel,
          thread: 'c:0',
          outgoing: false,
          body: 'hi',
          senderName: 'Sam',
          sentAt: 1700000000,
          storedAt: 0,
          status: MessageStatus.received,
          attempts: 0,
          textType: 0,
        ),
        sender: 'Sam',
      ),
    );
    expect(find.textContaining('Your radio heard no path'), findsOneWidget);
    await app.close();
  });

  group('a typed trace', () {
    Future<ConnectedApp> open(
      WidgetTester tester, {
      void Function(ScriptedRadio radio)? prepare,
    }) => ConnectedApp.open(
      tester,
      prepare: (radio) {
        someRepeaters(radio);
        prepare?.call(radio);
      },
      overrides: [noTiles],
      home: (_) => const TypedTraceScreen(),
    );
    final field = find.byKey(const ValueKey('ttrace-ids'));
    final send = find.byKey(const ValueKey('ttrace-send'));
    bool ready(WidgetTester tester) =>
        tester.widget<ButtonStyleButton>(send).onPressed != null;

    testWidgets('goes there and back only after a tap', (tester) async {
      final app = await open(tester);
      expect(ready(tester), isFalse);
      await tester.enterText(field, 'A1, C3');
      await app.settle();
      expect(
        find.text('You → Ridge Relay → Barn → Ridge Relay → You'),
        findsOneWidget,
      );
      expect(app.radio.traces, isEmpty);
      await app.tap(send);
      expect(ids(app.radio), ['a1c3a1']);
      await app.scrollTo(find.text('Show the path'));
      expect(find.text('Show the path'), findsOneWidget);
      await app.close();
    });

    testWidgets('names are refused in plain words', (tester) async {
      final app = await open(tester);
      await tester.enterText(field, 'Ridge Relay');
      await app.settle();
      expect(find.textContaining('Names don’t'), findsOneWidget);
      expect(ready(tester), isFalse);
      await tester.enterText(field, 'a1a1a1 d4d4d4');
      await app.settle();
      expect(find.textContaining('with ID D4D4D4'), findsOneWidget);
      await app.close();
    });

    testWidgets('one way: tries shorter until something answers', (
      tester,
    ) async {
      final app = await open(tester, prepare: (r) => r.traceReturns = false);
      await tester.enterText(field, 'A1 B2 C3');
      await app.tap(find.text('One way'));
      expect(find.textContaining('until you stop it'), findsOneWidget);
      await app.tap(send);
      for (var i = 0; i < 10 && app.radio.traces.length < 3; i++) {
        await app.settle(20);
      }
      await app.settle(40);
      expect(ids(app.radio), ['a1b2c3', 'a1b2', 'a1']);
      await app.scrollTo(find.textContaining('Nothing came back'));
      expect(find.textContaining('Nothing came back'), findsOneWidget);
      await app.close();
    });

    testWidgets('one way: Stop ends the tries', (tester) async {
      final app = await open(tester, prepare: (r) => r.traceReturns = false);
      await tester.enterText(field, 'A1 B2 C3');
      await app.tap(find.text('One way'));
      await tester.ensureVisible(send);
      await tester.pump();
      await tester.tap(send);
      await tester.pump();
      await tester.ensureVisible(find.text('Stop'));
      await tester.pump();
      await tester.tap(find.text('Stop'));
      await app.settle(60);
      expect(app.radio.traces, hasLength(1));
      expect(find.text('Stopped.'), findsOneWidget);
      await app.close();
    });

    testWidgets('can be picked on the map, which sends nothing', (
      tester,
    ) async {
      final app = await ConnectedApp.open(
        tester,
        prepare: someRepeaters,
        overrides: [noTiles],
        home: (_) => const TracePickScreen(),
      );
      await tester.tap(find.bySemanticsLabel('Ridge Relay'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Hill Relay'));
      await tester.pump();
      expect(find.text('Ridge Relay → Hill Relay'), findsOneWidget);
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(find.text('Ridge Relay'), findsOneWidget);
      await app.tap(find.text('One way'));
      expect(find.byType(TypedTraceScreen), findsOneWidget);
      expect(find.text('A1'), findsOneWidget);
      expect(app.radio.traces, isEmpty);
      await app.close();
    });
  });

  group('the corridor preview', () {
    Future<ConnectedApp> open(WidgetTester tester, {int? reason}) =>
        ConnectedApp.open(
          tester,
          prepare: (radio) {
            someRepeaters(radio);
            radio
              ..areaLimits = true
              ..areaReason = reason
              ..areaRoute = const [
                AreaCircle(latitude: 35.05, longitude: -80, radiusCode: 3),
                AreaCircle(latitude: 35.1, longitude: -80, radiusCode: 3),
              ];
          },
          overrides: [noTiles],
          home: (_) => const CorridorPreviewScreen(),
        );
    final ask = find.byKey(const ValueKey('corridor-ask'));

    testWidgets('asks the radio and tells what it says', (tester) async {
      final app = await open(tester, reason: 1 | 0x08 | 0x80);
      expect(tester.widget<FilledButton>(ask).onPressed, isNull);
      await tester.tapAt(
        tester.getCenter(find.byType(FlutterMap)) + const Offset(60, 40),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(app.radio.areaPlans, isEmpty);
      await app.tap(ask);
      expect(app.radio.areaPlans, hasLength(1));
      expect(app.radio.areaPlans.single, hasLength(10));
      final sheet = find.byType(Scrollable).last;
      for (final text in [
        'The way follows repeaters',
        'Repeaters inside: 1. Outside: 1.',
        'has few repeaters',
        'past the last repeater',
      ]) {
        await tester.scrollUntilVisible(
          find.textContaining(text),
          60,
          scrollable: sheet,
        );
        expect(find.textContaining(text), findsOneWidget);
      }
      // More coverage asks again by itself.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('corridor-wide')),
        -60,
        scrollable: sheet,
      );
      await app.tap(find.byKey(const ValueKey('corridor-wide')));
      expect(app.radio.areaPlans, hasLength(2));
      expect(app.radio.areaPlans.last.last, 2);
      await app.close();
    });

    testWidgets('its tools show only with corridor capable firmware', (
      tester,
    ) async {
      for (final can in [false, true]) {
        final app = await ConnectedApp.open(
          tester,
          prepare: (radio) => radio.areaLimits = can,
          home: (_) => const ToolsScreen(),
        );
        for (final id in ['Corridor preview', 'Area-limited']) {
          await tester.enterText(find.byType(TextField), id);
          await app.settle();
          expect(
            find.descendant(
              of: find.byType(ListTile),
              matching: find.textContaining(id),
            ),
            can ? findsOneWidget : findsNothing,
          );
        }
        await app.close();
      }
    });
  });

  group('importing nodes', () {
    final good = signedAdvert('Ridge Relay');
    final file = jsonEncode([
      {'public_key': 'd4' * 32, 'name': 'Far Relay', 'type': 2},
      {'public_key': 'a1' * 32, 'name': 'On the radio'},
      'meshcore://${toHex(good.packet)}',
    ]);
    Future<ConnectedApp> open(WidgetTester tester, List<Override> overrides) =>
        ConnectedApp.open(
          tester,
          prepare: someRepeaters,
          overrides: overrides,
          home: (_) => const NodeImportScreen(),
        );

    testWidgets('says what it found, and adds it after a tap', (tester) async {
      final app = await open(tester, [
        nodeFilePickerProvider.overrideWithValue(() async => utf8.encode(file)),
      ]);
      final writes = app.radio.contacts.length;
      await app.tap(find.byKey(const ValueKey('nodeio-file')));
      expect(find.text('New: 2'), findsOneWidget);
      expect(find.text('Already on your radio: 1'), findsOneWidget);
      expect(find.textContaining('Not verified: 1.'), findsOneWidget);
      Future<List<DiscoveredData>> list() async =>
          await app.run(() => app.store.watchDiscovered(app.radioKey).first);
      expect(await list(), isEmpty);
      await app.tap(find.byKey(const ValueKey('nodeio-add')));
      expect(find.text('Added: 2. Updated: 0.'), findsOneWidget);
      expect(await list(), hasLength(2));
      expect(app.radio.contacts, hasLength(writes));
      await app.close();
    });

    testWidgets('what nobody signed says so everywhere', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        prepare: someRepeaters,
        overrides: [noTiles],
        before: (app) => applyNodeImport(app.store, app.radioKey, [
          (
            publicKey: 'd4' * 32,
            name: 'Fake Relay',
            type: NodeType.repeater,
            latitude: 35.12,
            longitude: -80.02,
            lastSeen: null,
            proof: NodeProof.missing,
          ),
        ]),
        home: (app) => Builder(
          builder: (context) => Column(
            children: [
              for (final (name, screen) in [
                ('list', MapListScreen(radioKey: app.radioKey)),
                ('picker', const TracePickScreen()),
                (
                  'path',
                  PathMapScreen(
                    radioKey: app.radioKey,
                    title: 'Path',
                    paths: const [
                      ['d4'],
                    ],
                    start: (label: 'You', at: const LatLng(35, -80)),
                    end: (label: 'Sam', at: const LatLng(35.2, -80)),
                  ),
                ),
              ])
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(body: screen),
                    ),
                  ),
                  child: Text(name),
                ),
            ],
          ),
        ),
      );
      Future<void> back() async {
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await app.settle();
      }

      final semantics = tester.ensureSemantics();
      await app.tap(find.text('picker'));
      expect(find.bySemanticsLabel('Fake Relay, not verified'), findsOne);
      expect(find.bySemanticsLabel('Ridge Relay'), findsOne);
      await tester.tap(find.bySemanticsLabel('Fake Relay, not verified'));
      await app.settle();
      expect(find.text('Fake Relay (not verified)'), findsOne);
      semantics.dispose();
      await back();

      await app.tap(find.text('path'));
      expect(find.textContaining('isn’t verified'), findsOne);
      await back();

      await app.tap(find.text('list'));
      final row = find.ancestor(
        of: find.text('Fake Relay'),
        matching: find.byType(ListTile),
      );
      expect(find.textContaining('not verified'), findsOne);
      await app.tap(row);
      expect(
        find.descendant(
          of: find.byType(NodePage),
          matching: find.textContaining('not verified'),
        ),
        findsOne,
      );
      await back();
      await app.close();
    });

    testWidgets('says how many did not fit', (tester) async {
      final rows = [
        for (var i = 0; i < maxNodeImportRows + 2; i++)
          {'key': i.toRadixString(16).padLeft(64, '0')},
      ];
      final app = await open(tester, [
        nodeFilePickerProvider.overrideWithValue(
          () async => utf8.encode(jsonEncode(rows)),
        ),
      ]);
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('nodeio-file')));
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      await app.settle();
      expect(
        find.textContaining('$maxNodeImportRows, left out: 2'),
        findsOneWidget,
      );
      await app.close();
    });

    testWidgets('reads the clipboard, and says when it is no use', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? {'text': 'just some words'}
            : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final app = await open(tester, const []);
      await app.tap(find.byKey(const ValueKey('nodeio-clipboard')));
      expect(find.text('There are no nodes in it.'), findsOneWidget);
      await app.close();
    });
  });

  testWidgets('contacts are saved as GPX or CSV', (tester) async {
    final saved = <String, String>{};
    final app = await ConnectedApp.open(
      tester,
      prepare: someRepeaters,
      overrides: [
        contactsFileSaverProvider.overrideWithValue((name, bytes) async {
          saved[name.split('.').last] = utf8.decode(bytes);
          return true;
        }),
      ],
      home: (_) => const ContactsExportScreen(),
    );
    final save = find.byKey(const ValueKey('nodeio-save'));
    expect(find.text('Contacts in the file: 2'), findsOneWidget);
    await app.tap(save);
    expect('<wpt '.allMatches(saved['gpx']!), hasLength(2));
    expect(find.text('File saved.'), findsOneWidget);
    await app.tap(find.text('CSV for spreadsheets'));
    expect(find.text('Contacts in the file: 4'), findsOneWidget);
    await app.tap(save);
    expect(saved['csv'], contains('Barn,repeater,${'c3' * 32}'));
    await app.tap(find.byKey(const ValueKey('nodeio-people')));
    expect(find.text('Contacts in the file: 1'), findsOneWidget);
    await app.tap(find.text('GPX for maps'));
    expect(tester.widget<ButtonStyleButton>(save).onPressed, isNull);
    await app.close();
  });

  group('routes', () {
    Future<ConnectedApp> open(WidgetTester tester) async {
      final app = await ConnectedApp.open(
        tester,
        prepare: (radio) {
          someRepeaters(radio);
          final sam = contactFrame('Sam', keyByte: 0x42, lastModified: 9);
          sam[35] = 1;
          sam[36] = 0xA1;
          radio.contacts.add(sam);
        },
        overrides: [noTiles],
        before: (app) => changeRouteHistory(app.store, app.radioKey, (now) {
          final to = '42' * 32;
          var next = now;
          for (final worked in [true, false, false]) {
            next = next
                .withTry(
                  routeKey(to, ['a1'], 1),
                  worked: worked,
                  now: DateTime.now(),
                )
                .withTry(floodKey(to), worked: !worked, now: DateTime.now());
          }
          return next;
        }),
        home: (app) => StreamBuilder(
          stream: app.store.watchContacts(app.radioKey),
          builder: (_, contacts) => switch (contacts.data) {
            null => const SizedBox(),
            final list => RouteScreen(
              contact: list.firstWhere((c) => c.name == 'Sam'),
            ),
          },
        ),
      );
      return app;
    }

    testWidgets('say why they score as they do, and what cannot be measured', (
      tester,
    ) async {
      final app = await open(tester);
      expect(find.textContaining('The last link, to Sam'), findsOneWidget);
      await app.scrollTo(find.text('Measure each hop'));
      await app.tap(find.text('Measure each hop'));
      final history = RouteHistory.decode(
        await app.run(() => app.store.setting('route_history:${app.radioKey}')),
      );
      expect(history.links.keys, [linkKey('', 'a1')]);
      await app.scrollTo(
        find.textContaining('Deliveries 10 of 30: 1 of 3 got through'),
      );
      expect(
        find.textContaining('Length 17 of 20. Repeaters: 1'),
        findsOneWidget,
      );
      expect(find.textContaining('worked in the last day'), findsOneWidget);
      await app.scrollTo(find.textContaining('Got through 2 of 3 times'));
      await app.close();
    });

    testWidgets('flooding is confirmed first', (tester) async {
      final app = await open(tester);
      final flood = find.descendant(
        of: find.ancestor(
          of: find.text('Flood the mesh'),
          matching: find.byType(ListTile),
        ),
        matching: find.text('Use this route'),
      );
      await app.scrollTo(flood);
      await app.tap(flood);
      expect(find.text('Switch to flooding?'), findsOneWidget);
      await app.tap(find.text('Cancel'));
      expect(app.radio.pathResets, 0);
      await app.tap(flood);
      await app.tap(find.byKey(const ValueKey('flood-confirm')));
      expect(app.radio.pathResets, 1);
      // This radio still reports the old route, so it isn't called done.
      expect(
        find.text('Your radio didn’t take that route. Try again.'),
        findsOneWidget,
      );
      await app.close();
    });
  });

  // Long words, a narrow phone and large text together.
  for (final language in ['de', 'pl', 'ja']) {
    testWidgets('the new screens fit in $language', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final page in <Widget Function(ConnectedApp app)>[
        (_) => const TypedTraceScreen(initial: 'a1 b2', roundTrip: false),
        (_) => const TracePickScreen(),
        (_) => const CorridorPreviewScreen(),
        (_) => const NodeImportScreen(),
        (_) => const ContactsExportScreen(),
        (app) => PathMapScreen(
          radioKey: app.radioKey,
          title: 'Path',
          paths: const [
            ['a1', 'c3'],
            ['b2'],
          ],
          start: (label: 'You', at: const LatLng(35, -80)),
          end: (label: 'Sam', at: null),
        ),
      ]) {
        final app = await ConnectedApp.open(
          tester,
          prepare: someRepeaters,
          overrides: [noTiles],
          home: page,
          locale: Locale(language),
          textScale: 2,
        );
        expect(tester.takeException(), isNull);
        final list = find.byType(ListView);
        if (list.evaluate().isNotEmpty) {
          for (var i = 0; i < 5; i++) {
            await tester.drag(list.first, const Offset(0, -200));
            await tester.pump(const Duration(milliseconds: 100));
            expect(tester.takeException(), isNull);
          }
        }
        await app.close();
      }
    });
  }
}
