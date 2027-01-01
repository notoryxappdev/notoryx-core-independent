// The order of the Chats list, and finding a chat by its name.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/screens/chats_tab.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/search_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

final alice = Threads.direct('01' * 32);

void main() {
  Future<ConnectedApp> openList(
    WidgetTester tester, {
    Future<void> Function(ConnectedApp app)? before,
    double textScale = 1,
  }) => ConnectedApp.open(
    tester,
    textScale: textScale,
    before: (app) async {
      await app.store.saveIncoming(
        app.radioKey,
        channelPost('Ridge: hi', 1700000000, slot: 1),
      );
      await app.store.saveOutgoing(
        app.radioKey,
        thread: alice,
        body: 'hello',
        sentAt: 1700000100,
      );
      await before?.call(app);
    },
    home: (app) => Scaffold(body: ChatsTab(radioKey: app.radioKey)),
  );

  List<String> order(WidgetTester tester) {
    final rows = [
      for (final e
          in find
              .byWidgetPredicate(
                (w) => switch (w.key) {
                  ValueKey<String>(:final value) => value.startsWith('chat-'),
                  _ => false,
                },
              )
              .evaluate())
        (
          (e.widget.key! as ValueKey<String>).value.substring(5),
          tester.getTopLeft(find.byWidget(e.widget)).dy,
        ),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    return [for (final (thread, _) in rows) thread];
  }

  Future<void> sortBy(
    WidgetTester tester,
    ConnectedApp app,
    String name,
  ) async {
    await app.tap(find.byKey(const ValueKey('chats-sort')));
    await app.tap(find.text(name));
    ScaffoldMessenger.of(tester.element(find.byType(ChatsTab)))
        .clearSnackBars();
    await app.settle();
  }

  Finder row(String thread) => find.byKey(ValueKey('chat-$thread'));

  Future<void> menu(
    WidgetTester tester,
    ConnectedApp app,
    String thread,
    String action,
  ) async {
    await tester.longPress(row(thread));
    await app.settle();
    await app.tap(find.byKey(ValueKey('chat-action-$action')));
  }

  testWidgets('sorting by name and unread', (tester) async {
    final app = await openList(tester);
    expect(order(tester).first, alice);
    await sortBy(tester, app, 'Unread first');
    expect(order(tester).first, 'c:1');
    await sortBy(tester, app, 'By name');
    expect(order(tester).first, alice);
    expect(find.byIcon(Icons.drag_handle), findsNothing);
    await app.close();
  });

  testWidgets('the own order is dragged, and stays', (tester) async {
    final app = await openList(tester);
    await sortBy(tester, app, 'Your own order');
    final before = order(tester);
    expect(before.first, alice);
    final handles = find.byIcon(Icons.drag_handle);
    expect(handles, findsNWidgets(before.length));

    final drag = await tester.startGesture(tester.getCenter(handles.first));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, 40));
      await tester.pump(const Duration(milliseconds: 50));
    }
    // A new chat waits until the finger is off the list.
    final fresh = Threads.direct('77' * 32);
    await app.run(
      () => app.store.saveOutgoing(
        app.radioKey,
        thread: fresh,
        body: 'new here',
        sentAt: 1700000200,
      ),
    );
    expect(row(fresh), findsNothing);
    await drag.up();
    await tester.pumpAndSettle();
    await app.settle(16);
    expect(order(tester), [fresh, ...before.skip(1), before.first]);

    // Newer messages leave it alone.
    await app.run(
      () => app.store.saveOutgoing(
        app.radioKey,
        thread: alice,
        body: 'again',
        sentAt: 1700000300,
      ),
    );
    expect(order(tester).last, alice);
    // With a filter on there is nothing to drag by.
    await app.tap(find.byKey(const ValueKey('chats-filter-channels')));
    expect(handles, findsNothing);
    await app.close();
  });

  testWidgets('a chat is moved with buttons too, under the pinned ones', (
    tester,
  ) async {
    final app = await openList(tester);
    await sortBy(tester, app, 'Your own order');
    final before = order(tester);
    await tester.longPress(row(alice));
    await app.settle();
    expect(find.text('Move up'), findsNothing, reason: 'it is the first');
    await app.tap(find.text('Move down'));
    expect(find.text('Alice: place 2 of ${before.length}'), findsOneWidget);
    expect(order(tester).take(2), [before[1], alice]);
    await menu(tester, app, alice, 'up');
    expect(order(tester), before);

    final last = before.last;
    await menu(tester, app, last, 'pin');
    expect(order(tester).first, last);
    await tester.longPress(row(alice));
    await app.settle();
    expect(find.text('Move up'), findsNothing, reason: 'the first unpinned');
    await app.close();
  });

  testWidgets('a pin stays with its channel, not with the slot', (
    tester,
  ) async {
    final app = await openList(
      tester,
      // As older versions kept it.
      before: (app) => app.store.saveSetting('pin:${app.radioKey}:c:1', '1'),
    );
    expect(order(tester).first, 'c:1');
    expect(
      await app.run(() => app.store.setting('pin:${app.radioKey}:c:1')),
      isNull,
    );
    await app.run(
      () => app.db.customUpdate(
        "UPDATE channels SET name = '#other', secret = zeroblob(16) "
        'WHERE slot = 1',
        updates: {app.db.channels},
      ),
    );
    expect(find.text('#other'), findsOneWidget);
    expect(find.byIcon(Icons.push_pin), findsNothing);
    expect(order(tester).first, alice);
    await app.close();
  });

  testWidgets('a drag stops at the border of the pinned chats', (tester) async {
    final app = await openList(tester);
    await sortBy(tester, app, 'Your own order');
    await menu(tester, app, 'c:1', 'pin');
    final before = order(tester);
    expect(before.first, 'c:1');
    final handles = find.byIcon(Icons.drag_handle);

    Future<void> drag(int from, double by, void Function() check) async {
      final finger = await tester.startGesture(
        tester.getCenter(handles.at(from)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(Offset(0, by / 10));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 300));
      check();
      await finger.up();
      await tester.pumpAndSettle();
      await app.settle(16);
    }

    final border = tester.getRect(row('c:1')).bottom;
    final dragged = before[2];
    await drag(2, -400, () {
      expect(tester.getRect(row(dragged)).top, greaterThanOrEqualTo(border));
      expect(tester.getRect(row('c:1')).bottom, closeTo(border, 1));
    });
    final after = [before[0], dragged, before[1], ...before.skip(3)];
    expect(order(tester), after);

    final top = tester.getRect(row('c:1')).top;
    await drag(0, 400, () {
      expect(tester.getRect(row('c:1')).top, closeTo(top, 1));
    });
    expect(order(tester), after);
    await app.close();
  });

  testWidgets('fits a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await openList(tester, textScale: 2);
    await sortBy(tester, app, 'Your own order');
    expect(tester.takeException(), isNull);
    await app.close();
  });

  group('search', () {
    Future<ConnectedApp> openSearch(WidgetTester tester) => ConnectedApp.open(
      tester,
      before: (app) => app.store.saveOutgoing(
        app.radioKey,
        thread: 'c:1',
        body: 'ask alice about the trail',
        sentAt: 1700000000,
      ),
      home: (app) => SearchScreen(radioKey: app.radioKey),
    );

    testWidgets('finds chats by name above the messages', (tester) async {
      final app = await openSearch(tester);
      await tester.enterText(find.byType(TextField), 'TRÁIL');
      await tester.pump();
      expect(
        find.byKey(const ValueKey('chat-hit-c:1')),
        findsOneWidget,
        reason: 'names answer at once',
      );
      await tester.enterText(find.byType(TextField), 'trail');
      await tester.pump(const Duration(milliseconds: 300));
      await app.settle();
      expect(find.text('Chats'), findsOneWidget);
      expect(find.text('Messages'), findsOneWidget);
      expect(find.textContaining('ask alice'), findsOneWidget);
      await app.tap(find.byKey(const ValueKey('chat-hit-c:1')));
      expect(find.byType(ConversationScreen), findsOneWidget);
      await app.close();
    });

    testWidgets('names nobody under the cover', (tester) async {
      final app = await openSearch(tester);
      await tester.enterText(find.byType(TextField), 'a');
      await app.settle();
      expect(find.text('Chats'), findsOneWidget);
      ProviderScope.containerOf(tester.element(find.byType(SearchScreen)))
          .read(coverModeProvider.notifier)
          .raise();
      await app.settle();
      expect(find.byType(ListTile), findsNothing);
      await app.close();
    });

    testWidgets('finds people there is no chat with yet', (tester) async {
      final app = await openSearch(tester);
      await tester.enterText(find.byType(TextField), 'alic');
      await tester.pump();
      final hit = find.byKey(ValueKey('chat-hit-$alice'));
      expect(hit, findsOneWidget);
      expect(find.text('No chat yet'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'nobody at all');
      await tester.pump(const Duration(milliseconds: 300));
      await app.settle();
      expect(find.text('Nothing found for “nobody at all”.'), findsOneWidget);
      await app.close();
    });
  });
}
