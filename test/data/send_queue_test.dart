import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/node_routes.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

final _now = DateTime.utc(2027);

PublicKey _who(int n) => PublicKey(List.filled(32, n));

class _Store extends MeshStore {
  _Store(super.db);

  /// Runs once, just after a message is marked as about to go out.
  Future<void> Function()? whenPending;

  @override
  Future<void> markPending(int id) async {
    await super.markPending(id);
    final then = whenPending;
    whenPending = null;
    await then?.call();
  }
}

/// A connected radio with ten contacts, on a clock the test moves. Every try
/// has a confirmation code of its own.
class _Rig {
  _Rig(this.async, {MeshDatabase? db}) : db = db ?? MeshDatabase.inMemory() {
    radio = ScriptedRadio(link);
    radio.contacts
      ..clear()
      ..addAll([
        for (var i = 1; i <= 10; i++)
          contactFrame('N$i', keyByte: i, lastModified: i),
      ]);
    final answer = link.onSend!;
    link.onSend = (frame) {
      if (frame[0] == CommandCode.sendTextMessage) {
        final code = 0x5000 + tries.length * 16;
        radio.ack = code - frame[2];
        tries.add((
          to: frame[7],
          text: utf8.decode(frame.sublist(13)),
          ack: code,
        ));
      }
      return answer(frame);
    };
    store = _Store(this.db);
    sync = MeshSync(RadioSession(link), store);
    sync.errors.listen(errors.add);
    settle(sync.start(now: _now).then((r) => key = r.key));
  }

  final FakeAsync async;
  final MeshDatabase db;
  final link = FakeRadioLink();
  late final ScriptedRadio radio;
  late final _Store store;
  late final MeshSync sync;
  late final String key;
  final tries = <({int to, String text, int ack})>[];
  final errors = <Object>[];

  List<String> get texts => [for (final t in tries) t.text];

  T settle<T>(Future<T> work) {
    T? result;
    Object? error;
    var done = false;
    work.then<void>(
      (v) {
        result = v;
        done = true;
      },
      onError: (Object e) {
        error = e;
        done = true;
      },
    );
    async.elapse(const Duration(milliseconds: 20));
    expect(done, isTrue, reason: 'still busy');
    if (error != null) throw error!;
    return result as T;
  }

  int send(int to, String text, {bool safety = false, bool wait = true}) =>
      settle(
        sync.sendDirect(
          _who(to),
          text,
          now: _now,
          safety: safety,
          waitIfGone: wait,
        ),
      );

  /// Confirms the last try of [text].
  void confirm(String text, {int ms = 900}) {
    final ack = tries.lastWhere((t) => t.text == text).ack;
    link.emit([PushCode.sendConfirmed, ...u32(ack), ...u32(ms)]);
    async.elapse(const Duration(milliseconds: 20));
  }

  MessageStatus status(int id) => settle(store.message(id))!.status;

  void wait(int seconds) => async.elapse(Duration(seconds: seconds));
}

