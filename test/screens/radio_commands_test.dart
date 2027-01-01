import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/area_messages.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/region_tag.dart';
import 'package:notoryx_core/app/units.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/area_messages_screen.dart';
import 'package:notoryx_core/screens/manage_actions.dart';
import 'package:notoryx_core/screens/radio_option_tiles.dart';
import 'package:notoryx_core/screens/radio_settings_screen.dart';
import 'package:notoryx_core/screens/route_screen.dart';
import 'package:notoryx_core/screens/server_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

void main() {
  final hill = PublicKey(List.filled(32, 0x42));
  final alice = PublicKey(List.filled(32, 1));

  group('radio settings', () {
    Future<ConnectedApp> open(
      WidgetTester tester, {
      void Function(ScriptedRadio radio)? prepare,
      Duration answerTimeout = const Duration(seconds: 5),
    }) => ConnectedApp.open(
      tester,
      home: (_) => const RadioSettingsScreen(),
      prepare: prepare,
      answerTimeout: answerTimeout,
    );

    Finder keyed(String key) => find.byKey(ValueKey('settings-$key'));

    Future<void> choose(ConnectedApp app, Finder menu, String option) async {
      await app.scrollTo(menu);
      await app.tap(menu);
      await app.tap(find.text(option).last);
    }

    testWidgets('repeating moves to an allowed frequency and back again', (
      tester,
    ) async {
      final app = await open(tester);
      final tile = keyed('repeat-for-others');
      await app.scrollTo(tile);

      await app.tap(tile);
      expect(find.text('Switch frequency to repeat?'), findsOneWidget);
      await app.tap(find.text('Cancel'));
      expect(app.radio.radioParamChanges, 0, reason: 'nothing was sent');

      await app.tap(tile);
      await app.tap(find.text('918.000 MHz'));
      expect(app.radio.clientRepeat, isTrue);
      expect(app.radio.frequencyKhz, 918000);
      expect(tester.widget<SwitchListTile>(tile).value, isTrue);

      await app.tap(tile);
      expect(app.radio.clientRepeat, isFalse);
      expect(app.radio.frequencyKhz, 910525, reason: 'back where it was');
      expect(app.radio.spreadingFactor, 7);
      expect(find.textContaining('Repeating is off'), findsOneWidget);
      await app.close();
    });

    testWidgets('a lost answer still leaves a way back', (tester) async {
      final app = await open(
        tester,
        answerTimeout: const Duration(milliseconds: 150),
      );
      final tile = keyed('repeat-for-others');
      await app.scrollTo(tile);
      app.radio.loseLoraAnswer = true;
      await app.tap(tile);
      await app.tap(find.text('918.000 MHz'));
      await app.settle(12);
      expect(app.radio.frequencyKhz, 918000, reason: 'it moved all the same');
      expect(tester.widget<SwitchListTile>(tile).value, isTrue);

      await app.tap(tile);
      expect(app.radio.clientRepeat, isFalse);
      expect(app.radio.frequencyKhz, 910525);
      await app.close();
    });

    testWidgets('a frequency picked since then is left alone', (tester) async {
      final app = await open(tester);
      final tile = keyed('repeat-for-others');
      await app.scrollTo(tile);
      await app.tap(tile);
      await app.tap(find.text('918.000 MHz'));

      final container = ProviderScope.containerOf(tester.element(tile));
      await tester.runAsync(
        () => container
            .read(connectionProvider.notifier)
            .setRadioParams(
              const SetRadioParams(
                frequencyMhz: 869.495,
                bandwidthKhz: 125,
                spreadingFactor: 8,
                codingRate: 5,
                clientRepeat: true,
              ),
            ),
      );
      await app.settle();
      await app.tap(tile);
      expect(app.radio.clientRepeat, isFalse);
      expect(app.radio.frequencyKhz, 869495, reason: 'chosen by hand');
      expect(app.radio.spreadingFactor, 8);
      await app.close();
    });

    testWidgets('on an allowed frequency repeating needs no move', (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (radio) => radio.repeatKhz = [(902000, 928000)],
      );
      final tile = keyed('repeat-for-others');
      await app.scrollTo(tile);
      await app.tap(tile);
      expect(app.radio.clientRepeat, isTrue);
      expect(app.radio.frequencyKhz, 910525);
      await app.tap(tile);
      expect(app.radio.clientRepeat, isFalse);
      expect(app.radio.frequencyKhz, 910525);
      await app.close();
    });

    testWidgets('path size and extra receipts', (tester) async {
      final app = await open(
        tester,
        prepare: (radio) => radio
          ..telemetry = 2
          ..locationPolicy = 1
          ..manualAdd = true,
      );
      await choose(app, keyed('path-id-size'), '2 bytes');
      expect(app.radio.pathHashMode, 1);
      expect(find.textContaining(RegExp('^2 bytes')), findsOneWidget);

      await app.scrollTo(keyed('extra-receipts'));
      await app.tap(keyed('extra-receipts'));
      expect(app.radio.multiAcks, 1);
      expect(
        (app.radio.telemetry, app.radio.locationPolicy, app.radio.manualAdd),
        (2, 1, true),
        reason: 'the other settings in the same command stay as they were',
      );
      await app.close();
    });

    testWidgets('who gets which readings', (tester) async {
      final app = await open(tester);
      await choose(app, keyed('readings-battery'), 'Chosen contacts');
      expect(app.radio.telemetry, 1);
      await choose(app, keyed('readings-position'), 'All contacts');
      expect(app.radio.telemetry, 1 | 2 << 2);
      await choose(app, keyed('readings-sensors'), 'Chosen contacts');
      expect(app.radio.telemetry, 1 | 2 << 2 | 1 << 4);
      await choose(app, keyed('readings-battery'), 'Nobody');
      expect(app.radio.telemetry, 2 << 2 | 1 << 4);
      await app.close();
    });

    testWidgets('the GPS only shows on radios with one', (tester) async {
      final app = await open(tester);
      expect(keyed('radio-gps'), findsNothing);
      await app.close();
    });

    testWidgets('the GPS turns on, with how often it is read', (tester) async {
      final app = await open(
        tester,
        prepare: (radio) => radio.customSettings['gps'] = '0',
      );
      await app.scrollTo(keyed('radio-gps'));
      expect(keyed('radio-gps-every'), findsNothing);
      await app.tap(keyed('radio-gps'));
      expect(app.radio.customChanges, ['gps:1']);
      expect(find.textContaining('The radio doesn’t say'), findsOneWidget);
      await choose(app, keyed('radio-gps-every'), '5 minutes');
      expect(app.radio.customChanges.last, 'gps_interval:300');
      expect(find.textContaining('As last set in this app'), findsOneWidget);
      await app.close();
    });

    testWidgets('an advert on the move is its own choice, and needs the '
        'position to be shared', (tester) async {
      SwitchListTile tile() => tester.widget(keyed('radio-gps-advert'));
      var app = await open(
        tester,
        prepare: (radio) => radio.customSettings['gps'] = '1',
      );
      await app.scrollTo(keyed('radio-gps-advert'));
      expect(tile().onChanged, isNull);
      expect(find.textContaining('Turn on sharing'), findsOneWidget);
      await app.close();

      app = await open(
        tester,
        prepare: (radio) => radio
          ..locationPolicy = 1
          ..customSettings['gps'] = '1',
      );
      await app.scrollTo(keyed('radio-gps-advert'));
      expect(tile().value, isFalse);
      expect(find.textContaining('strangers too'), findsOneWidget);
      expect(find.textContaining('every 100 m or more'), findsOneWidget);
      await app.run(
        () => ProviderScope.containerOf(
          tester.element(find.byType(RadioSettingsScreen)),
        ).read(unitChoicesProvider.notifier).setDistance(UnitChoice.imperial),
      );
      expect(find.textContaining('every 328 ft or more'), findsOneWidget);
      await app.tap(keyed('radio-gps-advert'));
      expect(tile().value, isTrue);
      await app.close();
    });

    testWidgets('leaving an allowed frequency turns repeating off', (
      tester,
    ) async {
      final app = await open(tester);
      const chosen = SetRadioParams(
        frequencyMhz: 915,
        bandwidthKhz: 125,
        spreadingFactor: 9,
        codingRate: 6,
        clientRepeat: true,
      );
      final kept = (await tester.runAsync(
        () => keepRepeatingIfAllowed(app.sync, chosen),
      ))!;
      expect(kept.clientRepeat, isFalse);
      expect((kept.frequencyMhz, kept.bandwidthKhz), (915, 125));
      expect((kept.spreadingFactor, kept.codingRate), (9, 6));
      await app.close();
    });
  });

  group('repeater page', () {
    Future<ConnectedApp> open(
      WidgetTester tester, {
      ServerRole? role,
      void Function(ScriptedRadio radio)? answers,
      bool route = true,
    }) async {
      final app = await ConnectedApp.open(
        tester,
        home: (app) => ServerScreen(
          node: (
            publicKey: hill.hex,
            name: 'Hill',
            type: NodeType.repeater,
            latitude: null,
            longitude: null,
            lastAdvert: 0,
            isContact: true,
            favourite: false,
            outPathLength: 0,
          ),
        ),
        prepare: (radio) {
          radio.contacts.add(
            contactFrame(
              'Hill',
              keyByte: 0x42,
              type: NodeType.repeater,
              lastModified: 11,
            ),
          );
          answers?.call(radio);
        },
        before: (app) async {
          if (route) await app.sync.setRoute(hill, const [], hashBytes: 1);
        },
      );
      if (role != null) {
        ProviderScope.containerOf(tester.element(find.byType(ServerScreen)))
            .read(serverRolesProvider.notifier)
            .set(hill.hex, role);
        await app.settle(2);
      }
      return app;
    }

    Finder ask(String title) => find.descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(Card)),
      matching: find.widgetWithText(TextButton, 'Ask'),
    );

    testWidgets('neighbours by name, sorted by time or signal', (tester) async {
      final app = await open(
        tester,
        role: ServerRole.guest,
        answers: (radio) =>
            radio.answers[(0x42, NodeRequestType.neighbours)] = (request) =>
                request[3] > 0
                ? const []
                : [
                    ...u16(3),
                    ...u16(2),
                    ...[...List.filled(6, 1), ...u32(120), 8],
                    ...[...List.filled(6, 0x99), ...u32(3700), 40],
                  ],
      );
      await app.tap(find.byKey(const ValueKey('uipg-neighbours')));
      await app.scrollTo(ask('Neighbors'));
      await app.tap(ask('Neighbors'));
      await app.waitForNoAnswer();
      expect(find.text('Alice · 2.0 dB · 2 min ago'), findsOneWidget);
      expect(find.text('999999999999 · 10.0 dB · 1 h ago'), findsOneWidget);
      expect(find.textContaining('2 of 3 arrived'), findsOneWidget);

      double top(String prefix) =>
          tester.getTopLeft(find.byKey(ValueKey('neighbour-$prefix'))).dy;
      expect(top('010101010101'), lessThan(top('999999999999')));
      await app.tap(find.text('Strongest'));
      expect(top('999999999999'), lessThan(top('010101010101')));

      final asked = app.radio.requests.length;
      final list = find.byType(Scrollable).first;
      await tester.drag(list, const Offset(0, -3000));
      await app.settle(2);
      await tester.drag(list, const Offset(0, 6000));
      await app.scrollTo(find.text('Strongest'));
      expect(find.text('Alice · 2.0 dB · 2 min ago'), findsOneWidget);
      expect(app.radio.requests, hasLength(asked), reason: 'kept, not asked');
      await app.close();
    });

    testWidgets('the access list, and taking someone off it', (tester) async {
      final app = await open(
        tester,
        role: ServerRole.admin,
        answers: (radio) =>
            radio.answers[(0x42, NodeRequestType.accessList)] = (_) => [
              ...List.filled(6, 1), 2, //
              ...testKey.sublist(0, 6), 3,
              ...List.filled(6, 0x99), 1,
              0, 0,
            ],
      );
      await app.tap(find.byKey(const ValueKey('uipg-settings')));
      await app.scrollTo(ask('Who has access'));
      await app.tap(ask('Who has access'));

      Finder row(String prefix) => find.byKey(ValueKey('access-$prefix'));
      Finder menu(String prefix) => find.descendant(
        of: row(prefix),
        matching: find.byIcon(Icons.more_vert),
      );
      final me = app.radioKey.substring(0, 12);
      expect(
        find.descendant(of: row('010101010101'), matching: find.text('Alice')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row(me), matching: find.text('You')),
        findsOneWidget,
      );
      expect(menu(me), findsNothing, reason: 'no locking yourself out');

      await app.tap(menu('999999999999'));
      expect(find.byType(PopupMenuItem<Object?>), findsNothing);
      expect(find.text('No access (remove)'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byWidgetPredicate((w) => w is PopupMenuItem),
          matching: find.text('Admin'),
        ),
        findsNothing,
        reason: 'changing someone needs their whole key',
      );
      await app.tap(find.text('No access (remove)'));
      expect(find.text('Remove 999999999999?'), findsOneWidget);
      await app.tap(find.widgetWithText(FilledButton, 'Remove'));
      expect(
        utf8.decode(
          app.radio.link.sent
              .lastWhere((f) => f[0] == CommandCode.sendTextMessage)
              .sublist(13),
        ),
        endsWith('|setperm 999999999999 0'),
      );
      await app.close();
    });

    testWidgets('guests are not offered the access list', (tester) async {
      final app = await open(tester, role: ServerRole.guest);
      await app.tap(find.byKey(const ValueKey('uipg-settings')));
      expect(find.text('Who has access', skipOffstage: false), findsNothing);
      await app.close();
    });

    testWidgets('regions without a login, kept to show on posts', (
      tester,
    ) async {
      final app = await open(
        tester,
        answers: (radio) => radio.answers[(0x42, AnonRequestType.regions)] = (
          _,
        ) => [...u32(1700000000), ...utf8.encode('*,nc,tn')],
      );
      await tester.runAsync(
        () => app.store.saveSetting(regionKnownSetting, 'va, nc'),
      );
      await app.tap(find.byKey(const ValueKey('uipg-more')));
      await app.scrollTo(ask('Regions it passes on'));
      await app.tap(ask('Regions it passes on'));
      expect(find.widgetWithText(Chip, 'tn'), findsOneWidget);
      expect(
        find.text('Posts with no region get through too.'),
        findsOneWidget,
      );
      await app.tap(find.text('Show these regions'));
      expect(
        await tester.runAsync(() => app.store.setting(regionKnownSetting)),
        'va, nc, tn',
      );
      await app.close();
    });

    testWidgets('regions need a route, and the page says so', (tester) async {
      final app = await open(tester, route: false);
      await tester.runAsync(
        () => app.db.customStatement(
          'UPDATE contacts SET out_path_length = $pathUnknown',
        ),
      );
      await app.tap(find.byKey(const ValueKey('uipg-more')));
      await app.scrollTo(ask('Regions it passes on'));
      await app.tap(ask('Regions it passes on'));
      expect(find.textContaining('No route to this repeater'), findsOneWidget);
      expect(app.radio.requests, isEmpty);
      await app.close();
    });

    testWidgets('owner note, and no answer said plainly', (tester) async {
      final app = await open(
        tester,
        role: ServerRole.readOnly,
        answers: (radio) =>
            radio.answers[(0x42, NodeRequestType.ownerInfo)] = (_) =>
                utf8.encode('v1.18.0\nHill\nSolar, checked in spring'),
      );
      await app.tap(find.byKey(const ValueKey('uipg-more')));
      await app.scrollTo(ask('About this repeater'));
      await app.tap(ask('About this repeater'));
      expect(find.text('Firmware: v1.18.0'), findsOneWidget);
      expect(
        find.text('Owner’s note: Solar, checked in spring'),
        findsOneWidget,
      );
      await app.tap(find.byKey(const ValueKey('uipg-neighbours')));
      await app.tap(ask('Neighbors'));
      await app.waitForNoAnswer();
      expect(find.text('No reply from the server.'), findsOneWidget);
      await app.close();
    });
  });

  group('contact actions', () {
    Future<ConnectedApp> open(
      WidgetTester tester, {
      void Function(ScriptedRadio radio)? prepare,
    }) => ConnectedApp.open(
      tester,
      prepare: prepare,
      home: (app) => Scaffold(
        body: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () async {
              final row = await app.store.contact(app.radioKey, alice.hex);
              if (context.mounted) {
                await showContactActions(context, ref, contact: row!);
              }
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    testWidgets('pass a contact on', (tester) async {
      final app = await open(tester);
      await app.tap(find.text('open'));
      await app.tap(find.text('Pass on to nearby radios'));
      expect(app.radio.shared, [1]);
      expect(
        find.text('Alice was sent to the radios in direct range.'),
        findsOneWidget,
      );
      await app.close();
    });

    testWidgets('a signed card, and what happens without an advert', (
      tester,
    ) async {
      final app = await open(tester);
      await app.tap(find.text('open'));
      await app.tap(find.text('Share signed contact card'));
      expect(find.text('Alice'), findsWidgets);
      expect(find.textContaining('meshcore://adad'), findsWidgets);
      Navigator.of(tester.element(find.textContaining('meshcore://adad').first))
          .pop();
      await app.settle();

      app.radio.advert = const [];
      await app.tap(find.text('open'));
      await app.tap(find.text('Share signed contact card'));
      expect(
        find.textContaining('The radio has no advert from Alice yet'),
        findsOneWidget,
      );
      await app.close();
    });

    testWidgets('choose their readings; position brings the battery along', (
      tester,
    ) async {
      final app = await open(tester);
      await app.tap(find.text('open'));
      await app.tap(find.text('Choose what they can read'));
      expect(find.text('What Alice can read'), findsOneWidget);
      await app.tap(find.widgetWithText(SwitchListTile, 'Position'));
      await app.tap(find.text('Save'));
      final row = await tester.runAsync(
        () => app.store.contact(app.radioKey, alice.hex),
      );
      expect(row?.flags, contactFlagBattery | contactFlagLocation);
      await app.close();
    });

    testWidgets('every action fits a small screen', (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await open(tester);
      await app.tap(find.text('open'));
      expect(tester.takeException(), isNull);
      await app.tap(find.text('Remove contact'));
      expect(find.text('Remove Alice?'), findsOneWidget);
      await app.close();
    });
  });

  group('asking for a path', () {
    Future<ConnectedApp> open(
      WidgetTester tester, {
      void Function(ScriptedRadio radio)? prepare,
    }) async {
      late Contact row;
      return ConnectedApp.open(
        tester,
        prepare: prepare,
        before: (app) async =>
            row = (await app.store.contact(app.radioKey, alice.hex))!,
        home: (_) => RouteScreen(contact: row),
      );
    }

    testWidgets('shows both ways and can use it', (tester) async {
      final app = await open(
        tester,
        prepare: (radio) =>
            radio.paths[1] = (out: [0x02, 0xAA, 0xBB], back: [0x00]),
      );
      await app.scrollTo(find.text('Ask the mesh for a path'));
      await app.tap(find.text('Ask the mesh for a path'));
      expect(find.text('There: AA → BB'), findsOneWidget);
      expect(find.text('Back: Direct, no repeaters'), findsOneWidget);
      await app.tap(find.text('Use this route').first);
      final row = await tester.runAsync(
        () => app.store.contact(app.radioKey, alice.hex),
      );
      expect(row?.outPathLength, 2);
      expect(row?.outPath.sublist(0, 2), [0xAA, 0xBB]);
      await app.close();
    });

    testWidgets('no answer says what may be wrong', (tester) async {
      final app = await open(tester);
      await app.scrollTo(find.text('Ask the mesh for a path'));
      await app.tap(find.text('Ask the mesh for a path'));
      await app.waitForNoAnswer();
      expect(find.textContaining('or not share their battery'), findsOneWidget);
      await app.close();
    });
  });

  testWidgets('the area region is read from the radio and changed there', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      prepare: (radio) => radio.areaLimits = true,
      before: (app) => app.store.saveSetting(
        areaMessagesSetting,
        jsonEncode(const AreaMessages(on: true).toJson()),
      ),
      home: (_) => const AreaMessagesScreen(),
    );
    expect(find.text('The firmware’s own'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('area-region')));
    await tester.enterText(find.byType(TextField), '#Hills');
    await app.tap(find.text('Save'));
    expect(app.radio.areaRegion, 'hills');
    expect(find.text('hills'), findsOneWidget);
    await app.close();
  });

  // Long words, a narrow phone and large text together.
  for (final language in ['de', 'pl', 'ja']) {
    testWidgets('settings and repeater page fit in $language', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final page in <Widget>[
        const RadioSettingsScreen(),
        ServerScreen(
          node: (
            publicKey: hill.hex,
            name: 'Hill',
            type: NodeType.repeater,
            latitude: null,
            longitude: null,
            lastAdvert: 0,
            isContact: true,
            favourite: false,
            outPathLength: 0,
          ),
        ),
      ]) {
        final app = await ConnectedApp.open(
          tester,
          prepare: (radio) => radio.customSettings['gps'] = '1',
          home: (_) => page,
          locale: Locale(language),
          textScale: 2,
        );
        final list = find.byType(Scrollable).first;
        for (var i = 0; i < 12; i++) {
          await tester.drag(list, const Offset(0, -350));
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull);
        }
        await app.close();
      }
    });
  }
}
