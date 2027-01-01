import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/scripted_radio.dart';

/// A radio that leaves some questions unanswered.
({ScriptedRadio radio, MeshSync sync}) _radio(
  MeshStore store,
  bool Function(List<int> frame) silent,
) {
  final link = FakeRadioLink();
  final radio = ScriptedRadio(link);
  final answer = link.onSend!;
  link.onSend = (f) => silent(f) ? [] : answer(f);
  return (radio: radio, sync: MeshSync(RadioSession(link), store));
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final now = DateTime.utc(2027);

  void run(void Function(FakeAsync async, MeshStore store, String key) body) =>
      fakeAsync((async) {
        final db = MeshDatabase.inMemory();
        final store = MeshStore(db);
        final first = _radio(store, (_) => false);
        String? key;
        first.sync.start(now: now).then((r) => key = r.key);
        async.elapse(const Duration(seconds: 1));
        store
          ..saveWaiting(key!, thread: Threads.channel(1), body: 'kept')
          ..saveSetting(smazSetting(key!, Threads.channel(1)), '1');
        first.sync.stop();
        async.elapse(const Duration(seconds: 1));
        body(async, store, key!);
        db.close();
        async.flushMicrotasks();
      });

  T now_<T>(FakeAsync async, Future<T> work) {
    late T result;
    work.then((v) => result = v);
    async.flushMicrotasks();
    return result;
  }

  test('a slot without an answer keeps its channel, chat and settings', () {
    run((async, store, key) {
      var silent = true;
      final next = _radio(
        store,
        (f) => silent && f[0] == CommandCode.getChannel && f[1] == 1,
      );
      Object? ended;
      next.sync
          .start(now: now)
          .then<void>((r) => ended = r, onError: (Object e) => ended = e);
      async.elapse(const Duration(seconds: 40));
      expect(ended, isA<ConnectedRadio>());
      expect(next.sync.unreadSlots, {1});
      expect(now_(async, store.channels(key)).map((c) => c.name), [
        'Public',
        '#trail',
      ]);
      final kept = now_(async, store.threadSnapshot(key, Threads.channel(1)));
      expect(kept.single.body, 'kept');
      expect(kept.single.status, MessageStatus.waiting);
      expect(
        now_(async, store.setting(smazSetting(key, Threads.channel(1)))),
        '1',
      );

      // It is asked for again, and what the radio says then counts.
      silent = false;
      next.radio.channels.remove(1);
      async.elapse(const Duration(minutes: 1));
      expect(next.sync.unreadSlots, isEmpty);
      next.sync.stop();
      async.flushMicrotasks();
    });
  });

  test('contacts and messages that do not come are fetched later', () {
    run((async, store, key) {
      var silent = true;
      final next = _radio(
        store,
        (f) =>
            silent &&
            (f[0] == CommandCode.getContacts ||
                f[0] == CommandCode.syncNextMessage),
      );
      Object? ended;
      next.sync
          .start(now: now)
          .then<void>((r) => ended = r, onError: (Object e) => ended = e);
      async.elapse(const Duration(seconds: 31));
      silent = false;
      async.elapse(const Duration(minutes: 1));
      expect(ended, isA<ConnectedRadio>());
      expect(next.radio.getContactsSince, isNotEmpty);
      next.sync.stop();
      async.flushMicrotasks();
    });
  });

  test('a radio that answers nothing ends it as before', () {
    run((async, store, key) {
      final next = _radio(
        store,
        (f) =>
            f[0] != CommandCode.appStart && f[0] != CommandCode.setDeviceTime,
      );
      Object? ended;
      next.sync
          .start(now: now)
          .then<void>((r) => ended = r, onError: (Object e) => ended = e);
      async.elapse(const Duration(minutes: 2));
      expect(ended, isA<RadioTimeout>());
      next.sync.stop();
      async.flushMicrotasks();
    });
  });

  group('while the radio is silent about a slot', () {
    /// The radio has other channels in 0 and 1 and maybe one in 2, which this
    /// phone never read; [quiet] stay silent until [speak] is called.
    void silent(
      Set<int> quiet,
      void Function(
        FakeAsync async,
        MeshStore store,
        String key,
        ({ScriptedRadio radio, MeshSync sync}) next,
        void Function() speak,
      )
      body, {
      void Function(ScriptedRadio radio)? prepare,
    }) => run((async, store, key) {
      var hush = true;
      final next = _radio(
        store,
        (f) => hush && f[0] == CommandCode.getChannel && quiet.contains(f[1]),
      );
      prepare?.call(next.radio);
      next.sync.start(now: now).then<void>((_) {}, onError: (Object _) {});
      async.elapse(const Duration(seconds: 50));
      expect(next.sync.unreadSlots, quiet);
      body(async, store, key, next, () => hush = false);
      next.sync.stop();
      async.flushMicrotasks();
    });

    Object? ended(FakeAsync async, Future<Object?> work, {int seconds = 29}) {
      Object? result;
      work.then<void>((v) => result = v, onError: (Object e) => result = e);
      async.elapse(Duration(seconds: seconds));
      return result;
    }

    final fresh = List.filled(16, 0x55);
    void hidden(ScriptedRadio radio) => radio.channels[2] = ('#hidden', fresh);
    void other(ScriptedRadio radio) =>
        radio.channels[1] = ('#other', List.filled(16, 0x66));

    test('a new channel does not overwrite what is in it', () {
      silent({2}, (async, store, key, next, speak) {
        final result = ended(
          async,
          next.sync.addChannel('#new', [...List.filled(16, 0x77)]),
        );
        expect(result, isA<RadioSlotUnread>());
        expect(next.radio.channels[2], ('#hidden', fresh));
        // Once it answers, there is no room, and that is said.
        speak();
        expect(
          ended(async, next.sync.addChannel('#new', List.filled(16, 0x77))),
          isA<ChannelsFull>(),
        );
        expect(next.radio.channels[2], ('#hidden', fresh));
      }, prepare: hidden);
    });

    test('a channel that turns out to be in it is not added again', () {
      silent({2}, (async, store, key, next, speak) {
        speak();
        expect(ended(async, next.sync.addChannel('#hidden', fresh)), 2);
        expect(now_(async, store.channels(key)), hasLength(3));
      }, prepare: hidden);
    });

    test('a slot that is known to be free is taken instead', () {
      silent({1}, (async, store, key, next, speak) {
        expect(ended(async, next.sync.addChannel('#new', fresh)), 2);
        expect(next.radio.channels[1]!.$1, '#trail');
      });
    });

    test('the saved channel of a silent slot is not put in another', () {
      silent({1}, (async, store, key, next, speak) {
        expect(
          ended(async, next.sync.addChannel('#trail', List.filled(16, 0x11))),
          1,
        );
        expect(next.radio.channels, hasLength(2));
      });
    });

    test('a post waits in the chat, and one that cannot fails', () {
      silent({1}, (async, store, key, next, speak) {
        final id = ended(
          async,
          next.sync.sendChannel(1, 'hello', waitIfGone: true),
        );
        expect(id, isA<int>());
        expect(
          now_(async, store.message(id! as int))!.status,
          MessageStatus.waiting,
        );
        expect(
          ended(async, next.sync.sendChannel(1, 'from a bot')),
          isA<RadioSlotUnread>(),
        );
        expect(
          ended(async, next.sync.sendStored(id as int)),
          isA<RadioSlotUnread>(),
        );
        expect(
          ended(async, next.sync.postPing(1, 'ping')),
          isA<RadioSlotUnread>(),
        );
        expect(next.radio.sentTexts, isEmpty);
        // The others aren't held up.
        expect(ended(async, next.sync.sendChannel(0, 'all')), isA<int>());
        speak();
        async.elapse(const Duration(minutes: 1));
        expect(now_(async, store.message(id))!.status, MessageStatus.waiting);
        ended(async, next.sync.sendStored(id));
        expect(next.radio.sentTexts, ['all', 'hello']);
      });
    });

    test('a post never reaches the channel that took the place', () {
      silent({1}, (async, store, key, next, speak) {
        speak();
        final ends = <Object>[];
        for (final (text, wait) in [('hello', true), ('from a bot', false)]) {
          next.sync
              .sendChannel(1, text, waitIfGone: wait)
              .then<void>(ends.add, onError: ends.add);
        }
        async.elapse(const Duration(seconds: 1));
        expect(ends, everyElement(isA<RadioChannelMoved>()));
        expect(ends, hasLength(2));
        expect(next.radio.sentTexts, isEmpty);
        final chat = now_(async, store.threadSnapshot(key, Threads.channel(1)));
        expect(chat.map((m) => m.status).toSet(), {MessageStatus.held});
      }, prepare: other);
    });

    test('nor when all channels are read again', () {
      silent({1}, (async, store, key, next, speak) {
        speak();
        // The moment the slot counts as read is when something may go there.
        final held = <MessageStatus>[];
        final id = now_(
          async,
          store.saveWaiting(key, thread: Threads.channel(1), body: 'later'),
        );
        next.sync.unreadSlotChanges.listen((unread) {
          if (unread.isNotEmpty) return;
          store.message(id).then((m) => held.add(m!.status));
        });
        ended(async, next.sync.readAllChannels());
        expect(held, [MessageStatus.held]);
      }, prepare: other);
    });

    test('a call for help goes at once', () {
      silent({1}, (async, store, key, next, speak) {
        expect(
          ended(async, next.sync.sendChannel(1, 'SOS at the hut'), seconds: 1),
          isA<int>(),
        );
        expect(
          ended(
            async,
            next.sync.sendChannel(1, 'Lukas needs a hand', safety: true),
            seconds: 1,
          ),
          isA<int>(),
        );
        expect(next.radio.sentTexts, ['SOS at the hut', 'Lukas needs a hand']);
      });
    });

    test('but not to a slot known to have another channel', () {
      silent({1}, (async, store, key, next, speak) {
        speak();
        async.elapse(const Duration(minutes: 1));
        expect(next.sync.unreadSlots, isEmpty);
        expect(
          ended(async, next.sync.sendChannel(1, 'SOS', safety: true)),
          isA<RadioChannelMoved>(),
        );
        expect(next.radio.sentTexts, isEmpty);
        // Put back somewhere else, the channel is found there.
        expect(
          ended(async, next.sync.addChannel('#trail', List.filled(16, 0x11))),
          2,
        );
        final id = ended(async, next.sync.sendChannel(1, 'SOS', safety: true));
        expect(
          now_(async, store.message(id! as int))!.thread,
          Threads.channel(2),
        );
        // What someone types into the chat of the new channel is for it.
        ended(async, next.sync.sendChannel(1, 'SOS here'));
        expect(next.radio.sentTexts, ['SOS', 'SOS here']);
      }, prepare: other);
    });
  });
}
