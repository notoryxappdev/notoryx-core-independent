import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';

void main() {
  late FakeRadioLink link;
  late RadioSession session;

  setUp(() {
    link = FakeRadioLink();
    session = RadioSession(link);
  });

  tearDown(() => session.close());

  test(
    'start identifies the app, reads device info and sets the clock',
    () async {
      link.onSend = (frame) => switch (frame[0]) {
        CommandCode.appStart => [selfInfoFrame(name: 'Base')],
        CommandCode.deviceQuery => [deviceInfoFrame(maxChannels: 40)],
        CommandCode.setDeviceTime => [okFrame()],
        _ => [],
      };
      final start = await session.start(now: DateTime.utc(2026, 11, 5));
      expect(start.self.name, 'Base');
      expect(start.device.maxChannels, 40);
      expect(link.sentCodes, [
        CommandCode.appStart,
        CommandCode.deviceQuery,
        CommandCode.setDeviceTime,
      ]);
      expect(link.sent.last.sublist(1), u32(1793836800));
    },
  );

  test('start tolerates a radio clock that is already ahead', () async {
    link.onSend = (frame) => switch (frame[0]) {
      CommandCode.appStart => [selfInfoFrame()],
      CommandCode.deviceQuery => [deviceInfoFrame()],
      _ => [errorFrame(RadioErrorCode.illegalArgument)],
    };
    await expectLater(session.start(), completes);
  });

  test('commands go out one at a time, in order', () async {
    final replies = <Completer<void>>[];
    link.onSend = (frame) {
      replies.add(Completer());
      return [];
    };
    final first = session.request<CurrentTime>(const GetDeviceTime());
    final second = session.run(const SendSelfAdvert());
    await pumpEventQueue();
    expect(link.sent, hasLength(1), reason: 'second waits for first reply');

    link.emit([ResponseCode.currentTime, ...u32(42)]);
    expect((await first).unixSeconds, 42);
    await pumpEventQueue();
    expect(link.sentCodes, [
      CommandCode.getDeviceTime,
      CommandCode.sendSelfAdvert,
    ]);

    link.emit(okFrame());
    await second;
  });

  test('error replies become RadioRejected and the queue moves on', () async {
    link.onSend = (frame) => frame[0] == CommandCode.removeContact
        ? [errorFrame(RadioErrorCode.notFound)]
        : [okFrame()];
    final key = PublicKey(testKey);
    await expectLater(
      session.run(RemoveContact(key)),
      throwsA(
        isA<RadioRejected>().having(
          (e) => e.code,
          'code',
          RadioErrorCode.notFound,
        ),
      ),
    );
    await session.run(ResetPath(key));
  });

  test('a reply of the wrong type is reported, not cast', () async {
    link.onSend = (_) => [okFrame()];
    await expectLater(
      session.request<SelfInfo>(const AppStart()),
      throwsA(isA<RadioUnexpectedReply>()),
    );
  });

  test('disabled features are reported', () async {
    link.onSend = (_) => [
      [ResponseCode.disabled],
    ];
    await expectLater(
      session.run(const SendSelfAdvert()),
      throwsA(isA<RadioFeatureDisabled>()),
    );
  });

  test('a silent radio times out and the next command still runs', () {
    fakeAsync((async) {
      final link = FakeRadioLink();
      final session = RadioSession(link, timeout: const Duration(seconds: 5));
      Object? error;
      session
          .run(const SendSelfAdvert())
          .then<void>((_) {}, onError: (Object e) => error = e);
      var secondDone = false;
      session.run(const SendSelfAdvert()).then((_) => secondDone = true);

      async.elapse(const Duration(seconds: 5));
      expect(error, isA<RadioTimeout>());
      expect(link.sent, hasLength(2));

      link.emit(okFrame());
      async.flushMicrotasks();
      expect(secondDone, isTrue);
      session.close();
    });
  });

  test('contacts arrive as start, entries, end', () async {
    link.onSend = (frame) => [
      [ResponseCode.contactsStart, ...u32(2)],
      contactFrame('Alice', keyByte: 1, lastModified: 10),
      contactFrame('Bob', keyByte: 2, lastModified: 20),
      [ResponseCode.endOfContacts, ...u32(20)],
    ];
    final sync = await session.fetchContacts(since: 5);
    expect(sync.contacts.map((c) => c.name), ['Alice', 'Bob']);
    expect(sync.newestModified, 20);
    expect(link.sent.single, [CommandCode.getContacts, ...u32(5)]);
  });

  test('a long contact list only times out if a gap is too long', () {
    fakeAsync((async) {
      final link = FakeRadioLink();
      final session = RadioSession(link, timeout: const Duration(seconds: 5));
      ContactSync? result;
      session.fetchContacts().then((r) => result = r);
      async.flushMicrotasks();

      link.emit([ResponseCode.contactsStart, ...u32(3)]);
      for (var i = 0; i < 3; i++) {
        async.elapse(const Duration(seconds: 4));
        link.emit(contactFrame('Node $i', keyByte: i + 1));
      }
      async.elapse(const Duration(seconds: 4));
      link.emit([ResponseCode.endOfContacts, ...u32(1)]);
      async.flushMicrotasks();
      expect(result?.contacts, hasLength(3));
      session.close();
    });
  });

  test('channels stop at the first slot the radio does not have', () async {
    link.onSend = (frame) => switch (frame[1]) {
      0 => [channelInfoFrame(0, 'Public')],
      1 => [channelInfoFrame(1, '')],
      _ => [errorFrame(RadioErrorCode.notFound)],
    };
    final channels = await session.fetchChannels(8);
    expect(channels, hasLength(2));
    expect(channels[0].name, 'Public');
    expect(channels[1].isEmpty, isTrue);
  });

  test('messages waiting triggers a sync that drains the queue', () async {
    final queued = [
      channelMessageFrame('Ridge: hello'),
      channelMessageFrame('Ridge: again'),
    ];
    link.onSend = (frame) => frame[0] == CommandCode.syncNextMessage
        ? [
            queued.isEmpty ? [ResponseCode.noMoreMessages] : queued.removeAt(0),
          ]
        : [];
    final received = <ReplyFrame>[];
    session.messages.listen(received.add);
    final pushes = <PushFrame>[];
    session.pushes.listen(pushes.add);

    link.emit([PushCode.messagesWaiting]);
    await pumpEventQueue();

    expect(pushes.single, isA<MessagesWaiting>());
    expect(received.cast<ChannelMessage>().map((m) => m.senderAndBody.body), [
      'hello',
      'again',
    ]);
    expect(link.sentCodes, List.filled(3, CommandCode.syncNextMessage));
  });

  test(
    'a message that lands while a sync is ending is still fetched',
    () async {
      final queued = [channelMessageFrame('Ridge: first')];
      var emptyReplies = 0;
      link.onSend = (frame) {
        if (frame[0] != CommandCode.syncNextMessage) return [];
        if (queued.isNotEmpty) return [queued.removeAt(0)];
        // The radio hears a new message and pushes "messages waiting" just
        // as it answers this request with "no more", from its old count.
        if (emptyReplies++ == 0) {
          queued.add(channelMessageFrame('Ridge: second'));
          return [
            [PushCode.messagesWaiting],
            [ResponseCode.noMoreMessages],
          ];
        }
        return [
          [ResponseCode.noMoreMessages],
        ];
      };
      final received = <ReplyFrame>[];
      session.messages.listen(received.add);

      link.emit([PushCode.messagesWaiting]);
      await pumpEventQueue();

      expect(received.cast<ChannelMessage>().map((m) => m.senderAndBody.body), [
        'first',
        'second',
      ]);
    },
  );

  test('a sync that times out tries again instead of stalling', () {
    fakeAsync((async) {
      final link = FakeRadioLink();
      final session = RadioSession(link, timeout: const Duration(seconds: 5));
      final queued = [channelMessageFrame('Ridge: late')];
      var calls = 0;
      link.onSend = (frame) {
        if (frame[0] != CommandCode.syncNextMessage) return [];
        // The first request goes unanswered.
        if (calls++ == 0) return [];
        return [
          queued.isEmpty ? [ResponseCode.noMoreMessages] : queued.removeAt(0),
        ];
      };
      final received = <ReplyFrame>[];
      session.messages.listen(received.add);

      link.emit([PushCode.messagesWaiting]);
      async.elapse(const Duration(seconds: 10));

      expect(received.cast<ChannelMessage>().single.senderAndBody.body, 'late');
    });
  });

  test('pushes arriving mid-request do not disturb the reply', () async {
    link.onSend = (_) => [
      [PushCode.advert, ...testKey],
      okFrame(),
    ];
    final pushes = <PushFrame>[];
    session.pushes.listen(pushes.add);
    await session.run(const SendSelfAdvert());
    expect(pushes.single, isA<AdvertHeard>());
  });

  test('says when anything arrives, even what nobody asked for', () async {
    var received = 0;
    session.received.listen((_) => received++);
    link.emit([PushCode.advert, ...testKey]);
    link.emit(okFrame());
    link.emit([0x7E]);
    await pumpEventQueue();
    expect(received, 3);
  });

  test('a clock reading that comes too late answers nothing else', () {
    fakeAsync((async) {
      final link = FakeRadioLink();
      final session = RadioSession(link);
      session.request<CurrentTime>(const GetDeviceTime()).ignore();
      var done = false;
      session.run(const SendSelfAdvert()).then((_) => done = true);
      async.elapse(const Duration(seconds: 6));
      link.emit([ResponseCode.currentTime, ...u32(42)]);
      async.flushMicrotasks();
      expect(done, isFalse);
      link.emit(okFrame());
      async.flushMicrotasks();
      expect(done, isTrue);
      session.close();
    });
  });

  test('unknown frames and stray replies go to unhandled', () async {
    final unhandled = <RadioFrame>[];
    session.unhandled.listen(unhandled.add);
    link.emit([0x7E]);
    link.emit(okFrame());
    await pumpEventQueue();
    expect(unhandled[0], isA<UnknownFrame>());
    expect(unhandled[1], isA<OkReply>());
  });

  test(
    'a dropped link fails the request in flight and everything queued',
    () async {
      final first = session.run(const SendSelfAdvert());
      final second = session.run(const SendSelfAdvert());
      await pumpEventQueue();
      link.drop();
      await expectLater(first, throwsA(isA<RadioDisconnected>()));
      await expectLater(second, throwsA(isA<RadioDisconnected>()));
      expect(session.isClosed, isTrue);
      await expectLater(
        session.run(const SendSelfAdvert()),
        throwsA(isA<RadioDisconnected>()),
      );
    },
  );

  test('an oversized command fails without blocking the queue', () async {
    link.onSend = (_) => [okFrame()];
    expect(
      () => session.run(
        SendChannelText(channel: 0, text: 'x' * 300, timestamp: 0),
      ),
      throwsArgumentError,
    );
    await session.run(const SendSelfAdvert());
  });

  test('send-only commands expect no reply', () async {
    await session.sendOnly(const Reboot());
    expect(link.sentCodes, [CommandCode.reboot]);
  });

  group('an answer that never comes while connecting', () {
    /// Reads the channels of a radio that answers as [answer] says; null for
    /// not at all.
    void read(
      List<List<int>>? Function(List<int> frame, int asked) answer,
      void Function(
        List<ChannelInfo>? channels,
        List<int> missed,
        Object? error,
        FakeRadioLink link,
      )
      check, {
      int count = 4,
    }) => fakeAsync((async) {
      final link = FakeRadioLink();
      final asked = <String, int>{};
      link.onSend = (frame) => frame[0] == CommandCode.deviceQuery
          ? answer(frame, 0) ?? [deviceInfoFrame()]
          : answer(
                  frame,
                  asked.update('$frame', (n) => n + 1, ifAbsent: () => 1),
                ) ??
                [];
      final session = RadioSession(link, timeout: const Duration(seconds: 5));
      final missed = <int>[];
      List<ChannelInfo>? channels;
      Object? error;
      session
          .fetchChannels(count, onMissed: missed.add)
          .then<void>((c) => channels = c, onError: (Object e) => error = e);
      async.elapse(const Duration(minutes: 3));
      check(channels, missed, error, link);
      session.close();
      async.flushMicrotasks();
    });

    test('is asked for again, and then all is as usual', () {
      read(
        (f, asked) => f[0] == CommandCode.deviceQuery
            ? null
            : f[1] == 1 && asked < 3
            ? null
            : [channelInfoFrame(f[1], 'c${f[1]}')],
        (channels, missed, error, link) {
          expect(error, isNull);
          expect(missed, isEmpty);
          expect(channels!.map((c) => c.name), ['c0', 'c1', 'c2', 'c3']);
        },
      );
    });

    test('leaves a hole for a slot, not an empty one', () {
      read(
        (f, _) => f[0] == CommandCode.deviceQuery || f[1] == 1
            ? null
            : [channelInfoFrame(f[1], 'c${f[1]}')],
        (channels, missed, error, link) {
          expect(error, isNull);
          expect(missed, [1]);
          expect(channels!.map((c) => c.index), [0, 2, 3]);
          expect(
            link.sent.where((f) => f[0] == CommandCode.getChannel && f[1] == 1),
            hasLength(3),
          );
        },
      );
    });

    test('ends it when the radio answers nothing at all', () {
      read(
        (f, _) => f[0] == CommandCode.deviceQuery
            ? []
            : f[1] > 0
            ? null
            : [channelInfoFrame(0, 'c0')],
        (channels, missed, error, link) {
          expect(error, isA<RadioTimeout>());
          expect(missed, isEmpty);
        },
      );
    });

    test('and then comes late, is not taken for the next one', () {
      read(
        (f, asked) => f[0] == CommandCode.deviceQuery
            ? null
            : f[1] == 1
            ? null
            // The answer about slot 1 comes just before the one about 2.
            : [
                if (f[1] == 2) channelInfoFrame(1, 'late'),
                channelInfoFrame(f[1], 'c${f[1]}'),
              ],
        (channels, missed, error, link) {
          expect(missed, [1]);
          expect(channels!.map((c) => c.name), ['c0', 'c2', 'c3']);
        },
      );
    });

    test('a step that can be missed is, and the clock is one', () {
      fakeAsync((async) {
        final link = FakeRadioLink();
        link.onSend = (frame) => switch (frame[0]) {
          CommandCode.appStart => [selfInfoFrame()],
          CommandCode.deviceQuery => [deviceInfoFrame()],
          _ => [],
        };
        final session = RadioSession(link, timeout: const Duration(seconds: 5));
        Object? started;
        session
            .start(now: DateTime.utc(2027))
            .then<void>((s) => started = s, onError: (Object e) => started = e);
        async.elapse(const Duration(seconds: 20));
        expect(started, isNot(isA<Exception>()));
        expect(started, isNotNull);
        expect(
          link.sentCodes.where((c) => c == CommandCode.setDeviceTime),
          hasLength(3),
        );
        session.close();
        async.flushMicrotasks();
      });
    });
  });

  test('a message that comes after its request ended is not lost', () {
    fakeAsync((async) {
      final link = FakeRadioLink();
      final session = RadioSession(link, timeout: const Duration(seconds: 5));
      final got = <ReplyFrame>[];
      session.messages.listen(got.add);
      session.syncMessages().then<void>((_) {}, onError: (Object _) {});
      async.elapse(const Duration(seconds: 6));
      link.emit(channelMessageFrame('Ridge: late'));
      async.flushMicrotasks();
      expect(got, hasLength(1));
      session.close();
      async.flushMicrotasks();
    });
  });

  group('a contact list asked for after one that stalled', () {
    final old = [
      [ResponseCode.contactsStart, ...u32(4)],
      for (var i = 1; i <= 4; i++)
        contactFrame('N$i', keyByte: i, lastModified: i),
      [ResponseCode.endOfContacts, ...u32(4)],
    ];
    final fresh = [
      [ResponseCode.contactsStart, ...u32(5)],
      for (var i = 1; i <= 5; i++)
        contactFrame('N$i', keyByte: i, lastModified: i),
      [ResponseCode.endOfContacts, ...u32(5)],
    ];

    /// Has the radio stall after [sent] frames of the first list. [then] says
    /// what follows the question for the next one.
    void stall(
      int sent,
      void Function(FakeAsync async, FakeRadioLink link) then,
      void Function(ContactList? list, Object? error, FakeRadioLink link) check,
    ) => fakeAsync((async) {
      final link = FakeRadioLink();
      final session = RadioSession(link, timeout: const Duration(seconds: 5));
      Object? first;
      session.fetchContacts().then<void>(
        (_) {},
        onError: (Object e) => first = e,
      );
      async.flushMicrotasks();
      old.take(sent).forEach(link.emit);
      async.elapse(const Duration(seconds: 6));
      expect(first, isA<RadioTimeout>());
      ContactList? list;
      Object? error;
      session.fetchContacts().then<void>(
        (l) => list = l,
        onError: (Object e) => error = e,
      );
      async.flushMicrotasks();
      then(async, link);
      async.flushMicrotasks();
      check(list, error, link);
      session.close();
      async.flushMicrotasks();
    });

    for (var sent = 0; sent <= old.length; sent++) {
      test('leaves out the rest of that one, after $sent frames', () {
        stall(
          sent,
          (async, link) {
            old.skip(sent).forEach(link.emit);
            fresh.forEach(link.emit);
          },
          (list, error, _) {
            expect(error, isNull);
            // All of a list that hadn't begun yet is an answer too.
            expect(list!.contacts, hasLength(sent == 0 ? 4 : 5));
            expect(list.contacts.length, list.total);
            expect(list.cut, isFalse);
          },
        );
      });

      test('is asked for again when the radio was busy, $sent frames in', () {
        stall(
          sent,
          (async, link) {
            link.emit(errorFrame(RadioErrorCode.badState));
            async.flushMicrotasks();
            expect(link.sent, hasLength(2));
            for (final frame in old.skip(sent)) {
              async.elapse(const Duration(seconds: 4));
              link.emit(frame);
            }
            async.elapse(const Duration(seconds: 6));
            expect(link.sent, hasLength(3));
            fresh.forEach(link.emit);
          },
          (list, error, _) {
            expect(error, isNull);
            expect(list!.contacts, hasLength(5));
            expect(list.total, 5);
          },
        );
      });
    }

    test('is given up on when the radio stays busy', () {
      stall(
        2,
        (async, link) {
          for (var i = 0; i < 5; i++) {
            link.emit(errorFrame(RadioErrorCode.badState));
            async.elapse(const Duration(seconds: 6));
          }
        },
        (list, error, link) {
          expect(list, isNull);
          expect(error, isA<RadioRejected>());
          expect(link.sent, hasLength(4));
        },
      );
    });

    test('starts over when the radio does', () {
      stall(
        2,
        (async, link) {
          fresh.take(3).forEach(link.emit);
          old.forEach(link.emit);
        },
        (list, error, _) {
          expect(list!.contacts, hasLength(4));
          expect(list.total, 4);
        },
      );
    });

    test('says when the newest one did not arrive', () {
      stall(
        2,
        (async, link) {
          for (final frame in [...fresh]..removeAt(5)) {
            link.emit(frame);
          }
        },
        (list, error, _) {
          expect(list!.contacts, hasLength(4));
          expect(list.total, 5);
          expect(list.cut, isTrue);
        },
      );
    });

    test('and its rest answers nothing else either', () {
      fakeAsync((async) {
        final link = FakeRadioLink();
        final session = RadioSession(link, timeout: const Duration(seconds: 5));
        session.fetchContacts().then<void>((_) {}, onError: (Object _) {});
        async.flushMicrotasks();
        old.take(2).forEach(link.emit);
        async.elapse(const Duration(seconds: 6));
        Object? ended;
        session
            .run(const SendSelfAdvert())
            .then<void>((_) => ended = true, onError: (Object e) => ended = e);
        async.flushMicrotasks();
        old.skip(2).forEach(link.emit);
        async.flushMicrotasks();
        expect(ended, isNull);
        link.emit(okFrame());
        async.flushMicrotasks();
        expect(ended, isTrue);
        session.close();
        async.flushMicrotasks();
      });
    });
  });
}
