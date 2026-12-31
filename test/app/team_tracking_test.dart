import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/mesh_links.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/shared_items.dart';
import 'package:notoryx_core/app/team_tracking.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

class _Fixed extends ConnectionController {
  _Fixed(this._state);

  final RadioConnectionState _state;

  @override
  RadioConnectionState build() => _state;

  void show(RadioConnectionState next) => state = next;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('the post', () {
    test('is written with five decimals, the label and the t flag', () {
      expect(
        teamPostText(const LatLng(35.123456, -83.5), 'Ridge Relay'),
        'm:35.12346,-83.50000|Ridge Relay|t',
      );
      expect(
        teamPostText(const LatLng(-1, 2), 'Sam|base|2'),
        'm:-1.00000,2.00000|Sam/base/2|t',
      );
    });

    test('is read back, and only with the flag', () {
      final post = parseTeamPost('m:35.12346,-83.50000|Ridge Relay|t')!;
      expect(post.at, const LatLng(35.12346, -83.5));
      expect(post.label, 'Ridge Relay');
      expect(parseTeamPost('m:1,2||t')!.label, '');
      expect(parseTeamPost(' m:1.5,2.5|Sam|t ')!.at, const LatLng(1.5, 2.5));
      for (final not in [
        'm:35.12346,-83.50000|Ridge Relay',
        'm:35.12346,-83.50000|Ridge Relay|',
        'm:35.12346,-83.50000|Ridge Relay|x',
        'm:95.0,10.0|Sam|t',
        'm:10.0,190.0|Sam|t',
        'm:north,east|Sam|t',
        'hello|there|t',
        'see m:1,2|Sam|t',
        '',
      ]) {
        expect(parseTeamPost(not), isNull, reason: not);
      }
    });

    test('still offers its place to the chat’s map button', () {
      expect(
        sharedPosition(teamPostText(const LatLng(35.12346, -83.5), 'Sam')),
        const LatLng(35.12346, -83.5),
      );
    });
  });

  test('a position is due at once, after a move, or after three waits', () {
    final sent = DateTime(2026, 12, 30, 9);
    const here = LatLng(46, 8);
    // About 22 m and 33 m north.
    const near = LatLng(46.0002, 8), far = LatLng(46.0003, 8);
    bool due(Duration after, LatLng at) => teamPositionDue(
      now: sent.add(after),
      interval: const Duration(minutes: 15),
      lastSentAt: sent,
      lastSent: here,
      here: at,
    );
    expect(
      teamPositionDue(
        now: sent,
        interval: const Duration(minutes: 15),
        lastSentAt: null,
        lastSent: null,
        here: here,
      ),
      isTrue,
    );
    expect(due(const Duration(minutes: 14), far), isFalse);
    expect(due(const Duration(minutes: 15), near), isFalse);
    expect(due(const Duration(minutes: 15), far), isTrue);
    expect(due(const Duration(minutes: 44), here), isFalse);
    expect(due(const Duration(minutes: 45), here), isTrue);
  });

  test('a position is stale after 45 minutes', () {
    final at = DateTime(2026, 12, 30, 9);
    expect(teamFixIsStale(at, at.add(const Duration(minutes: 44))), isFalse);
    expect(teamFixIsStale(at, at.add(const Duration(minutes: 45))), isTrue);
  });

  test('only channels with a key of their own can be tracked on', () {
    Channel ch(int slot, String name, List<int> key) => Channel(
      radioKey: 'r',
      slot: slot,
      name: name,
      secret: Uint8List.fromList(key),
    );
    final found = teamChannels([
      ch(0, 'Public', publicChannelSecret),
      ch(1, '#trail', hashtagSecret('#trail')),
      ch(2, 'Ridge team', List.filled(16, 9)),
      ch(3, '#ours', List.filled(16, 8)),
    ]);
    expect([for (final c in found) c.name], ['Ridge team', '#ours']);
  });