void _run(void Function(_Rig rig) body) => fakeAsync((async) {
  final rig = _Rig(async);
  body(rig);
  rig.sync.stop();
  async.flushMicrotasks();
  rig.db.close();
  async.flushMicrotasks();
});

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('one to each contact', () {
    test('the next goes out once the one before it is confirmed', () {
      _run((rig) {
        final one = rig.send(1, 'one');
        final two = rig.send(1, 'two');
        final three = rig.send(1, 'three');
        expect(rig.texts, ['one']);
        expect(rig.sync.queued, {two, three});
        expect(rig.sync.retrying, {one});
        // Stored like one without a radio, so that it outlives the app.
        expect(rig.status(two), MessageStatus.waiting);
        rig.confirm('one');
        expect(rig.texts, ['one', 'two']);
        expect(rig.status(two), MessageStatus.sent);
        expect(rig.sync.queued, {three});
        rig.confirm('two');
        rig.confirm('three');
        expect(rig.texts, ['one', 'two', 'three']);
        for (final id in [one, two, three]) {
          expect(rig.status(id), MessageStatus.delivered);
        }
        expect(rig.sync.queued, isEmpty);
        expect(rig.errors, isEmpty);
      });
    });

    test('one that gets no answer makes room when it has failed', () {
      _run((rig) {
        final one = rig.send(1, 'one');
        rig.send(1, 'two');
        rig.wait(90);
        expect(rig.texts.toSet(), {'one'});
        rig.wait(10);
        expect(rig.status(one), MessageStatus.failed);
        expect(rig.texts.last, 'two');
      });
    });

    test('stopping one lets the next go', () {
      _run((rig) {
        final one = rig.send(1, 'one');
        rig.send(1, 'two');
        rig.settle(rig.sync.stopTrying(one));
        expect(rig.texts, ['one', 'two']);
      });
    });

    test('a refused one makes room, and says so', () {
      _run((rig) {
        final one = rig.send(1, 'one');
        final two = rig.send(1, 'two');
        final three = rig.send(1, 'three');
        rig.radio.refuseText = true;
        rig.confirm('one');
        expect(rig.status(one), MessageStatus.delivered);
        expect(rig.status(two), MessageStatus.failed);
        expect(rig.status(three), MessageStatus.failed);
        expect(rig.sync.queued, isEmpty);
        expect(rig.sync.retrying, isEmpty);
        rig.radio.refuseText = false;
        rig.send(1, 'four');
        expect(rig.texts.last, 'four');
      });
    });

    test('a deleted one is never sent, and holds nobody up', () {
      _run((rig) {
        rig.send(1, 'one');
        final two = rig.send(1, 'two');
        rig.send(1, 'three');
        rig.settle(rig.store.deleteMessages([two]));
        rig.confirm('one');
        expect(rig.texts, ['one', 'three']);
      });
    });

    test('a waiting one can be stopped before it was ever sent', () {
      _run((rig) {
        rig.send(1, 'one');
        final two = rig.send(1, 'two');
        final three = rig.send(1, 'three', wait: false);
        rig.settle(rig.sync.stopTrying(two));
        rig.settle(rig.sync.stopTrying(three));
        expect(rig.sync.queued, isEmpty);
        expect(rig.status(two), MessageStatus.held);
        expect(rig.status(three), MessageStatus.held);
        rig.confirm('one');
        rig.wait(200);
        expect(rig.texts, ['one']);
      });
    });

    test('one stopped while it is being taken up stays stopped', () {
      _run((rig) {
        final one = rig.send(1, 'one');
        rig.settle(rig.sync.stopTrying(one));
        final tries = rig.tries.length;
        rig.store.whenPending = () => rig.sync.stopTrying(one);
        rig.settle(rig.sync.resend(one));
        rig.wait(200);
        expect(rig.sync.retrying, isEmpty);
        expect(rig.status(one), MessageStatus.failed);
        expect(rig.tries.length, tries);
      });
    });

    test('sending the same one twice sends it once', () {
      _run((rig) {
        rig.send(1, 'one');
        final two = rig.send(1, 'two');
        rig.settle(rig.sync.sendStored(two));
        rig.settle(rig.sync.sendStored(two));
        rig.confirm('one');
        rig.confirm('two');
        rig.wait(200);
        expect(rig.texts, ['one', 'two']);
      });
    });
  });

  test('no more than six are on their way at once, oldest first', () {
    _run((rig) {
      for (var i = 1; i <= 9; i++) {
        rig.send(i, 'to $i');
      }
      expect(rig.texts, [for (var i = 1; i <= 6; i++) 'to $i']);
      expect(rig.sync.retrying, hasLength(MeshSync.mostOnTheWay));
      expect(rig.sync.queued, hasLength(3));
      rig.confirm('to 4');
      expect(rig.texts.last, 'to 7');
      rig.confirm('to 1');
      rig.confirm('to 2');
      expect(rig.texts.sublist(6), ['to 7', 'to 8', 'to 9']);
    });
  });

  group('a call for help', () {
    test('never waits behind another to the same contact', () {
      _run((rig) {
        rig.send(1, 'one');
        rig.send(1, 'two');
        rig.send(1, 'SOS');
        expect(rig.texts, ['one', 'SOS']);
      });
    });

    test('never waits for a free place', () {
      _run((rig) {
        for (var i = 1; i <= 8; i++) {
          rig.send(i, 'to $i');
        }
        rig.send(9, 'SOS');
        rig.send(10, 'Are you OK?', safety: true);
        rig.send(8, 'I am OK', safety: true);
        expect(rig.texts.sublist(6), ['SOS', 'Are you OK?', 'I am OK']);
      });
    });

    test('nor does the answer HELP when asked', () {
      _run((rig) {
        rig.settle(
          rig.store.saveIncoming(
            rig.key,
            ContactMessage(
              senderPrefix: _who(1).bytes.sublist(0, 6),
              pathLength: 0,
              type: TextType.plain,
              timestamp: 100,
              text: 'Are you OK? Reply OK or HELP.',
            ),
          ),
        );
        rig.send(1, 'one');
        rig.send(1, 'HELP');
        expect(rig.texts, ['one', 'HELP']);
      });
    });

    test('is tried again without a pause or a longer wait', () {
      _run((rig) {
        rig.send(1, 'SOS');
        rig.wait(7);
        expect(rig.texts, ['SOS', 'SOS']);
        rig.wait(7);
        expect(rig.texts, ['SOS', 'SOS', 'SOS']);
      });
    });

    test('hands none of its rights to those that waited behind it', () {
      _run((rig) {
        final sos = rig.send(1, 'SOS');
        rig.send(1, 'later');
        expect(rig.texts, ['SOS']);
        rig.settle(
          RadioSession.urgently(
            () => RadioSession.whileAway(() => rig.sync.stopTrying(sos)),
          ),
        );
        expect(rig.texts, ['SOS', 'later']);
        // Only a call for help may still go out during a scan.
        rig.sync.session.away = AwayReason.scanning;
        rig.wait(30);
        expect(rig.texts, ['SOS', 'later']);
      });
    });
  });

  group('when the radio or the app goes', () {
    test('what waits for its turn goes on waiting for the radio', () async {
      // On the real clock, as closing takes a turn outside the made up one.
      final db = MeshDatabase.inMemory();
      final store = MeshStore(db);
      final link = FakeRadioLink();
      ScriptedRadio(link);
      final sync = MeshSync(RadioSession(link), store);
      await sync.start(now: _now);
      await sync.sendDirect(_who(1), 'one', now: _now);
      final two = await sync.sendDirect(
        _who(1),
        'two',
        now: _now,
        waitIfGone: true,
      );
      final bot = await sync.sendDirect(_who(1), 'from a rule', now: _now);
      expect(sync.queued, {two, bot});
      expect((await store.message(bot))!.status, MessageStatus.pending);
      await sync.stop();
      expect((await store.message(two))!.status, MessageStatus.waiting);
      expect((await store.message(bot))!.status, MessageStatus.failed);
      await db.close();
    });

    test('a screen out of sight does not hold up disconnecting', () async {
      final db = MeshDatabase.inMemory();
      final link = FakeRadioLink();
      ScriptedRadio(link);
      final sync = MeshSync(RadioSession(link), MeshStore(db));
      await sync.start(now: _now);
      for (final changes in [
        sync.queuedChanges,
        sync.retryingChanges,
        sync.unreadSlotChanges,
      ]) {
        changes.listen((_) {}).pause();
      }
      await sync.stop().timeout(const Duration(seconds: 5));
      await db.close();
    });

    test('an app that is killed loses nothing', () {
      fakeAsync((async) {
        final rig = _Rig(async);
        rig.send(1, 'one');
        final two = rig.send(1, 'two');
        final bot = rig.send(1, 'from a rule', wait: false);
        // Nothing of the old one runs any more; the store is all there is.
        final next = _Rig(async, db: rig.db);
        expect(next.status(two), MessageStatus.waiting);
        expect(next.status(bot), MessageStatus.failed);
        next.settle(next.sync.sendStored(two));
        expect(next.texts, ['two']);
        for (final r in [rig, next]) {
          r.sync.stop();
          async.flushMicrotasks();
        }
        rig.db.close();
        async.flushMicrotasks();
      });
    });

    test('a scan leaves it waiting in the store', () {
      _run((rig) {
        rig.send(1, 'one');
        final two = rig.send(1, 'two');
        final bot = rig.send(1, 'from a rule', wait: false);
        rig.sync.session.away = AwayReason.scanning;
        rig.async.flushMicrotasks();
        expect(rig.status(two), MessageStatus.waiting);
        expect(rig.sync.queued, {bot});
        rig.confirm('one');
        expect(rig.texts, ['one']);
        rig.sync.session.away = null;
        rig.wait(1);
        expect(rig.texts, ['one', 'from a rule']);
      });
    });
  });

  group('those from the time without a radio', () {
    const gap = Duration(seconds: 3);

    int stored(_Rig rig, int to, String text) => rig.settle(
      rig.store.saveWaiting(
        rig.key,
        thread: Threads.direct(_who(to).hex),
        body: text,
      ),
    );

    test('go out one by one, and one that is silent holds up no other', () {
      _run((rig) {
        final ids = [
          stored(rig, 1, 'a'),
          stored(rig, 1, 'b'),
          stored(rig, 2, 'c'),
          stored(rig, 3, 'd'),
        ];
        for (final id in ids) {
          rig.settle(rig.sync.sendStored(id, gap: gap));
        }
        expect(rig.texts, ['a']);
        rig.wait(3);
        expect(rig.texts, ['a', 'c']);
        rig.wait(3);
        expect(rig.texts.toSet(), {'a', 'c', 'd'});
        rig.confirm('a');
        rig.wait(3);
        expect(rig.texts, contains('b'));
      });
    });

    test('one typed meanwhile does not wait for the pause', () {
      _run((rig) {
        final a = stored(rig, 1, 'a');
        final b = stored(rig, 2, 'b');
        rig.settle(rig.sync.sendStored(a, gap: gap));
        rig.settle(rig.sync.sendStored(b, gap: gap));
        rig.send(3, 'typed');
        expect(rig.texts, ['a', 'typed']);
      });
    });

    test('can be let go again, and then still wait', () {
      _run((rig) {
        final a = stored(rig, 1, 'a');
        final b = stored(rig, 2, 'b');
        rig.settle(rig.sync.sendStored(a, gap: gap));
        rig.settle(rig.sync.sendStored(b, gap: gap));
        rig.sync.letGoOfStored();
        rig.wait(10);
        expect(rig.texts.toSet(), {'a'});
        expect(rig.status(b), MessageStatus.waiting);
      });
    });
  });

  group('the wait for an answer', () {
    test('grows once answers are known to take long', () {
      _run((rig) {
        rig.radio.routed = false;
        // The radio asks for 5 s, and 2 s are added for slow repeaters.
        for (var i = 0; i < 5; i++) {
          rig.send(1, 'm$i');
          rig.confirm('m$i', ms: 6000);
        }
        rig.send(1, 'slow');
        rig.wait(8); // 9 s now: half as long again as usual
        expect(rig.texts.where((t) => t == 'slow'), hasLength(1));
        rig.wait(3);
        expect(rig.texts.where((t) => t == 'slow'), hasLength(2));
        // It is known for the next connection too.
        expect(
          rig.settle(rig.store.setting(AnswerTimes.setting(rig.key))),
          contains('6000'),
        );
        // A call for help doesn't wait longer for it.
        rig.send(1, 'SOS');
        rig.wait(7);
        expect(rig.texts.where((t) => t == 'SOS'), hasLength(2));
      });
    });
  });

  group('forgetting all routes', () {
    test('leaves those you keep, unless they are to go too', () {
      _run((rig) {
        for (final n in [1, 2]) {
          rig.settle(rig.sync.setRoute(_who(n), [7], hashBytes: 1));
        }
        rig.settle(
          setNodeRoute(
            rig.store,
            rig.key,
            _who(2).hex,
            const NodeRoute.keep([7], hashBytes: 1),
          ),
        );
        final all = rig.settle(rig.store.contacts(rig.key));
        final routed = all.where((c) => c.outPathLength != pathUnknown).length;
        final before = rig.radio.pathResets;
        expect(rig.settle(rig.sync.forgetAllRoutes()), routed - 1);
        expect(rig.radio.pathResets - before, routed - 1);
        expect(
          rig.settle(nodeRoute(rig.store, rig.key, _who(2).hex)).mode,
          RouteMode.keep,
        );
        rig.settle(rig.sync.forgetAllRoutes(keptToo: true));
        expect(
          rig.settle(nodeRoute(rig.store, rig.key, _who(2).hex)).mode,
          RouteMode.automatic,
        );
      });
    });
  });

  group('stopped while the radio goes', () {
    test('stays stopped, and does not go out after all', () {
      _run((rig) {
        // The radio takes the message and is gone before it answers.
        rig.link.onSend = (frame) => [];
        int? id;
        Object? ended;
        rig.sync
            .sendDirect(_who(1), 'never mind', now: _now, waitIfGone: true)
            .then<void>((v) => id = v, onError: (Object e) => ended = e);
        rig.async.flushMicrotasks();
        id = rig.sync.retrying.single;
        rig.settle(rig.sync.stopTrying(id!));
        expect(rig.status(id!), MessageStatus.failed);
        rig.link.drop();
        rig.wait(1);
        expect(ended, isNotNull);
        expect(rig.status(id!), MessageStatus.failed);
      });
    });

    /// Connects for real, as [MeshSync.stop] needs, and does [then].
    Future<void> real(
      Future<void> Function(_Store store, MeshSync sync, ScriptedRadio radio)
      then,
    ) async {
      final db = MeshDatabase.inMemory();
      final link = FakeRadioLink();
      final radio = ScriptedRadio(link);
      final store = _Store(db);
      final sync = MeshSync(RadioSession(link), store);
      await sync.start(now: _now);
      await then(store, sync, radio);
      await db.close();
    }

    test('one just taken from the store waits again', () async {
      await real((store, sync, radio) async {
        final id = await store.saveWaiting(
          sync.radio!.key,
          thread: Threads.direct(_who(1).hex),
          body: 'stored',
        );
        final sent = sync
            .sendStored(id)
            .then<Object?>((_) => null, onError: (Object e) => e);
        await sync.stop();
        expect(await sent, isA<RadioDisconnected>());
        expect((await store.message(id))!.status, MessageStatus.waiting);
        expect(radio.sentTexts, isEmpty);
      });
    });

    test('one sent again that moment waits too', () async {
      await real((store, sync, radio) async {
        final id = await sync.sendDirect(_who(1), 'one', now: _now);
        await sync.stopTrying(id);
        late Future<void> stopped;
        store.whenPending = () async => stopped = sync.stop();
        final sent = sync
            .resend(id)
            .then<Object?>((_) => null, onError: (Object e) => e);
        expect(await sent, isA<RadioDisconnected>());
        await stopped;
        expect((await store.message(id))!.status, MessageStatus.waiting);
        expect(radio.sentTexts, ['one']);
      });
    });
  });

  group('what nobody wrote', () {
    int auto(_Rig rig, String text, {Duration? usefulFor}) => rig.settle(
      rig.sync.sendDirect(
        _who(1),
        text,
        now: _now,
        automatic: true,
        usefulFor: usefulFor,
      ),
    );

    test('is taken back while it waits for its turn', () {
      _run((rig) {
        rig.send(1, 'one');
        final bot = auto(rig, 'from a bot');
        final mine = rig.send(1, 'mine');
        rig.settle(rig.sync.dropAutomatic());
        expect(rig.sync.queued, {mine});
        expect(rig.status(bot), MessageStatus.failed);
        rig.confirm('one');
        rig.wait(300);
        expect(rig.texts, isNot(contains('from a bot')));
        expect(rig.texts, contains('mine'));
      });
    });

    test('does not go out once it is no use any more', () {
      _run((rig) {
        rig.send(1, 'one');
        final bot = auto(
          rig,
          'from a bot',
          usefulFor: const Duration(seconds: 2),
        );
        rig.wait(3);
        expect(rig.status(bot), MessageStatus.failed);
        rig.confirm('one');
        rig.wait(300);
        expect(rig.texts, isNot(contains('from a bot')));
      });
    });

    test('goes out in time, and is then tried as usual', () {
      _run((rig) {
        rig.send(1, 'one');
        final bot = auto(
          rig,
          'from a bot',
          usefulFor: const Duration(seconds: 2),
        );
        rig.confirm('one');
        rig.wait(3);
        expect(rig.status(bot), MessageStatus.sent);
        rig.confirm('from a bot');
        expect(rig.status(bot), MessageStatus.delivered);
      });
    });
  });
}
