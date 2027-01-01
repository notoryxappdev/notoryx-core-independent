import 'dart:isolate';
import 'dart:ui';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    hide Message;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/area_messages.dart';
import 'package:notoryx_core/app/bots.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/language.dart';
import 'package:notoryx_core/app/notification_replies.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/outbox.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/side_chat.dart';
import 'package:notoryx_core/app/short_letters.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

class _Fixed extends ConnectionController {
  _Fixed(this._state);

  final RadioConnectionState _state;

  @override
  RadioConnectionState build() => _state;

  void lose() => state = const Disconnected();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final trail = Threads.channel(1);
  final alice = Threads.direct('01' * 32);
  late String key;

  /// A message's notification, as the button on it hands it back.
  NotificationPayload payload({
    String? thread,
    String title = '#trail',
    String? radioKey,
    String? sender = 'Ridge',
    String? draft,
    int id = 7,
  }) => NotificationPayload(
    chat: (
      thread: thread ?? trail,
      title: title,
      isChannel: (thread ?? trail).startsWith('c:'),
    ),
    id: id,
    radioKey: radioKey ?? key,
    sender: sender,
    unsentTitle: '$title: not sent yet',
    unsentHint: 'Tap to open the chat and send it.',
    draft: draft,
  );

  NotificationPayload fromAlice() =>
      payload(thread: alice, title: 'Alice', sender: null);

  NotificationResponse pressed(
    NotificationPayload payload, {
    String action = replyAction,
    String? text,
  }) => NotificationResponse(
    notificationResponseType:
        NotificationResponseType.selectedNotificationAction,
    id: payload.id,
    actionId: action,
    input: text,
    payload: payload.encode(),
  );

  tearDown(() => IsolateNameServer.removePortNameMapping(notificationPort));

  group('without the app', () {
    const short = Duration(milliseconds: 60);
    late FakeNotifier notifier;

    setUp(() {
      key = 'aa';
      notifier = FakeNotifier();
    });

    void expectUnsent(String text) {
      final shown = notifier.shown.single;
      expect(shown.title, '#trail: not sent yet');
      expect(shown.body, '$text\nTap to open the chat and send it.');
      expect(shown.chat, (thread: trail, title: '#trail', isChannel: true));
      expect(shown.radioKey, 'aa');
      expect(shown.sender, 'Ridge');
      expect(shown.draft, text);
      expect(shown.canReply, isFalse);
    }

    test('a reply is shown again as not sent yet', () async {
      await handOver(pressed(payload(), text: ' On my way \n'), notifier);
      expectUnsent('On my way');
    });

    test('so is one to an app that is gone but left its port', () async {
      final port = ReceivePort();
      IsolateNameServer.registerPortWithName(port.sendPort, notificationPort);
      port.close();
      await handOver(
        pressed(payload(), text: 'On my way'),
        notifier,
        wait: short,
      );
      expectUnsent('On my way');
    });

    test('so is one to an app that says nothing', () async {
      final port = ReceivePort()..listen((_) {});
      addTearDown(port.close);
      IsolateNameServer.registerPortWithName(port.sendPort, notificationPort);
      await handOver(
        pressed(payload(), text: 'On my way'),
        notifier,
        wait: short,
      );
      expectUnsent('On my way');
    });

    test('each keeps its own notification, apart from messages', () async {
      final at = DateTime.now();
      for (var i = 0; i < 3; i++) {
        await handOver(
          pressed(payload(), text: 'Reply $i'),
          notifier,
          clock: () => at.add(Duration(milliseconds: i)),
        );
      }
      final ids = {for (final n in notifier.shown) n.id};
      expect(ids, hasLength(3));
      // Above every message and summary, and still a 32 bit number.
      expect(ids.every((id) => id >= 0x10000000 && id < 0x20000000), isTrue);
    });

    test('an empty reply and marking read leave nothing behind', () async {
      await handOver(pressed(payload(), text: '  '), notifier);
      await handOver(pressed(payload()), notifier);
      await handOver(pressed(payload(), action: markReadAction), notifier);
      expect(notifier.shown, isEmpty);
    });
  });

