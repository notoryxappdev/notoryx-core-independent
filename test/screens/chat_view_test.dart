// Moving around in a chat: quotes, the first new message, and staying put.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/open_at_new.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/node_page.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/widgets/chat_scroll.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

const trail = 'c:1';
final alice = Threads.direct('01' * 32);

void main() {
  Future<ConnectedApp> openChat(
    WidgetTester tester, {
    String thread = trail,
    Future<void> Function(ConnectedApp app)? before,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    return ConnectedApp.open(
      tester,
      before: before,
      home: (_) => ConversationScreen(
        thread: thread,
        title: thread == trail ? '#trail' : 'Alice',
        isChannel: thread == trail,
      ),
    );
  }

  Future<List<int>> posts(
    ConnectedApp app,
    int count, {
    int from = 0,
    String Function(int i)? text,
  }) async => [
    for (var i = from; i < from + count; i++)
      (await app.store.saveIncoming(
        app.radioKey,
        channelPost(text?.call(i) ?? 'Ridge: post $i', 1700000000 + i, slot: 1),
      ))!.id,
  ];

  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;

  Rect listOf(WidgetTester tester) => tester.getRect(find.byType(ListView));

  ChatSpot spotOf(WidgetTester tester, String text) => tester.widget(
    find.ancestor(of: find.text(text), matching: find.byType(ChatSpot)),
  );

  Future<void> pick(WidgetTester tester, ConnectedApp app, String text) async {
    await app.tap(find.text(text));
  }

  Finder quote(String name, String body) =>
      find.bySemanticsLabel('In reply to $name: $body');

  testWidgets('a reply quotes the message that was picked', (tester) async {
    final app = await openChat(tester, before: (app) => posts(app, 3));
    await tester.longPress(find.text('post 0'));
    await app.settle();
    await pick(tester, app, 'Reply');
    await tester.enterText(find.byType(TextField), 'yes');
    await app.tap(find.byTooltip('Send'));
    expect(find.text('post 0'), findsNWidgets(2), reason: 'once as the quote');
    expect(find.text('post 2'), findsOneWidget);
    expect(app.radio.sentTexts.single, '@[Ridge] yes');
    await app.close();
  });

  testWidgets('a scheduled reply and one that waits keep it too', (
    tester,
  ) async {
    final app = await openChat(tester, before: (app) => posts(app, 3));
    await app.setConnected(false);
    await tester.longPress(find.text('post 1'));
    await app.settle();
    await pick(tester, app, 'Reply');
    await tester.enterText(find.byType(TextField), 'later');
    await app.tap(find.byTooltip('Send'));
    expect(find.text('post 1'), findsNWidgets(2));
    await app.close();
  });

  testWidgets('a tap on a quote goes to the original and marks it', (
    tester,
  ) async {
    final focused = <int>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        if (message case {'type': 'focus', 'nodeId': final int id}) {
          focused.add(id);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );
    final semantics = tester.ensureSemantics();
    final app = await openChat(
      tester,
      before: (app) async {
        final ids = await posts(app, 40);
        await app.store.saveWaiting(
          app.radioKey,
          thread: trail,
          body: '@[Ridge] that one',
          replyTo: ids[3],
        );
      },
    );
    expect(find.text('that one'), findsOneWidget);
    final data = tester.getSemantics(quote('Ridge', 'post 3'));
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(find.text('post 3'));
    await app.settle(12);
    final list = listOf(tester);
    final spot = find.ancestor(
      of: find.text('post 3'),
      matching: find.byType(ChatSpot),
    );
    expect(tester.getRect(spot).top, closeTo(list.top + list.height / 3, 2));
    expect(spotOf(tester, 'post 3').marked, isTrue);
    expect(focused, contains(tester.getSemantics(spot).id));
    expect(spotOf(tester, 'post 4').marked, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(spotOf(tester, 'post 3').marked, isFalse);

    await app.tap(find.byTooltip('Go to the newest message'));
    expect(find.text('that one'), findsOneWidget);
    semantics.dispose();
    await app.close();
  });

  testWidgets('also when the original isn’t loaded yet', (tester) async {
    final app = await openChat(
      tester,
      before: (app) async {
        final ids = await posts(app, 430);
        await app.store.saveWaiting(
          app.radioKey,
          thread: trail,
          body: '@[Ridge] long ago',
          replyTo: ids[5],
        );
      },
    );
    expect(find.text('long ago'), findsOneWidget);
    await tester.tap(find.text('post 5'));
    await app.settle(25);
    expect(spotOf(tester, 'post 5').child, isNotNull);
    final list = listOf(tester);
    final top = tester.getRect(find.text('post 5')).top;
    expect(top, greaterThan(list.top));
    expect(top, lessThan(list.center.dy));
    await tester.pump(const Duration(seconds: 2));
    await app.close();
  });

  testWidgets('a long press on a quote still opens the menu', (tester) async {
    final app = await openChat(
      tester,
      before: (app) async {
        final ids = await posts(app, 3);
        await app.store.saveWaiting(
          app.radioKey,
          thread: trail,
          body: '@[Ridge] yes',
          replyTo: ids[0],
        );
      },
    );
    await tester.longPress(quote('Ridge', 'post 0'));
    await app.settle();
    expect(find.byType(BottomSheet), findsOneWidget);
    await app.close();
  });

  testWidgets('what comes in doesn’t move what is being read', (tester) async {
    final app = await openChat(tester, before: (app) => posts(app, 60));
    await tester.drag(find.byType(ListView), const Offset(0, 900));
    await app.settle();
    final reading = tester
        .widgetList<Text>(find.textContaining('post '))
        .map((t) => t.data!)
        .elementAt(5);
    final y = tester.getTopLeft(find.text(reading)).dy;

    // One, a tall one, and a whole lot at once.
    await app.run(() => posts(app, 1, from: 60));
    expect(tester.getTopLeft(find.text(reading)).dy, closeTo(y, 1));
    await app.run(
      () => posts(app, 1, from: 61, text: (i) => 'Ridge: ${'tall ' * 30}'),
    );
    expect(tester.getTopLeft(find.text(reading)).dy, closeTo(y, 1));
    await app.run(() => app.store.inOneStep(() => posts(app, 25, from: 62)));
    expect(tester.getTopLeft(find.text(reading)).dy, closeTo(y, 1));

    // The person's own message is what they want to see next.
    await tester.enterText(find.byType(TextField), 'from up here');
    await app.settle(3);
    await app.tap(find.byTooltip('Send'));
    expect(find.text('from up here'), findsOneWidget);
    expect(find.text(reading), findsNothing);
    await app.close();
  });

  for (final count in [150, 200, 450]) {
    testWidgets('$count at once don’t move it either', (tester) async {
      final app = await openChat(tester, before: (app) => posts(app, 60));
      await tester.drag(find.byType(ListView), const Offset(0, 900));
      await app.settle();
      final reading = tester
          .widgetList<Text>(find.textContaining('post '))
          .map((t) => t.data!)
          .elementAt(5);
      final y = tester.getTopLeft(find.text(reading)).dy;
      await app.run(
        () => app.store.inOneStep(
          () => posts(
            app,
            count,
            from: 60,
            text: (i) => 'Ridge: new $i ${'word ' * (i % 7 == 0 ? 25 : 1)}',
          ),
        ),
      );
      await app.settle(6);
      expect(tester.takeException(), isNull);
      expect(tester.getTopLeft(find.text(reading)).dy, closeTo(y, 1));
      await app.close();
    });
  }

  testWidgets('a quick message goes to the newest one, a reaction doesn’t', (
    tester,
  ) async {
    final app = await openChat(tester, before: (app) => posts(app, 60));
    await tester.longPress(find.text('post 59'));
    await app.settle();
    await pick(tester, app, 'Reply');
    await tester.enterText(find.byType(TextField), 'half a');
    await tester.drag(find.byType(ListView), const Offset(0, 900));
    await app.settle();
    final up = position(tester).pixels;
    expect(up, greaterThan(400));

    await tester.longPress(find.textContaining('post ').hitTestable().at(2));
    await app.settle();
    await app.tap(find.byTooltip('React 👍'));
    expect(app.radio.sentTexts, hasLength(1));
    expect(position(tester).pixels, greaterThan(400));

    await app.tap(find.byKey(const ValueKey('chat-plus')));
    await app.tap(find.text('Quick messages'));
    await app.tap(find.text('On my way'));
    expect(app.radio.sentTexts, hasLength(2));
    expect(position(tester).pixels, 0);
    expect(find.text('half a'), findsOneWidget);
    expect(find.byTooltip('Cancel reply'), findsOneWidget);
    await app.close();
  });

  testWidgets('at the bottom the newest message stays in view', (tester) async {
    final app = await openChat(tester, before: (app) => posts(app, 40));
    await app.run(() => posts(app, 1, from: 40));
    expect(find.text('post 40'), findsOneWidget);
    expect(position(tester).pixels, 0);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    addTearDown(tester.view.reset);
    await app.settle(3);
    expect(find.text('post 40').hitTestable(), findsOneWidget);
    await app.close();
  });

  group('opening at the first new message', () {
    Future<void> prepare(ConnectedApp app, {required int fresh}) async {
      await posts(app, 50);
      await app.store.markRead(app.radioKey, trail);
      await app.store.inOneStep(() => posts(app, fresh, from: 50));
    }

    Future<void> turnOn(ConnectedApp app) =>
        app.store.saveSetting(openAtNewSetting, 'on');

    testWidgets('is off at first', (tester) async {
      final app = await openChat(
        tester,
        before: (app) => prepare(app, fresh: 40),
      );
      expect(find.text('post 89'), findsOneWidget);
      await app.close();
    });

    testWidgets('puts the line near the top, with a way down', (tester) async {
      final app = await openChat(
        tester,
        before: (app) async {
          await turnOn(app);
          await prepare(app, fresh: 40);
        },
      );
      final list = listOf(tester);
      final line = tester.getRect(find.text('New messages'));
      expect(line.top, greaterThan(list.top));
      expect(line.bottom, lessThan(list.top + list.height / 3));
      expect(find.text('post 50'), findsOneWidget);
      expect(find.byTooltip('Go to the newest message'), findsOneWidget);
      // Everything counts as read, as ever.
      expect(
        await app.run(() => app.store.firstUnread(app.radioKey, trail)),
        isNull,
      );
      await app.close();
    });

    testWidgets('stays at the bottom when all of it fits', (tester) async {
      final app = await openChat(
        tester,
        before: (app) async {
          await turnOn(app);
          await prepare(app, fresh: 2);
        },
      );
      expect(position(tester).pixels, 0);
      expect(find.text('New messages'), findsOneWidget);
      await app.close();
    });

    testWidgets('loads more to find it', (tester) async {
      final app = await openChat(
        tester,
        before: (app) async {
          await turnOn(app);
          await prepare(app, fresh: 270);
        },
      );
      await app.settle(15);
      expect(find.text('post 50'), findsOneWidget);
      await app.close();
    });
  });

  group('the person in a direct chat', () {
    testWidgets('opens from the name, and the text is still there after', (
      tester,
    ) async {
      final app = await openChat(tester, thread: alice);
      await tester.enterText(find.byType(TextField), 'half a');
      await app.tap(find.byKey(const ValueKey('chat-person')));
      final page = find.byType(NodePage);
      expect(page, findsOneWidget);
      Finder button(String text) =>
          find.descendant(of: page, matching: find.text(text));
      expect(button('Route'), findsOneWidget);
      expect(button('Telemetry'), findsOneWidget);
      expect(
        button('Message'),
        findsNothing,
        reason: 'their chat is open already',
      );
      Navigator.of(tester.element(page)).pop();
      await app.settle();
      expect(find.text('half a'), findsOneWidget);
      await app.close();
    });

    testWidgets('once removed there is nothing to open or write to', (
      tester,
    ) async {
      final app = await openChat(tester, thread: alice);
      await app.run(
        () =>
            app.store.removeContact(app.radioKey, PublicKey.fromHex('01' * 32)),
      );
      expect(find.byKey(const ValueKey('chat-person')), findsNothing);
      expect(find.text('Alice'), findsOneWidget);
      expect(
        find.text('Add this sender as a contact to reply'),
        findsOneWidget,
      );
      await app.close();
    });
  });

  testWidgets('any emoji can be sent, and the last ones come first', (
    tester,
  ) async {
    final app = await openChat(tester, before: (app) => posts(app, 1));
    Future<void> openPicker() async {
      await tester.longPress(find.text('post 0'));
      await app.settle();
      await app.tap(find.byKey(const ValueKey('more-emoji')));
    }

    await openPicker();
    expect(find.text('Last used'), findsNothing);
    await tester.scrollUntilVisible(
      find.byTooltip('React 🔥'),
      200,
      scrollable: find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      ),
    );
    await app.tap(find.byTooltip('React 🔥'));
    expect(app.radio.sentTexts, ['🔥 re "post 0"']);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('🔥'), findsOneWidget, reason: 'on the message');

    await openPicker();
    expect(find.text('Last used'), findsOneWidget);
    expect(find.byTooltip('React 🔥'), findsOneWidget);
    await app.close();
  });
}