  group('with storage', () {
    late MeshDatabase db;
    late MeshStore store;
    var now = DateTime(2026, 12, 30, 9);
    LatLng? phone;
    var asked = 0;

    setUp(() {
      now = DateTime(2026, 12, 30, 9);
      phone = const LatLng(46, 8);
      asked = 0;
      db = MeshDatabase.inMemory();
      store = MeshStore(db, clock: () => now);
    });
    tearDown(() => db.close());

    final teamKey = List.filled(16, 0x22);

    Future<(ScriptedRadio, MeshSync)> radio({
      void Function(ScriptedRadio radio)? prepare,
    }) async {
      final link = FakeRadioLink();
      final radio = ScriptedRadio(link)..channels[2] = ('Ridge team', teamKey);
      prepare?.call(radio);
      final sync = MeshSync(RadioSession(link), store);
      await sync.start(now: now);
      addTearDown(sync.stop);
      return (radio, sync);
    }

    (ProviderContainer, _Fixed) open(MeshSync? sync, {Duration? tick}) {
      final connection = _Fixed(
        sync == null
            ? const Disconnected()
            : Connected(
                radio: sync.radio!,
                sync: sync,
                target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
              ),
      );
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          storeProvider.overrideWithValue(store),
          teamClockProvider.overrideWithValue(() => now),
          if (tick != null) teamTickProvider.overrideWithValue(tick),
          connectionProvider.overrideWith(() => connection),
          phonePositionProvider.overrideWithValue(() async {
            asked++;
            return phone;
          }),
          allowedPhonePositionProvider.overrideWithValue(() async => phone),
        ],
      );
      addTearDown(container.dispose);
      container.listen(teamTrackingProvider, (_, _) {});
      return (container, connection);
    }

    Future<TeamTrackingState> state(ProviderContainer c) =>
        c.read(teamTrackingProvider.future);

    test('sends at once when switched on, then by the rules', () async {
      final (r, sync) = await radio();
      final (c, _) = open(sync);
      final tracking = c.read(teamTrackingProvider.notifier);
      expect((await state(c)).on, isFalse);
      expect((await state(c)).intervalMinutes, 15);

      expect(await tracking.turnOn(toHex(teamKey)), isTrue);
      expect(r.sentTexts, ['m:46.00000,8.00000|${sync.radio!.self.name}|t']);
      expect(asked, 1, reason: 'switching on may ask for location');
      var s = await state(c);
      expect(s.on, isTrue);
      expect(s.lastSentAt, now);
      expect(s.endsAt, now.add(const Duration(hours: 12)));

      // Moved, but the wait isn't over.
      phone = const LatLng(46.001, 8);
      now = now.add(const Duration(minutes: 14));
      await tracking.check();
      expect(r.sentTexts, hasLength(1));
      // The wait is over and it moved.
      now = now.add(const Duration(minutes: 1));
      await tracking.check();
      expect(r.sentTexts.last, startsWith('m:46.00100,8.00000|'));
      expect(r.sentTexts, hasLength(2));
      // Standing still: nothing until three waits have passed.
      now = now.add(const Duration(minutes: 44));
      await tracking.check();
      expect(r.sentTexts, hasLength(2));
      now = now.add(const Duration(minutes: 1));
      await tracking.check();
      expect(r.sentTexts, hasLength(3));
      expect(asked, 1, reason: 'later looks never ask');
      // Its own posts are stored on the tracked channel.
      final posts = await watchTeamPosts(db, sync.radio!.key).first;
      expect(posts, hasLength(3));
      expect(posts.every((m) => m.thread == 'c:2' && m.outgoing), isTrue);
    });

    test('the public and hashtag channels are refused', () async {
      final (r, sync) = await radio(
        prepare: (r) => r
          ..channels[0] = ('Public', publicChannelSecret)
          ..channels[1] = ('#trail', hashtagSecret('#trail')),
      );
      final (c, _) = open(sync);
      final tracking = c.read(teamTrackingProvider.notifier);
      expect(await tracking.turnOn(toHex(publicChannelSecret)), isFalse);
      expect(await tracking.turnOn(toHex(hashtagSecret('#trail'))), isFalse);
      // A key the radio doesn't hold at all.
      expect(await tracking.turnOn(toHex(List.filled(16, 0x77))), isFalse);
      expect((await state(c)).on, isFalse);
      expect(r.sentTexts, isEmpty);
      // With no radio nothing can be switched on.
      final (alone, _) = open(null);
      expect(
        await alone.read(teamTrackingProvider.notifier).turnOn(toHex(teamKey)),
        isFalse,
      );
    });

    test('waits while the phone has no position', () async {
      final (r, sync) = await radio();
      final (c, _) = open(sync);
      final tracking = c.read(teamTrackingProvider.notifier);
      phone = null;
      expect(await tracking.turnOn(toHex(teamKey)), isTrue);
      expect(r.sentTexts, isEmpty);
      expect((await state(c)).waitingForPosition, isTrue);
      phone = const LatLng(46, 8);
      now = now.add(const Duration(seconds: 30));
      await tracking.check();
      expect(r.sentTexts, hasLength(1));
      expect((await state(c)).waitingForPosition, isFalse);
    });

