// What the chats say about messages that wait for their turn, and about
// channels the radio didn't answer for.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/delivery.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/chats_tab.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';

import '../support/connected_app.dart';

final _alice = PublicKey(List.filled(32, 1));

void main() {
  Future<void> write(ConnectedApp app) async {
    await app.sync.sendDirect(_alice, 'first one', waitIfGone: true);
    await app.sync.sendDirect(_alice, 'second one', waitIfGone: true);
  }

  testWidgets('a message says that it waits for its turn, and can be stopped', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => ConversationScreen(
        thread: Threads.direct(_alice.hex),
        title: 'Alice',
        isChannel: false,
      ),
      before: write,
    );
    expect(find.textContaining('Waiting for its turn'), findsOneWidget);
    expect(find.textContaining('Waiting for the radio'), findsNothing);
    expect(app.radio.sentTexts, isNot(contains('second one')));

    await tester.longPress(find.text('second one'));
    await app.settle();
    await app.tap(find.text('Stop trying'));
    expect(app.sync.queued, isEmpty);
    expect(find.textContaining('Waiting for its turn'), findsNothing);
    expect(app.radio.sentTexts, isNot(contains('second one')));
    final id = app.sync.retrying.single;
    await app.run(() => app.sync.stopTrying(id));
    await app.close();
  });

  testWidgets('a large text and a narrow screen cut nothing off', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await ConnectedApp.open(
      tester,
      home: (app) => Scaffold(body: ChatsTab(radioKey: app.radioKey)),
      before: write,
      textScale: 2,
      locale: const Locale('de'),
      overrides: [
        unreadSlotsProvider.overrideWith((_) => Stream.value({1, 4})),
      ],
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('zu 2 Kanälen'), findsOneWidget);
    await app.close();
  });

  testWidgets('the list of chats says so too, and the strip leaves it out', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (app) => Scaffold(body: ChatsTab(radioKey: app.radioKey)),
      before: write,
    );
    // The strip above is for those that wait for a radio.
    expect(find.textContaining('waiting to be sent'), findsNothing);
    expect(find.byIcon(Icons.hourglass_empty), findsOneWidget);
    // Clearing the chat takes it back before it is ever sent.
    await tester.longPress(find.text('Alice'));
    await app.settle();
    await app.tap(find.text('Clear chat').last);
    await app.tap(find.widgetWithText(TextButton, 'Clear chat'));
    expect(app.radio.sentTexts, isNot(contains('second one')));
    expect(app.sync.queued, isEmpty);
    expect(app.sync.retrying, isEmpty);
    await app.close();
  });

  test('the details explain the wait', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final report = deliveryReport(
      const Message(
        id: 1,
        radioKey: 'r',
        thread: 'd:01',
        kind: MessageKind.direct,
        outgoing: true,
        body: 'hi',
        textType: 0,
        sentAt: 0,
        storedAt: 0,
        status: MessageStatus.waiting,
        attempts: 0,
      ),
      l10n: l10n,
      retrying: false,
      queued: true,
    );
    expect(report.headline, 'Waiting for its turn');
    expect(report.details.single, contains('one after another'));
  });

  testWidgets('a post says that it waits for the radio to name its channel', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => ConversationScreen(
        thread: Threads.channel(1),
        title: '#trail',
        isChannel: true,
      ),
      before: (app) => app.store.saveWaiting(
        app.radioKey,
        thread: Threads.channel(1),
        body: 'hello there',
      ),
      overrides: [
        unreadSlotsProvider.overrideWith((_) => Stream.value({1})),
      ],
    );
    final waits = find.textContaining('Waiting for the radio to say which');
    expect(waits, findsOneWidget);
    await tester.longPress(find.text('hello there'));
    await app.settle();
    await app.tap(find.text('Delivery details'));
    expect(find.textContaining('could reach other people'), findsOneWidget);
    await app.close();
  });
}
