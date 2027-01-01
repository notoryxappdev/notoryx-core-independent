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
}
