import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    hide Message;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/blocking.dart';
import 'package:notoryx_core/app/busy_channels.dart';
import 'package:notoryx_core/app/chat_notices.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/notification_replies.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

class _Connection extends ConnectionController {
  _Connection(this._first);

  final RadioConnectionState _first;

  @override
  RadioConnectionState build() => _first;

  void become(RadioConnectionState next) => state = next;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  TestWidgetsFlutterBinding.ensureInitialized();

  final trail = Threads.channel(1);
  final alice = Threads.direct('01' * 32);

  group('new messages', () {
    late MeshDatabase db;
    late MeshStore store;
    late FakeRadioLink link;
    late ScriptedRadio radio;
    late ConnectedRadio connected;
    late ProviderContainer container;
    late FakeNotifier notifier;
    late DateTime now;
    late bool inFront;
    late String key;

    setUp(() async {
      now = DateTime.utc(2026, 12, 30, 9);
      inFront = false;
      notifier = FakeNotifier();
      db = MeshDatabase.inMemory();
      store = MeshStore(db, clock: () => now);
      link = FakeRadioLink();
      radio = ScriptedRadio(link);
      final sync = MeshSync(
        RadioSession(link),
        store,
        judge: (m) async => m.body.contains('cheap') ? 'rule:cheap' : null,
      );
      connected = await sync.start(now: now);
      key = connected.key;
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          storeProvider.overrideWithValue(store),
          safetyClockProvider.overrideWithValue(() => now),
          messageNotifierProvider.overrideWithValue(notifier),
          foregroundCheckProvider.overrideWithValue(() => inFront),
          connectionProvider.overrideWith(
            () => _Connection(
              Connected(
                radio: connected,
                sync: sync,
                target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
              ),
            ),
          ),
        ],
      );
      container.listen(messageAlertsProvider, (_, _) {});
      addTearDown(() async {
        container.dispose();
        await sync.stop();
        await db.close();
      });
    });

    Future<void> receive(List<List<int>> frames) async {
      radio.queue.addAll(frames);
      link.emit([PushCode.messagesWaiting]);
      await pumpEventQueue(times: 200);
    }

    /// Posts from Ridge on a channel, each with its own words.
    Future<void> posts(int count, {int from = 1, int channel = 1}) => receive([
      for (var i = from; i < from + count; i++)
        channelMessageFrame('Ridge: post $i', channel: channel),
    ]);

    Future<void> direct(String text, {int from = 1}) => receive([
      [
        ResponseCode.contactMessageV3,
        ...[0, 0, 0],
        ...List.filled(6, from),
        ...[0, 0],
        ...u32(1700000100),
        ...utf8.encode(text),
      ],
    ]);

    List<String> bodies() => [for (final n in notifier.shown) n.body];

    test('are told to a car as what one person said', () async {
      await posts(1);
      await direct('On my way');
      final [post, message] = notifier.shown;
      expect(post.spoken, (from: 'Ridge', text: 'post 1', at: now));
      expect(message.spoken, (from: 'Alice', text: 'On my way', at: now));
    });

    test('say who wrote what, where, and can be answered', () async {
      await posts(1);
      await direct('On my way');
      final [post, message] = notifier.shown;
      expect(post.title, '#trail');
      expect(post.body, 'Ridge: post 1');
      expect(post.chat, (thread: trail, title: '#trail', isChannel: true));
      expect(post.radioKey, key);
      expect(post.sender, 'Ridge');
      expect(post.canReply, isTrue);
      expect(message.title, 'Alice');
      expect(message.body, 'On my way');
      expect(message.chat, (thread: alice, title: 'Alice', isChannel: false));
      expect(message.radioKey, key);
      expect(message.canReply, isTrue);
    });

    test('a reply names nobody once there are several posts', () async {
      await posts(1);
      expect(notifier.shown.last.sender, 'Ridge');
      // Someone else writes while the reply to Ridge is being typed.
      await receive([channelMessageFrame('Ann: me too', channel: 1)]);
      final now = notifier.shown.last;
      expect(now.body, 'Ann: me too');
      expect(now.sender, isNull);
      expect(now.canReply, isTrue);
    });