    test('tries again when the radio refuses the post', () async {
      final (r, sync) = await radio(prepare: (r) => r.refusePosts = true);
      final (c, _) = open(sync);
      final tracking = c.read(teamTrackingProvider.notifier);
      expect(await tracking.turnOn(toHex(teamKey)), isTrue);
      expect((await state(c)).lastSentAt, isNull);
      r.refusePosts = false;
      now = now.add(const Duration(seconds: 30));
      await tracking.check();
      expect(r.sentTexts, hasLength(1));
      expect((await state(c)).lastSentAt, now);
      // The refused try doesn't count as a shared position.
      final members = teamMembers(
        await watchTeamPosts(db, sync.radio!.key).first,
        myName: 'Me',
      );
      expect(members.single.trail, hasLength(1));
    });

    test('sends nothing while a scan has the radio elsewhere', () async {
      final (r, sync) = await radio();
      final (c, _) = open(sync);
      final tracking = c.read(teamTrackingProvider.notifier);
      sync.session.away = AwayReason.scanning;
      expect(await tracking.turnOn(toHex(teamKey)), isTrue);
      expect(r.sentTexts, isEmpty);
      expect(
        await watchTeamPosts(db, sync.radio!.key).first,
        isEmpty,
        reason: 'no failed posts pile up in the chat',
      );
      sync.session.away = null;
      await tracking.check();
      expect(r.sentTexts, hasLength(1));
    });

    test('turns itself off after 12 hours', () async {
      final (r, sync) = await radio();
      final (c, _) = open(sync);
      final tracking = c.read(teamTrackingProvider.notifier);
      await tracking.turnOn(toHex(teamKey));
      now = now.add(const Duration(hours: 11, minutes: 59));
      await tracking.check();
      expect((await state(c)).on, isTrue);
      final sent = r.sentTexts.length;
      now = now.add(const Duration(minutes: 1));
      await tracking.check();
      final s = await state(c);
      expect(s.on, isFalse);
      expect(s.ended, TeamTrackingEnd.timeUp);
      expect(r.sentTexts, hasLength(sent));
      expect(await store.setting(teamTrackingSetting), isNull);
    });

    test('turns itself off when the channel leaves the radio', () async {
      final (r, sync) = await radio();
      final (c, _) = open(sync);
      final tracking = c.read(teamTrackingProvider.notifier);
      await tracking.turnOn(toHex(teamKey));
      await sync.leaveChannel(2);
      now = now.add(const Duration(minutes: 20));
      phone = const LatLng(47, 8);
      await tracking.check();
      final s = await state(c);
      expect(s.on, isFalse);
      expect(s.ended, TeamTrackingEnd.channelGone);
      expect(r.sentTexts, hasLength(1));
    });

    test('follows the channel to another slot', () async {
      final (r, sync) = await radio();
      final (c, _) = open(sync);
      final tracking = c.read(teamTrackingProvider.notifier);
      await tracking.turnOn(toHex(teamKey));
      await sync.leaveChannel(1);
      await sync.leaveChannel(2);
      expect(await sync.addChannel('Ridge team', teamKey), 1);
      now = now.add(const Duration(minutes: 50));
      await tracking.check();
      expect((await state(c)).on, isTrue);
      expect(r.sentTexts, hasLength(2));
      final posts = await watchTeamPosts(db, sync.radio!.key).first;
      expect(posts.last.thread, 'c:1');
    });

    test(
      'stays on over a restart, and waits while the radio is away',
      () async {
        final (r, sync) = await radio();
        final (c, _) = open(sync);
        await c.read(teamTrackingProvider.notifier).turnOn(toHex(teamKey));
        await c.read(teamTrackingProvider.notifier).setInterval(30);
        c.dispose();

        // The app starts again, three hours on, with no radio yet.
        now = now.add(const Duration(hours: 3));
        final (again, connection) = open(null);
        var s = await state(again);
        expect(s.on, isTrue);
        expect(s.intervalMinutes, 30);
        expect(s.channelKey, toHex(teamKey));
        expect(s.lastSent, const LatLng(46, 8));
        await again.read(teamTrackingProvider.notifier).check();
        expect(r.sentTexts, hasLength(1));
        expect((await state(again)).on, isTrue);
        // The radio comes back.
        connection.show(
          Connected(
            radio: sync.radio!,
            sync: sync,
            target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
          ),
        );
        await again.read(teamTrackingProvider.notifier).check();
        expect(r.sentTexts, hasLength(2));

        // A restart after the 12 hours finds it off.
        again.dispose();
        now = now.add(const Duration(hours: 10));
        final (late, _) = open(null);
        s = await state(late);
        expect(s.on, isFalse);
        expect(s.ended, TeamTrackingEnd.timeUp);
        expect(s.intervalMinutes, 30);
      },
    );

