import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/widgets/core_nav_bar.dart';
import 'package:notoryx_core/app/zone_alerts.dart';
import 'package:notoryx_core/screens/zone_alerts_screen.dart';

import '../support/open_connect.dart';

import 'package:notoryx_core/app/language.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/read_aloud.dart';
import 'package:notoryx_core/app/channel_directory.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/keep_alive.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/mesh_links.dart';
import 'package:notoryx_core/app/notification_replies.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/appearance.dart';
import 'package:notoryx_core/app/units.dart' show phoneRegionProvider;
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/main.dart';
import 'package:notoryx_core/screens/map_tab.dart';
import 'package:notoryx_core/presets/area_presets_provider.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/app/area_messages.dart' show areaMessagesSetting;

import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/fake_voice.dart';
import '../support/open_settings.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';
import '../support/tabs.dart';

class _FakeConnector implements RadioConnector {
  _FakeConnector(this.newLink);

  /// Makes the link each connection gets, like a radio answering again.
  final FakeRadioLink Function() newLink;
  bool failOpen = false;

  /// The one Bluetooth radio that can't be reached.
  String? failFor;
  final opened = <RadioTarget>[];

  @override
  bool get supportsUsb => false;

  bool? lastScanAll;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) {
    lastScanAll = all;
    return Stream.fromIterable([
      const BleTarget(deviceId: 'aa', label: 'MeshCore-Base', rssi: -60),
      if (all)
        const BleTarget(
          deviceId: 'bb',
          label: 'Headphones',
          rssi: -40,
          isMeshCore: false,
        ),
    ]);
  }

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) async {
    opened.add(target);
    if (failOpen || target is BleTarget && target.deviceId == failFor) {
      throw const LinkClosedException('radio out of range');
    }
    return newLink();
  }
}

class _FakeBackgroundKeeper implements BackgroundKeeper {
  final calls = <String>[];
  bool restricted = false;
  int requests = 0;

  @override
  Future<void> start(String text) async => calls.add(text);

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<bool> batteryUnrestricted() async => !restricted;

  @override
  Future<void> requestBatteryUnrestricted() async => requests++;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late FakeRadioLink link;
  late ScriptedRadio radio;
  late _FakeConnector connector;
  late MeshDatabase db;
  late FakeNotifier notifier;
  late _FakeBackgroundKeeper keepAlive;

  /// Adjusts each scripted radio as it's created.
  void Function(ScriptedRadio radio)? radioSetup;
  var inFront = true;

  setUp(() {
    radioSetup = null;
    connector = _FakeConnector(() {
      link = FakeRadioLink();
      radio = ScriptedRadio(link);
      radioSetup?.call(radio);
      return link;
    });
    db = MeshDatabase.inMemory();
    notifier = FakeNotifier();
    keepAlive = _FakeBackgroundKeeper();
    inFront = true;
  });