    test('each kind has its own entry', () async {
      await posts(1);
      await direct('On my way');
      await receive([
        channelMessageFrame('Ridge: @[Base] where are you', channel: 1),
        channelMessageFrame('Ridge: SOS broken leg', channel: 1),
      ]);
      expect(
        [for (final n in notifier.shown) n.kind],
        [
          AlertKind.channel,
          AlertKind.direct,
          // The call for help waits for nothing else.
          AlertKind.safety,
          AlertKind.mention,
        ],
      );
    });

    test('go once their chat is read, and others stay', () async {
      await posts(2);
      await direct('On my way');
      final [first, second, message] = notifier.shown;
      await readChat(store, notifier, key, trail);
      expect(notifier.gone, {first.id, second.id});
      expect(await store.firstUnread(key, trail), isNull);
      await readChat(store, notifier, key, alice);
      expect(notifier.gone, {first.id, second.id, message.id});
    });

    test('of a chat share one notification with its last lines', () async {
      await posts(2);
      await direct('On my way');
      await posts(1, from: 3);
      final [first, second, message, third] = notifier.shown;
      expect({first.id, second.id, third.id}, hasLength(1));
      expect(message.id, isNot(first.id));
      expect(notifier.earlierLines, [
        <String>[],
        ['post 1'],
        <String>[],
        ['post 1', 'post 2'],
      ]);
      expect(third.body, 'Ridge: post 3');
      // Only a notification about one message can be quoted in the answer.
      expect(notifier.aboutMessage.map((id) => id != null), [
        true,
        false,
        true,
        false,
      ]);
    });

    test('once read are not listed again', () async {
      await posts(2);
      await store.markRead(key, trail);
      await posts(1, from: 3);
      expect(notifier.earlierLines.last, isEmpty);
    });

    test('answered from the notification are not listed again', () async {
      await posts(2);
      container.read(chatNoticesProvider).forget((
        radioKey: key,
        thread: trail,
      ));
      await posts(1, from: 3);
      expect(notifier.earlierLines.last, isEmpty);
    });

    test('a mention and each call for help stand apart', () async {
      await posts(1);
      await receive([
        channelMessageFrame('Ann: @[Base] where are you?', channel: 1),
        channelMessageFrame('Ann: SOS at the ford', channel: 1),
        channelMessageFrame('Sam: SOS at the bridge', channel: 1),
      ]);
      await posts(1, from: 2);
      final ids = [for (final n in notifier.shown) n.id];
      expect(ids.take(4).toSet(), hasLength(4));
      expect(ids.last, ids.first);
      expect(notifier.earlierLines.last, ['post 1']);
      expect(notifier.earlierLines.take(4), everyElement(isEmpty));
      await readChat(store, notifier, key, trail);
      expect(notifier.gone, ids.toSet());
    });

    test('a locked app lists nothing earlier', () async {
      await store.saveSetting(
        appLockSetting,
        jsonEncode({'enabled': true, 'seconds': 60}),
      );
      await posts(2);
      expect(notifier.earlierLines, everyElement(isEmpty));
    });

    test('a chat set to mentions lets through those and an SOS', () async {
      await store.setAlerts(key, trail, ChatAlerts.mentions);
      await receive([
        channelMessageFrame('Ridge: lunch?', channel: 1),
        channelMessageFrame('Ridge: @[Base] lunch?', channel: 1),
        channelMessageFrame('Ridge: SOS at the ford', channel: 1),
      ]);
      expect(
        [for (final n in notifier.shown) n.title],
        ['#trail', '#trail: mentioned you'],
      );
      expect(notifier.shown.first.body, 'Ridge: SOS at the ford');

      await store.setAlerts(key, alice, ChatAlerts.mentions);
      await direct('hello');
      expect(notifier.shown, hasLength(2));
    });

