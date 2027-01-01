import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/outbox.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/region_tag.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/scripted_radio.dart';

class _Fixed extends ConnectionController {
  _Fixed(this._state);

  final RadioConnectionState _state;

  @override
  RadioConnectionState build() => _state;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late MeshStore store;
  late String key;
  final alice = Threads.direct('01' * 32);
  var now = DateTime.utc(2026, 12, 30, 9);

  /// Lets the sender run for a radio that is connected.
  Future<void> show(ConnectedRadio connected, MeshSync sync) async {
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        safetyClockProvider.overrideWithValue(() => now),
        outboxGapProvider.overrideWithValue(Duration.zero),
        connectionProvider.overrideWith(
          () => _Fixed(
            Connected(
              radio: connected,
              sync: sync,
              target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(outboxSenderProvider, (_, _) {});
    await pumpEventQueue(times: 200);
  }

  /// Connects the scripted radio, and lets the sender run.
  Future<(ScriptedRadio, MeshSync, FakeRadioLink)> connect({
    void Function(ScriptedRadio)? prepare,
    bool send = true,
  }) async {
    final link = FakeRadioLink();
    final radio = ScriptedRadio(link);
    prepare?.call(radio);
    final sync = MeshSync(RadioSession(link), store);
    final connected = await sync.start(now: now);
    key = connected.key;
    addTearDown(sync.stop);
    if (send) await show(connected, sync);
    return (radio, sync, link);
  }

  Future<Message> state(int id) async => (await store.message(id))!;

  setUp(() async {
    now = DateTime.utc(2026, 12, 30, 9);
    db = MeshDatabase.inMemory();
    store = MeshStore(db, clock: () => now);
    await connect(send: false); // so the phone knows this radio
  });
  tearDown(() => db.close());

  Future<int> write(String text, {String? thread}) =>
      store.saveWaiting(key, thread: thread ?? Threads.channel(1), body: text);

  test('goes out oldest first once the radio is back', () async {
    final ids = [
      await write('one'),
      await write('two', thread: alice),
      await write('three'),
    ];
    now = now.add(const Duration(hours: 1));
    final (radio, _, _) = await connect();
    expect(radio.sentTexts, ['one', 'two', 'three']);
    for (final id in ids) {
      final m = await state(id);
      expect(m.status, MessageStatus.sent);
      expect(m.sentAt, now.millisecondsSinceEpoch ~/ 1000);
    }
  });

  test('a call for help goes before all others', () async {
    await write('one');
    await write('two', thread: alice);
    await write('SOS I am hurt');
    final (radio, _, _) = await connect();
    expect(radio.sentTexts.first, 'SOS I am hurt');
    expect(radio.sentTexts.toSet(), {'one', 'two', 'SOS I am hurt'});
  });

  test('one to somebody at a time, which holds up no post', () async {
    final first = await write('one', thread: alice);
    final second = await write('two', thread: alice);
    await write('a post');
    final (radio, sync, _) = await connect();
    expect(radio.sentTexts, ['one', 'a post']);
    expect(sync.queued, {second});
    expect((await state(second)).status, MessageStatus.waiting);
    await sync.stopTrying(first);
    await pumpEventQueue(times: 200);
    expect(radio.sentTexts, ['one', 'a post', 'two']);
    expect(sync.queued, isEmpty);
  });

  test('one written just as the radio is back goes too', () async {
    final (radio, _, _) = await connect();
    await write('late');
    await pumpEventQueue(times: 200);
    expect(radio.sentTexts, ['late']);
  });

  test('uses your region for channel posts only', () async {
    await store.saveSetting(regionSendSetting, '#wnc');
    final post = await write('one');
    final direct = await write('two', thread: alice);
    await connect();
    expect((await state(post)).region, 'wnc');
    expect((await state(direct)).region, isNull);
  });

  test('holds what waited more than a day', () async {
    final old = await write('leaving now');
    now = now.add(const Duration(hours: 25));
    final fresh = await write('back tomorrow');
    final (radio, sync, _) = await connect();
    expect(radio.sentTexts, ['back tomorrow']);
    expect((await state(old)).status, MessageStatus.held);
    expect((await state(fresh)).status, MessageStatus.sent);

    // Still goes when the person says so, with today's time.
    await sendStoredMessage(sync, store, old);
    expect(radio.sentTexts.last, 'leaving now');
    expect((await state(old)).sentAt, now.millisecondsSinceEpoch ~/ 1000);
  });

  test('holds a message to someone the radio no longer has', () async {
    final id = await write('hi', thread: Threads.direct('09' * 32));
    final (radio, _, _) = await connect();
    expect(radio.sentTexts, isEmpty);
    expect((await state(id)).status, MessageStatus.held);
  });

  test('holds one that no longer fits, and says so when asked again', () async {
    final id = await write('x' * maxTextBytes);
    final (radio, sync, _) = await connect();
    expect((await state(id)).status, MessageStatus.held);
    await expectLater(sendStoredMessage(sync, store, id), throwsArgumentError);
    expect((await state(id)).status, MessageStatus.held);
    expect(radio.sentTexts, isEmpty);
  });

  test('never posts to a channel that took the place of another', () async {
    final moved = await write('for the trail group');
    final same = await write('for everyone', thread: Threads.channel(0));
    final (radio, _, _) = await connect(
      prepare: (r) => r.channels[1] = ('#market', List.filled(16, 0x22)),
    );
    expect(radio.sentTexts, ['for everyone']);
    expect((await state(moved)).status, MessageStatus.held);
    expect((await state(same)).status, MessageStatus.sent);
  });

  test('shows a refused one as failed and carries on', () async {
    final id = await write('one');
    final (radio, sync, _) = await connect(prepare: (r) => r.refuseText = true);
    expect(radio.sentTexts, isEmpty);
    expect((await state(id)).status, MessageStatus.failed);
    radio.refuseText = false;
    await sync.resend(id).catchError((Object _) {});
  });

  test('waits again when the link goes, and keeps its time', () async {
    final id = await write('one', thread: alice);
    final (radio, sync, _) = await connect();
    expect((await state(id)).status, MessageStatus.sent);
    final firstTime = (await state(id)).sentAt;
    await sync.stop(); // before anyone confirmed it
    expect((await state(id)).status, MessageStatus.waiting);

    now = now.add(const Duration(hours: 1));
    final (again, _, _) = await connect();
    expect(radio.sentTexts, ['one']);
    expect(again.sentTexts, ['one']);
    expect((await state(id)).sentAt, firstTime);
    expect(again.textAttempts.first, greaterThan(0));
  });

  test('an SOS never waits: it fails, so it can be sent again', () async {
    final (_, sync, _) = await connect(send: false);
    final id = await sync.sendDirect(
      PublicKey.fromHex('01' * 32),
      'SOS - I need help.',
      compress: false,
    );
    await sync.stop();
    expect((await state(id)).status, MessageStatus.failed);
  });

  test('a post waits until the radio has said what is in its slot', () async {
    final post = await write('hello');
    final other = await write('two', thread: Threads.channel(0));
    final link = FakeRadioLink();
    final radio = ScriptedRadio(link);
    var silent = true;
    final answer = link.onSend!;
    link.onSend = (f) =>
        silent && f[0] == CommandCode.getChannel && f[1] == 1 ? [] : answer(f);
    final sync = MeshSync(
      RadioSession(link, timeout: const Duration(milliseconds: 200)),
      store,
    );
    addTearDown(sync.stop);
    await show(await sync.start(now: now), sync);
    expect(sync.unreadSlots, {1});
    expect(radio.sentTexts, ['two']);
    expect((await state(other)).status, MessageStatus.sent);
    expect((await state(post)).status, MessageStatus.waiting);

    // Whatever asks next, the answer sends what waited.
    silent = false;
    await sync.sendChannel(1, 'typed', now: now);
    await pumpEventQueue(times: 200);
    expect(sync.unreadSlots, isEmpty);
    expect(radio.sentTexts.toSet(), {'two', 'typed', 'hello'});
    expect((await state(post)).status, MessageStatus.sent);
  });
}