    test('switching off stops it, and the wait is remembered', () async {
      final (r, sync) = await radio();
      final (c, _) = open(sync);
      final tracking = c.read(teamTrackingProvider.notifier);
      await tracking.setInterval(60);
      await tracking.setInterval(7);
      expect((await state(c)).intervalMinutes, 60);
      await tracking.turnOn(toHex(teamKey));
      await tracking.turnOff();
      now = now.add(const Duration(hours: 4));
      await tracking.check();
      expect(r.sentTexts, hasLength(1));
      final s = await state(c);
      expect(s.on, isFalse);
      expect(s.ended, isNull);
      expect(await store.setting(teamIntervalSetting), '60');
    });

    test('the runner looks on every tick', () async {
      final (r, sync) = await radio();
      final (c, _) = open(sync, tick: const Duration(milliseconds: 20));
      await c.read(teamTrackingProvider.notifier).turnOn(toHex(teamKey));
      c.listen(teamTrackingRunnerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(r.sentTexts, hasLength(1), reason: 'nothing is due yet');
      now = now.add(const Duration(minutes: 46));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(r.sentTexts, hasLength(2));
    });

    test('the runner looks as soon as the radio comes back', () async {
      final (r, sync) = await radio();
      final (first, _) = open(sync);
      await first.read(teamTrackingProvider.notifier).turnOn(toHex(teamKey));
      first.dispose();
      now = now.add(const Duration(minutes: 46));
      final (c, connection) = open(null, tick: const Duration(hours: 1));
      c.listen(teamTrackingRunnerProvider, (_, _) {});
      await c.read(teamTrackingProvider.future);
      connection.show(
        Connected(
          radio: sync.radio!,
          sync: sync,
          target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(r.sentTexts, hasLength(2));
    });

    test('positions are grouped by sender and channel, newest last', () async {
      final (_, sync) = await radio();
      final key = sync.radio!.key;
      Future<void> heard(String text, int minutes, {int slot = 2}) async {
        now = DateTime(2026, 12, 30, 9, minutes);
        await store.saveIncoming(
          key,
          channelPost(text, now.millisecondsSinceEpoch ~/ 1000, slot: slot),
        );
      }

      await heard('Sam: m:46.00000,8.00000|Sam|t', 0);
      await heard('Sam: m:46.00100,8.00000|Sam|t', 15);
      await heard('Ridge Relay: m:46.10000,8.10000|Ridge Relay|t', 20);
      await heard('Sam: m:46.50000,8.50000|Sam|t', 25, slot: 1);
      await heard('Sam: just a message', 26);
      await heard('Sam: m:46.00000,8.00000|a place I marked', 27);
      await store.saveOutgoing(
        key,
        thread: 'c:2',
        body: 'm:45.00000,7.00000|Mine|t',
        sentAt: DateTime(2026, 12, 30, 9, 30).millisecondsSinceEpoch ~/ 1000,
        status: MessageStatus.sent,
      );
      await store.saveOutgoing(
        key,
        thread: 'c:2',
        body: 'm:44.00000,7.00000|Mine|t',
        sentAt: DateTime(2026, 12, 30, 9, 31).millisecondsSinceEpoch ~/ 1000,
        status: MessageStatus.failed,
      );

      final (c, _) = open(sync);
      c.listen(teamPositionsProvider(key), (_, _) {});
      await pumpEventQueue(times: 50);
      final members = c.read(teamPositionsProvider(key)).requireValue;
      expect(
        [for (final m in members) '${m.name} ${m.thread} ${m.trail.length}'],
        unorderedEquals([
          'Ridge Relay c:2 1',
          'Sam c:2 2',
          'Sam c:1 1',
          '${sync.radio!.self.name} c:2 1',
        ]),
      );
      final sam = members.firstWhere((m) => m.id == 'c:2:Sam');
      expect(sam.latest.where, const LatLng(46.001, 8));
      expect(sam.latest.at, DateTime(2026, 12, 30, 9, 15));
      expect(sam.trail.first.where, const LatLng(46, 8));
      expect(
        members.where((m) => m.mine).single.latest.where,
        const LatLng(45, 7),
      );

      // A blocked sender's positions aren't shown.
      await store.saveSetting(MeshStore.blockedNamesSetting, '["Sam"]');
      await pumpEventQueue(times: 50);
      expect(
        c
            .read(teamPositionsProvider(key))
            .requireValue
            .any((m) => m.name == 'Sam'),
        isFalse,
      );
    });

    test('a sender’s clock that is ahead or far behind is not believed', () {
      Message m(int sentAt, int storedAt) => Message(
        id: 1,
        radioKey: 'r',
        kind: MessageKind.channel,
        thread: 'c:2',
        outgoing: false,
        body: 'm:1.00000,2.00000|Sam|t',
        senderName: 'Sam',
        sentAt: sentAt,
        storedAt: storedAt,
        status: MessageStatus.received,
        attempts: 0,
        textType: 0,
      );
      expect(
        teamPostTime(m(2000, 1000 * 1000)),
        DateTime.fromMillisecondsSinceEpoch(1000 * 1000),
      );
      expect(
        teamPostTime(m(900, 1000 * 1000)),
        DateTime.fromMillisecondsSinceEpoch(900 * 1000),
      );
      // Five minutes behind is still believed; an hour behind is a clock
      // that is wrong, so the post counts from when it arrived.
      expect(
        teamPostTime(m(10000 - 300, 10000 * 1000)),
        DateTime.fromMillisecondsSinceEpoch((10000 - 300) * 1000),
      );
      expect(
        teamPostTime(m(10000 - 3600, 10000 * 1000)),
        DateTime.fromMillisecondsSinceEpoch(10000 * 1000),
      );
      expect(
        teamPostTime(m(0, 10000 * 1000)),
        DateTime.fromMillisecondsSinceEpoch(10000 * 1000),
      );
      final late = teamMembers([m(10000 - 3600, 10000 * 1000)], myName: 'Me');
      expect(
        teamFixIsStale(
          late.single.latest.at,
          DateTime.fromMillisecondsSinceEpoch(10000 * 1000 + 60000),
        ),
        isFalse,
      );
    });

    test('posts that arrived before the day began are left out', () {
      Message m(int id, String name, int storedAt) => Message(
        id: id,
        radioKey: 'r',
        kind: MessageKind.channel,
        thread: 'c:2',
        outgoing: false,
        body: 'm:1.00000,2.00000|$name|t',
        senderName: name,
        sentAt: storedAt ~/ 1000,
        storedAt: storedAt,
        status: MessageStatus.received,
        attempts: 0,
        textType: 0,
      );
      final now = DateTime(2026, 12, 30, 12);
      final posts = [
        m(
          1,
          'Gone',
          now.subtract(const Duration(hours: 30)).millisecondsSinceEpoch,
        ),
        m(
          2,
          'Sam',
          now.subtract(const Duration(hours: 30)).millisecondsSinceEpoch,
        ),
        m(
          3,
          'Sam',
          now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
        ),
      ];
      expect(teamMembers(posts, myName: 'Me'), hasLength(2));
      final day = teamMembers(
        posts,
        myName: 'Me',
        since: now.subtract(teamTrailLength),
      );
      expect(day.single.name, 'Sam');
      expect(day.single.trail, hasLength(1));
    });

    test('a trail keeps its newest points', () {
      final posts = [
        for (var i = 0; i < teamTrailPoints + 30; i++)
          Message(
            id: i + 1,
            radioKey: 'r',
            kind: MessageKind.channel,
            thread: 'c:2',
            outgoing: false,
            body: 'm:1.00000,${(i / 1000).toStringAsFixed(5)}|Sam|t',
            senderName: 'Sam',
            sentAt: 1000 + i,
            storedAt: (1060 + i) * 1000,
            status: MessageStatus.received,
            attempts: 0,
            textType: 0,
          ),
      ];
      final kept = teamMembers(posts, myName: 'Me').single.trail;
      expect(kept, hasLength(teamTrailPoints));
      expect(kept.first.at.millisecondsSinceEpoch, 1030 * 1000);
      expect(
        teamMembers(posts, myName: 'Me', trailPoints: null).single.trail,
        hasLength(teamTrailPoints + 30),
      );
    });

    test('the map layer is on until switched off', () async {
      final (c, _) = open(null);
      c.listen(teamLayerProvider, (_, _) {});
      await pumpEventQueue(times: 30);
      expect(c.read(teamLayerProvider).requireValue, isTrue);
      await setTeamLayer(store, false);
      await pumpEventQueue(times: 30);
      expect(c.read(teamLayerProvider).requireValue, isFalse);
      await setTeamLayer(store, true);
      await pumpEventQueue(times: 30);
      expect(c.read(teamLayerProvider).requireValue, isTrue);
    });
  });
}