    test('an emergency message alerts like an SOS, a drill doesn’t', () async {
      await store.setAlerts(key, trail, ChatAlerts.mentions);
      await receive([
        channelMessageFrame('Ridge: MECP/0/M01 at the ford', channel: 1),
        channelMessageFrame('Ridge: MECP/0/D01 practice', channel: 1),
        channelMessageFrame('Ridge: MECP/3/R01 all well', channel: 1),
        channelMessageFrame('Ridge: say MECP/0/M01 for help', channel: 1),
      ]);
      final alert = notifier.shown.single;
      expect(alert.kind, AlertKind.safety);
      expect(
        alert.body,
        'Emergency message: mayday, the most serious kind\n'
        'Ridge: MECP/0/M01 at the ford',
      );
      await receive([
        channelMessageFrame('Ridge: MECP/0/ broken leg', channel: 1),
      ]);
      expect(notifier.shown[1].kind, AlertKind.safety);
      expect(
        notifier.shown[1].body,
        'Emergency message\nRidge: MECP/0/ broken leg',
      );
      notifier.shown.removeLast();
      // With all alerts on, a drill comes as an ordinary post that says so.
      await store.setAlerts(key, trail, ChatAlerts.all);
      await receive([
        channelMessageFrame('Ridge: MECP/1/D02 practice', channel: 1),
        channelMessageFrame('Ridge: mayday on the radio', channel: 1),
      ]);
      expect(notifier.shown[1].kind, AlertKind.channel);
      expect(notifier.shown[1].body, startsWith('Marked as a drill.'));
      expect(notifier.shown[2].kind, AlertKind.channel);
    });

    test('a chat set to none stays silent, even for an SOS', () async {
      await store.setAlerts(key, trail, ChatAlerts.none);
      await receive([
        channelMessageFrame('Ridge: @[Base] SOS at the ford', channel: 1),
      ]);
      expect(notifier.shown, isEmpty);
    });

    test('hidden posts and blocked people never notify', () async {
      await container.read(blockingProvider).blockName('Spammy');
      await receive([
        channelMessageFrame('Spammy: @[Base] SOS', channel: 1),
        channelMessageFrame('Ridge: @[Base] cheap boots', channel: 1),
        channelMessageFrame('Ridge: hello', channel: 1),
      ]);
      expect(bodies(), ['Ridge: hello']);
    });

    test('the chat in front is quiet, on its own radio only', () async {
      container.read(openThreadProvider.notifier).open(trail);
      inFront = true;
      await posts(1);
      expect(notifier.shown, isEmpty);
      await posts(1, from: 2, channel: 0);
      expect(notifier.shown.single.title, 'Public');
      inFront = false;
      await posts(1, from: 3);
      expect(notifier.shown, hasLength(2));
    });

    test('a locked app hides the text and the buttons', () async {
      await store.saveSetting(
        appLockSetting,
        jsonEncode({'enabled': true, 'seconds': 60}),
      );
      await posts(1);
      final shown = notifier.shown.single;
      expect(shown.title, 'NOTORYX Independent');
      expect(shown.body, isNot(contains('post')));
      expect(shown.canReply, isFalse);

      await posts(6, from: 2);
      now = now.add(summaryAfter);
      await posts(1, from: 8);
      expect(notifier.shown.last.title, 'NOTORYX Independent');
      expect(notifier.shown.last.body, '8 new posts');
      expect(notifier.shown.last.canReply, isFalse);
    });

    test('someone known by part of their key cannot be answered', () async {
      await direct('Who am I?', from: 9);
      final shown = notifier.shown.single;
      expect(shown.title, 'Unknown 090909');
      expect(shown.canReply, isFalse);
    });

