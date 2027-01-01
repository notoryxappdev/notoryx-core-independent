import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/area_messages.dart';
import 'package:notoryx_core/app/scheduled_messages.dart';
import 'package:notoryx_core/app/troubleshooting.dart' show Trouble;
import 'package:notoryx_core/app/side_chat.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/chats_tab.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/gif_view.dart';
import 'package:notoryx_core/screens/troubleshooting_screen.dart';
import 'package:notoryx_core/widgets/linked_text.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

final alice = Threads.direct('01' * 32);
const trail = 'c:1';

void main() {
  /// The chat [thread], opened from a page underneath it.
  Future<ConnectedApp> openChat(
    WidgetTester tester, {
    String thread = trail,
    Future<void> Function(ConnectedApp app)? before,
    void Function(ScriptedRadio radio)? prepare,
    double textScale = 1,
    List<Override> overrides = const [],
  }) async {
    // Only a chat in front is read.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final channel = thread.startsWith('c:');
    final app = await ConnectedApp.open(
      tester,
      before: before,
      prepare: prepare,
      textScale: textScale,
      overrides: overrides,
      home: (_) => Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ConversationScreen(
                  thread: thread,
                  title: channel ? '#trail' : 'Alice',
                  isChannel: channel,
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await app.tap(find.text('open'));
    return app;
  }

  Future<void> hold(WidgetTester tester, ConnectedApp app, String text) async {
    await tester.longPress(find.text(text));
    await app.settle();
  }

  /// Picks a row of the sheet that holding a message opens.
  Future<void> pick(WidgetTester tester, ConnectedApp app, String text) async {
    await tester.scrollUntilVisible(
      find.text(text),
      80,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ),
    );
    await app.settle(2);
    await tester.tap(find.text(text));
    await app.settle();
  }

  Future<void> Function(ConnectedApp app) posts(List<String> texts) =>
      (app) async {
        for (final (i, text) in texts.indexed) {
          await app.store.saveIncoming(
            app.radioKey,
            channelPost(text, 1700000000 + i, slot: 1),
          );
        }
      };

  Future<List<Message>> stored(ConnectedApp app, [String thread = trail]) =>
      app.run(() => app.store.threadSnapshot(app.radioKey, thread));

  group('with the radio away', () {
    testWidgets('a message waits in the chat', (tester) async {
      final app = await openChat(tester);
      await app.setConnected(false);
      expect(find.text('Goes out when the radio is back'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'on my way');
      await app.tap(find.byTooltip('Send'));

      expect(
        find.text('on my way'),
        findsOneWidget,
        reason: 'the box is empty',
      );
      expect(find.byIcon(Icons.hourglass_empty), findsOneWidget);
      expect(app.radio.sentTexts, isEmpty);
      final m = (await stored(app)).single;
      expect((m.status, m.body), (MessageStatus.waiting, 'on my way'));
      await app.close();
    });

    testWidgets('one too long stays in the box', (tester) async {
      final app = await openChat(tester);
      await app.setConnected(false);
      // One byte more than fits beside the radio's name.
      final room = MeshSync.channelTextRoom(app.sync.radio!.self.name);
      await tester.enterText(find.byType(TextField), 'x' * (room + 1));
      await app.tap(find.byTooltip('Send'));
      expect(await stored(app), isEmpty);
      expect(find.text('x' * (room + 1)), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'x' * room);
      await app.tap(find.byTooltip('Send'));
      expect(await stored(app), hasLength(1));
      await app.close();
    });

    testWidgets('someone known only by a short key cannot be written to', (
      tester,
    ) async {
      final app = await openChat(tester, thread: 'd:010101010101');
      await app.setConnected(false);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      await app.close();
    });

    testWidgets('a forward waits in the other chat', (tester) async {
      final app = await openChat(tester, before: posts(['Ridge: ${'é' * 75}']));
      await app.setConnected(false);
      await hold(tester, app, 'é' * 75);
      await pick(tester, app, 'Forward');
      await app.tap(find.widgetWithText(ListTile, 'Public'));
      final m = (await stored(app, 'c:0')).single;
      expect(m.status, MessageStatus.waiting);
      expect(m.body, startsWith('Fwd Ridge: é'));
      expect(m.body, endsWith('…'), reason: 'cut to fit in one message');
      await app.close();
    });

    testWidgets('reactions are not offered, replying is', (tester) async {
      final app = await openChat(tester, before: posts(['Ridge: hi']));
      await app.setConnected(false);
      await hold(tester, app, 'hi');
      expect(find.byTooltip('React with 👍'), findsNothing);
      await pick(tester, app, 'Reply');
      await tester.enterText(find.byType(TextField), 'hello');
      await app.tap(find.byTooltip('Send'));
      expect((await stored(app)).last.body, '@[Ridge] hello');
      await app.close();
    });
  });

  group('a message held back', () {
    Future<void> held(ConnectedApp app) async {
      final id = await app.store.saveWaiting(
        app.radioKey,
        thread: trail,
        body: 'still here?',
      );
      await app.store.hold(id);
    }

    testWidgets('goes out when asked', (tester) async {
      final app = await openChat(tester, before: held);
      expect(find.byIcon(Icons.pause_circle_outline), findsOneWidget);
      await hold(tester, app, 'still here?');
      await pick(tester, app, 'Send now');
      expect(app.radio.sentTexts, isEmpty);
      expect(find.text('Send this to #trail now?'), findsOneWidget);
      await app.tap(find.widgetWithText(FilledButton, 'Send now'));
      expect(app.radio.sentTexts, ['still here?']);
      expect((await stored(app)).single.status, MessageStatus.sent);
      await app.close();
    });

    testWidgets('waits again when the radio is away', (tester) async {
      final app = await openChat(tester, before: held);
      await app.setConnected(false);
      await hold(tester, app, 'still here?');
      await pick(tester, app, 'Delivery details');
      expect(find.text('Not sent yet'), findsOneWidget);
      await app.tap(find.text('Send now'));
      await app.tap(find.widgetWithText(FilledButton, 'Send now'));
      expect((await stored(app)).single.status, MessageStatus.waiting);
      expect(app.radio.sentTexts, isEmpty);
      await app.close();
    });

    testWidgets('names the channel that is there now', (tester) async {
      final app = await openChat(tester, before: held);
      await app.run(() => app.sync.renameChannel(1, 'market'));
      await hold(tester, app, 'still here?');
      await pick(tester, app, 'Send now');
      expect(find.textContaining('market now?'), findsOneWidget);
      await app.tap(find.text('Cancel'));
      expect(app.radio.sentTexts, isEmpty);
      expect((await stored(app)).single.status, MessageStatus.held);
      await app.close();
    });

    testWidgets('stays when its channel is gone', (tester) async {
      final app = await openChat(tester, before: held);
      await app.run(() => app.sync.leaveChannel(1));
      await app.settle();
      await hold(tester, app, 'still here?');
      await pick(tester, app, 'Send now');
      expect(find.byType(AlertDialog), findsNothing);
      expect(app.radio.sentTexts, isEmpty);
      expect((await stored(app)).single.status, MessageStatus.held);
      await app.close();
    });
  });

  testWidgets('a link opens once you have seen where it goes', (tester) async {
    final opened = <Uri>[];
    final app = await openChat(
      tester,
      overrides: [
        pageOpenerProvider.overrideWithValue((page) async {
          opened.add(page);
          return false;
        }),
      ],
      before: posts(['Ridge: see https://example.org/map, or ask']),
    );
    await tester.tapOnText(find.textRange.ofSubstring('example.org/map'));
    await app.settle();
    expect(find.text('https://example.org/map'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(opened, isEmpty);

    await tester.tapOnText(find.textRange.ofSubstring('example.org/map'));
    await app.settle();
    await app.tap(find.text('Open'));
    expect(opened, [Uri.parse('https://example.org/map')]);
    expect(find.text('This page couldn’t be opened.'), findsOneWidget);
    await app.close();
  });

  testWidgets('a line marks what is new, and stays put', (tester) async {
    final app = await openChat(
      tester,
      before: (app) async {
        await posts(['Ridge: old'])(app);
        await app.store.markRead(app.radioKey, trail);
        await app.store.saveIncoming(
          app.radioKey,
          channelPost('Ridge: first new', 1700000100, slot: 1),
        );
        await app.store.saveIncoming(
          app.radioKey,
          channelPost('Ridge: second new', 1700000101, slot: 1),
        );
      },
    );
    final line = find.text('New messages');
    expect(line, findsOneWidget);
    double y(Finder f) => tester.getCenter(f).dy;
    expect(y(line), greaterThan(y(find.text('old'))));
    expect(y(line), lessThan(y(find.text('first new'))));

    await app.run(
      () => app.store.saveIncoming(
        app.radioKey,
        channelPost('Ridge: third', 1700000102, slot: 1),
      ),
    );
    await app.settle();
    expect(line, findsOneWidget);
    expect(y(line), lessThan(y(find.text('first new'))));
    expect(
      await app.run(() => app.store.firstUnread(app.radioKey, trail)),
      isNull,
    );
    await app.close();
  });

  testWidgets('a button leads back to the newest message', (tester) async {
    final app = await openChat(
      tester,
      before: posts([for (var i = 0; i < 40; i++) 'Ridge: post $i']),
    );
    final down = find.byTooltip('Go to the newest message');
    expect(down, findsNothing);
    await tester.drag(find.byType(ListView).first, const Offset(0, 900));
    await app.settle();
    expect(find.text('post 39'), findsNothing);
    await app.tap(down);
    expect(find.text('post 39'), findsOneWidget);
    expect(down, findsNothing);
    await app.close();
  });

  testWidgets('older messages show their date', (tester) async {
    final app = await openChat(tester, before: posts(['Ridge: hi']));
    expect(find.textContaining(RegExp(r'Nov 1[45], 2023 ')), findsOneWidget);
    await app.close();
  });

  testWidgets('with a limit to an area on, nothing waits without it', (
    tester,
  ) async {
    final app = await openChat(
      tester,
      prepare: (radio) => radio
        ..areaLimits = true
        ..latitude = 47.6
        ..longitude = -122.3,
      before: (app) =>
          app.store.saveSetting(areaMessagesSetting, '{"on":true,"radius":8}'),
    );
    final toggle = find.byKey(const ValueKey('area-toggle'));
    await app.tap(find.byKey(const ValueKey('chat-plus')));
    await app.tap(toggle);
    await app.tap(find.byKey(const ValueKey('corridor-km-30')));
    await app.setConnected(false);
    // The box doesn't promise what Send won't do.
    expect(find.text('Message (within 30 km)'), findsOneWidget);
    expect(find.text('Goes out when the radio is back'), findsNothing);
    await tester.enterText(find.byType(TextField), 'trail closed');
    await app.tap(find.byTooltip('Send'));
    expect(find.text('Connect to the radio first.'), findsOneWidget);
    expect(find.text('trail closed'), findsOneWidget, reason: 'in the box');
    expect(await stored(app), isEmpty);

    // Without the limit it can wait. The notice covers the box for a moment.
    await tester.pump(const Duration(seconds: 5));
    await app.settle();
    await app.tap(find.byKey(const ValueKey('chat-plus')));
    await app.tap(toggle);
    expect(find.text('Message (within 30 km)'), findsNothing);
    await app.tap(find.byTooltip('Send'));
    expect((await stored(app)).single.status, MessageStatus.waiting);
    expect(find.text('Goes out when the radio is back'), findsOneWidget);
    await app.close();
  });

  group('while a limit to an area is on', () {
    Future<ConnectedApp> limited(
      WidgetTester tester, {
      List<String> texts = const [],
    }) async {
      final app = await openChat(
        tester,
        prepare: (radio) => radio
          ..areaLimits = true
          ..latitude = 47.6
          ..longitude = -122.3,
        before: (app) async {
          await posts(texts)(app);
          await app.store.saveSetting(
            areaMessagesSetting,
            '{"on":true,"radius":8}',
          );
        },
      );
      await app.tap(find.byKey(const ValueKey('chat-plus')));
      await app.tap(find.byKey(const ValueKey('area-toggle')));
      await app.tap(find.byKey(const ValueKey('corridor-km-30')));
      return app;
    }

    final refused = find.textContaining('can’t be limited to an area');

    testWidgets('no photo is sent and nothing is scheduled', (tester) async {
      final app = await limited(tester);
      await app.tap(find.byKey(const ValueKey('chat-plus')));
      await app.tap(find.text('Photo'));
      expect(refused, findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await app.settle();

      await tester.enterText(find.byType(TextField), 'back at six');
      await app.tap(find.byKey(const ValueKey('chat-menu')));
      await app.tap(find.text('Schedule message'));
      expect(find.text('In 1 hour'), findsNothing);
      expect(refused, findsOneWidget);
      expect(find.text('back at six'), findsOneWidget, reason: 'in the box');
      expect(app.radio.sentTexts, isEmpty);
      await app.close();
    });

    testWidgets('nothing is forwarded into the same chat', (tester) async {
      final app = await limited(tester, texts: ['Ridge: hi']);
      await hold(tester, app, 'hi');
      await pick(tester, app, 'Forward');
      await app.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.widgetWithText(ListTile, '#trail'),
        ),
      );
      expect(refused, findsOneWidget);
      expect(app.radio.sentTexts, isEmpty);
      await app.close();
    });

    testWidgets('nothing is forwarded to another chat that keeps a limit', (
      tester,
    ) async {
      final app = await limited(tester, texts: ['hi']);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ConversationScreen)),
      );
      final id = await app.run(() => chatIdNow(app.store, app.radioKey, 'c:0'));
      container
          .read(sideChatProvider.notifier)
          .keep(app.radioKey, 'c:0', inArea: true, replyTo: null, id: id);
      await hold(tester, app, 'hi');
      await pick(tester, app, 'Forward');
      await app.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.widgetWithText(ListTile, 'Public'),
        ),
      );
      expect(refused, findsOneWidget);
      expect(app.radio.sentTexts, isEmpty);
      await app.close();
    });

    testWidgets('others can ask, also once the chat is left', (tester) async {
      final app = await limited(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ConversationScreen)),
      );
      bool limits(String thread, [String? radioKey]) => container.read(
        chatLimitedProvider((
          radioKey: radioKey ?? app.radioKey,
          thread: thread,
        )),
      );
      expect(limits(trail), isTrue);
      expect(limits('c:0'), isFalse);
      Navigator.of(tester.element(find.byType(ConversationScreen))).pop();
      await app.settle(12);
      // It is still on when the chat is opened again.
      expect(container.read(limitedChatsProvider), isEmpty);
      expect(limits(trail), isTrue);
      expect(limits('c:0'), isFalse);
      expect(limits(trail, 'another radio'), isFalse);
      // Under the cover nothing tells of it.
      container.read(coverModeProvider.notifier).raise();
      expect(limits(trail), isFalse);
      container.read(coverModeProvider.notifier).drop();
      expect(limits(trail), isTrue);
      await app.close();
    });

    testWidgets('a failed post says why it can’t be sent again', (
      tester,
    ) async {
      final app = await limited(tester);
      app.radio.refuseArea = RadioErrorCode.tableFull;
      await tester.enterText(find.byType(TextField), 'trail closed');
      await app.tap(find.byTooltip('Send'));
      expect((await stored(app)).single.status, MessageStatus.failed);
      await tester.pump(const Duration(seconds: 5));
      await app.settle();
      await app.run(() async {
        final id = (await app.store.threadSnapshot(
          app.radioKey,
          trail,
        )).single.id;
        await app.store.saveSetting('area_posts', '{"$id":[]}');
      });
      await hold(tester, app, 'trail closed');
      await pick(tester, app, 'Send again');
      expect(find.textContaining('That limit can’t be kept now'), findsOne);
      expect((await stored(app)).single.status, MessageStatus.failed);
      expect(app.radio.sentTexts, isEmpty);
      await app.close();
    });
  });

  testWidgets('copying takes the whole text', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final app = await openChat(tester, before: posts(['Ridge: at the hut']));
    await hold(tester, app, 'at the hut');
    await pick(tester, app, 'Copy text');
    expect(copied, 'at the hut');
    expect(find.text('Text copied'), findsOneWidget);
    await app.close();
  });

  testWidgets('a GIF is forwarded as it is, and has no text to copy', (
    tester,
  ) async {
    const gif = 'g:3o7aD2saalBwwftBIY';
    final app = await openChat(tester, before: posts(['Ridge: $gif']));
    expect(find.text(gif), findsNothing);
    await tester.longPress(find.byType(GifView));
    await app.settle();
    expect(find.text('Copy text'), findsNothing);
    await pick(tester, app, 'Forward');
    await app.tap(find.widgetWithText(ListTile, 'Public'));
    final sent = await app.run(
      () => app.store.threadSnapshot(app.radioKey, 'c:0'),
    );
    expect(sent.single.body, gif);
    await app.close();
  });

  testWidgets('deleting asks, and takes the reactions along', (tester) async {
    final app = await openChat(
      tester,
      before: posts(['Ridge: summit', 'Ann: 👍 re "summit"', 'Ann: nice']),
    );
    expect(find.text('👍'), findsOneWidget);
    await hold(tester, app, 'summit');
    await pick(tester, app, 'Delete');
    expect(find.textContaining('from this phone only'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(await stored(app), hasLength(3));

    await hold(tester, app, 'summit');
    await pick(tester, app, 'Delete');
    await app.tap(find.widgetWithText(TextButton, 'Delete'));
    expect([for (final m in await stored(app)) m.body], ['nice']);
    expect(find.text('summit'), findsNothing);
    expect(find.textContaining('👍'), findsNothing);
    await app.close();
  });

  testWidgets('marking unread leaves the chat with it unread', (tester) async {
    final app = await openChat(
      tester,
      before: posts(['Ridge: one', 'Ridge: two', 'Ridge: three']),
    );
    Future<Map<String, int>> unread() =>
        app.run(() => app.store.watchUnreadCounts(app.radioKey).first);
    expect(await unread(), isEmpty, reason: 'the open chat is read');
    await hold(tester, app, 'two');
    await pick(tester, app, 'Mark unread from here');
    await app.settle();
    expect(find.byType(ConversationScreen), findsNothing);
    expect(await unread(), {trail: 2});
    await app.close();
  });

  testWidgets('a bookmark can be made and removed', (tester) async {
    final app = await openChat(tester, before: posts(['Ridge: hut code 42']));
    Future<List<Bookmark>> saved() =>
        app.run(() => app.store.watchBookmarks(app.radioKey).first);
    await hold(tester, app, 'hut code 42');
    await pick(tester, app, 'Bookmark');
    final b = (await saved()).single;
    expect((b.title, b.author, b.body), ('#trail', 'Ridge', 'hut code 42'));
    expect(find.byIcon(Icons.bookmark), findsOneWidget);

    await hold(tester, app, 'hut code 42');
    await pick(tester, app, 'Remove bookmark');
    expect(await saved(), isEmpty);
    expect(find.byIcon(Icons.bookmark), findsNothing);
    await app.close();
  });

  testWidgets('spam is hidden with a count, and undo brings it back', (
    tester,
  ) async {
    final app = await openChat(
      tester,
      before: posts(['Shop: cheap radios here', 'Ann: SOS at the pass']),
    );
    expect(find.byKey(const ValueKey('hidden-here')), findsNothing);
    await hold(tester, app, 'cheap radios here');
    await pick(tester, app, 'Hide as spam');
    expect(find.text('cheap radios here'), findsNothing);
    expect(find.text('1 post hidden'), findsOneWidget);
    await app.tap(find.text('Undo'));
    expect(find.text('cheap radios here'), findsOneWidget);
    expect(find.text('1 post hidden'), findsNothing);

    await hold(tester, app, 'SOS at the pass');
    expect(find.text('Hide as spam', skipOffstage: false), findsNothing);
    await app.close();
  });

  testWidgets('typing @ offers names', (tester) async {
    final app = await openChat(
      tester,
      before: posts(['Ridge Runner: hi', 'Zed: hello']),
    );
    await tester.enterText(find.byType(TextField), 'hey @');
    await app.settle();
    // Lately first, then contacts.
    expect(
      [
        for (final chip in tester.widgetList<ActionChip>(
          find.byType(ActionChip),
        ))
          (chip.label as Text).data,
      ],
      ['Zed', 'Ridge Runner', 'Alice'],
    );
    await tester.enterText(find.byType(TextField), 'hey @rid');
    await app.settle();
    await app.tap(find.widgetWithText(ActionChip, 'Ridge Runner'));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'hey @[Ridge Runner] ',
    );
    expect(find.byType(ActionChip), findsNothing);
    await app.close();
  });

  testWidgets('a direct chat offers no names', (tester) async {
    final app = await openChat(tester, thread: alice);
    await tester.enterText(find.byType(TextField), '@');
    await app.settle();
    expect(find.byType(ActionChip), findsNothing);
    await app.close();
  });

  testWidgets('how long sending takes shows while typing', (tester) async {
    final app = await openChat(tester);
    expect(find.textContaining('to send'), findsNothing);
    await tester.enterText(find.byType(TextField), 'hello');
    await app.settle();
    expect(find.textContaining('to send'), findsOneWidget);
    await app.setConnected(false);
    expect(find.textContaining('to send'), findsNothing);
    await app.close();
  });

  testWidgets('the counter counts the name a reply starts with', (
    tester,
  ) async {
    final app = await openChat(tester, before: posts(['Ridge: hi']));
    final room = MeshSync.channelTextRoom(app.sync.radio!.self.name);
    await tester.enterText(find.byType(TextField), 'x' * room);
    await app.settle();
    expect(find.text('$room/$room'), findsOneWidget);
    await hold(tester, app, 'hi');
    await pick(tester, app, 'Reply');
    expect(find.text('${room + '@[Ridge] '.length}/$room'), findsOneWidget);
    await app.close();
  });

  testWidgets('a scheduled reply stays a reply', (tester) async {
    final app = await openChat(tester, before: posts(['Ridge: hi']));
    await hold(tester, app, 'hi');
    await pick(tester, app, 'Reply');
    await tester.enterText(find.byType(TextField), 'back at six');
    await app.tap(find.byKey(const ValueKey('chat-menu')));
    await app.tap(find.text('Schedule message'));
    await app.tap(find.text('In 1 hour'));
    expect(
      ProviderScope.containerOf(tester.element(find.byType(TextField)))
          .read(scheduledMessagesProvider)
          .value!
          .single
          .text,
      '@[Ridge] back at six',
    );
    expect(
      find.byIcon(Icons.close),
      findsNothing,
      reason: 'no longer replying',
    );
    await app.close();
  });

  testWidgets('a failed direct message says what to try', (tester) async {
    final app = await openChat(
      tester,
      thread: alice,
      before: (app) async {
        final id = await app.store.saveOutgoing(
          app.radioKey,
          thread: alice,
          body: 'are you there?',
          sentAt: 1700000000,
        );
        await app.store.markSent(id, attempts: 5);
        await app.store.markFailed(id);
      },
    );
    await hold(tester, app, 'are you there?');
    await pick(tester, app, 'Delivery details');
    expect(find.text('What to try'), findsOneWidget);
    expect(find.textContaining('Alice has never written'), findsOneWidget);
    expect(find.textContaining('has never heard Alice'), findsOneWidget);
    await app.tap(find.text('Send my advert'));
    expect(app.radio.adverts, [true], reason: 'across the mesh');

    await hold(tester, app, 'are you there?');
    await pick(tester, app, 'Delivery details');
    await app.tap(find.text('Send again'));
    expect(app.radio.sentTexts, ['are you there?']);
    await app.close();
  });

  testWidgets('a failed message leads to the checks', (tester) async {
    final app = await openChat(
      tester,
      thread: alice,
      before: (app) async {
        final id = await app.store.saveOutgoing(
          app.radioKey,
          thread: alice,
          body: 'are you there?',
          sentAt: 1700000000,
        );
        await app.store.markSent(id, attempts: 5);
        await app.store.markFailed(id);
      },
    );
    await hold(tester, app, 'are you there?');
    await pick(tester, app, 'Delivery details');
    await app.tap(find.text('Troubleshooting'));
    expect(
      tester.widget<TroubleScreen>(find.byType(TroubleScreen)).trouble,
      Trouble.notDelivered,
    );
    await app.close();
  });

  testWidgets('the bell sets what alerts', (tester) async {
    final app = await openChat(tester);
    Future<ChatAlerts> now() =>
        app.run(() => app.store.alertsFor(app.radioKey, trail));
    expect(await now(), ChatAlerts.all);
    await app.tap(find.byKey(const ValueKey('chat-alerts')));
    await app.tap(find.textContaining('Nothing, not even'));
    expect(await now(), ChatAlerts.none);
    expect(find.byIcon(Icons.notifications_off_outlined), findsOneWidget);
    await app.close();
  });

  testWidgets('everything fits a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await openChat(
      tester,
      textScale: 2,
      before: (app) async {
        await posts(['Ridge Runner: hi', 'Shop: cheap radios here'])(app);
        final id = await app.store.saveWaiting(
          app.radioKey,
          thread: trail,
          body: 'a longer message that takes a few lines on this screen',
        );
        await app.store.hold(id);
      },
    );
    await tester.dragUntilVisible(
      find.text('cheap radios here'),
      find.byType(ListView),
      const Offset(0, 60),
    );
    await app.settle(2);
    await hold(tester, app, 'cheap radios here');
    await pick(tester, app, 'Hide as spam');
    // The way back doesn't stay over the message box.
    await tester.pump(const Duration(seconds: 9));
    await app.settle();
    expect(find.text('Undo'), findsNothing);
    await tester.enterText(find.byType(TextField), '@');
    await app.settle();
    await tester.enterText(find.byType(TextField), 'x' * 140);
    await app.settle();
    await app.tap(find.byKey(const ValueKey('chat-alerts')));
    await app.tap(find.textContaining('Nothing, not even'));
    await tester.enterText(find.byType(TextField), 'short');
    for (final schedule in [false, true]) {
      if (schedule) {
        await app.tap(find.byKey(const ValueKey('chat-menu')));
        await app.tap(find.text('Schedule message'));
      } else {
        await app.tap(find.byKey(const ValueKey('chat-plus')));
      }
      expect(find.byType(BottomSheet), findsOneWidget);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await app.settle();
    }
    await app.close();
  });

  group('the Chats list', () {
    Future<ConnectedApp> openList(
      WidgetTester tester, {
      required Future<void> Function(ConnectedApp app) before,
      double textScale = 1,
    }) async {
      final app = await ConnectedApp.open(
        tester,
        before: before,
        textScale: textScale,
        home: (app) => Scaffold(body: ChatsTab(radioKey: app.radioKey)),
      );
      return app;
    }

    Future<void> unsent(ConnectedApp app) async {
      Future<int> write(String thread, String body) =>
          app.store.saveWaiting(app.radioKey, thread: thread, body: body);
      await app.store.hold(await write('c:9', 'to a channel that is gone'));
      await write(trail, 'one');
      await write(trail, 'two');
    }

    testWidgets('says what still waits and what needs an answer', (
      tester,
    ) async {
      final app = await openList(tester, before: unsent);
      expect(find.text('2 messages wait for the radio'), findsOneWidget);
      final row = find.byKey(const ValueKey('chat-c:1'));
      expect(
        find.descendant(of: row, matching: find.byIcon(Icons.hourglass_empty)),
        findsOneWidget,
      );
      // Its channel is gone from the list, but not out of reach.
      await app.tap(find.textContaining('1 message wasn’t sent'));
      expect(find.text('to a channel that is gone'), findsOneWidget);
      await app.close();
    });

    testWidgets('clearing a chat asks, and leaves the others', (tester) async {
      final app = await openList(
        tester,
        before: posts(['Ridge: one', 'Ridge: two']),
      );
      final other = (await stored(app, 'c:0')).length;
      expect(await stored(app), isNotEmpty);
      await tester.longPress(find.byKey(const ValueKey('chat-c:1')));
      await app.settle();
      await app.tap(find.text('Clear chat'));
      await app.tap(find.text('Cancel'));
      expect(await stored(app), isNotEmpty);
      await tester.longPress(find.byKey(const ValueKey('chat-c:1')));
      await app.settle();
      await app.tap(find.text('Clear chat'));
      await app.tap(find.widgetWithText(TextButton, 'Clear chat'));
      expect(await stored(app), isEmpty);
      expect(await stored(app, 'c:0'), hasLength(other));
      await app.close();
    });

    testWidgets('marks a read chat unread', (tester) async {
      final app = await openList(
        tester,
        before: (app) async {
          await posts(['Ridge: one', 'Ridge: two'])(app);
          await app.store.markRead(app.radioKey, trail);
        },
      );
      await tester.longPress(find.byKey(const ValueKey('chat-c:1')));
      await app.settle();
      await app.tap(find.text('Mark as unread'));
      expect(
        await app.run(() => app.store.watchUnreadCounts(app.radioKey).first),
        {trail: 1},
      );
      // A chat nobody wrote in has nothing to mark.
      await tester.longPress(find.byKey(const ValueKey('chat-c:0')));
      await app.settle();
      expect(find.text('Mark as unread'), findsNothing);
      await app.close();
    });

    testWidgets('fits a small phone with large text', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await openList(tester, before: unsent, textScale: 2);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('chat-c:1')),
        100,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ),
      );
      await app.settle(2);
      await tester.longPress(find.byKey(const ValueKey('chat-c:1')));
      await app.settle();
      expect(find.text('Alerts for this chat'), findsOneWidget);
      await app.close();
    });
  });
}