  group('with the app', () {
    late MeshDatabase db;
    late MeshStore store;
    late ProviderContainer container;
    late FakeNotifier notifier;
    late ScriptedRadio radio;
    late ConnectedRadio connected;
    late MeshSync sync;
    late FakeRadioLink link;

    setUp(() async {
      notifier = FakeNotifier();
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      link = FakeRadioLink();
      radio = ScriptedRadio(link);
      sync = MeshSync(RadioSession(link), store);
      connected = await sync.start(now: DateTime.now());
      key = connected.key;
      addTearDown(() async {
        await sync.stop();
        await db.close();
      });
    });

    /// Runs the app, connected unless [state] says otherwise.
    void start({RadioConnectionState? state, Duration behind = Duration.zero}) {
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          storeProvider.overrideWithValue(store),
          messageNotifierProvider.overrideWithValue(notifier),
          appL10nProvider.overrideWithValue(
            lookupAppLocalizations(const Locale('en')),
          ),
          safetyClockProvider.overrideWithValue(
            () => DateTime.now().add(behind),
          ),
          outboxGapProvider.overrideWithValue(Duration.zero),
          connectionProvider.overrideWith(
            () => _Fixed(
              state ??
                  Connected(
                    radio: connected,
                    sync: sync,
                    target: const BleTarget(
                      deviceId: 'aa',
                      label: 'x',
                      rssi: -60,
                    ),
                  ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(outboxSenderProvider, (_, _) {});
      container.listen(notificationRepliesProvider, (_, _) {});
    }

    /// Uses a button, and lets the app deal with it.
    Future<void> press(
      NotificationPayload payload, {
      String action = replyAction,
      String? text,
    }) async {
      await handOver(pressed(payload, action: action, text: text), notifier);
      await pumpEventQueue(times: 200);
    }

    Future<List<Message>> written(String thread, {String? radioKey}) async => [
      for (final m in await store.threadSnapshot(radioKey ?? key, thread))
        if (m.outgoing) m,
    ];

    test('a reply on a channel goes out at once, to its writer', () async {
      start();
      await press(payload(), text: ' On my way ');
      expect(radio.sentTexts, ['@[Ridge] On my way']);
      expect((await written(trail)).single.status, MessageStatus.sent);
      expect(notifier.shown, isEmpty);
    });

    test('a reply in a direct chat goes out as it is', () async {
      start();
      await press(fromAlice(), text: 'On my way');
      expect(radio.sentTexts, ['On my way']);
      expect(await written(alice), hasLength(1));
      expect(await written(trail), isEmpty);
    });

    test('a reply goes out in short letters where the chat has them', () async {
      await setShortLetters(store, alice, on: true);
      start();
      await press(fromAlice(), text: 'она');
      expect(radio.sentTexts, ['oнa']);
      expect((await written(alice)).single.body, 'oнa');
    });

    test('a reply the radio refuses says so', () async {
      radio.refuseText = true;
      start();
      await press(payload(), text: 'On my way');
      expect((await written(trail)).single.status, MessageStatus.failed);
      final shown = notifier.shown.single;
      expect(shown.title, '#trail: not sent');
      expect(shown.body, 'On my way');
      expect(shown.chat.thread, trail);
      expect(shown.draft, isNull, reason: 'it is in the chat already');
    });

    test(
      'a reply that loses the radio on the way waits, and says so',
      () async {
        start();
        final answer = link.onSend!;
        link.onSend = (frame) {
          if (frame[0] != CommandCode.sendChannelText) return answer(frame);
          link.drop();
          (container.read(connectionProvider.notifier) as _Fixed).lose();
          return const [];
        };
        await press(payload(), text: 'On my way');
        expect((await written(trail)).single.status, MessageStatus.waiting);
        expect(notifier.shown.single.title, '#trail: waiting for the radio');
      },
    );

    test('a reply whose turn never comes says that it waits', () async {
      start();
      // Something ahead of it keeps the radio busy until it's gone.
      final answer = link.onSend!;
      link.onSend = (frame) =>
          frame[0] == CommandCode.sendChannelText ? const [] : answer(frame);
      await store.saveWaiting(key, thread: trail, body: 'first');
      await pumpEventQueue(times: 50);
      await press(payload(), text: 'On my way');
      expect(notifier.shown, isEmpty);
      (container.read(connectionProvider.notifier) as _Fixed).lose();
      await pumpEventQueue(times: 50);
      expect(notifier.shown.single.title, '#trail: waiting for the radio');
    });

    test('a reply links to the message on the notification', () async {
      Future<int> post(int at) async => (await store.saveIncoming(
        key,
        channelPost('Ridge: post $at', 1700000000 + at, slot: 1),
      ))!.id;
      final first = await post(1);
      await post(2);
      start();
      await press(payload(id: first), text: 'On my way');
      final reply = (await written(trail)).single.id;
      expect(await store.watchReplyLinks().first, {reply: first});
      // A notification about several posts isn't about one of them.
      await press(payload(id: 0x8000001), text: 'Me too');
      expect(await store.watchReplyLinks().first, hasLength(1));
    });

    test('a direct reply nobody confirms says so in the end', () async {
      start();
      await press(fromAlice(), text: 'On my way');
      expect(notifier.shown, isEmpty);
      await sync.stopTrying((await written(alice)).single.id);
      await pumpEventQueue(times: 50);
      expect(notifier.shown.single.title, 'Alice: not sent');
      expect(notifier.shown.single.body, 'On my way');
    });

    test('a post without a name is answered without one', () async {
      start();
      await press(payload(sender: null), text: 'Who is this?');
      expect(radio.sentTexts, ['Who is this?']);
    });

    test('without its radio a reply waits, and says so', () async {
      start(state: const Disconnected());
      await press(payload(), text: 'On my way');
      expect(radio.sentTexts, isEmpty);
      final waiting = (await written(trail)).single;
      expect(waiting.status, MessageStatus.waiting);
      expect(waiting.body, '@[Ridge] On my way');
      final shown = notifier.shown.single;
      expect(shown.title, '#trail: waiting for the radio');
      expect(shown.body, startsWith('On my way\n'));
      expect(shown.body, contains('24 hours'));
      expect(shown.draft, isNull, reason: 'or it would be sent twice');
    });

    test('a reply for another radio waits for that one', () async {
      await db
          .into(db.radios)
          .insert(
            RadiosCompanion.insert(
              publicKey: 'bb',
              name: 'Spare',
              lastConnectedAt: 1,
            ),
          );
      start();
      await press(
        payload(thread: alice, title: 'Alice', sender: null, radioKey: 'bb'),
        text: 'Hello',
      );
      expect(radio.sentTexts, isEmpty);
      expect(await written(alice), isEmpty);
      expect(
        (await written(alice, radioKey: 'bb')).single.status,
        MessageStatus.waiting,
      );
      final shown = notifier.shown.single;
      expect(shown.radioKey, 'bb');
      expect(shown.title, 'Alice: waiting for the radio');
    });

    test('a reply too long for a channel is kept in its box', () async {
      start();
      final room = MeshSync.channelTextRoom('Base');
      // The name it answers takes up room too.
      final fits = 'x' * (room - '@[Ridge] '.length);
      await press(payload(), text: fits);
      expect(radio.sentTexts, ['@[Ridge] $fits']);

      await press(payload(), text: '${fits}y');
      expect(radio.sentTexts, hasLength(1));
      expect(await store.draft(key, trail), '@[Ridge] ${fits}y');
      final shown = notifier.shown.single;
      expect(shown.title, '#trail: not sent yet');
      expect(shown.body, contains('too long'));
      expect(shown.chat.thread, trail);
      expect(shown.draft, isNull, reason: 'it is in the box already');
    });

    test('a reply to a chat limited to an area is kept in its box', () async {
      await store.saveSetting(areaMessagesSetting, '{"on":true,"radius":8}');
      start();
      container.read(areaMessagesProvider);
      await pumpEventQueue();
      container.read(limitedChatsProvider.notifier).setLimited('screen', trail);
      await press(payload(), text: 'On my way');
      expect(radio.sentTexts, isEmpty);
      expect(await written(trail), isEmpty);
      expect(await store.draft(key, trail), '@[Ridge] On my way');
      expect(notifier.shown.single.title, '#trail: not sent yet');
      expect(notifier.shown.single.body, contains('limited to an area'));

      container.read(limitedChatsProvider.notifier).setLimited('screen', null);
      await press(payload(), text: 'On my way');
      expect(radio.sentTexts, ['@[Ridge] On my way']);
    });

    test('an automatic answer stays out of a limited chat', () async {
      await store.saveSetting(areaMessagesSetting, '{"on":true,"radius":8}');
      start();
      container.read(areaMessagesProvider);
      final bots = container.read(botsProvider.notifier);
      await bots.setEnabled(true);
      await bots.saveRule(trigger: 'ping', reply: 'pong', onChannels: true);
      container.listen(botRunnerProvider, (_, _) {});
      final limits = container.read(limitedChatsProvider.notifier)
        ..setLimited('screen', trail);
      Future<void> ping(String from) async {
        final at = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        radio.queue.add(
          channelMessageFrame('$from: ping', channel: 1)
            ..replaceRange(7, 11, u32(at)),
        );
        link.emit([PushCode.messagesWaiting]);
        await pumpEventQueue(times: 200);
      }

      await ping('Ridge');
      expect(radio.sentTexts, isEmpty);
      limits.setLimited('screen', null);
      await ping('Barn');
      expect(radio.sentTexts, ['[auto] pong']);
    });

    test('a limit kept in a chat that was left counts as well', () async {
      await store.saveSetting(areaMessagesSetting, '{"on":true,"radius":8}');
      start();
      container.read(areaMessagesProvider);
      await pumpEventQueue();
      final chats = container.read(sideChatProvider.notifier);
      Future<void> keep({required bool inArea}) async => chats.keep(
        key,
        trail,
        inArea: inArea,
        replyTo: null,
        id: await chatIdNow(store, key, trail),
      );
      await keep(inArea: true);
      await press(payload(), text: 'On my way');
      expect(radio.sentTexts, isEmpty);
      expect(await store.draft(key, trail), '@[Ridge] On my way');

      final bots = container.read(botsProvider.notifier);
      await bots.setEnabled(true);
      await bots.saveRule(trigger: 'ping', reply: 'pong', onChannels: true);
      container.listen(botRunnerProvider, (_, _) {});
      radio.queue.add(
        channelMessageFrame('Ridge: ping', channel: 1)..replaceRange(
          7,
          11,
          u32(DateTime.now().millisecondsSinceEpoch ~/ 1000),
        ),
      );
      link.emit([PushCode.messagesWaiting]);
      await pumpEventQueue(times: 200);
      expect(radio.sentTexts, isEmpty);

      await keep(inArea: false);
      await press(payload(), text: 'On my way');
      expect(radio.sentTexts, ['@[Ridge] On my way']);
    });

    test('length counts bytes, and a direct chat has its own', () async {
      start();
      const room = maxDirectTextBytes;
      await press(fromAlice(), text: 'x' * room);
      expect(radio.sentTexts, hasLength(1));
      final accents = 'é' * (room ~/ 2 + 1);
      await press(fromAlice(), text: accents);
      expect(radio.sentTexts, hasLength(1));
      expect(await store.draft(key, alice), accents);
    });

    test('a reply to a channel that made way for another stays', () async {
      start();
      await press(payload(title: '#old'), text: 'On my way');
      expect(radio.sentTexts, isEmpty);
      expect(await written(trail), isEmpty);
      final shown = notifier.shown.single;
      expect(shown.title, '#old: not sent');
      expect(shown.body, startsWith('On my way\n'));
      expect(shown.chat.thread, isEmpty, reason: 'must not open the new one');
    });

    test('a reply that cannot be stored is shown as not sent yet', () async {
      start();
      await press(
        payload(thread: alice, title: 'Alice', sender: null, radioKey: 'gone'),
        text: 'On my way',
      );
      final shown = notifier.shown.single;
      expect(shown.title, 'Alice: not sent yet');
      expect(shown.draft, 'On my way');
    });

    test('mark as read reads that chat and no other', () async {
      await store.saveIncoming(key, channelPost('Ridge: one', 1, slot: 1));
      await store.saveIncoming(key, channelPost('Ridge: two', 2));
      start();
      await press(payload(title: '#old'), action: markReadAction);
      expect(await store.watchUnreadCounts(key).first, hasLength(2));
      await press(payload(), action: markReadAction);
      expect(await store.watchUnreadCounts(key).first, {Threads.channel(0): 1});
      expect(notifier.shown, isEmpty);
    });

    test('what comes too late is left to the one who sent it', () async {
      start(behind: const Duration(seconds: 3));
      await handOver(
        pressed(payload(), text: 'On my way'),
        notifier,
        wait: const Duration(milliseconds: 200),
      );
      await pumpEventQueue(times: 200);
      expect(await written(trail), isEmpty);
      expect(notifier.shown.single.draft, 'On my way');
    });

    test('a new start of the app takes over the port', () async {
      start();
      final first = container;
      start(state: const Disconnected());
      first.dispose();
      await press(fromAlice(), text: 'Still there?');
      expect(await written(alice), hasLength(1));
      container.dispose();
      expect(IsolateNameServer.lookupPortByName(notificationPort), isNull);
    });

    test('a kept reply goes in the box once, after what is there', () async {
      start();
      final replies = container.read(notificationRepliesProvider);
      await store.saveDraft(key, trail, 'Is anyone ');
      final tapped = payload(draft: 'On my way', id: 0x10000001);
      await replies.takeDraft(tapped);
      await replies.takeDraft(tapped);
      expect(await store.draft(key, trail), 'Is anyone @[Ridge] On my way');
      await replies.takeDraft(payload(draft: 'Two', id: 0x10000002));
      expect(
        await store.draft(key, trail),
        'Is anyone @[Ridge] On my way @[Ridge] Two',
      );
      await replies.takeDraft(tapped);
      await replies.takeDraft(payload());
      expect(await store.draft(key, trail), endsWith('Two'));
    });

    test('a kept reply never ends up in another channel', () async {
      start();
      await container
          .read(notificationRepliesProvider)
          .takeDraft(payload(title: '#old', draft: 'On my way'));
      expect(await store.draft(key, trail), isNull);
      expect(notifier.shown.single.title, '#old: not sent');
      expect(notifier.shown.single.body, startsWith('On my way\n'));
    });

    test('only opens a chat of the radio on screen', () async {
      start();
      final replies = container.read(notificationRepliesProvider);
      Future<bool> opens(NotificationPayload tapped) =>
          replies.canOpen(tapped, showing: key);
      expect(await opens(payload()), isTrue);
      expect(await opens(fromAlice()), isTrue);
      expect(await opens(payload(radioKey: 'bb')), isFalse);
      expect(await opens(payload(title: '#old')), isFalse);
      const old = NotificationPayload(
        chat: (thread: 'c:1', title: '#trail', isChannel: true),
      );
      expect(await opens(old), isTrue);
    });
  });
}