    test('a busy channel is summed up, urgent posts are not', () async {
      await posts(5);
      expect(notifier.shown, hasLength(5));
      await posts(3, from: 6);
      expect(notifier.shown, hasLength(5));

      // Another channel, a mention, an SOS and a direct message still alert.
      await posts(1, from: 9, channel: 0);
      await receive([
        channelMessageFrame('Ann: @[Base] where are you?', channel: 1),
        channelMessageFrame('Ann: SOS at the ford', channel: 1),
      ]);
      await direct('Are you there?');
      expect(bodies().skip(5), [
        'Ridge: post 9',
        'Ann: SOS at the ford',
        'Ann: @[Base] where are you?',
        'Are you there?',
      ]);

      now = now.add(summaryAfter - const Duration(seconds: 1));
      await posts(1, from: 10);
      expect(notifier.shown, hasLength(10), reason: 'calm again, so alone');
      now = now.add(const Duration(seconds: 1));
      await posts(1, from: 11);
      final summary = notifier.shown.last;
      expect(summary.title, '#trail');
      // All that is unread there, as the chat has one notification.
      expect(summary.body, '12 new posts\nRidge: post 11');
      expect(summary.chat.thread, trail);
      expect(summary.canReply, isTrue);
      // A reply is for nobody in particular among so many.
      expect(summary.sender, isNull);
    });

    test('a new summary takes the place of the last and adds to it', () async {
      Future<void> hour(int from) async {
        await posts(7, from: from);
        now = now.add(summaryAfter);
        await posts(1, from: from + 7);
      }

      await hour(1); // 6 and 7 counted
      await hour(9); // 9 to 15: 8 was already one of its five
      final sums = [
        for (final n in notifier.shown)
          if (n.body.contains('new posts')) n,
      ];
      expect(
        [for (final n in sums) n.body],
        ['8 new posts\nRidge: post 8', '16 new posts\nRidge: post 16'],
      );
      final ids = {for (final n in notifier.shown) n.id};
      expect(ids, hasLength(1), reason: 'one notification per chat');
      // The plugin numbers a notification's buttons from 16 times its id.
      expect(ids.every((id) => id > 0 && id < 0x10000000), isTrue);
    });

    test('reading the chat drops what was counted', () async {
      await posts(8);
      await store.markRead(key, trail);
      now = now.add(summaryAfter);
      await posts(1, from: 9);
      expect(bodies().last, 'Ridge: post 9');
      expect(notifier.shown, hasLength(6));
    });

    test('a chat silenced meanwhile gets no summary', () async {
      await posts(8);
      await store.setAlerts(key, trail, ChatAlerts.mentions);
      now = now.add(summaryAfter);
      await posts(1, from: 9, channel: 0);
      expect(notifier.shown, hasLength(6));
      expect(notifier.shown.last.title, 'Public');
    });

