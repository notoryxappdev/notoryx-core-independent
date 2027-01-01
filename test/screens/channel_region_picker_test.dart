// The region picker in a channel's chat, on a connected radio.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/channel_regions.dart';
import 'package:notoryx_core/radio/protocol/region_scope.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/my_regions_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

void main() {
  Future<ConnectedApp> open(
    WidgetTester tester, {
    Future<void> Function(ConnectedApp app)? before,
    bool channel = true,
  }) {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    return ConnectedApp.open(
      tester,
      before: before,
      home: (_) => channel
          ? const ConversationScreen(
              thread: 'c:1',
              title: '#trail',
              isChannel: true,
            )
          : ConversationScreen(thread: 'd:${'01' * 32}', title: 'Alice'),
    );
  }

  String label(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('channel-region-label')))
      .data!;

  Future<void> openPicker(WidgetTester tester, ConnectedApp app) async {
    await app.tap(find.byKey(const ValueKey('chat-menu')));
    await tester.tap(find.byKey(const ValueKey('chat-menu-region')));
    await app.settle();
  }

  Future<void> send(WidgetTester tester, ConnectedApp app, String text) async {
    await tester.enterText(find.byType(TextField).last, text);
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await app.settle();
  }

  testWidgets('a channel starts on the whole mesh, shown in the header', (
    tester,
  ) async {
    final app = await open(tester);
    expect(label(tester), 'Private · Whole mesh');
    await app.close();
  });

  testWidgets('a direct chat has no region picker', (tester) async {
    final app = await open(tester, channel: false);
    await app.tap(find.byKey(const ValueKey('chat-menu')));
    expect(find.byKey(const ValueKey('chat-menu-clear')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-menu-region')), findsNothing);
    expect(find.byKey(const ValueKey('channel-region-label')), findsNothing);
    await app.close();
  });

  testWidgets('picking a region shows it and scopes the next post', (
    tester,
  ) async {
    final app = await open(
      tester,
      before: (app) => addMyRegions(app.store, ['ny', 'ct']),
    );
    await openPicker(tester, app);
    expect(find.text('Region for this channel'), findsOneWidget);
    expect(find.byKey(const ValueKey('region-whole-mesh')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('region-pick-ny')));
    await app.settle();
    expect(label(tester), 'Private · Region: ny');
    expect(
      await app.run(() => sendRegionFor(app.store, app.radioKey, 1)),
      'ny',
    );

    await send(tester, app, 'bridge is out');
    expect(app.radio.postScopes, [regionKey('ny')]);
    expect(app.radio.floodScope, isNull);
    // The post carries its region in the chat.
    expect(find.textContaining('📍 ny'), findsOneWidget);
    await app.close();
  });

  testWidgets('the header follows when the slot gets another channel', (
    tester,
  ) async {
    final app = await open(
      tester,
      before: (app) => setChannelRegion(app.store, app.radioKey, 1, 'ny'),
    );
    expect(label(tester), 'Private · Region: ny');
    unawaited(app.sync.leaveChannel(1));
    await app.settle();
    unawaited(app.sync.addChannel('#hills', List.filled(16, 0x22)));
    await app.settle();
    expect(label(tester), 'Private · Whole mesh');
    await app.close();
  });

  testWidgets('tapping the region in use clears it', (tester) async {
    final app = await open(
      tester,
      before: (app) async {
        await addMyRegion(app.store, 'ny');
        await setChannelRegion(app.store, app.radioKey, 1, 'ny');
      },
    );
    expect(label(tester), 'Private · Region: ny');
    await openPicker(tester, app);
    expect(
      find.text('In use. Tap to go back to the whole mesh.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('region-pick-ny')));
    await app.settle();
    expect(label(tester), 'Private · Whole mesh');

    await send(tester, app, 'for everyone');
    expect(app.radio.postScopes, [null]);
    await app.close();
  });

  testWidgets('whole mesh can be picked from the list too', (tester) async {
    final app = await open(
      tester,
      before: (app) async {
        await addMyRegion(app.store, 'ny');
        await setChannelRegion(app.store, app.radioKey, 1, 'ny');
      },
    );
    await openPicker(tester, app);
    await tester.tap(find.byKey(const ValueKey('region-whole-mesh')));
    await app.settle();
    expect(label(tester), 'Private · Whole mesh');
    await app.close();
  });

  testWidgets('the choice belongs to one channel only', (tester) async {
    final app = await open(
      tester,
      before: (app) async {
        await addMyRegion(app.store, 'ny');
        await setChannelRegion(app.store, app.radioKey, 0, 'ny');
      },
    );
    // This is slot 1; slot 0 has the region.
    expect(label(tester), 'Private · Whole mesh');
    await app.close();
  });

  testWidgets('the picker leads to My regions', (tester) async {
    final app = await open(tester);
    await openPicker(tester, app);
    await tester.tap(find.byKey(const ValueKey('region-manage')));
    await app.settle();
    expect(find.byType(MyRegionsScreen), findsOneWidget);
    await app.close();
  });

  testWidgets(
    'received posts show a known region by name, others as regional',
    (tester) async {
      final app = await open(
        tester,
        before: (app) async {
          await app.store.saveIncoming(
            app.radioKey,
            channelPost('Sam: from the city', 1798620000, slot: 1),
            region: 'ny',
          );
          await app.store.saveIncoming(
            app.radioKey,
            channelPost('Sam: from far away', 1798620060, slot: 1),
            region: unknownRegionMark,
          );
          await app.store.saveIncoming(
            app.radioKey,
            channelPost('Sam: for everyone', 1798620120, slot: 1),
          );
        },
      );
      expect(find.textContaining('📍 ny'), findsOneWidget);
      expect(find.textContaining('📍 regional'), findsOneWidget);
      expect(find.textContaining('📍'), findsNWidgets(2));
      await app.close();
    },
  );

  testWidgets('deleting a region from the list puts its channels back', (
    tester,
  ) async {
    final app = await open(
      tester,
      before: (app) async {
        await addMyRegion(app.store, 'ny');
        await setChannelRegion(app.store, app.radioKey, 1, 'ny');
      },
    );
    expect(label(tester), 'Private · Region: ny');
    // Started here, not awaited: the page is listening to the same
    // settings, and its answers only arrive while the test pumps.
    final removed = removeMyRegion(app.store, 'ny');
    await app.settle(12);
    await removed;
    expect(label(tester), 'Private · Whole mesh');
    expect(
      await app.run(() => sendRegionFor(app.store, app.radioKey, 1)),
      isNull,
    );
    await app.close();
  });

  testWidgets('typing during a network scan: it waits, and says so', (
    tester,
  ) async {
    final app = await open(tester);
    app.sync.session.away = AwayReason.scanning;
    await send(tester, app, 'see you there');
    expect(app.radio.sentTexts, isEmpty);
    expect(
      find.textContaining('This goes out when it is back'),
      findsOneWidget,
    );
    expect(find.textContaining('see you there'), findsWidgets);
    final waiting = await app.run(
      () => app.store.waitingMessages(app.radioKey),
    );
    expect(waiting.single.body, 'see you there');
    await app.close();
  });
}