  // Database and fake-radio work runs on real async, outside the test's fake
  // clock, so alternate real waits with frames. Spinners never settle, so
  // this pumps a fixed number of times instead of pumpAndSettle.
  Future<void> settle(WidgetTester tester) async {
    // Channel and contact changes take several radio round trips plus a
    // re-download, so give them enough real time even on a busy machine.
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  final spoken = <String>[];

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          // Kilometres and degrees Celsius, whatever this computer is set to.
          phoneRegionProvider.overrideWithValue(const Locale('de', 'DE')),
          databaseProvider.overrideWithValue(db),
          radioConnectorProvider.overrideWithValue(connector),
          messageNotifierProvider.overrideWithValue(notifier),
          foregroundCheckProvider.overrideWithValue(() => inFront),
          voiceProvider.overrideWithValue(FakeVoice(spoken)),
          reconnectDelaysProvider.overrideWithValue(const [
            Duration(milliseconds: 100),
          ]),
          areaPresetsFetchProvider.overrideWithValue(() async => null),
          keepAliveProvider.overrideWithValue(keepAlive),
          mapTilesProvider.overrideWithValue(null),
          phonePositionProvider.overrideWithValue(
            () async => const LatLng(46.5, -121.25),
          ),
          deepLinkProvider.overrideWith((ref) => Stream.empty()),
        ],
        child: const NotoryxApp(),
      ),
    );
    await settle(tester);
  }

  /// Connects, then opens the tab called [then].
  Future<void> connect(WidgetTester tester, {String then = 'Chats'}) async {
    await pumpApp(tester);
    await openConnect(tester);
    await tester.tap(find.text('MeshCore-Base'));
    await settle(tester);
    await goTo(tester, then, settle);
  }

  // Unmounting tears the connection down; let that finish on both clocks
  // before closing the database, or the close waits on work that can't run.
  Future<void> cleanUp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('connect over Bluetooth, open a channel and send', (
    tester,
  ) async {
    await pumpApp(tester);
    await openConnect(tester);
    expect(find.text('Connect a radio'), findsOneWidget);
    expect(find.text('MeshCore-Base'), findsOneWidget);

    await openConnect(tester);
    await tester.tap(find.text('MeshCore-Base'));
    await settle(tester);
    expect(
      find.text('Base'),
      findsOneWidget,
      reason: 'radio name in the app bar',
    );
    await goTo(tester, 'Chats', settle);
    expect(find.text('Public'), findsOneWidget);
    expect(find.text('#trail'), findsOneWidget);

    await tester.tap(find.text('#trail'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'heading down');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await settle(tester);

    expect(find.text('heading down'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget, reason: 'sent tick');
    expect(link.sent.last[0], CommandCode.sendChannelText);
    await cleanUp(tester);
  });

  Future<void> areaOptionOn(WidgetTester tester) => tester.runAsync(
    () =>
        MeshStore(db)
            .saveSetting(areaMessagesSetting, '{"on":true,"radius":8}'),
  );

  testWidgets('a switch that fails says so and goes back', (tester) async {
    await connect(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(NotoryxApp)),
    );
    final name = container.read(radioNameProvider);
    connector.failFor = 'bb';
    unawaited(
      container
          .read(connectionProvider.notifier)
          .switchTo(const BleTarget(deviceId: 'bb', label: 'Ridge')),
    );
    await settle(tester);
    expect(find.textContaining('Couldn’t connect to Ridge.'), findsOneWidget);
    expect(find.textContaining('Going back to $name.'), findsOneWidget);
    final now = container.read(connectionProvider);
    expect(((now as Connected).target as BleTarget).deviceId, 'aa');
    await cleanUp(tester);
  });

  testWidgets('area-limited post on corridor capable firmware', (tester) async {
    final semantics = tester.ensureSemantics();
    radioSetup = (r) => r
      ..areaLimits = true
      ..latitude = 47.6
      ..longitude = -122.3;
    await areaOptionOn(tester);
    await connect(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);

    final plus = find.byKey(const ValueKey('chat-plus'));
    await tester.tap(plus);
    await settle(tester);
    final toggle = find.byKey(const ValueKey('area-toggle'));
    const off = 'Sending to everyone: tap to choose how far it goes';
    expect(
      find.descendant(of: toggle, matching: find.text(off)),
      findsOneWidget,
    );
    await tester.tap(toggle);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('corridor-km-30')));
    await settle(tester);
    expect(find.text('Limited to 30 km around your radio'), findsOneWidget);
    await tester.tap(plus);
    await settle(tester);
    expect(
      tester.getSemantics(toggle),
      isSemantics(
        label:
            'Limit to an area\n'
            'Limited to 30 km around you: tap to send to everyone',
        isToggled: true,
      ),
    );
    Navigator.of(tester.element(toggle)).pop();
    await settle(tester);

    await tester.enterText(find.byType(TextField), 'trail closed');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await settle(tester);
    expect(find.text('trail closed'), findsOneWidget);
    expect(link.sent.last[0], CommandCode.sendChannelTextInArea);
    await cleanUp(tester);
    semantics.dispose();
  });

  testWidgets('stock firmware: no area button, and posts go normally', (
    tester,
  ) async {
    radioSetup = (r) => r
      ..latitude = 47.6
      ..longitude = -122.3;
    await areaOptionOn(tester);
    await connect(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('chat-plus')));
    await settle(tester);
    expect(find.text('Quick messages'), findsOneWidget);
    expect(find.byKey(const ValueKey('area-toggle')), findsNothing);
    Navigator.of(tester.element(find.text('Quick messages'))).pop();
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'heading down');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await settle(tester);
    expect(link.sent.last[0], CommandCode.sendChannelText);
    expect(
      link.sent.where((f) => f[0] == CommandCode.sendChannelTextInArea),
      isEmpty,
    );
    await cleanUp(tester);
  });

  testWidgets('show all lists other devices after MeshCore radios', (
    tester,
  ) async {
    await pumpApp(tester);
    await openConnect(tester);
    expect(find.text('Headphones'), findsNothing);
    await tester.tap(find.text('Show all Bluetooth devices'));
    await settle(tester);
    expect(connector.lastScanAll, isTrue);
    final radio = tester.getTopLeft(find.text('MeshCore-Base')).dy;
    final other = tester.getTopLeft(find.text('Headphones')).dy;
    expect(
      radio,
      lessThan(other),
      reason: 'radios first despite weaker signal',
    );
    await cleanUp(tester);
  });

  testWidgets('contacts tab lists the radio contacts and opens a chat', (
    tester,
  ) async {
    await connect(tester);
    await tester.tap(tab('Nodes'));
    await settle(tester);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Person · no route yet'), findsOneWidget);

    await tester.tap(find.text('Alice'));
    await settle(tester);
    expect(find.text('No messages yet'), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Alice'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('a zone is added from the map around the phone', (tester) async {
    await connect(tester);
    await tester.tap(tab('Map'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('map-options')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('map-zones')));
    await settle(tester);
    expect(find.textContaining('No zones yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('zone-add')));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('zone-name')), 'Camp');
    await tester.tap(find.byKey(const Key('zone-save')));
    await settle(tester);
    expect(find.text('Camp'), findsOneWidget);
    await tester.tap(find.byKey(const Key('zones-on')));
    await settle(tester);
    final saved = await tester.runAsync(
      () => ProviderScope.containerOf(
        tester.element(find.byType(ZoneAlertsScreen)),
      ).read(storeProvider).setting(ZoneSettings.key),
    );
    expect(ZoneSettings.decode(saved).enabled, isTrue);
    expect(ZoneSettings.decode(saved).zones.single.lat, 46.5);
    await cleanUp(tester);
  });

  testWidgets('favourites only hides everyone you have not starred', (
    tester,
  ) async {
    await connect(tester);
    await tester.tap(tab('Nodes'));
    await settle(tester);
    expect(find.text('Alice'), findsOneWidget);
    await tester.tap(find.byKey(const Key('favourites-only')));
    await settle(tester);
    expect(find.text('Alice'), findsNothing);
    expect(find.textContaining('No favourites yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('favourites-only')));
    await settle(tester);
    expect(find.text('Alice'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('a refused direct message can be sent again', (tester) async {
    await connect(tester);
    await tester.tap(tab('Nodes'));
    await settle(tester);
    await tester.tap(find.text('Alice'));
    await settle(tester);
    expect(
      find.text(
        'Direct messages only arrive if Alice has added you as a contact.',
      ),
      findsOneWidget,
    );

    radio.refuseText = true;
    await tester.enterText(find.byType(TextField), 'ping');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await settle(tester);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);

    await tester.longPress(find.text('ping'));
    await settle(tester);
    await tester.tap(find.text('Delivery details'));
    await settle(tester);
    expect(find.text('The radio didn\u2019t send it'), findsOneWidget);
    expect(find.text('Reset route'), findsNothing, reason: 'no route yet');
    await tester.tap(find.text('Close'));
    await settle(tester);

    radio.refuseText = false;
    await tester.longPress(find.text('ping'));
    await settle(tester);
    await tester.tap(find.text('Send again'));
    await settle(tester);
    expect(find.byIcon(Icons.error_outline), findsNothing);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(radio.textAttempts, [0]);
    await cleanUp(tester);
  });

  testWidgets('a long chat loads in pages as you scroll up', (tester) async {
    final self = decodeFrame(selfInfoFrame(name: 'Base')) as SelfInfo;
    await tester.runAsync(() async {
      final store = MeshStore(db);
      await store.rememberRadio(self);
      for (var i = 0; i < 2 * threadPage + 50; i++) {
        await store.saveIncoming(
          self.publicKey.hex,
          decodeFrame(channelMessageFrame('Ridge: m$i', channel: 1))
              as ChannelMessage,
        );
      }
    });
    await connect(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);

    final newest = 'm${2 * threadPage + 49}';
    expect(find.text(newest), findsOneWidget);
    final scope = ProviderScope.containerOf(tester.element(find.text(newest)));
    int? loaded(int pages) => scope
        .read(
          threadProvider((
            radioKey: self.publicKey.hex,
            thread: Threads.channel(1),
            newest: pages * threadPage,
          )),
        )
        .value
        ?.length;
    expect(loaded(1), threadPage, reason: 'only the newest page at first');
    final list = tester.getCenter(
      find
          .ancestor(of: find.text(newest), matching: find.byType(Scrollable))
          .first,
    );
    for (var i = 0; i < 60 && find.text('m0').evaluate().isEmpty; i++) {
      await tester.dragFrom(list, const Offset(0, 3000));
      await settle(tester);
    }
    expect(find.text('m0'), findsOneWidget, reason: 'oldest, after 3 pages');
    expect(loaded(3), 2 * threadPage + 50);
    expect(find.bySemanticsLabel('Loading older messages…'), findsNothing);
    await cleanUp(tester);
  });

  testWidgets('new messages show unread badges until the chat is opened', (
    tester,
  ) async {
    await connect(tester);
    radio.queue.addAll([
      channelMessageFrame('Ridge: one', channel: 1),
      channelMessageFrame('Ridge: two', channel: 1),
    ]);
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);

    final trail = find.byKey(ValueKey('chat-${Threads.channel(1)}'));
    expect(
      find.descendant(of: trail, matching: find.text('2')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(CoreNavBar), matching: find.text('2')),
      findsOneWidget,
      reason: 'total on the Chats tab',
    );

    await tester.tap(find.text('#trail'));
    await settle(tester);
    await tester.pageBack();
    await settle(tester);
    expect(find.descendant(of: trail, matching: find.text('2')), findsNothing);
    await cleanUp(tester);
  });

  testWidgets('a quick message sends in one tap, and drafts are kept', (
    tester,
  ) async {
    await connect(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('chat-plus')));
    await settle(tester);
    await tester.tap(find.text('Quick messages'));
    await settle(tester);
    await tester.tap(find.text('On my way'));
    await settle(tester);
    expect(find.text('On my way'), findsOneWidget, reason: 'the sent bubble');

    // "Change before sending" puts it in the box instead.
    await tester.tap(find.byKey(const ValueKey('chat-plus')));
    await settle(tester);
    await tester.tap(find.text('Quick messages'));
    await settle(tester);
    await tester.tap(find.byTooltip('Change before sending').at(2));
    await settle(tester);
    final box = find.byType(TextField);
    expect(tester.widget<TextField>(box).controller!.text, 'Arrived safe');

    // Leaving keeps it as a draft, shown in the chat list.
    await tester.enterText(box, 'Arrived safe at the hut');
    await settle(tester);
    await tester.pageBack();
    await settle(tester);
    expect(find.text('Draft: Arrived safe at the hut'), findsOneWidget);

    await tester.tap(find.text('#trail'));
    await settle(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Arrived safe at the hut',
    );

    // Sending clears it.
    await tester.tap(find.byTooltip('Send'));
    await settle(tester);
    await tester.pageBack();
    await settle(tester);
    expect(find.textContaining('Draft:'), findsNothing);
    await cleanUp(tester);
  });

  group('screen reader', () {
    Future<void> check(WidgetTester tester, String where) async {
      final handle = tester.ensureSemantics();
      await tester.pump();
      await expectLater(
        tester,
        meetsGuideline(labeledTapTargetGuideline),
        reason: where,
      );
      await expectLater(
        tester,
        meetsGuideline(androidTapTargetGuideline),
        reason: where,
      );
      handle.dispose();
    }

    testWidgets('main screens label every control', (tester) async {
      await connect(tester);
      await goTo(tester, 'Home', settle);
      await check(tester, 'home');
      await tester.tap(tab('Chats'));
      await settle(tester);
      await check(tester, 'chats');
      await tester.tap(tab('Nodes'));
      await settle(tester);
      await check(tester, 'contacts');
      await tester.tap(tab('Map'));
      await settle(tester);
      await check(tester, 'map');
      await tester.tap(tab('Chats'));
      await settle(tester);
      await tester.tap(find.text('#trail'));
      await settle(tester);
      await check(tester, 'conversation');
      await tester.pageBack();
      await settle(tester);
      await openSafetyScreen(tester, settle);
      await check(tester, 'safety');
      await tester.pageBack();
      await settle(tester);
      await goTo(tester, 'Home', settle);
      await openAllSettings(tester, settle);
      await check(tester, 'radio settings');
      await cleanUp(tester);
    });

    testWidgets('every screen under Radio settings labels its controls', (
      tester,
    ) async {
      radioSetup = (r) => r.areaLimits = true;
      await connect(tester);
      await goTo(tester, 'Home', settle);
      await openAllSettings(tester, settle);
      // In the order they appear, top to bottom.
      const screens = [
        'Local mesh settings',
        'Update firmware',
        'Battery and sensor history',
        'Repeater names',
        'Observer reach',
        'Area-limited messages (experimental)',
        'Identity key',
        'Backup and restore',
        'Message filters',
        'About this app',
        'App lock',
        'Command line',
        'MQTT bridge',
        'Nearby repeater test',
        'Path graph',
        'Node journal',
        'Timeline',
        'SARNEG code word',
        'Repeater IDs',
        'Auto-replies',
        'Appearance',
        'Noise floor history',
      ];
      final failed = <String>[];
      for (final title in screens) {
        final tile = find.text(title);
        await tester.scrollUntilVisible(
          tile,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        await tester.tap(tile);
        await settle(tester);
        final handle = tester.ensureSemantics();
        await tester.pump();
        for (final (name, g) in [
          ('labels', labeledTapTargetGuideline),
          ('tap size', androidTapTargetGuideline),
          ('contrast', textContrastGuideline),
        ]) {
          final result = await g.evaluate(tester);
          if (!result.passed) failed.add('$title [$name]: ${result.reason}');
        }
        handle.dispose();
        await tester.pageBack();
        await settle(tester);
      }
      expect(failed, isEmpty, reason: failed.join('\n\n'));
      await cleanUp(tester);
    });

    for (final theme in AppThemeChoice.values) {
      testWidgets('text is readable in the ${theme.name} theme', (
        tester,
      ) async {
        await tester.runAsync(
          () => MeshStore(db).saveSetting(themeSetting, theme.name),
        );
        await connect(tester);
        final failed = <String>[];
        Future<void> contrast(String where) async {
          final handle = tester.ensureSemantics();
          await tester.pump();
          final result = await textContrastGuideline.evaluate(tester);
          if (!result.passed) failed.add('$where: ${result.reason}');
          handle.dispose();
        }

        await goTo(tester, 'Home', settle);
        await contrast('home');
        await tester.tap(tab('Chats'));
        await settle(tester);
        await contrast('chats');
        await tester.tap(tab('Nodes'));
        await settle(tester);
        await contrast('contacts');
        await tester.tap(tab('Chats'));
        await settle(tester);
        await tester.tap(find.text('#trail'));
        await settle(tester);
        await contrast('conversation');
        await tester.pageBack();
        await settle(tester);
        await goTo(tester, 'Home', settle);
        await openAllSettings(tester, settle);
        await contrast('radio settings');
        expect(failed, isEmpty, reason: failed.join('\n\n'));
        await cleanUp(tester);
      });
    }

    testWidgets('main screens fit at twice the text size', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await connect(tester);
      await tester.tap(tab('Nodes'));
      await settle(tester);
      await tester.tap(tab('Map'));
      await settle(tester);
      await tester.tap(tab('Chats'));
      await settle(tester);
      await tester.tap(find.text('#trail'));
      await settle(tester);
      await tester.pageBack();
      await settle(tester);
      await openSafetyScreen(tester, settle);
      await tester.pageBack();
      await settle(tester);
      await goTo(tester, 'Home', settle);
      await openAllSettings(tester, settle);
      await cleanUp(tester);
    });

    testWidgets('the connect screen labels every control', (tester) async {
      await pumpApp(tester);
      await check(tester, 'no radio home');
      await openConnect(tester);
      await check(tester, 'connect');
      await cleanUp(tester);
    });
  });

  testWidgets('a chosen language changes the app, and SOS text stays English', (
    tester,
  ) async {
    await tester.runAsync(
      () => MeshStore(db).saveSetting(languageSetting, 'es'),
    );
    await pumpApp(tester);
    expect(tab('Nodos'), findsOneWidget);
    expect(tab('Nodes'), findsNothing);
    expect(sosText(null), startsWith('SOS - I need help.'));
    await cleanUp(tester);
  });

  testWidgets('a message can be read aloud', (tester) async {
    spoken.clear();
    await connect(tester);
    radio.queue.add(
      channelMessageFrame('Ridge: lunch at the hut?', channel: 1),
    );
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);
    await tester.longPress(find.text('lunch at the hut?'));
    await settle(tester);
    await tester.tap(find.text('Read aloud'));
    await settle(tester);
    expect(spoken, ['Ridge says: lunch at the hut?']);
    await cleanUp(tester);
  });

  testWidgets('a message forwards to another chat', (tester) async {
    await connect(tester);
    radio.queue.add(
      channelMessageFrame('Ridge: lunch at the hut?', channel: 1),
    );
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);
    await tester.longPress(find.text('lunch at the hut?'));
    await settle(tester);
    await tester.tap(find.text('Forward'));
    await settle(tester);
    await tester.tap(find.text('Public').last);
    await settle(tester);
    expect(find.text('Forwarded to Public.'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('a scheduled message waits, lists, and cancels', (tester) async {
    await connect(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Back by six');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('chat-menu')));
    await settle(tester);
    await tester.tap(find.text('Schedule message'));
    await settle(tester);
    await tester.tap(find.text('In 1 hour'));
    await settle(tester);
    expect(find.text('Scheduled.'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    await tester.tap(find.text('1 scheduled message'));
    await settle(tester);
    expect(find.textContaining('Back by six'), findsOneWidget);
    await tester.tap(find.byTooltip('Cancel this message'));
    await settle(tester);
    expect(find.textContaining('Back by six'), findsNothing);
    await cleanUp(tester);
  });

  testWidgets('holding a message reacts to it or replies to it', (
    tester,
  ) async {
    await connect(tester);
    radio.queue.add(
      channelMessageFrame('Ridge: lunch at the hut?', channel: 1),
    );
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);

    await tester.longPress(find.text('lunch at the hut?'));
    await settle(tester);
    await tester.tap(find.byTooltip('React 👍'));
    await settle(tester);
    expect(
      find.text('👍 re "lunch at the hut?"'),
      findsNothing,
      reason: 'shown on the message, not as a bubble',
    );
    expect(find.bySemanticsLabel(RegExp('👍 1: Base')), findsOneWidget);

    await tester.longPress(find.text('lunch at the hut?'));
    await settle(tester);
    await tester.tap(find.text('Reply'));
    await settle(tester);
    expect(find.text('Replying to Ridge'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'yes please');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await settle(tester);
    expect(find.text('Replying to Ridge'), findsNothing);
    expect(find.text('yes please'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('In reply to Ridge: lunch at the hut')),
      findsOneWidget,
    );
    await cleanUp(tester);
  });

  testWidgets('blocking hides a sender, and mentions get through mute', (
    tester,
  ) async {
    await connect(tester);
    radio.queue.addAll([
      channelMessageFrame('Spammy: buy now', channel: 1),
      channelMessageFrame('Ridge: summit at noon', channel: 1),
    ]);
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);

    await tester.longPress(find.text('buy now'));
    await settle(tester);
    await tester.scrollUntilVisible(
      find.text('Block Spammy'),
      100,
      scrollable: find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pump();
    await tester.tap(find.text('Block Spammy'));
    await settle(tester);
    expect(find.text('buy now'), findsNothing);
    expect(find.text('summit at noon'), findsOneWidget);

    // Only mentions, and not in front: a blocked sender doesn't notify, nor
    // does chatter, but a mention does.
    await tester.tap(find.byKey(const ValueKey('chat-alerts')));
    await settle(tester);
    await tester.tap(find.text('Only mentions and calls for help'));
    await settle(tester);
    await tester.pageBack();
    await settle(tester);
    final before = notifier.shown.length;
    radio.queue.addAll([
      channelMessageFrame('Spammy: still here', channel: 1),
      channelMessageFrame('Ridge: lunch?', channel: 1),
      channelMessageFrame('Ann: @[Base] are you coming?', channel: 1),
    ]);
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);
    expect(notifier.shown.length, before + 1);
    expect(notifier.shown.last.title, '#trail: mentioned you');

    await tester.tap(find.text('#trail'));
    await settle(tester);
    expect(find.text('still here'), findsNothing);
    expect(find.text('Mentions you'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('a message notifies unless its chat is open or muted', (
    tester,
  ) async {
    await connect(tester);
    radio.queue.add(channelMessageFrame('Ridge: summit at noon', channel: 1));
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);
    expect(notifier.shown.single.title, '#trail');
    expect(notifier.shown.single.body, 'Ridge: summit at noon');

    // Open the chat: messages there don't notify while it's in front.
    await tester.tap(find.text('#trail'));
    await settle(tester);
    radio.queue.add(channelMessageFrame('Ridge: on my way', channel: 1));
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);
    expect(notifier.shown, hasLength(1));

    // Mute it, go back: still no notification.
    await tester.tap(find.byKey(const ValueKey('chat-alerts')));
    await settle(tester);
    await tester.tap(find.text('Only mentions and calls for help'));
    await settle(tester);
    await tester.pageBack();
    await settle(tester);
    radio.queue.add(channelMessageFrame('Ridge: muted', channel: 1));
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);
    expect(notifier.shown, hasLength(1));
    expect(
      find.descendant(
        of: find.byKey(ValueKey('chat-${Threads.channel(1)}')),
        matching: find.byIcon(Icons.notifications_paused_outlined),
      ),
      findsOneWidget,
    );
    await cleanUp(tester);
  });

  testWidgets('the open chat notifies when the app is in the background', (
    tester,
  ) async {
    await connect(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);
    inFront = false;
    radio.queue.add(channelMessageFrame('Ridge: ping', channel: 1));
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);
    expect(notifier.shown.single.body, 'Ridge: ping');
    await cleanUp(tester);
  });

  testWidgets('messages still notify after a reconnect behind an open chat', (
    tester,
  ) async {
    await connect(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);
    final firstLink = link;
    firstLink.drop();
    for (var i = 0; i < 10 && identical(link, firstLink); i++) {
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);
    }
    expect(link, isNot(same(firstLink)), reason: 'it reconnected by itself');
    expect(find.widgetWithText(AppBar, '#trail'), findsOneWidget);
    inFront = false;
    radio.queue.add(channelMessageFrame('Ridge: after', channel: 1));
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);
    expect(notifier.shown.single.body, 'Ridge: after');
    await cleanUp(tester);
  });

  testWidgets('tapping a notification opens its chat', (tester) async {
    await connect(tester);
    notifier.onOpen!(
      NotificationPayload(
        chat: (thread: Threads.channel(1), title: '#trail', isChannel: true),
      ),
    );
    await settle(tester);
    expect(find.widgetWithText(AppBar, '#trail'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('under the cover a notification opens no chat and leaves no '
      'draft', (tester) async {
    await connect(tester);
    final key = (await tester.runAsync(
      () => MeshStore(db).watchRadios().first,
    ))!.single.publicKey;
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp)))
        .read(coverModeProvider.notifier)
        .raise();
    await settle(tester);
    notifier.onOpen!(
      NotificationPayload(
        chat: (thread: Threads.channel(1), title: '#trail', isChannel: true),
        id: 77,
        radioKey: key,
        sender: 'Ridge',
        draft: 'On my way',
      ),
    );
    await settle(tester);
    expect(find.widgetWithText(AppBar, '#trail'), findsNothing);
    expect(
      await tester.runAsync(() => MeshStore(db).draft(key, Threads.channel(1))),
      isNull,
    );
    await cleanUp(tester);
  });

  testWidgets('a notification of another radio only brings up the app', (
    tester,
  ) async {
    await connect(tester);
    notifier.onOpen!(
      NotificationPayload(
        chat: (thread: Threads.channel(1), title: '#trail', isChannel: true),
        radioKey: 'ff' * 32,
      ),
    );
    await settle(tester);
    expect(find.widgetWithText(AppBar, '#trail'), findsNothing);
    expect(find.text('Public'), findsOneWidget, reason: 'still the chat list');
    await cleanUp(tester);
  });

  testWidgets('a reply that was not sent lands in the message box', (
    tester,
  ) async {
    await connect(tester);
    final key = (await tester.runAsync(
      () => MeshStore(db).watchRadios().first,
    ))!.single.publicKey;
    Future<void> tapUnsent(String text, int id) async {
      notifier.onOpen!(
        NotificationPayload(
          chat: (thread: Threads.channel(1), title: '#trail', isChannel: true),
          id: id,
          radioKey: key,
          sender: 'Ridge',
          draft: text,
        ),
      );
      await settle(tester);
    }

    String box() =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;

    await tapUnsent('On my way', 1);
    expect(find.widgetWithText(AppBar, '#trail'), findsOneWidget);
    expect(box(), '@[Ridge] On my way');

    // With the chat open, and something typed just before leaving the app.
    await tester.enterText(find.byType(TextField), 'Nearly there');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tapUnsent('Ten minutes', 2);
    expect(box(), 'Nearly there @[Ridge] Ten minutes');

    // The chat opened again is still the one in front.
    radio.queue.add(channelMessageFrame('Ridge: great', channel: 1));
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);
    expect(notifier.shown, isEmpty);
    await cleanUp(tester);
  });

  testWidgets('a reply kept as a draft shows up in the open chat', (
    tester,
  ) async {
    await connect(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Nearly there');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TextField)),
    );
    final drafts = container.read(chatDraftsProvider);
    final key = container.read(radioKeyProvider)!;
    // Not awaited inside runAsync: the open chat reads the database on the
    // test's clock, and a write waiting behind such a read would never end.
    var added = 0;
    for (final (slot, text) in [(0, 'for everyone'), (1, 'too long')]) {
      unawaited(
        drafts.add(key, Threads.channel(slot), text).then((_) => added++),
      );
      await settle(tester);
    }
    expect(added, 2);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Nearly there too long',
    );
    await tester.pageBack();
    await settle(tester);
    expect(find.text('Draft: Nearly there too long'), findsOneWidget);
    expect(find.text('Draft: for everyone'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('join a hashtag channel from the + button', (tester) async {
    await connect(tester);
    await tester.tap(find.byTooltip('Add a channel'));
    await settle(tester);
    await tester.tap(find.text('Join a #hashtag channel'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Hiking');
    await tester.tap(find.text('Join'));
    await settle(tester);

    expect(find.text('#hiking'), findsOneWidget);
    expect(radio.channels[2]!.$2, hashtagSecret('#hiking'));
    await cleanUp(tester);
  });

  testWidgets('leave a channel from its hold menu', (tester) async {
    await connect(tester);
    await tester.longPress(find.text('#trail'));
    await settle(tester);
    await tester.tap(find.text('Channel options'));
    await settle(tester);
    await tester.tap(find.text('Leave channel'));
    await settle(tester);
    await tester.tap(find.text('Leave'));
    await settle(tester);
    expect(find.text('#trail'), findsNothing);
    expect(radio.channels.containsKey(1), isFalse);
    await cleanUp(tester);
  });

  testWidgets('add a contact from a pasted link', (tester) async {
    await connect(tester);
    await tester.tap(tab('Nodes'));
    await settle(tester);
    await tester.tap(find.byTooltip('Add or share contacts'));
    await settle(tester);
    await tester.tap(find.text('Add from a link'));
    await settle(tester);
    final link = ContactLink(
      name: 'Dana',
      publicKey: PublicKey(List.filled(32, 4)),
      type: NodeType.chat,
    );
    await tester.enterText(find.byType(TextField).last, link.url);
    await tester.tap(find.text('Add'));
    await settle(tester);
    expect(find.text('Dana'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('a node heard nearby can be added', (tester) async {
    await connect(tester);
    link.emit(contactFrame('Eve', keyByte: 5)..[0] = PushCode.newAdvert);
    await settle(tester);
    await tester.tap(tab('Nodes'));
    await settle(tester);
    expect(find.text('Heard nearby, not added'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Add'));
    await settle(tester);
    expect(find.text('Heard nearby, not added'), findsNothing);
    expect(find.text('Eve'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('a full contact table offers to swap out the oldest', (
    tester,
  ) async {
    radioSetup = (r) => r
      ..contactLimit = 2
      ..contacts.add(
        contactFrame('Tom', keyByte: 9, lastModified: 11, lastAdvert: 5),
      );
    await connect(tester);
    await tester.tap(tab('Nodes'));
    await settle(tester);
    expect(find.text('2 of 2 contacts'), findsOneWidget);
    expect(
      find.text('Full: the radio won’t add new nodes it hears.'),
      findsOneWidget,
    );

    link.emit(contactFrame('Eve', keyByte: 5)..[0] = PushCode.newAdvert);
    await settle(tester);
    // Scroll it out from under the floating bar and + button.
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -300));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Add'));
    await settle(tester);
    expect(find.text('Contacts are full'), findsOneWidget);
    // Alice was never heard, so she goes before Tom.
    expect(find.textContaining('remove Alice (never heard)'), findsOneWidget);
    await tester.tap(find.text('Swap'));
    await settle(tester);
    expect(find.text('Removed Alice and added Eve'), findsOneWidget);
    expect(find.text('Alice'), findsNothing);
    expect(find.text('Tom'), findsOneWidget);
    expect(find.text('Eve'), findsOneWidget);

    // Make room: pick and remove (once the snackbar has gone).
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    await tester.tap(find.text('Make room'));
    await settle(tester);
    expect(find.text('Make room for contacts'), findsOneWidget);
    await tester.tap(find.text('Pick oldest 10'));
    await settle(tester);
    expect(find.text('After removing: 0 of 2 contacts'), findsOneWidget);
    await tester.tap(find.text('Remove 2'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await settle(tester);
    expect(find.text('Removed 2.'), findsOneWidget);
    expect(find.text('Nothing to remove.'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('favourites are starred and listed first', (tester) async {
    radioSetup = (r) =>
        r.contacts.add(contactFrame('Zed', keyByte: 9, lastModified: 11));
    await connect(tester);
    await tester.tap(tab('Nodes'));
    await settle(tester);
    await tester.longPress(find.text('Zed'));
    await settle(tester);
    await tester.tap(find.text('Add to favourites'));
    await settle(tester);

    expect(find.byIcon(Icons.star), findsOneWidget);
    final zed = tester.getTopLeft(find.text('Zed')).dy;
    final alice = tester.getTopLeft(find.text('Alice')).dy;
    expect(zed, lessThan(alice));
    await cleanUp(tester);
  });

  testWidgets('share my contact shows a QR code and copies the link', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    await connect(tester);
    await tester.tap(tab('Nodes'));
    await settle(tester);
    await tester.tap(find.byTooltip('Add or share contacts'));
    await settle(tester);
    await tester.tap(find.text('Share my contact'));
    await settle(tester);
    expect(find.bySemanticsLabel('QR code for My contact'), findsOneWidget);
    await tester.tap(find.text('Copy link'));
    await settle(tester);
    final parsed = MeshLink.parse(copied!) as ContactLink;
    expect(parsed.name, 'Base');
    await cleanUp(tester);
  });

  testWidgets('a repeater: log in, get its status, use the console', (
    tester,
  ) async {
    radioSetup = (r) => r
      // Its clock is right, so nothing is sent to set it.
      ..serverTime = DateTime.now().millisecondsSinceEpoch ~/ 1000
      ..servers[0x42] = (password: 'secret', status: repeaterStatusBlock())
      ..contacts.add(
        contactFrame(
          'Hill RPT',
          keyByte: 0x42,
          type: NodeType.repeater,
          lastModified: 11,
        ),
      );
    await connect(tester);
    await tester.tap(tab('Nodes'));
    await settle(tester);
    await tester.tap(find.text('Hill RPT'));
    await settle(tester);

    expect(find.widgetWithText(AppBar, 'Hill RPT'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'secret');
    await tester.tap(find.widgetWithText(FilledButton, 'Log in').last);
    await settle(tester);
    expect(find.text('Logged in as Admin'), findsOneWidget);

    // The status comes by itself after the login.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('uipg-battery')),
        matching: find.text('4.10 V'),
      ),
      findsOneWidget,
    );
    expect(find.text('1 d 1 h'), findsWidgets, reason: 'up time');

    Future<void> section(String name) async {
      final tab = find.byKey(ValueKey('uipg-$name'));
      await tester.ensureVisible(tab);
      await settle(tester);
      await tester.tap(tab);
      await settle(tester);
    }

    await section('commands');
    await tester.ensureVisible(find.byTooltip('Send command'));
    await settle(tester);
    await tester.enterText(find.byType(TextField).last, 'ver');
    await tester.tap(find.byTooltip('Send command'));
    await settle(tester);
    expect(find.text('> ver'), findsOneWidget);
    expect(find.text('v1.18.0'), findsOneWidget);

    radio.consoleReply = '42AABBCC:90:-22';
    final neighbours = find.widgetWithText(ActionChip, 'Neighbors');
    await tester.ensureVisible(neighbours);
    await settle(tester);
    await tester.tap(neighbours);
    await settle(tester);
    expect(find.text('> neighbors'), findsOneWidget);
    expect(find.textContaining('-5.5 dB'), findsOneWidget);

    await section('more');
    await tester.ensureVisible(find.text('Ping'));
    await settle(tester);
    await tester.tap(find.text('Ping'));
    await settle(tester);
    // Five pings in a row, each with its own line.
    expect(find.textContaining('It heard you at'), findsNWidgets(5));
    await cleanUp(tester);
  });

  testWidgets('the radio command line runs commands and hides passwords', (
    tester,
  ) async {
    await connect(tester);
    await goTo(tester, 'Home', settle);
    await openAllSettings(tester, settle);
    await tester.scrollUntilVisible(find.text('Command line'), 200);
    await tester.ensureVisible(find.text('Command line'));
    await settle(tester);
    await tester.tap(find.text('Command line'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'get name');
    await tester.tap(find.byTooltip('Run command'));
    await settle(tester);
    expect(find.text('> ran get name'), findsOneWidget);

    await tester.tap(find.byTooltip('Wi-Fi setup'));
    await settle(tester);
    await tester.enterText(find.byType(TextField).at(1), 'Camp');
    await tester.enterText(find.byType(TextField).at(2), 'hunter2');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.text('> set wifi.pwd ••••••'), findsOneWidget);
    expect(find.textContaining('> ran set wifi.pwd hunter2'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('search finds a message and opens its chat', (tester) async {
    await connect(tester);
    radio.queue.add(channelMessageFrame('Ridge: summit at noon', channel: 1));
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);

    await tester.tap(find.byTooltip('Search messages'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'summit');
    await tester.pump(const Duration(milliseconds: 300));
    await settle(tester);
    expect(find.text('#trail'), findsOneWidget);

    await tester.tap(find.text('#trail'));
    await settle(tester);
    expect(find.widgetWithText(AppBar, '#trail'), findsOneWidget);
    expect(find.text('summit at noon'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('a failed connection shows why and stays on the connect screen', (
    tester,
  ) async {
    connector.failOpen = true;
    await connect(tester);
    expect(
      find.text('The connection closed before setup finished.'),
      findsOneWidget,
    );
    expect(find.text('Connect a radio'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('a wrong reply at connect says another app may hold the radio', (
    tester,
  ) async {
    radioSetup = (radio) => radio.wrongStartReply = true;
    await connect(tester);
    expect(
      find.text(
        "The radio didn't reply as expected. Another app may be connected "
        'to it: close that app, then try again.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('RadioUnexpectedReply'), findsNothing);
    await cleanUp(tester);
  });

  testWidgets('a dropped radio reconnects while the chats stay open', (
    tester,
  ) async {
    await connect(tester);
    await tester.tap(find.text('Public'));
    await settle(tester);
    final firstLink = link;

    connector.failOpen = true;
    firstLink.drop();
    await settle(tester);
    expect(
      find.widgetWithText(AppBar, 'Public'),
      findsOneWidget,
      reason: 'the conversation stays open',
    );
    expect(find.text('Goes out when the radio is back'), findsOneWidget);

    await tester.pageBack();
    await settle(tester);
    expect(find.textContaining('Reconnecting to the radio'), findsOneWidget);
    expect(
      find.text('The connection closed before setup finished.'),
      findsOneWidget,
    );

    connector.failOpen = false;
    await tester.tap(find.text('Try now'));
    await settle(tester);
    expect(find.textContaining('Reconnecting'), findsNothing);
    expect(link, isNot(same(firstLink)));
    expect(find.text('Public'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('the app reconnects to the last radio at launch', (tester) async {
    await connect(tester);
    await cleanUp(tester);

    // A fresh start with the same database.
    final opensBefore = connector.opened.length;
    db = MeshDatabase.inMemory();
    await tester.runAsync(() async {
      final store = MeshStore(db);
      final self = decodeFrame(selfInfoFrame(name: 'Base')) as SelfInfo;
      await store.rememberRadio(self);
      await store.saveSetting(
        ConnectionController.lastRadioSetting,
        '{"target":{"kind":"ble","id":"aa","label":"MeshCore-Base"},'
        '"radioKey":"${self.publicKey.hex}","radioName":"Base",'
        '"autoConnect":true}',
      );
    });
    await pumpApp(tester);
    await settle(tester);

    expect(find.text('Connect a radio'), findsNothing);
    expect(find.text('Base'), findsOneWidget);
    expect(connector.opened.length, opensBefore + 1);
    expect((connector.opened.last as BleTarget).deviceId, 'aa');
    await cleanUp(tester);
  });

  testWidgets('disconnecting on purpose stops reconnecting, even at launch', (
    tester,
  ) async {
    await connect(tester);
    await goTo(tester, 'Home', settle);
    await tester.tap(find.byTooltip('Disconnect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('home-disconnect-yes')));
    await settle(tester);
    expect(find.textContaining('No radio connected'), findsOneWidget);

    final saved = await tester.runAsync(
      () => MeshStore(db).setting(ConnectionController.lastRadioSetting),
    );
    expect(saved, contains('"autoConnect":false'));

    final opens = connector.opened.length;
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await pumpApp(tester);
    await settle(tester);
    expect(find.textContaining('No radio connected'), findsOneWidget);
    expect(connector.opened.length, opens, reason: 'no automatic connect');
    await cleanUp(tester);
  });

  testWidgets('the full app shows with no radio ever connected', (
    tester,
  ) async {
    await pumpApp(tester);
    expect(find.textContaining('No radio yet'), findsOneWidget);
    expect(tab('Chats'), findsOneWidget);
    expect(tab('Map'), findsOneWidget);
    expect(find.byTooltip('Settings'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('saved chats open with no radio, and lead back to connecting', (
    tester,
  ) async {
    await connect(tester);
    await goTo(tester, 'Home', settle);
    await tester.tap(find.byTooltip('Disconnect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('home-disconnect-yes')));
    await settle(tester);
    final opens = connector.opened.length;

    expect(find.textContaining('No radio connected'), findsOneWidget);
    expect(find.byTooltip('Disconnect'), findsNothing);
    expect(tab('Chats'), findsOneWidget);
    expect(connector.opened.length, opens, reason: 'nothing connects');

    await tester.tap(find.text('Connect'));
    await settle(tester);
    expect(find.text('Connect a radio'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('the app stays alive in the background while connected', (
    tester,
  ) async {
    await connect(tester);
    expect(keepAlive.calls, hasLength(1));
    expect(keepAlive.calls.single, startsWith('Connected to '));

    await goTo(tester, 'Home', settle);
    await tester.tap(find.byTooltip('Disconnect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('home-disconnect-yes')));
    await settle(tester);
    expect(keepAlive.calls.last, 'stop');
    await cleanUp(tester);
  });

  testWidgets('asks about the battery saver until told not now', (
    tester,
  ) async {
    keepAlive.restricted = true;
    await connect(tester);
    expect(find.textContaining('Battery saver can drop'), findsOneWidget);
    await tester.tap(find.text('Allow'));
    await settle(tester);
    expect(keepAlive.requests, 1);

    await tester.tap(find.text('Not now'));
    await settle(tester);
    expect(find.textContaining('Battery saver can drop'), findsNothing);
    final saved = await tester.runAsync(
      () => MeshStore(db).setting(batteryPromptDismissedSetting),
    );
    expect(saved, isNotNull);
    await cleanUp(tester);
  });

  testWidgets('find channels shows what is heard on air, and joins', (
    tester,
  ) async {
    await connect(tester);
    void hear(int code) => link.emit([
      PushCode.rxLog,
      24,
      -90 & 0xFF,
      (PayloadKind.groupText.value << 2) | 1,
      0,
      code,
      1,
      2,
    ]);
    hear(hashtagCode('#hiking'));
    hear(hashtagCode('#hiking'));
    // A code no listed name has.
    var unknown = 0;
    while ({
      for (final g in channelDirectory) ...g.names.map(hashtagCode),
      for (final c in radio.channels.values)
        channelCode(Uint8List.fromList(c.$2)),
    }.contains(unknown)) {
      unknown++;
    }
    hear(unknown);
    await settle(tester);

    await tester.tap(find.byTooltip('Add a channel'));
    await settle(tester);
    await tester.tap(find.text('Find channels'));
    await settle(tester);
    expect(find.textContaining('Probably heard on air: 2×'), findsWidgets);
    expect(
      find.text('Unnamed channel (code ${codeLabel(unknown)})'),
      findsOneWidget,
    );

    await tester.tap(find.bySemanticsLabel('Join #hiking').first);
    await settle(tester);
    expect(find.text('Joined #hiking'), findsOneWidget);
    expect(radio.channels.values.map((c) => c.$1), contains('#hiking'));
    await cleanUp(tester);
  });

  testWidgets('share a position or a contact, and open what others share', (
    tester,
  ) async {
    radioSetup = (r) =>
        r.contacts.add(contactFrame('Zed', keyByte: 9, lastModified: 11));
    await connect(tester);
    await tester.tap(find.text('#trail'));
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('chat-plus')));
    await settle(tester);
    await tester.tap(find.text('My position'));
    await settle(tester);
    final box = find.byType(TextField);
    expect(
      tester.widget<TextField>(box).controller!.text,
      '📍 46.50000,-121.25000',
      reason: 'put in the box to check before sending',
    );
    await tester.tap(find.byTooltip('Send'));
    await settle(tester);
    expect(find.text('Show on map'), findsOneWidget);
    await tester.tap(find.text('Show on map'));
    await settle(tester);
    expect(find.text('46.50000, -121.25000'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);

    // A contact shared by someone else can be added in one tap.
    final shared = ContactLink(
      name: 'Eve',
      publicKey: PublicKey(List.filled(32, 5)),
      type: NodeType.chat,
    ).url;
    radio.queue.add(channelMessageFrame('Ridge: meet $shared', channel: 1));
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);
    await tester.tap(find.text('Add Eve'));
    await settle(tester);
    expect(find.text('Added Eve'), findsOneWidget);
    expect(
      radio.contacts.any((c) => c[1] == 5),
      isTrue,
      reason: 'the radio has Eve now',
    );
    await cleanUp(tester);
  });

  testWidgets('packets heard show in the packet log', (tester) async {
    await connect(tester);
    link.emit([
      PushCode.rxLog,
      24, // 6 dB
      -90 & 0xFF,
      (PayloadKind.groupText.value << 2) | 1,
      1, 0x11,
      0x9c, 1, 2,
    ]);
    await settle(tester);
    await goTo(tester, 'Home', settle);
    await tester.tap(find.byTooltip('Connection'));
    await settle(tester);
    await tester.tap(find.byTooltip('Connection log'));
    await settle(tester);
    await tester.tap(find.byTooltip('Packets heard'));
    await settle(tester);
    expect(find.text('Packets heard'), findsOneWidget);
    expect(find.text('1 shown of 1 heard'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Channel message'), findsOneWidget);
    expect(find.textContaining('via 11'), findsOneWidget);
    expect(find.textContaining('SNR 6.0 dB · RSSI -90 dBm'), findsOneWidget);
    await cleanUp(tester);
  });

  testWidgets('a message arriving shows in the chat list', (tester) async {
    await connect(tester);
    radio.queue.add(channelMessageFrame('Ridge: summit at noon'));
    link.emit([PushCode.messagesWaiting]);
    await settle(tester);

    expect(find.text('Ridge: summit at noon'), findsOneWidget);
    await cleanUp(tester);
  });
}
