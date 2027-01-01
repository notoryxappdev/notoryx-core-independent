import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/chat_mark.dart';
import 'package:notoryx_core/app/chat_send.dart';
import 'package:notoryx_core/app/scheduled_messages.dart';
import 'package:notoryx_core/app/short_letters.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/heard_rig.dart';

void main() {
  final at = DateTime(2026, 11, 9, 12);
  final m = ScheduledMessage(
    id: 1,
    radioKey: 'r',
    thread: 'c:1',
    title: '#trail',
    text: 'hi',
    at: at,
  );

  test('due at its time, missed after the grace period', () {
    expect(m.isDue(at.subtract(const Duration(seconds: 1))), isFalse);
    expect(m.isDue(at), isTrue);
    expect(m.isMissed(at.add(scheduledGrace)), isFalse);
    expect(
      m.isMissed(at.add(scheduledGrace + const Duration(minutes: 1))),
      isTrue,
    );
  });

  test('survives saving', () {
    final back = ScheduledMessage.fromJson(
      jsonDecode(jsonEncode(m.toJson())) as Map<String, Object?>,
    );
    expect(back.at, at);
    expect(back.thread, 'c:1');
    expect(back.replyTo, isNull);
    final reply = ScheduledMessage.fromJson({...m.toJson(), 're': 4});
    expect(ScheduledMessage.fromJson(reply.toJson()).replyTo, 4);
  });

  test('forward text fits one message without splitting an emoji', () {
    expect(forwardText('Sam', 'hello'), 'Fwd Sam: hello');
    final long = forwardText('Sam', '😀' * 100);
    expect(utf8.encode(long).length, lessThanOrEqualTo(maxDirectTextBytes));
    expect(long, endsWith('😀…'));
  });

  group('a post for a slot', () {
    late HeardRig rig;
    late ScheduledMessages scheduled;
    setUp(() async {
      rig = await HeardRig.open(
        answerTimeout: const Duration(milliseconds: 200),
      );
      scheduled = rig.container.read(scheduledMessagesProvider.notifier);
    });

    Future<void> add(String text) async {
      await scheduled.add(
        radioKey: rig.key,
        thread: rig.trail,
        title: '#trail',
        text: text,
        at: rig.now,
      );
      rig.now = rig.now.add(const Duration(seconds: 1));
    }

    Future<Map<String, MessageStatus>> chat() async => {
      for (final m
          in await rig.store.watchThread(rig.key, rig.trail, newest: 9).first)
        m.body: m.status,
    };

    /// Has the radio be silent about the slot, and gives back its answers.
    Future<void Function()> silent() async {
      final answer = rig.link.onSend!;
      rig.link.onSend = (f) =>
          f[0] == CommandCode.getChannel && f[1] == 1 ? [] : answer(f);
      await rig.sync.readAllChannels();
      expect(rig.sync.unreadSlots, {1});
      return () => rig.link.onSend = answer;
    }

    void other() => rig.radio.channels[1] = ('#other', List.filled(16, 0x66));

    test('waits in the chat while the radio is silent about it', () async {
      final speak = await silent();
      await add('hello');
      await add('SOS at the hut');
      await scheduled.sendDue();
      expect(rig.radio.sentTexts, ['SOS at the hut']);
      expect((await chat())['hello'], MessageStatus.waiting);
      expect(await rig.container.read(scheduledMessagesProvider.future), []);
      // The slot turns out to have another channel.
      speak();
      other();
      await rig.sync.readAllChannels();
      await scheduled.sendDue();
      expect((await chat())['hello'], MessageStatus.held);
      expect(rig.radio.sentTexts, ['SOS at the hut']);
    });

    test('is held when another channel is found in it', () async {
      await add('hello');
      other();
      await rig.sync.readAllChannels();
      await scheduled.sendDue();
      expect(rig.radio.sentTexts, isEmpty);
      expect(await chat(), {'hello': MessageStatus.held});
      expect(await rig.container.read(scheduledMessagesProvider.future), []);
      // One written for the channel that is there now goes out.
      await add('hello others');
      await scheduled.sendDue();
      expect(rig.radio.sentTexts, ['hello others']);
    });

    for (final moved in [false, true]) {
      test(
        'from before channels were noted ${moved ? 'is held' : 'goes out'}',
        () async {
          if (moved) {
            // Found while connecting, before anything looked at the list.
            other();
            await rig.sync.readAllChannels();
          }
          await rig.store.saveSetting(
            scheduledMessagesSetting,
            jsonEncode([
              {
                'id': 1,
                'radio': rig.key,
                'thread': rig.trail,
                'title': '#trail',
                'text': 'old',
                'at': rig.now.millisecondsSinceEpoch,
              },
            ]),
          );
          rig.container.invalidate(scheduledMessagesProvider);
          await scheduled.sendDue();
          expect(rig.radio.sentTexts, moved ? isEmpty : ['old']);
          expect(await chat(), {
            'old': moved ? MessageStatus.held : MessageStatus.sent,
          });
        },
      );
    }
  });

  group('a chat setting turned off before it is due', () {
    late HeardRig rig;
    late ScheduledMessages scheduled;
    setUp(() async {
      rig = await HeardRig.open();
      scheduled = rig.container.read(scheduledMessagesProvider.notifier);
    });

    Future<bool> fits(String thread, String text) => fitsOneMessage(
      rig.store,
      thread,
      text,
      radioKey: rig.key,
      radioName: 'Base',
    );
    Future<void> add(String thread, String text) => scheduled.add(
      radioKey: rig.key,
      thread: thread,
      title: 'x',
      text: text,
      at: rig.now,
    );
    Future<List<Message>> chat(String thread) =>
        rig.store.watchThread(rig.key, thread, newest: 10).first;

    test('short letters: it goes out as it was checked', () async {
      final mark = (await chatMark(rig.store, rig.key, rig.alice))!;
      final text = ('она ' * 24).trim();
      await setShortLetters(rig.store, mark, on: true);
      expect(await fits(rig.alice, text), isTrue);
      await add(rig.alice, text);
      await setShortLetters(rig.store, mark, on: false);
      expect(await fits(rig.alice, text), isFalse);
      await scheduled.sendDue();
      final sent = (await chat(rig.alice)).single;
      expect(sent.body, withShortLetters(text));
      expect(sent.status, MessageStatus.sent);
    });

    test('compression: the chat keeps it for the person to decide', () async {
      final setting = smazSetting(rig.key, rig.trail);
      final text = ('the water is at the ' * 9).trim();
      await rig.store.saveSetting(setting, 'on');
      expect(await fits(rig.trail, text), isTrue);
      await add(rig.trail, text);
      await rig.store.removeSetting(setting);
      expect(await fits(rig.trail, text), isFalse);
      await scheduled.sendDue();
      final kept = (await chat(rig.trail)).single;
      expect((kept.body, kept.status), (text, MessageStatus.held));
      expect(await rig.container.read(scheduledMessagesProvider.future), []);
      // Sent once it fits again.
      await rig.store.saveSetting(setting, 'on');
      await rig.sync.sendStored(kept.id);
      expect((await chat(rig.trail)).single.status, MessageStatus.sent);
    });

    test('a direct one too long, once sent now, is still kept', () async {
      final id = await rig.store.saveHeld(
        rig.key,
        thread: rig.alice,
        body: 'x' * (maxDirectTextBytes + 1),
      );
      await expectLater(rig.sync.sendStored(id), throwsArgumentError);
      expect((await chat(rig.alice)).single.status, MessageStatus.held);
    });
  });
}