    test('every post alerts when summing up is off', () async {
      await setBusyChannels(store, on: false);
      await posts(9);
      expect(notifier.shown, hasLength(9));
      // Turned back on, those nine don't make the channel busy.
      await setBusyChannels(store, on: true);
      await posts(5, from: 10);
      expect(notifier.shown, hasLength(14));
      await posts(1, from: 15);
      expect(notifier.shown, hasLength(14));
    });
  });

  testWidgets('a summary comes by itself, also with the radio gone', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 30, 9);
    final db = MeshDatabase.inMemory();
    final store = MeshStore(db, clock: () => now);
    final link = FakeRadioLink();
    final radio = ScriptedRadio(link);
    final notifier = FakeNotifier();
    late final MeshSync sync;
    final connected = (await tester.runAsync(() {
      sync = MeshSync(RadioSession(link), store);
      return sync.start(now: now);
    }))!;

    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump();
      }
    }

    Future<void> wait(Duration time) async {
      now = now.add(time);
      await tester.pump(time);
      await settle();
    }

    late final _Connection connection;
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        safetyClockProvider.overrideWithValue(() => now),
        messageNotifierProvider.overrideWithValue(notifier),
        foregroundCheckProvider.overrideWithValue(() => false),
        connectionProvider.overrideWith(
          () => connection = _Connection(
            Connected(
              radio: connected,
              sync: sync,
              target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
            ),
          ),
        ),
      ],
    );
    container.listen(messageAlertsProvider, (_, _) {});
    radio.queue.addAll([
      for (var i = 1; i <= 8; i++)
        channelMessageFrame('Ridge: post $i', channel: 1),
    ]);
    link.emit([PushCode.messagesWaiting]);
    await settle();
    expect(notifier.shown, hasLength(5));

    await tester.runAsync(
      () => sync.stop().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    connection.become(const Disconnected());
    await settle();
    for (var minute = 1; minute < 15; minute++) {
      await wait(const Duration(minutes: 1));
    }
    expect(notifier.shown, hasLength(5));
    await wait(const Duration(minutes: 1));
    expect(notifier.shown, hasLength(6));
    expect(notifier.shown.last.body, '8 new posts\nRidge: post 8');

    // Then nothing is left to wait for.
    await wait(const Duration(hours: 2));
    expect(notifier.shown, hasLength(6));

    container.dispose();
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  });

  group('a payload', () {
    const chat = (thread: 'c:1', title: '#trail', isChannel: true);

    test('comes back as it was', () {
      const sent = NotificationPayload(
        chat: chat,
        id: 7,
        radioKey: 'aa',
        sender: 'Ridge "R" \u{1F97E}',
        unsentTitle: '#trail: not sent yet',
        unsentHint: 'Tap',
        draft: 'two\nlines',
      );
      final back = NotificationPayload.decode(sent.encode())!;
      expect(back.chat, sent.chat);
      expect(back.id, sent.id);
      expect(back.radioKey, sent.radioKey);
      expect(back.sender, sent.sender);
      expect(back.unsentTitle, sent.unsentTitle);
      expect(back.unsentHint, sent.unsentHint);
      expect(back.draft, sent.draft);
    });

    test('from an older version still names its chat', () {
      final old = NotificationPayload.decode(
        '{"thread":"d:ab","title":"Alice","isChannel":false}',
      )!;
      expect(old.chat, (thread: 'd:ab', title: 'Alice', isChannel: false));
      expect(old.id, isNull);
      expect(old.radioKey, isNull);
      expect(old.sender, isNull);
      expect(old.draft, isNull);
    });

    test('that makes no sense is left alone', () {
      for (final bad in [null, '', 'x', '[]', '{}', '{"thread":1}']) {
        expect(NotificationPayload.decode(bad), isNull, reason: '$bad');
      }
    });
  });

  // What the phone is asked to do, since its side can't run in a test.
  group('the phone', () {
    const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
    late List<MethodCall> calls;
    late AppLocalizations l10n;
    late LocalMessageNotifier notifier;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    void useSystem(TargetPlatform platform, void Function() register) {
      debugDefaultTargetPlatformOverride = platform;
      register();
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    }

    setUp(() {
      calls = [];
      l10n = lookupAppLocalizations(const Locale('en'));
      notifier = LocalMessageNotifier(() => l10n);
      messenger.setMockMethodCallHandler(plugin, (call) async {
        calls.add(call);
        return call.method == 'initialize' ? true : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(plugin, null));
    });

    Map<Object?, Object?> last(String method) =>
        calls.lastWhere((c) => c.method == method).arguments
            as Map<Object?, Object?>;

    Future<void> show({bool canReply = true, String? draft}) => notifier.show(
      id: 7,
      title: '#trail',
      body: 'Ridge: hi',
      chat: (thread: trail, title: '#trail', isChannel: true),
      kind: AlertKind.channel,
      radioKey: 'aa',
      canReply: canReply,
      sender: 'Ridge',
      draft: draft,
    );

    test('gets both buttons on Android, without opening the app', () async {
      useSystem(
        TargetPlatform.android,
        AndroidFlutterLocalNotificationsPlugin.registerWith,
      );
      await show();
      final sent = last('show');
      final android = sent['platformSpecifics']! as Map<Object?, Object?>;
      final [reply, read] = (android['actions']! as List)
          .cast<Map<Object?, Object?>>();
      expect(reply['id'], replyAction);
      expect(reply['title'], 'Reply');
      expect(reply['inputs'], hasLength(1));
      expect(read['id'], markReadAction);
      expect(read['title'], 'Mark as read');
      expect(read['inputs'], anyOf(isNull, isEmpty));
      for (final button in [reply, read]) {
        expect(button['showsUserInterface'], isFalse);
        expect(button['cancelNotification'], isTrue);
      }
      final payload = NotificationPayload.decode(sent['payload']! as String)!;
      expect(payload.id, 7);
      expect(payload.radioKey, 'aa');
      expect(payload.sender, 'Ridge');
      expect(payload.unsentTitle, '#trail: not sent yet');
      expect(payload.unsentHint, 'Tap to open the chat and send it.');
      expect(android['channelId'], 'channels');
      expect(
        {
          for (final c in calls)
            if (c.method == 'createNotificationChannel')
              (c.arguments as Map<Object?, Object?>)['id'],
        },
        {for (final kind in AlertKind.values) kind.id},
      );
      // It has to be able to start the app's own code for a button.
      expect(last('initialize')['callback_handle'], isNotNull);
    });

    test('keeps what was chosen before the kinds were apart', () async {
      useSystem(
        TargetPlatform.android,
        AndroidFlutterLocalNotificationsPlugin.registerWith,
      );
      messenger.setMockMethodCallHandler(plugin, (call) async {
        calls.add(call);
        return switch (call.method) {
          'initialize' => true,
          'getNotificationChannels' => [
            {
              'id': 'messages',
              'name': 'Messages',
              'description': null,
              'groupId': null,
              'showBadge': true,
              'importance': Importance.low.value,
              'bypassDnd': false,
              'playSound': false,
              'enableLights': false,
              'enableVibration': false,
              'vibrationPattern': null,
              'ledColor': 0,
              'audioAttributesUsage': 5,
            },
          ],
          _ => null,
        };
      });
      await show();
      final made = {
        for (final c in calls)
          if (c.method == 'createNotificationChannel')
            (c.arguments as Map<Object?, Object?>)['id']:
                (c.arguments as Map<Object?, Object?>)['importance'],
      };
      expect(made['channels'], Importance.low.value);
      expect(made['safety'], Importance.high.value);
      expect(calls.map((c) => c.method), contains('deleteNotificationChannel'));
    });

    test('gets no buttons where nobody can answer', () async {
      useSystem(
        TargetPlatform.android,
        AndroidFlutterLocalNotificationsPlugin.registerWith,
      );
      await show(canReply: false, draft: 'On my way');
      final sent = last('show');
      final android = sent['platformSpecifics']! as Map<Object?, Object?>;
      expect(android['actions'], anyOf(isNull, isEmpty));
      final payload = NotificationPayload.decode(sent['payload']! as String)!;
      expect(payload.draft, 'On my way');
      expect(payload.unsentTitle, isNull);
      // The isolate that shows this one can't set the plugin up again.
      expect(calls.map((c) => c.method), isNot(contains('initialize')));
    });

    for (final (platform, register) in [
      (TargetPlatform.iOS, IOSFlutterLocalNotificationsPlugin.registerWith),
      (TargetPlatform.macOS, MacOSFlutterLocalNotificationsPlugin.registerWith),
    ]) {
      test('gets the buttons beforehand on ${platform.name}', () async {
        useSystem(platform, register);
        await show();
        final [
          category,
        ] = (last('initialize')['notificationCategories']! as List)
            .cast<Map<Object?, Object?>>();
        final [reply, read] = (category['actions']! as List)
            .cast<Map<Object?, Object?>>();
        expect(reply['identifier'], replyAction);
        expect(reply['type'], 'text');
        expect(reply['title'], 'Reply');
        expect(reply['buttonTitle'], 'Send');
        expect(read['identifier'], markReadAction);
        expect(read['type'], 'plain');
        expect(read['title'], 'Mark as read');
        final details =
            last('show')['platformSpecifics']! as Map<Object?, Object?>;
        expect(details['categoryIdentifier'], category['identifier']);

        await show(canReply: false);
        final plain =
            last('show')['platformSpecifics']! as Map<Object?, Object?>;
        expect(plain['categoryIdentifier'], isNull);

        // Once is enough, until the language changes.
        await show();
        expect(calls.where((c) => c.method == 'initialize'), hasLength(1));
        l10n = lookupAppLocalizations(const Locale('de'));
        await show();
        expect(calls.where((c) => c.method == 'initialize'), hasLength(2));
      });
    }

    test('opens the chat for a tap, also the one that started it', () async {
      useSystem(
        TargetPlatform.android,
        AndroidFlutterLocalNotificationsPlugin.registerWith,
      );
      final payload = NotificationPayload(
        chat: (thread: trail, title: '#trail', isChannel: true),
        radioKey: 'aa',
      ).encode();
      messenger.setMockMethodCallHandler(plugin, (call) async {
        return switch (call.method) {
          'initialize' => true,
          'getNotificationAppLaunchDetails' => {
            'notificationLaunchedApp': true,
            'notificationResponse': {
              'notificationId': 7,
              'notificationResponseType': 0,
              'payload': payload,
            },
          },
          _ => null,
        };
      });
      final opened = <NotificationPayload>[];
      await notifier.init(opened.add);
      expect(opened.single.chat.thread, trail);

      await messenger.handlePlatformMessage(
        plugin.name,
        plugin.codec.encodeMethodCall(
          MethodCall('didReceiveNotificationResponse', {
            'notificationId': 8,
            // Windows names an action even when nothing but the notification
            // itself was tapped.
            'actionId': payload,
            'notificationResponseType': 0,
            'payload': payload,
          }),
        ),
        (_) {},
      );
      expect(opened, hasLength(2));
      expect(opened.last.radioKey, 'aa');
    });
  });

  test('only a spoken message becomes a conversation for a car', () {
    StyleInformation style({required bool isGroup, SpokenMessage? spoken}) =>
        androidStyle(
          title: isGroup ? '#trail' : 'Alice',
          body: 'body',
          isGroup: isGroup,
          spoken: spoken,
          you: 'You',
        );
    final spoken = (from: 'Ridge', text: 'post 1', at: DateTime.utc(2026));
    expect(style(isGroup: true), isA<BigTextStyleInformation>());
    final group =
        style(isGroup: true, spoken: spoken) as MessagingStyleInformation;
    expect(group.groupConversation, isTrue);
    expect(group.conversationTitle, '#trail');
    expect(group.messages!.single.person!.name, 'Ridge');
    expect(group.messages!.single.text, 'post 1');
    final one =
        style(isGroup: false, spoken: spoken) as MessagingStyleInformation;
    expect(one.groupConversation, isFalse);
    expect(one.conversationTitle, isNull);
    expect(one.messages!.single.person!.name, 'Alice');
  });

  test('earlier messages are listed in both layouts', () {
    final at = DateTime(2026);
    final earlier = [(from: 'Sam', text: 'one', at: at)];
    final spoken = androidStyle(
      title: '#trail',
      body: 'Ridge: two',
      isGroup: true,
      spoken: (from: 'Ridge', text: 'two', at: at),
      you: 'You',
      earlier: earlier,
    ) as MessagingStyleInformation;
    expect([for (final m in spoken.messages!) m.text], ['one', 'two']);
    final plain = androidStyle(
      title: '#trail',
      body: 'Ridge: two',
      isGroup: true,
      spoken: null,
      you: 'You',
      earlier: earlier,
    ) as BigTextStyleInformation;
    expect(plain.bigText, 'Ridge: two\nSam: one');
  });

  test('both buttons say what they are for and open nothing', () {
    final [reply, read] = androidActions(
      lookupAppLocalizations(const Locale('en')),
    );
    expect(reply.semanticAction, SemanticAction.reply);
    expect(reply.inputs, hasLength(1));
    expect(read.semanticAction, SemanticAction.markAsRead);
    expect(reply.showsUserInterface || read.showsUserInterface, isFalse);
  });

  test('on Linux without a session bus nothing is asked of it', () {
    const bus = {'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/run/user/1000/bus'};
    expect(noNotificationBus(linux: true, environment: const {}), isTrue);
    expect(noNotificationBus(linux: true, environment: bus), isFalse);
    expect(noNotificationBus(linux: false, environment: const {}), isFalse);
  });
}
