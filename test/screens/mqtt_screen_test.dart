// Setting up MQTT servers, what the page says about them, and posts from
// the internet in a chat.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/about.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/internet_posts.dart';
import 'package:notoryx_core/app/message_filters.dart';
import 'package:notoryx_core/app/mqtt_bridge.dart';
import 'package:notoryx_core/app/network_look.dart';
import 'package:notoryx_core/app/repeater_logins.dart' show loginVaultProvider;
import 'package:notoryx_core/app/spam_filter.dart' show spamFilterSetting;
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/internet_post_bubble.dart';
import 'package:notoryx_core/screens/mqtt_feed_screen.dart';
import 'package:notoryx_core/screens/mqtt_screen.dart';
import 'package:notoryx_core/screens/mqtt_server_screen.dart';
import 'package:notoryx_core/screens/pin_pad.dart';

import '../support/connected_app.dart';
import '../support/memory_login_vault.dart';
import '../support/mesh_packets.dart';
import '../support/mqtt_fakes.dart';
import '../support/radio_frames.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  late FakeBroker broker;
  late MemoryLoginVault vault;

  Future<ConnectedApp> open(
    WidgetTester tester, {
    Widget home = const MqttScreen(),
    Locale locale = const Locale('en'),
    double textScale = 1,
    Size size = const Size(800, 4000),
    Future<void> Function(ConnectedApp app)? before,
    void Function(FakeBroker broker)? prepare,
    List<Override> overrides = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    broker = FakeBroker();
    prepare?.call(broker);
    vault = MemoryLoginVault();
    final app = await ConnectedApp.open(
      tester,
      home: (_) => home,
      locale: locale,
      textScale: textScale,
      before: before,
      overrides: [
        mqttSinkProvider.overrideWithValue(broker.sink),
        appVersionProvider.overrideWith(
          (_) async => (name: 'app', version: '1.2.3', build: '1'),
        ),
        loginVaultProvider.overrideWithValue(vault),
        ...overrides,
      ],
    );
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp)))
        .listen(mqttBridgeProvider, (_, _) {});
    await app.settle();
    return app;
  }

  /// Ends what runs, with its timers.
  Future<void> close(WidgetTester tester, ConnectedApp app) async {
    await app.setConnected(false);
    await tester.pump(const Duration(seconds: 1));
    await app.close();
  }

  Future<List<MqttServer>> kept(ConnectedApp app) => app.run(
    () async =>
        readMqttServers(servers: await app.store.setting(mqttServersSetting)),
  );

  Future<void> fill(WidgetTester tester, String label, String text) =>
      tester.enterText(find.widgetWithText(TextField, label), text);

  testWidgets('adding a server changes nothing until it is switched on', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.text('No servers yet'), findsOneWidget);
    expect(find.textContaining('A separate key doesn’t hide'), findsOneWidget);
    await app.tap(_key('mqtt-add'));
    for (final off in ['share', 'direct', 'own', 'listen', 'key']) {
      expect(
        tester.widget<SwitchListTile>(_key('mqtt-$off')).value,
        isFalse,
        reason: off,
      );
    }
    // The other two only mean something once sharing is on.
    expect(tester.widget<SwitchListTile>(_key('mqtt-own')).onChanged, isNull);

    await fill(tester, 'Server', 'https://mqtt.example.org');
    await app.tap(_key('mqtt-save'));
    expect(find.textContaining('Enter only a name'), findsOneWidget);
    await fill(tester, 'Server', 'mqtt.example.org');
    await app.tap(_key('mqtt-share'));
    await fill(tester, 'Region code', 'xyz');
    await app.tap(_key('mqtt-sign-password'));
    await fill(tester, 'Username', 'sam');
    await fill(tester, 'Password', 'tree-frog');
    await app.tap(_key('mqtt-save'));
    await app.settle();
    expect(find.byType(MqttServerScreen), findsNothing);

    final s = (await kept(app)).single;
    expect((s.enabled, s.tls, s.port, s.region), (false, true, 8883, 'XYZ'));
    expect((s.share, s.shareDirect, s.shareOwn), (true, false, false));
    expect(vault.entries.values.single, contains('tree-frog'));
    expect(broker.dials, isEmpty);

    await app.tap(_key('mqtt-on-main'));
    expect(broker.dials.single.password, 'tree-frog');
    expect(find.text('Connected'), findsOneWidget);

    await app.tap(_key('mqtt-remove-main'));
    expect(find.text('Remove mqtt.example.org?'), findsOneWidget);
    await app.tap(find.widgetWithText(TextButton, 'Remove').last);
    expect(await kept(app), isEmpty);
    expect(vault.entries, isEmpty);
    expect(broker.open, 0);
    await close(tester, app);
  });

  testWidgets('no encryption only at home, and only when agreed to', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(_key('mqtt-add'));
    await app.tap(_key('mqtt-local'));
    expect(find.widgetWithText(TextField, '1883'), findsOneWidget);
    await fill(tester, 'Server', '172.20.0.5');
    await app.tap(_key('mqtt-save'));
    expect(find.text('Agree to this first.'), findsOneWidget);
    await app.tap(_key('mqtt-clear'));
    await fill(tester, 'Server', 'mqtt.example.org');
    await app.tap(_key('mqtt-save'));
    expect(find.textContaining('only a server on your own'), findsOneWidget);
    await fill(tester, 'Server', '172.20.0.5');
    await app.tap(_key('mqtt-save'));
    expect((await kept(app)).single.tls, isFalse);
    await close(tester, app);
  });

  testWidgets('says why a server isn’t reached', (tester) async {
    final app = await open(
      tester,
      before: (app) => app.store.saveSetting(
        mqttServersSetting,
        jsonEncode([
          const MqttServer(id: 'main', host: 'mqtt.example.org').toJson(),
        ]),
      ),
    );
    broker.problem = MqttProblem.signIn;
    await app.tap(_key('mqtt-on-main'));
    expect(find.textContaining('refused the sign-in'), findsOneWidget);
    expect(find.text('Stopped'), findsOneWidget);
    broker.problem = null;
    await app.tap(find.text('Try now'));
    expect(find.text('Connected'), findsOneWidget);
    await close(tester, app);
  });

  testWidgets('the pages ask for the PIN under the cover', (tester) async {
    for (final page in [
      const MqttScreen(),
      const MqttServerScreen(),
      const MqttFeedScreen(),
    ]) {
      final app = await open(tester, home: page);
      expect(find.byType(CoverGate), findsNothing);
      ProviderScope.containerOf(tester.element(find.byType(MaterialApp)))
          .read(coverModeProvider.notifier)
          .raise();
      await app.settle();
      expect(find.byType(CoverGate), findsOneWidget);
      await close(tester, app);
    }
  });

  testWidgets('fits a small phone with large text, in long languages', (
    tester,
  ) async {
    for (final locale in ['de', 'ru', 'ja']) {
      for (final page in [
        const MqttScreen(),
        MqttServerScreen(
          server: MqttServer.fromJson({
            ...const MqttServer(
              id: 'main',
              tls: false,
              webSocket: true,
            ).toJson(),
            'ownTopic': 'a',
            'signIn': 'password',
          }),
        ),
      ]) {
        final app = await open(
          tester,
          home: page,
          locale: Locale(locale),
          textScale: 2,
          size: const Size(320, 6000),
          before: (app) => app.store.saveSetting(
            mqttServersSetting,
            jsonEncode([
              const MqttServer(id: 'main', host: 'mqtt.example.org').toJson(),
            ]),
          ),
        );
        expect(tester.takeException(), isNull, reason: locale);
        await close(tester, app);
      }
    }
  });

  testWidgets('a post from the internet shows in its chat, marked', (
    tester,
  ) async {
    const thread = 'c:1';
    late String mark;
    InternetPost post(String body, {int sentAt = 5}) => InternetPost(
      channel: mark,
      sender: 'Sam',
      body: body,
      sentAt: sentAt,
      gotAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
    final app = await open(
      tester,
      home: const ConversationScreen(
        thread: thread,
        title: '#trail',
        isChannel: true,
      ),
      before: (app) async {
        final channels = await app.store.watchChannels(app.radioKey).first;
        mark = channelMark(channels.firstWhere((c) => c.slot == 1).secret);
        await app.store.saveSetting(
          'inetposts:${app.radioKey}',
          jsonEncode([
            post('see https://example.org').toJson(),
            post('by radio too', sentAt: 1700000000).toJson(),
          ]),
        );
      },
    );
    expect(find.byType(InternetPostBubble), findsNWidgets(2));
    expect(
      find.text('Heard over the internet, sender not proven'),
      findsNWidgets(2),
    );
    // The radio hears one of them as well: only that one is shown.
    app.radio.queue.add(channelMessageFrame('Sam: by radio too', channel: 1));
    app.radio.link.emit([PushCode.messagesWaiting]);
    await app.settle(12);
    expect(find.byType(InternetPostBubble), findsOneWidget);
    expect(find.textContaining('by radio too'), findsOneWidget);

    await app.tap(find.byTooltip('Options for this post'));
    await app.tap(find.text('Delete'));
    expect(find.byType(InternetPostBubble), findsNothing);
    await close(tester, app);
  });

  /// The trail channel with [bodies] in it from the internet, a second apart.
  Future<(ConnectedApp, InternetPost Function(String, {int sentAt, String by}))>
  openTrail(
    WidgetTester tester,
    List<(String, String)> bodies, {
    Future<void> Function(ConnectedApp app)? before,
  }) async {
    late String mark;
    var at = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60;
    InternetPost post(String body, {int sentAt = 5, String by = 'Sam'}) =>
        InternetPost(
          channel: mark,
          sender: by,
          body: body,
          sentAt: sentAt,
          gotAt: at++,
        );
    final app = await open(
      tester,
      home: const ConversationScreen(
        thread: 'c:1',
        title: '#trail',
        isChannel: true,
      ),
      before: (app) async {
        final channels = await app.store.watchChannels(app.radioKey).first;
        mark = channelMark(channels.firstWhere((c) => c.slot == 1).secret);
        await app.store.saveSetting(
          'inetposts:${app.radioKey}',
          jsonEncode([
            for (final (by, body) in bodies)
              post(body, by: by, sentAt: 1700000000).toJson(),
          ]),
        );
        await before?.call(app);
      },
    );
    return (app, post);
  }

  testWidgets('a deleted message doesn’t come back from the internet', (
    tester,
  ) async {
    final (app, _) = await openTrail(tester, [
      ('Sam', 'by radio too'),
      ('Sam', 'another'),
    ]);
    app.radio.queue.add(channelMessageFrame('Sam: by radio too', channel: 1));
    app.radio.link.emit([PushCode.messagesWaiting]);
    await app.settle(12);
    expect(find.byType(InternetPostBubble), findsOneWidget);
    await tester.longPress(find.textContaining('by radio too'));
    await app.settle();
    await app.tap(find.text('Delete').last);
    await app.tap(find.widgetWithText(TextButton, 'Delete'));
    await app.settle(12);
    expect(find.textContaining('by radio too'), findsNothing);
    expect(find.byType(InternetPostBubble), findsOneWidget);
    await close(tester, app);
  });

  testWidgets('the person’s filters count for these posts too', (tester) async {
    final (app, _) = await openTrail(
      tester,
      [
        ('Sam', 'cheap boots here'),
        ('Boots Shop', 'hello'),
        ('Mia', 'buy now'),
        ('Mia', 'Buy  now'),
        ('Mia', 'buy now'),
        ('Sam', 'SOS boots lost'),
        ('Sam', 'fine weather'),
      ],
      before: (app) async {
        final filters = MessageFilters(app.store);
        await filters.saveRule(FilterRule(id: 0, words: 'boots'));
        await app.store.saveSetting(spamFilterSetting, '1');
      },
    );
    Finder bubble(String text) => find.widgetWithText(InternetPostBubble, text);
    expect(bubble('cheap boots here'), findsNothing);
    expect(bubble('buy now'), findsOneWidget);
    expect(bubble('Buy  now'), findsOneWidget);
    expect(bubble('SOS boots lost'), findsOneWidget);
    expect(bubble('fine weather'), findsOneWidget);
    await close(tester, app);
  });

  testWidgets('the menu stays with the post it was opened for', (tester) async {
    final (app, post) = await openTrail(tester, [('Sam', 'first')]);
    await app.tap(find.byTooltip('Options for this post'));
    final now = await app.run(
      () => app.store.setting('inetposts:${app.radioKey}'),
    );
    await app.run(
      () => app.store.saveSetting(
        'inetposts:${app.radioKey}',
        jsonEncode([...jsonDecode(now!) as List, post('second').toJson()]),
      ),
    );
    await app.settle();
    await app.tap(find.text('Delete'));
    await app.settle();
    expect(find.widgetWithText(InternetPostBubble, 'first'), findsNothing);
    expect(find.widgetWithText(InternetPostBubble, 'second'), findsOneWidget);
    await close(tester, app);
  });

  testWidgets('says when it can’t listen, and which password is kept', (
    tester,
  ) async {
    final app = await open(tester);
    expect(
      find.textContaining('gets an ID that stays the same'),
      findsOneWidget,
    );
    expect(find.textContaining('RSSI and SNR'), findsOneWidget);
    await app.tap(_key('mqtt-add'));
    await fill(tester, 'Server', 'mqtt.example.org');
    await app.tap(_key('mqtt-sign-password'));
    await fill(tester, 'Username', 'sam');
    await fill(tester, 'Password', 'tree-frog');
    await app.tap(_key('mqtt-listen'));
    await app.tap(find.text('Connect through a WebSocket'));
    final listen = tester.widget<SwitchListTile>(_key('mqtt-listen'));
    expect((listen.value, listen.onChanged), (false, null));
    expect(
      find.textContaining('Not possible over a WebSocket'),
      findsOneWidget,
    );
    await app.tap(_key('mqtt-save'));
    await app.settle();
    expect((await kept(app)).single.listen, isFalse);

    await app.tap(_key('mqtt-edit-main'));
    await app.settle();
    expect(find.textContaining('A password is stored'), findsOneWidget);
    await fill(tester, 'Server', 'other.example.org');
    await tester.pump();
    expect(find.textContaining('A password is stored'), findsNothing);
    await close(tester, app);
  });

  testWidgets('the feed lists what others shared', (tester) async {
    final app = await open(
      tester,
      home: const MqttFeedScreen(),
      before: (app) => app.store.saveSetting(
        mqttServersSetting,
        jsonEncode([
          MqttServer.fromJson({
            'id': 'main',
            'enabled': true,
            'host': 'mqtt.example.org',
            'listen': true,
          })!.toJson(),
        ]),
      ),
    );
    expect(find.text('Nothing yet'), findsOneWidget);
    broker.tell(
      'cd' * 32,
      RxLog(
        snr: 5,
        rssi: -90,
        packet: postPacket('Sam: x', secret: List.filled(16, 9), at: 1),
      ),
    );
    await app.settle();
    expect(find.textContaining('Heard by Ridge Relay'), findsOneWidget);
    await close(tester, app);
  });

  testWidgets('says so when there is no network, and goes on by itself', (
    tester,
  ) async {
    var addresses = <String>{};
    final app = await open(
      tester,
      overrides: [
        networkAddressesProvider.overrideWithValue(() async => addresses),
      ],
      before: (app) => app.store.saveSetting(
        mqttServersSetting,
        jsonEncode([
          const MqttServer(
            id: 'main',
            name: 'Home',
            enabled: true,
            host: 'mqtt.example.org',
            region: 'XYZ',
            share: true,
          ).toJson(),
        ]),
      ),
      prepare: (b) => b.problem = MqttProblem.unreachable,
    );
    expect(find.textContaining('No internet right now'), findsOneWidget);

    broker.problem = null;
    addresses = {'192.0.2.7'};
    await tester.pump(networkLookEvery);
    await app.settle();
    expect(find.textContaining('No internet right now'), findsNothing);
    expect(find.text('Connected'), findsOneWidget);
    await close(tester, app);
  });
}
