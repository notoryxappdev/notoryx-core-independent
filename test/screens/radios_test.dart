import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/keep_alive.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/radios.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/safety_radios.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/main.dart';
import 'package:notoryx_core/presets/area_presets_provider.dart';
import 'package:notoryx_core/screens/connect_screen.dart';
import 'package:notoryx_core/screens/home_screen.dart';
import 'package:notoryx_core/screens/map_tab.dart';
import 'package:notoryx_core/screens/radios_screen.dart';
import 'package:notoryx_core/screens/safety_screen.dart';

import '../support/fake_notifier.dart';
import '../support/open_connect.dart';
import '../support/several_radios.dart';
import '../support/tabs.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late RadioOnTheShelf camp, ridge;
  late FakeNotifier notifier;
  late ProviderContainer app;

  setUp(() {
    db = MeshDatabase.inMemory();
    camp = RadioOnTheShelf('Camp', 0x21);
    ridge = RadioOnTheShelf(
      'Ridge Relay',
      0x22,
      channels: const {0: ('Other', 0x33), 2: ('Trail', 0x11)},
    );
    notifier = FakeNotifier();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await settle(tester);
  }

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          radioConnectorProvider.overrideWithValue(
            ShelfConnector({'camp': camp, 'ridge': ridge}),
          ),
          messageNotifierProvider.overrideWithValue(notifier),
          foregroundCheckProvider.overrideWithValue(() => true),
          areaPresetsFetchProvider.overrideWithValue(() async => null),
          keepAliveProvider.overrideWithValue(const NoBackgroundKeeper()),
          mapTilesProvider.overrideWithValue(null),
          phonePositionProvider.overrideWithValue(
            () async => const LatLng(35, -83),
          ),
          deepLinkProvider.overrideWith((ref) => Stream.empty()),
        ],
        child: const NotoryxApp(),
      ),
    );
    await settle(tester);
    app = ProviderScope.containerOf(tester.element(find.byType(NotoryxApp)));
    await openConnect(tester);
    await tap(tester, find.text('Camp'));
  }

  /// Both radios connected, with Camp in use and Home showing.
  Future<void> withTwo(WidgetTester tester) async {
    await pumpApp(tester);
    expect(app.read(radiosProvider).add(ble('ridge')), isNull);
    await settle(tester);
    expect(app.read(otherRadiosProvider).single.connected, isTrue);
  }

  Future<void> cleanUp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  Finder chipOf(String name) => find.widgetWithText(ChoiceChip, name);

  testWidgets('a second radio is added from Tools and used from Home', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.byType(ChoiceChip), findsNothing); // nothing new with one
    await goTo(tester, 'More', settle);
    await tester.enterText(
      find.byKey(const ValueKey('tools-search')),
      'Radios',
    );
    await settle(tester);
    await tap(tester, find.byKey(const ValueKey('tool-radios')));
    expect(find.text('In use · Connected'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('add-radio')));
    await tap(tester, find.text('Camp'));
    expect(find.text('This radio is in the list already.'), findsOneWidget);
    await tap(tester, find.text('Ridge Relay'));
    expect(find.byType(RadiosScreen), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Send SOS on all radios'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    await goTo(tester, 'Home', settle);

    await tester.runAsync(() async => ridge.hearsDirect('hello'));
    await settle(tester);
    expect(find.text('Unread on all radios: 1'), findsOneWidget);
    await tap(tester, chipOf('Ridge Relay'));
    expect(app.read(radioKeyProvider), ridge.hexKey);
    expect(tester.widget<ChoiceChip>(chipOf('Ridge Relay')).selected, isTrue);
    expect(tester.widget<ChoiceChip>(chipOf('Camp')).selected, isFalse);
    await goTo(tester, 'Chats', settle);
    expect(find.text('Trail'), findsOneWidget);
    expect(find.text('#trail'), findsNothing);
    await cleanUp(tester);
  });

  testWidgets('the menu marks read, disconnects and removes', (tester) async {
    await withTwo(tester);
    await tester.runAsync(() async => ridge.hearsDirect('hello'));
    await settle(tester);
    await tap(tester, find.byTooltip('Radios'));
    Future<void> choose(String what) async {
      await tap(tester, find.byTooltip('Options for Ridge Relay'));
      await tap(tester, find.text(what).last);
    }

    expect(app.read(allUnreadProvider), 1);
    await choose('Mark all as read');
    expect(app.read(allUnreadProvider), 0);
    expect(app.read(radioKeyProvider), camp.hexKey);
    await choose('Disconnect');
    expect(find.text('Not connected'), findsOneWidget);
    await choose('Connect');
    expect(find.text('Connected'), findsOneWidget);
    await choose('Remove');
    expect(find.textContaining('Its messages stay'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(app.read(otherRadiosProvider), hasLength(1));
    await choose('Remove');
    await tap(tester, find.widgetWithText(TextButton, 'Remove'));
    expect(app.read(otherRadiosProvider), isEmpty);
    expect(find.text('Ridge Relay'), findsNothing);
    await cleanUp(tester);
  });

  testWidgets('a chat goes on on the other radio, with what was typed', (
    tester,
  ) async {
    await withTwo(tester);
    await goTo(tester, 'Chats', settle);
    await tap(tester, find.text('Public'));
    // The other radio has no channel with this key.
    await tap(tester, find.byKey(const ValueKey('chat-menu')));
    expect(find.byKey(const ValueKey('chat-menu-clear')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-menu-elsewhere')), findsNothing);
    await tester.tapAt(const Offset(10, 400));
    await settle(tester);
    await tester.pageBack();
    await settle(tester);
    await tap(tester, find.text('#trail'));
    await tester.enterText(find.byType(TextField), 'heading down');
    await tap(tester, find.byKey(const ValueKey('chat-menu')));
    await tap(tester, find.byKey(const ValueKey('chat-menu-elsewhere')));
    expect(find.text('Has the same channel'), findsOneWidget);
    await tap(tester, find.widgetWithText(ListTile, 'Ridge Relay'));
    expect(app.read(radioKeyProvider), ridge.hexKey);
    expect(find.widgetWithText(AppBar, 'Trail'), findsOneWidget);
    expect(find.text('heading down'), findsOneWidget);
    await tap(tester, find.byTooltip('Send'));
    expect(ridge.sentTexts, ['heading down']);
    expect(camp.sentTexts, isEmpty);
    final left = await tester.runAsync(
      () => MeshStore(db).draft(camp.hexKey, 'c:1'),
    );
    expect(left ?? '', isEmpty);
    await cleanUp(tester);
  });

  testWidgets('switching from Home keeps what was typed, unread stays unread', (
    tester,
  ) async {
    await withTwo(tester);
    // The same place in the list is another chat on the other radio.
    await tester.runAsync(() async => ridge.hearsPost('Sam: one', slot: 0));
    await settle(tester);
    await goTo(tester, 'Chats', settle);
    await tap(tester, find.text('Public'));
    await tester.enterText(find.byType(TextField), 'half a thought');
    // Not waited for: the open chat keeps the database busy.
    unawaited(app.read(radiosProvider).useKey(ridge.hexKey));
    await settle(tester);
    expect(find.text('half a thought'), findsNothing); // the chat closed
    final (draft, unread) = (await tester.runAsync(
      () async => (
        await MeshStore(db).draft(camp.hexKey, 'c:0'),
        await MeshStore(db).watchUnreadCounts(ridge.hexKey).first,
      ),
    ))!;
    expect(draft, 'half a thought');
    expect(unread, {'c:0': 1});
    await cleanUp(tester);
  });

  testWidgets('a notification from the other radio opens its chat', (
    tester,
  ) async {
    await withTwo(tester);
    await tester.runAsync(() async => ridge.hearsPost('Sam: here', slot: 2));
    await settle(tester);
    final told = notifier.shown.single;
    expect(told.title, 'Trail · Ridge Relay');
    notifier.onOpen!(
      NotificationPayload(
        chat: told.chat,
        id: told.id,
        radioKey: told.radioKey,
      ),
    );
    await settle(tester);
    expect(app.read(radioKeyProvider), ridge.hexKey);
    expect(find.widgetWithText(AppBar, 'Trail'), findsOneWidget);
    expect(find.text('here'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('an SOS keeps the radio, and says so', (tester) async {
    await withTwo(tester);
    final safety = app.read(safetyProvider.notifier);
    await settle(tester);
    unawaited(safety.setTarget('c:1').then((_) => safety.sendSos()));
    await settle(tester);
    expect(app.read(safetyProvider).value!.sosActive, isTrue);
    await tap(tester, chipOf('Ridge Relay'));
    expect(app.read(radioKeyProvider), camp.hexKey);
    expect(find.textContaining('Your SOS is still on'), findsOneWidget);
    unawaited(safety.endSos());
    await settle(tester);
    await cleanUp(tester);
  });

  testWidgets('an SOS can go on on the other radio when this one is gone', (
    tester,
  ) async {
    await withTwo(tester);
    final safety = app.read(safetyProvider.notifier);
    await settle(tester);
    unawaited(safety.setTarget('c:1').then((_) => safety.sendSos()));
    await settle(tester);
    final offer = find.text('Use Ridge Relay');
    expect(offer, findsNothing); // Camp is there
    camp.outOfReach = true;
    camp.drop();
    await settle(tester);
    expect(offer, findsOneWidget);
    app.read(coverModeProvider.notifier).raise();
    await settle(tester);
    expect(offer, findsNothing);
    app.read(coverModeProvider.notifier).drop();
    await settle(tester);
    await tap(tester, find.byType(SosBanner));
    expect(find.widgetWithText(AppBar, 'Safety'), findsOneWidget);
    expect(offer, findsOneWidget);
    await tap(tester, offer);
    expect(app.read(radioKeyProvider), ridge.hexKey);
    expect(ridge.sentTexts.single, startsWith('SOS'));
    expect(offer, findsNothing);
    // With nobody to call there, the Safety page says so.
    await tap(tester, find.byType(SosBanner));
    unawaited(safety.setTarget('c:0'));
    await settle(tester);
    final nobody = find.textContaining('Choose who to call');
    expect(nobody, findsNothing);
    unawaited(safety.setTarget(null));
    await settle(tester);
    // Those it went to on this radio stay with it.
    expect(nobody, findsNothing);
    unawaited(app.read(storeProvider).removeSetting(sosCarriersSetting));
    await settle(tester);
    expect(nobody, findsOneWidget);
    unawaited(safety.endSos(allClear: false));
    await settle(tester);
    await cleanUp(tester);
  });

  testWidgets('no radio takes over while one is being chosen', (tester) async {
    await pumpApp(tester);
    expect(app.read(choosingRadioProvider), isFalse);
    unawaited(
      Navigator.of(tester.element(find.byType(HomeScreen)))
          .push(MaterialPageRoute<void>(builder: (_) => const ConnectScreen())),
    );
    await settle(tester);
    expect(app.read(choosingRadioProvider), isTrue);
    await tester.pageBack();
    await settle(tester);
    expect(app.read(choosingRadioProvider), isFalse);
    await cleanUp(tester);
  });

  testWidgets('says when calls for help go to someone else', (tester) async {
    await withTwo(tester);
    final safety = app.read(safetyProvider.notifier);
    await settle(tester);
    unawaited(safety.setTarget('c:0'));
    await settle(tester);
    await tap(tester, chipOf('Ridge Relay'));
    expect(app.read(safetyProvider).value!.target, isNull);
    final banner = find.textContaining('calls someone else for help');
    expect(banner, findsOneWidget);
    await tap(tester, banner);
    expect(find.widgetWithText(AppBar, 'Safety'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    expect(banner, findsNothing);
    await cleanUp(tester);
  });

  testWidgets('nothing of it shows under the cover', (tester) async {
    await withTwo(tester);
    expect(chipOf('Ridge Relay'), findsOneWidget);
    app.read(coverModeProvider.notifier).raise();
    await settle(tester);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('Ridge Relay'), findsNothing);
    expect(find.textContaining('Unread on all radios'), findsNothing);
    await cleanUp(tester);
  });

  testWidgets('fits a small screen with large type in every language', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(320, 3000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final locale in AppLocalizations.supportedLocales) {
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(locale),
          overrides: [
            databaseProvider.overrideWithValue(db),
            connectionProvider.overrideWith(_Trying.new),
            otherRadiosProvider.overrideWith(_Two.new),
            radioUnreadProvider.overrideWith((ref, key) => 120),
          ],
          child: MaterialApp(
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const Column(
              children: [
                Material(child: RadioSwitcher()),
                Expanded(child: RadiosScreen()),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull, reason: '$locale');
      expect(find.textContaining('Ridge Relay'), findsWidgets);
    }
    await cleanUp(tester);
  });
}

class _Trying extends ConnectionController {
  @override
  RadioConnectionState build() =>
      Reconnecting(target: ble('camp'), radioKey: 'aa', radioName: 'Camp');
}

class _Two extends OtherRadioList {
  @override
  List<OtherRadio> build() => [
    OtherRadio(
      id: 1,
      target: ble('ridge'),
      state: const Disconnected(),
      radioKey: 'bb',
      radioName: 'Ridge Relay with quite a long name to it',
    ),
    OtherRadio(id: 2, target: ble('lake'), state: Connecting(ble('lake'))),
  ];
}
