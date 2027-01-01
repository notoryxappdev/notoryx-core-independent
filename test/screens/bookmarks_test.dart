import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/screens/bookmarks_screen.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';

import '../support/connected_app.dart';

void main() {
  final aliceChat = Threads.direct('01' * 32);

  /// 30 December 2026, [minutes] past noon where the test runs.
  int noon([int minutes = 0]) =>
      DateTime(2026, 12, 30, 12, minutes).millisecondsSinceEpoch ~/ 1000;

  Future<void> save(
    ConnectedApp app,
    String body, {
    String thread = 'c:0',
    String title = 'Public',
    String? author,
    int minutes = 0,
  }) => app.db
      .into(app.db.bookmarks)
      .insert(
        BookmarksCompanion.insert(
          radioKey: app.radioKey,
          thread: thread,
          title: title,
          author: Value(author),
          body: body,
          sentAt: noon(minutes),
          savedAt: 1,
        ),
      );

  Future<ConnectedApp> open(
    WidgetTester tester, {
    Future<void> Function(ConnectedApp app)? saved,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) => ConnectedApp.open(
    tester,
    home: (app) => BookmarksScreen(radioKey: app.radioKey),
    before: saved,
    locale: locale,
    textScale: textScale,
  );

  Future<List<Bookmark>> stored(WidgetTester tester, ConnectedApp app) async =>
      (await tester.runAsync(
        () => app.store.watchBookmarks(app.radioKey).first,
      ))!;

  /// Everything copied, in order.
  List<String> watchClipboard(WidgetTester tester) {
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    return copied;
  }

  final search = find.byKey(const ValueKey('bookmarks-search'));

  testWidgets('says how to save one when there are none', (tester) async {
    final app = await open(tester);
    expect(
      find.text(
        'No bookmarks yet. To save a message, hold it in its chat, then '
        'choose Bookmark.',
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Copy all'), findsNothing);
    expect(search, findsNothing);
    await app.close();
  });

  testWidgets('lists the newest first, with its chat, writer and time', (
    tester,
  ) async {
    final app = await open(
      tester,
      saved: (app) async {
        await save(app, 'Water at the bridge', author: 'Ann');
        await save(app, 'On my way', minutes: 5);
        await save(
          app,
          'See you there',
          thread: aliceChat,
          title: 'Alice',
          author: 'Alice',
        );
      },
    );
    expect(find.text('Public · Ann'), findsOneWidget);
    expect(find.text('Public · You'), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget, reason: 'one name, said once');
    expect(find.text('Sent Dec 30, 2026 12:05 PM'), findsOneWidget);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('See you there'), lessThan(top('On my way')));
    expect(top('On my way'), lessThan(top('Water at the bridge')));
    expect(search, findsNothing, reason: 'three need no searching');
    await app.close();
  });

  testWidgets('search looks at the text, the writer and the chat', (
    tester,
  ) async {
    final copied = watchClipboard(tester);
    final app = await open(
      tester,
      saved: (app) async {
        await save(app, 'Café opens at eight', author: 'Ann');
        await save(app, 'Bridge is out', author: 'Bo', minutes: 1);
        await save(app, 'On my way', minutes: 2);
        for (var i = 3; i < 6; i++) {
          await save(
            app,
            'Post $i',
            thread: 'c:1',
            title: '#trail',
            minutes: i,
          );
        }
      },
    );
    Future<void> type(String words) async {
      await tester.enterText(search, words);
      await app.settle(2);
    }

    await type('cafe');
    expect(find.text('Café opens at eight'), findsOneWidget);
    expect(find.text('Bridge is out'), findsNothing);
    await type('BO  bridge');
    expect(find.text('Bridge is out'), findsOneWidget);
    expect(find.text('Café opens at eight'), findsNothing);
    await type('you way');
    expect(find.text('On my way'), findsOneWidget);

    await type('trail');
    expect(find.textContaining('Post '), findsNWidgets(3));
    expect(find.text('On my way'), findsNothing);
    await app.tap(find.byTooltip('Copy all'));
    expect(copied.single, isNot(contains('On my way')));
    expect(find.text('3 bookmarks copied'), findsOneWidget);

    await type('zebra');
    expect(find.text('Nothing found for “zebra”.'), findsOneWidget);
    expect(find.byTooltip('Copy all'), findsNothing);
    await type('');
    expect(find.byTooltip('Copy'), findsWidgets);
    await app.close();
  });

  testWidgets('shows only direct chats or only channels', (tester) async {
    final app = await open(
      tester,
      saved: (app) async {
        await save(app, 'from the channel');
        await save(app, 'from a friend', thread: aliceChat, title: 'Alice');
      },
    );
    Finder chip(String kind) => find.byKey(ValueKey('bookmarks-$kind'));
    await app.tap(chip('direct'));
    expect(find.text('from a friend'), findsOneWidget);
    expect(find.text('from the channel'), findsNothing);
    await app.tap(chip('channel'));
    expect(find.text('from a friend'), findsNothing);
    expect(find.text('from the channel'), findsOneWidget);
    await app.tap(chip('all'));
    expect(find.text('from a friend'), findsOneWidget);
    expect(find.text('from the channel'), findsOneWidget);
    await app.close();
  });

  testWidgets('with one kind there is nothing to choose', (tester) async {
    final app = await open(tester, saved: (app) => save(app, 'just this'));
    expect(find.byType(ChoiceChip), findsNothing);
    await app.close();
  });

  testWidgets('copies one message, or all of them the oldest first', (
    tester,
  ) async {
    final copied = watchClipboard(tester);
    final app = await open(
      tester,
      saved: (app) async {
        await save(app, 'Water at the bridge,\nleft side', author: 'Ann');
        await save(app, 'Thanks', minutes: 5);
      },
    );
    await app.tap(find.byTooltip('Copy').first);
    expect(copied, ['Thanks']);
    expect(find.text('Copied'), findsOneWidget);

    await app.tap(find.byTooltip('Copy all'));
    expect(
      copied.last,
      '2026-12-30 12:00 · Public · Ann\n'
      'Water at the bridge,\nleft side\n'
      '\n'
      '2026-12-30 12:05 · Public · You\n'
      'Thanks',
    );
    expect(find.text('2 bookmarks copied'), findsOneWidget);
    await app.close();
  });

  testWidgets('a removed one comes back exactly as it was', (tester) async {
    final app = await open(
      tester,
      saved: (app) async {
        await save(app, 'First', author: 'Ann');
        await save(app, 'Second', author: 'Bo', minutes: 1);
        await save(app, 'Third', minutes: 2);
      },
    );
    final before = await stored(tester, app);
    await app.tap(find.byTooltip('Remove').at(1));
    expect(find.text('Second'), findsNothing);
    expect(find.text('Bookmark removed'), findsOneWidget);
    expect(await stored(tester, app), hasLength(2));

    await app.tap(find.text('Undo'));
    expect(find.text('Second'), findsOneWidget);
    expect(await stored(tester, app), before);

    // Removing two leaves the last one to undo.
    await app.tap(find.byTooltip('Remove').first);
    await app.tap(find.byTooltip('Remove').first);
    await app.settle();
    await app.tap(find.text('Undo'));
    expect(
      [for (final b in await stored(tester, app)) b.body],
      ['Second', 'First'],
    );
    await app.close();
  });

  for (final screenReader in [false, true]) {
    testWidgets(
      'the offer to undo ${screenReader ? 'waits for a screen reader' : 'goes'}',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(accessibleNavigation: screenReader);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final app = await open(tester, saved: (app) => save(app, 'Hi'));
        await app.tap(find.byTooltip('Remove'));
        await tester.pump(const Duration(seconds: 10));
        await app.settle();
        expect(find.text('Undo'), screenReader ? findsOneWidget : findsNothing);
        await app.close();
      },
    );
  }

  group('opening the chat', () {
    ConversationScreen? opened(WidgetTester tester) => tester
        .widgetList<ConversationScreen>(find.byType(ConversationScreen))
        .firstOrNull;

    testWidgets('a channel in the slot it was saved in', (tester) async {
      final app = await open(
        tester,
        saved: (app) => save(app, 'Hi', thread: 'c:1', title: '#trail'),
      );
      await app.tap(find.text('Hi'));
      final chat = opened(tester)!;
      expect((chat.thread, chat.title), ('c:1', '#trail'));
      expect(chat.isChannel, isTrue);
      await app.close();
    });

    testWidgets('not another channel that took its slot', (tester) async {
      final app = await open(
        tester,
        saved: (app) => save(app, 'Hi', thread: 'c:1', title: 'Hikers'),
      );
      await app.tap(find.text('Hi'));
      expect(opened(tester), isNull);
      expect(
        find.text('“Hikers” isn’t on this radio any more.'),
        findsOneWidget,
      );
      await app.close();
    });

    testWidgets('a channel that moved to another slot', (tester) async {
      final app = await open(
        tester,
        saved: (app) => save(app, 'Hi', thread: 'c:2', title: '#trail'),
      );
      await app.tap(find.text('Hi'));
      expect(opened(tester)?.thread, 'c:1');
      await app.close();
    });

    testWidgets('a contact, by the name they have now', (tester) async {
      final app = await open(
        tester,
        saved: (app) => save(
          app,
          'Hi',
          thread: aliceChat,
          title: 'Alice before',
          author: 'Alice before',
        ),
      );
      await app.tap(find.text('Hi'));
      final chat = opened(tester)!;
      expect((chat.thread, chat.title), (aliceChat, 'Alice'));
      expect(chat.isChannel, isFalse);
      await app.close();
    });

    testWidgets('someone who wrote before they were a contact', (tester) async {
      final app = await open(
        tester,
        saved: (app) => save(
          app,
          'Hi',
          thread: Threads.direct('01' * 6),
          title: '010101',
          author: '010101',
        ),
      );
      await app.tap(find.text('Hi'));
      final chat = opened(tester)!;
      expect((chat.thread, chat.title), (aliceChat, 'Alice'));
      await app.close();
    });

    testWidgets('someone removed, only while their messages are here', (
      tester,
    ) async {
      final gone = Threads.direct('77' * 32);
      final app = await open(
        tester,
        saved: (app) async {
          await save(app, 'Hi', thread: gone, title: 'Zed', author: 'Zed');
          await app.store.saveOutgoing(
            app.radioKey,
            thread: gone,
            body: 'Hello',
            sentAt: noon(),
          );
        },
      );
      await app.tap(find.text('Hi'));
      final chat = opened(tester)!;
      expect((chat.thread, chat.title), (gone, 'Zed'));

      Navigator.of(tester.element(find.byType(ConversationScreen))).pop();
      await app.settle();
      await tester.runAsync(() async {
        final sent = await app.store.threadSnapshot(app.radioKey, gone);
        await app.store.deleteMessages([for (final m in sent) m.id]);
      });
      await app.settle();
      await app.tap(find.text('Hi'));
      expect(opened(tester), isNull);
      expect(find.text('“Zed” isn’t on this radio any more.'), findsOneWidget);
      await app.close();
    });
  });

  // Long names, a narrow phone and large text together.
  for (final language in ['en', 'de', 'ja']) {
    testWidgets('fits a small screen in $language', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await open(
        tester,
        saved: (app) async {
          for (var i = 0; i < 7; i++) {
            await save(
              app,
              'Meet where the old railway crosses the river, then follow the '
              'marked path ${'north' * 12}',
              title: 'Mountain-Rescue-Volunteers-North',
              author: 'Bartholomew-Featherstonehaugh-$i',
              minutes: i,
            );
          }
        },
        locale: Locale(language),
        textScale: 2,
      );
      final oldest = find.byKey(const ValueKey('bookmark-1'));
      final list = find.byType(Scrollable).first;
      for (var i = 0; oldest.evaluate().isEmpty; i++) {
        expect(tester.takeException(), isNull);
        expect(i, lessThan(30));
        await tester.drag(list, const Offset(0, -500));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
      await app.close();
    });
  }
}
