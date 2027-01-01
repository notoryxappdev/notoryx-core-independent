// The list of chats with the open chat beside it on a wide window, and the
// search in the list.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/area_messages.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/scheduled_messages.dart';
import 'package:notoryx_core/app/side_chat.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/main.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/chats_tab.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/home_screen.dart';
import 'package:notoryx_core/screens/map_tab.dart' show mapTilesProvider;
import 'package:notoryx_core/screens/safety_screen.dart' show SosBanner;
import 'package:notoryx_core/widgets/core_nav_bar.dart';

import '../support/connected_app.dart';
import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';
import '../support/tabs.dart';

const wide = Size(1100, 800);
const narrow = Size(700, 1000);

void main() {
  void size(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
  }

  Future<ConnectedApp> openHome(
    WidgetTester tester,
    Size window, {
    bool areas = false,
    int more = 0,
  }) async {
    size(tester, window);
    addTearDown(tester.view.reset);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final app = await ConnectedApp.open(
      tester,
      prepare: (radio) {
        if (!areas) return;
        radio
          ..areaLimits = true
          ..latitude = 47.6
          ..longitude = -122.3;
      },
      before: (app) async {
        if (areas) {
          await app.store.saveSetting(
            areaMessagesSetting,
            '{"on":true,"radius":8}',
          );
        }
        for (final (text, slot) in [('Ridge: at camp', 0), ('Sam: snow', 1)]) {
          await app.store.saveIncoming(
            app.radioKey,
            channelPost(text, 1700000000, slot: slot),
          );
        }
        for (var i = 1; i <= more; i++) {
          await app.store.saveIncoming(
            app.radioKey,
            channelPost('Sam: post $i', 1700000000 + i, slot: 1),
          );
        }
      },
      overrides: [
        mapTilesProvider.overrideWithValue(null),
        deepLinkProvider.overrideWith((ref) => const Stream.empty()),
      ],
      home: (app) => HomeScreen(radioKey: app.radioKey, radioName: 'Base'),
    );
    await app.tap(tab('Chats'));
    return app;
  }

  Finder row(String thread) => find.byKey(ValueKey('chat-$thread'));
  final page = find.byType(ConversationScreen);
  ProviderContainer scope(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));

  testWidgets('one chat at a time, beside the list', (tester) async {
    final app = await openHome(tester, wide);
    expect(find.text('Pick a chat from the list.'), findsOneWidget);
    expect(page, findsNothing);

    await app.tap(row('c:0'));
    expect(page, findsOneWidget);
    expect(tester.getRect(page).left, greaterThan(340));
    expect(row('c:1'), findsOneWidget, reason: 'the list is still there');
    expect(scope(tester).read(openThreadProvider), 'c:0');
    expect(find.byType(SosBanner), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'half a');
    await app.tap(row('c:1'));
    expect(page, findsOneWidget);
    expect(find.text('snow'), findsOneWidget);
    expect(scope(tester).read(openThreadProvider), 'c:1');

    // What was typed is kept with its own chat.
    expect(find.text('half a'), findsNothing);
    await app.tap(row('c:0'));
    expect(find.text('half a'), findsOneWidget);

    await app.tap(find.byKey(const ValueKey('chat-close')));
    expect(page, findsNothing);
    expect(scope(tester).read(openThreadProvider), isNull);
    await app.close();
  });

  testWidgets('nothing covers where you write', (tester) async {
    final app = await openHome(tester, wide);
    await app.tap(row('c:1'));
    final send = tester.getRect(find.byTooltip('Send'));
    expect(
      send.overlaps(tester.getRect(find.byType(FloatingActionButton))),
      isFalse,
    );
    expect(
      send.bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(CoreNavBar)).top),
    );
    await tester.enterText(find.byType(TextField), 'on my way');
    await app.tap(find.byTooltip('Send'));
    expect(app.radio.sentTexts, ['on my way']);
    await app.close();
  });

  testWidgets('Back closes the chat, not the app', (tester) async {
    final app = await openHome(tester, wide);
    await app.tap(row('c:1'));
    expect(await tester.binding.handlePopRoute(), isTrue);
    await app.settle();
    expect(page, findsNothing);
    expect(find.byType(ChatsTab), findsOneWidget);
    await app.close();
  });

  testWidgets('pulling down reads the channels again in the list only', (
    tester,
  ) async {
    final app = await openHome(tester, wide, more: 30);
    await app.tap(row('c:1'));
    int asked() =>
        app.radio.link.sent.where((f) => f[0] == CommandCode.getChannel).length;
    final before = asked();
    for (var i = 0; i < 6; i++) {
      await tester.fling(page, const Offset(0, 400), 3000);
      await app.settle(10);
    }
    expect(asked(), before);

    await tester.fling(row('c:0'), const Offset(0, 400), 1000);
    await app.settle(20);
    expect(asked(), greaterThan(before));
    await app.close();
  });

  testWidgets('the cover closes it', (tester) async {
    final app = await openHome(tester, wide);
    await app.tap(row('c:1'));
    scope(tester).read(coverModeProvider.notifier).raise();
    await app.settle();
    expect(page, findsNothing);
    expect(find.text('snow'), findsNothing);
    scope(tester).read(coverModeProvider.notifier).drop();
    await app.settle();
    expect(page, findsNothing, reason: 'and it stays closed');
    await app.close();
  });

  testWidgets('under another page it is not read, and its messages notify', (
    tester,
  ) async {
    final app = await openHome(tester, wide);
    await app.tap(row('c:1'));
    await app.tap(find.byTooltip('Bookmarks'));
    await app.settle(15);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppBar).last),
    );
    expect(container.read(openThreadProvider), isNull);
    await app.run(
      () => app.store.saveIncoming(
        app.radioKey,
        channelPost('Sam: more snow', 1700000100, slot: 1),
      ),
    );
    Future<int> unread() async =>
        (await app.run(
          () => app.store.watchUnreadCounts(app.radioKey).first,
        ))['c:1'] ??
        0;
    expect(await unread(), 1);
    await tester.pageBack();
    await app.settle(20);
    expect(container.read(openThreadProvider), 'c:1');
    expect(find.text('more snow'), findsOneWidget);
    expect(await unread(), 0);
    await app.close();
  });

  testWidgets('a narrower window makes it a page, with what was typed', (
    tester,
  ) async {
    final app = await openHome(tester, wide);
    await app.tap(row('c:1'));
    await tester.enterText(find.byType(TextField), 'half a');
    size(tester, narrow);
    await app.settle(12);
    expect(page, findsOneWidget);
    expect(tester.getRect(page).width, narrow.width);
    expect(find.text('half a'), findsOneWidget);
    await tester.pageBack();
    await app.settle(20);
    expect(page, findsNothing);
    expect(row('c:1'), findsOneWidget);
    await app.close();
  });

  testWidgets('a chat opened as a page closes the one beside the list', (
    tester,
  ) async {
    final app = await openHome(tester, wide);
    await app.tap(row('c:1'));
    openThread(
      tester.element(find.byType(ChatsTab)),
      thread: 'c:0',
      title: 'Public',
      isChannel: true,
    );
    await app.settle();
    await tester.pageBack();
    await app.settle(20);
    expect(page, findsNothing);
    await app.close();
  });

  testWidgets('a right click opens the menu of a chat', (tester) async {
    final app = await openHome(tester, narrow);
    await tester.tap(row('c:1'), buttons: kSecondaryButton);
    await app.settle();
    expect(find.byKey(const ValueKey('chat-action-pin')), findsOneWidget);
    await app.close();
  });

  for (final window in [narrow, wide]) {
    testWidgets('the search is in the list, ${window.width} wide', (
      tester,
    ) async {
      final app = await openHome(tester, window);
      await app.tap(find.byTooltip('Search messages'));
      await tester.enterText(find.byType(TextField), 'snow');
      await tester.pump(const Duration(milliseconds: 300));
      await app.settle();
      expect(find.byType(CoreNavBar), findsOneWidget, reason: 'same page');
      await app.tap(find.textContaining('snow').last);
      expect(page, findsOneWidget);
      if (window == narrow) await tester.pageBack();
      await app.settle(20);
      // The search is as it was, and Back ends it before anything else.
      expect(find.byKey(const ValueKey('chats-search-close')), findsOneWidget);
      if (window == narrow) {
        await tester.binding.handlePopRoute();
      } else {
        await app.tap(find.byKey(const ValueKey('chats-search-close')));
      }
      await app.settle();
      expect(find.byKey(const ValueKey('chats-filter-all')), findsOneWidget);
      await app.close();
    });
  }

  group('what goes with the next message', () {
    final reply = find.byTooltip('Cancel reply');
    final limited = find.text('Message (within 30 km)');

    /// Opens the chat with a limit to an area and a reply, and types.
    Future<ConnectedApp> chosen(
      WidgetTester tester, [
      Size window = wide,
    ]) async {
      final app = await openHome(tester, window, areas: true);
      await app.tap(row('c:1'));
      await app.tap(find.byKey(const ValueKey('chat-plus')));
      await app.tap(find.byKey(const ValueKey('area-toggle')));
      await app.tap(find.byKey(const ValueKey('corridor-km-30')));
      await tester.longPress(find.text('snow'));
      await app.settle();
      await app.tap(find.text('Reply'));
      await tester.enterText(find.byType(TextField), 'here');
      await app.settle();
      expect(limited, findsOneWidget);
      expect(reply, findsOneWidget);
      return app;
    }

    Future<void> check(WidgetTester tester, ConnectedApp app) async {
      expect(find.text('here'), findsOneWidget);
      expect(limited, findsOneWidget);
      expect(reply, findsOneWidget);
      await app.tap(find.byTooltip('Send'));
      expect(app.radio.sentTexts, isEmpty, reason: 'not to everyone');
      final sent = (await app.run(
        () => app.store.watchThread(app.radioKey, 'c:1', newest: 5).first,
      )).firstWhere((m) => m.outgoing);
      expect(sent.body, '@[Sam] here');
      expect(reply, findsNothing);
    }

    testWidgets('is there after another tab', (tester) async {
      final app = await chosen(tester);
      await app.tap(tab('Nodes'));
      expect(page, findsNothing);
      await app.tap(tab('Chats'));
      await check(tester, app);
      // The reply is done with, the limit stays.
      await app.tap(tab('Nodes'));
      await app.tap(tab('Chats'));
      expect(reply, findsNothing);
      expect(limited, findsOneWidget);
      await app.close();
    });

    testWidgets('is there after another chat', (tester) async {
      final app = await chosen(tester);
      await app.tap(row('c:0'));
      expect(limited, findsNothing);
      expect(reply, findsNothing);
      await app.tap(row('c:1'));
      await check(tester, app);
      await app.close();
    });

    testWidgets('is there in a narrow window', (tester) async {
      final app = await chosen(tester);
      size(tester, narrow);
      await app.settle(15);
      expect(tester.getRect(page).width, narrow.width);
      await check(tester, app);
      await app.close();
    });

    testWidgets('is there when a page was left and opened again', (
      tester,
    ) async {
      final app = await chosen(tester, narrow);
      await tester.pageBack();
      await app.settle(20);
      expect(page, findsNothing);
      await app.tap(row('c:1'));
      await app.settle();
      await check(tester, app);
      // The reply is done with, the limit stays.
      await tester.pageBack();
      await app.settle(20);
      await app.tap(row('c:1'));
      await app.settle();
      expect(reply, findsNothing);
      expect(limited, findsOneWidget);
      await app.close();
    });

    testWidgets('comes back after the cover, and not under it', (tester) async {
      final app = await chosen(tester);
      final chats = scope(tester).read(sideChatProvider.notifier);
      scope(tester).read(coverModeProvider.notifier).raise();
      await app.settle();
      expect(chats.choicesIn(app.radioKey, 'c:1'), isNull);
      scope(tester).read(coverModeProvider.notifier).drop();
      await app.settle();
      await app.tap(row('c:1'));
      await check(tester, app);
      await app.close();
    });

    for (final window in [narrow, wide]) {
      testWidgets('is not for another channel in the same place, '
          '${window.width} wide', (tester) async {
        final app = await chosen(tester, window);
        if (window == narrow) await tester.pageBack();
        await app.settle(20);
        await app.tap(tab('Nodes'));
        final limits = scope(tester).listen(
          chatLimitedProvider((radioKey: app.radioKey, thread: 'c:1')),
          (_, _) {},
        );
        expect(limits.read(), isTrue);
        await app.run(
          () => app.store.saveChannels(app.radioKey, [
            for (final (index, name) in ['Public', '#lake'].indexed)
              ChannelInfo(
                index: index,
                name: name,
                secret: List.filled(16, 9 + index),
              ),
          ]),
        );
        expect(limits.read(), isFalse);
        await app.tap(tab('Chats'));
        if (page.evaluate().isEmpty) await app.tap(row('c:1'));
        expect(limited, findsNothing);
        expect(reply, findsNothing);
        await app.close();
      });
    }

    testWidgets('a time picked while the window got narrow counts', (
      tester,
    ) async {
      final app = await openHome(tester, wide);
      final container = scope(tester);
      await app.tap(row('c:1'));
      await tester.enterText(find.byType(TextField), 'later');
      await app.settle();
      await tester.longPress(find.byTooltip('Send'));
      await app.settle();
      size(tester, narrow);
      await app.settle();
      await app.tap(find.text('In 1 hour'));
      await app.settle(15);
      expect(
        container.read(scheduledMessagesProvider).value?.map((m) => m.text),
        ['later'],
      );
      expect(tester.getRect(page).width, narrow.width);
      expect(find.text('later'), findsNothing, reason: 'not in the box too');
      await app.close();
    });
  });

  testWidgets('what was looked for goes with the cover, up or down', (
    tester,
  ) async {
    final app = await openHome(tester, wide);
    final cover = scope(tester).read(coverModeProvider.notifier);
    final closeSearch = find.byKey(const ValueKey('chats-search-close'));
    await app.tap(find.byTooltip('Search messages'));
    await tester.enterText(find.byType(TextField), 'snow');
    cover.raise();
    await app.settle();
    expect(find.text('snow'), findsNothing);
    expect(closeSearch, findsNothing);

    await app.tap(tab('More'));
    final tools = find.byKey(const ValueKey('tools-search'));
    await tester.enterText(tools, 'quiet');
    await app.settle();
    cover.drop();
    await app.settle();
    expect(find.text('quiet'), findsNothing);
    await tester.enterText(tools, 'second');
    await app.settle();
    cover.raise();
    await app.settle();
    expect(find.text('second'), findsNothing);
    await app.close();
  });

  testWidgets('a chat picked before the page is there is shown', (
    tester,
  ) async {
    final shown = ValueNotifier(false);
    addTearDown(shown.dispose);
    size(tester, wide);
    addTearDown(tester.view.reset);
    final app = await ConnectedApp.open(
      tester,
      overrides: [
        mapTilesProvider.overrideWithValue(null),
        deepLinkProvider.overrideWith((ref) => const Stream.empty()),
      ],
      home: (app) => ValueListenableBuilder(
        valueListenable: shown,
        builder: (_, on, _) => on
            ? HomeScreen(radioKey: app.radioKey, radioName: 'Base')
            : const Scaffold(),
      ),
    );
    final chats = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
    );
    // As the app does, with the page for the other radio on its way.
    final held = chats.listen(sideChatProvider, (_, _) {});
    chats
        .read(sideChatProvider.notifier)
        .open(
          SideChat(
            radioKey: app.radioKey,
            thread: 'c:1',
            title: '#trail',
            isChannel: true,
          ),
        );
    shown.value = true;
    await app.settle();
    expect(page, findsOneWidget);
    held.close();
    await app.close();
  });

  testWidgets('marking the open chat unread closes it and lasts', (
    tester,
  ) async {
    final app = await openHome(tester, wide);
    await app.tap(row('c:1'));
    await tester.longPress(row('c:1'));
    await app.settle();
    await app.tap(find.byKey(const ValueKey('chat-action-unread')));
    await app.settle();
    expect(page, findsNothing);
    final unread = await app.run(
      () => app.store.watchUnreadCounts(app.radioKey).first,
    );
    expect(unread['c:1'], 1);
    await app.close();
  });

  testWidgets('a notification opens its chat beside the list', (tester) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    size(tester, wide);
    addTearDown(tester.view.reset);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final db = MeshDatabase.inMemory();
    final store = MeshStore(db);
    final notifier = FakeNotifier();
    late String key;
    await tester.runAsync(() async {
      final link = FakeRadioLink();
      ScriptedRadio(link);
      final sync = MeshSync(RadioSession(link), store);
      await sync.start(now: DateTime.utc(2026, 12, 29));
      key = sync.radio!.key;
      await store.saveIncoming(
        key,
        channelPost('Sam: snow', 1700000000, slot: 1),
      );
      await sync.stop().timeout(const Duration(seconds: 2), onTimeout: () {});
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          messageNotifierProvider.overrideWithValue(notifier),
          mapTilesProvider.overrideWithValue(null),
          deepLinkProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: const NotoryxApp(),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    await settle();
    expect(page, findsNothing);
    final tapped = NotificationPayload(
      chat: (thread: 'c:1', title: '#trail', isChannel: true),
      radioKey: key,
    );
    notifier.onOpen!(tapped);
    await settle();
    expect(page, findsOneWidget);
    expect(find.byType(ChatsTab), findsOneWidget);
    expect(tester.getRect(page).left, greaterThan(340));

    // Under the cover it opens nothing.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
    );
    container.read(coverModeProvider.notifier).raise();
    await settle();
    notifier.onOpen!(tapped);
    await settle();
    expect(container.read(sideChatProvider), isNull);
    expect(page, findsNothing);

    await tester.pumpWidget(const SizedBox());
    await settle();
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the time says yesterday, and the date before that', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final now = DateTime(2026, 3, 30, 0, 30);
    String stamp(DateTime at) =>
        chatStamp(context, at.millisecondsSinceEpoch ~/ 1000, now: now);
    expect(stamp(DateTime(2026, 3, 30, 0, 10)), '12:10 AM');
    expect(stamp(DateTime(2026, 3, 29, 0, 5)), 'Yesterday');
    expect(stamp(DateTime(2026, 3, 28, 23, 59)), 'Mar 28');
  });
}
