// The switches for alerts about messages, and how much an alert shows.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    hide Message;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/alert_choices.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/busy_channels.dart';
import 'package:notoryx_core/app/collected.dart';
import 'package:notoryx_core/app/notification_replies.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/protocol/open_check_in.dart';

import '../support/heard_rig.dart';
import '../support/radio_frames.dart';

NotificationResponse responseFor(NotificationPayload payload, String text) =>
    NotificationResponse(
      notificationResponseType:
          NotificationResponseType.selectedNotificationAction,
      id: payload.id,
      actionId: replyAction,
      input: text,
      payload: payload.encode(),
    );

void main() {
  late HeardRig rig;

  setUp(() async {
    rig = await HeardRig.open();
    rig.container.listen(messageAlertsProvider, (_, _) {});
  });

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('direct alerts off: nothing but calls for help', () async {
    await setMessageAlerts(rig.store, MessageKind.direct, on: false);
    await rig.direct('On my way');
    expect(rig.notifier.shown, isEmpty);
    expect(await rig.store.watchUnreadCounts(rig.key).first, {rig.alice: 1});
    await rig.direct('SOS broken leg');
    expect(rig.bodies, ['SOS broken leg']);
    await rig.post('Ridge: lunch');
    expect(rig.notifier.shown, hasLength(2), reason: 'channels are apart');

    await setMessageAlerts(rig.store, MessageKind.direct, on: true);
    await rig.direct('Nearly there');
    expect(rig.bodies.last, 'Nearly there');
  });

  test('channel alerts off: not even a mention, but an SOS', () async {
    await rig.store.setAlerts(rig.key, rig.trail, ChatAlerts.mentions);
    await setMessageAlerts(rig.store, MessageKind.channel, on: false);
    await rig.post('Ridge: @[Base] where are you?');
    await rig.post('Ridge: lunch', channel: 0);
    expect(rig.notifier.shown, isEmpty);
    await rig.post('Ridge: SOS at the ford');
    expect(rig.bodies, ['Ridge: SOS at the ford']);
    await rig.direct('On my way');
    expect(rig.notifier.shown, hasLength(2));
    // What the chat was set to is still there.
    await setMessageAlerts(rig.store, MessageKind.channel, on: true);
    expect(await rig.store.alertsFor(rig.key, rig.trail), ChatAlerts.mentions);
    await rig.post('Ridge: @[Base] still there?');
    expect(rig.notifier.shown, hasLength(3));
  });

  test(
    'channel alerts off: a check-in for help only once in a while',
    () async {
      Future<void> help(int n) =>
          rig.post('Kim$n: CHECK-IN: Needs help. Number $n [fs:000$n]');
      await setMessageAlerts(rig.store, MessageKind.channel, on: false);
      await help(1);
      expect(rig.notifier.shown, hasLength(1));
      await help(2);
      await help(3);
      expect(rig.notifier.shown, hasLength(1));
      // An SOS isn't held back by them.
      await rig.post('Ridge: SOS at the ford');
      await rig.post('Ridge: MECP/0/M01 at the ford');
      expect(rig.notifier.shown, hasLength(3));
      rig.now = rig.now.add(openCheckInQuietAlertEvery);
      await help(4);
      expect(rig.notifier.shown, hasLength(4));
      // With the switch on there is no limit.
      await setMessageAlerts(rig.store, MessageKind.channel, on: true);
      await help(5);
      await help(6);
      expect(rig.notifier.shown, hasLength(6));
    },
  );

  test('channel alerts off: what was counted gets no summary', () async {
    for (var i = 0; i < 8; i++) {
      await rig.post('Ridge: post $i');
    }
    expect(rig.notifier.shown, hasLength(5));
    await setMessageAlerts(rig.store, MessageKind.channel, on: false);
    rig.now = rig.now.add(summaryAfter);
    await rig.direct('hello');
    expect(rig.bodies.skip(5), ['hello']);
  });

  test('what a radio had kept follows the switches too', () async {
    await setMessageAlerts(rig.store, MessageKind.channel, on: false);
    final sent = rig.now.millisecondsSinceEpoch ~/ 1000 - 60;
    final kept = [
      for (final (i, text) in [
        'Ridge: lunch',
        'Ridge: dinner',
        'Ann: SOS at the ford',
      ].indexed)
        await rig.store.saveIncoming(
          rig.key,
          channelPost(text, sent + i, slot: 1),
        ),
    ];
    await rig.container.read(collectedAlertsProvider)(
      CollectedFrom(
        radioKey: rig.key,
        radioName: 'Base',
        messages: [for (final m in kept) m!],
        before: rig.now.subtract(const Duration(hours: 2)),
      ),
    );
    expect(rig.notifier.shown, hasLength(1));
    expect(rig.notifier.shown.single.body, startsWith('Ann: SOS at the ford'));
  });

  test('showing nothing names nobody, but a call for help is full', () async {
    await setAlertShows(rig.store, AlertShows.nothing);
    await rig.direct('Meet at the hut');
    await rig.post('Ridge: @[Base] where are you?');
    await rig.post('Ridge: lunch');
    for (final n in rig.notifier.shown) {
      expect(n.title, 'NOTORYX Independent');
      expect(n.body, 'New message');
      expect(n.canReply, isFalse);
      expect(n.spoken, isNull, reason: 'a car reads out what it gets');
    }
    expect(rig.notifier.shown.first.chat.thread, rig.alice, reason: 'opens it');
    await rig.post('Ridge: SOS at the ford');
    expect(rig.notifier.shown.last.title, '#trail');
    expect(rig.notifier.shown.last.body, 'Ridge: SOS at the ford');
    expect(rig.notifier.shown.last.spoken?.text, 'SOS at the ford');

    // The app lock is stricter than that.
    await rig.store.saveSetting(
      appLockSetting,
      jsonEncode({'enabled': true, 'seconds': 60}),
    );
    await rig.post('Ridge: SOS at the ford again');
    expect(rig.notifier.shown.last.title, 'NOTORYX Independent');
    expect(rig.notifier.shown.last.body, 'New message');
    expect(rig.notifier.shown.last.spoken, isNull);
  });

  test('off the lock screen is for Android, and not for an SOS', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await setAlertShows(rig.store, AlertShows.offLockScreen);
    await rig.direct('Meet at the hut');
    expect(rig.notifier.shown.last.offLockScreen, isTrue);
    expect(rig.notifier.shown.last.body, 'Meet at the hut');
    expect(rig.notifier.shown.last.spoken, isNull);
    await rig.direct('SOS');
    expect(rig.notifier.shown.last.offLockScreen, isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(AlertShows.offered, isNot(contains(AlertShows.offLockScreen)));
    expect((await readAlertChoices(rig.store)).shows, AlertShows.everything);
  });

  test('a reply that failed is not spelled out, nor lost', () async {
    await setAlertShows(rig.store, AlertShows.nothing);
    final replies = rig.container.read(notificationRepliesProvider);
    final tapped = NotificationPayload(
      // The slot holds another channel by now.
      chat: (thread: rig.trail, title: '#old', isChannel: true),
      id: 7,
      radioKey: rig.key,
      sender: 'Ridge',
    );
    await handOver(
      responseFor(tapped, 'Meet at the hut'),
      rig.notifier,
      clock: () => rig.now,
    );
    await pumpEventQueue(times: 200);
    final shown = rig.notifier.shown.single;
    expect(shown.title, 'NOTORYX Independent');
    expect(shown.body, 'A reply you wrote wasn’t sent. Tap to open the app.');
    expect(shown.draft, 'Meet at the hut');
    // A tap asks for it, so then it is told.
    await replies.takeDraft(
      NotificationPayload(
        chat: shown.chat,
        id: shown.id,
        radioKey: shown.radioKey,
        draft: shown.draft,
      ),
    );
    expect(rig.notifier.shown.last.body, startsWith('Meet at the hut'));
  });
}
