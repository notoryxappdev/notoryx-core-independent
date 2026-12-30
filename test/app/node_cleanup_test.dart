import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/blocking.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/contact_groups.dart';
import 'package:notoryx_core/app/follow.dart';
import 'package:notoryx_core/app/hop_names.dart';
import 'package:notoryx_core/app/lookalike.dart';
import 'package:notoryx_core/app/node_cleanup.dart';
import 'package:notoryx_core/app/node_journal.dart';
import 'package:notoryx_core/app/node_look.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/scheduled_messages.dart';
import 'package:notoryx_core/app/zone_alerts.dart';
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
}

/// This phone, connected to one radio.
class _Phone {
  _Phone(this.radio, this.link, this.sync, this.container);

  final ScriptedRadio radio;
  final FakeRadioLink link;
  final MeshSync sync;
  final ProviderContainer container;

  String get key => sync.radio!.key;
  MeshStore get store => container.read(storeProvider);
  NodeCleaner get cleaner => container.read(nodeCleanerProvider)!;

  /// Who would go after [days], by name.
  Future<List<String>> quiet([int days = 30]) async => [
    for (final q in await cleaner.quietFor(days)) q.contact.name,
  ];

  /// Turns removal on, saying yes to whoever that shows.
  Future<void> turnOn([int days = 30]) async => cleaner.start(days, [
    for (final q in await cleaner.quietFor(days)) q.contact.publicKey,
  ]);

  /// Who the radio has now, by the first byte of their key.
  Set<int> get onRadio => {for (final c in radio.contacts) c[1]};

  Future<CleanupState> state() async =>
      CleanupState.decode(await store.setting('node_cleanup:$key'));

  Future<List<String>> removed() async => [
    for (final r in (await state()).removed) r.node.name,
  ];
}

String _key(int byte) => PublicKey(List.filled(32, byte)).hex;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late MeshStore store;
  var now = DateTime.utc(2026, 12, 30, 9);

  setUp(() {
    now = DateTime.utc(2026, 12, 30, 9);
    db = MeshDatabase.inMemory();
    store = MeshStore(db, clock: () => now);
  });
  tearDown(() => db.close());

  int seconds(int daysAgo) =>
      now.subtract(Duration(days: daysAgo)).millisecondsSinceEpoch ~/ 1000;

  /// A contact on the radio that it last heard [daysAgo].
  List<int> heard(
    String name,
    int keyByte,
    int daysAgo, {
    NodeType type = NodeType.chat,
    int flags = 0,
    int lastAdvert = 0,
    List<int> route = const [],
    int hashBytes = 1,
    double? latitude,
  }) {
    final frame = contactFrame(
      name,
      keyByte: keyByte,
      lastModified: seconds(daysAgo),
      type: type,
      lastAdvert: lastAdvert,
      latitude: latitude,
      longitude: latitude,
    );
    frame[34] = flags;
    if (route.isNotEmpty) {
      frame[35] = ((hashBytes - 1) << 6) | (route.length ~/ hashBytes);
      frame.setAll(36, route);
    }
    return frame;
  }

  /// Someone heard today, and someone not heard for 40 days.
  List<List<int>> newAndOld() => [heard('New', 1, 0), heard('Old', 2, 40)];

  Future<_Phone> connect(
    List<List<int>> contacts, {
    List<int>? radioKey,
    Duration pause = Duration.zero,
  }) async {
    final link = FakeRadioLink();
    final radio = ScriptedRadio(link);
    radio.contacts
      ..clear()
      ..addAll(contacts);
    final answer = link.onSend!;
    link.onSend = (frame) => [
      for (final reply in answer(frame))
        reply.first == ResponseCode.selfInfo && radioKey != null
            ? [...reply.take(4), ...radioKey, ...reply.skip(36)]
            : reply,
    ];
    final sync = MeshSync(RadioSession(link), store);
    final connected = await sync.start(now: now);
    addTearDown(sync.stop);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        safetyClockProvider.overrideWithValue(() => now),
        cleanupPauseProvider.overrideWithValue(pause),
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
    container.listen(nodeCleanerProvider, (_, _) {});
    await pumpEventQueue(times: 100);
    return _Phone(radio, link, sync, container);
  }

  /// Makes the radio refuse to remove whoever's key starts with [keyByte].
  void refuse(_Phone phone, int keyByte) {
    final answer = phone.link.onSend!;
    phone.link.onSend = (frame) =>
        frame[0] == CommandCode.removeContact && frame[1] == keyByte
        ? [errorFrame(RadioErrorCode.fileIo)]
        : answer(frame);
  }

  group('who is too old', () {
    test(
      'those with no sign of life for that long, the oldest first',
      () async {
        final phone = await connect([
          heard('Today', 1, 0),
          heard('Eight days', 2, 8),
          heard('Month', 3, 31),
          heard('Year', 4, 365),
        ]);
        expect(await phone.quiet(90), ['Year']);
        expect(await phone.quiet(30), ['Year', 'Month']);
        expect(await phone.quiet(7), ['Year', 'Month', 'Eight days']);
      },
    );

    test('a recent advert counts, unless its time cannot be true', () async {
      final phone = await connect([
        heard('Today', 1, 0),
        heard('Advert last week', 2, 40, lastAdvert: seconds(7)),
        heard('Advert next month', 3, 42, lastAdvert: seconds(-30)),
        heard('Advert from 1970', 4, 41, lastAdvert: 90),
      ]);
      expect(await phone.quiet(), ['Advert next month', 'Advert from 1970']);
    });

    test('hearing them on this phone counts', () async {
      final phone = await connect(newAndOld());
      expect(await phone.quiet(), ['Old']);
      await recordSighting(
        db,
        phone.key,
        nodeKey: _key(2),
        at: now.subtract(const Duration(days: 29)),
      );
      expect(await phone.quiet(), isEmpty);
    });

    test('someone without any known time stays', () async {
      final unset = DateTime.utc(2024, 5, 16).millisecondsSinceEpoch ~/ 1000;
      final phone = await connect([
        heard('New', 1, 0),
        contactFrame('Never heard', keyByte: 2, lastModified: 0),
        contactFrame(
          'Clocks not set',
          keyByte: 3,
          lastModified: unset,
          lastAdvert: unset,
        ),
      ]);
      expect(await phone.quiet(7), isEmpty);
    });

    test('days when nobody at all was heard do not count', () async {
      final phone = await connect([
        heard('Ann', 1, 40),
        heard('Bo', 2, 45),
        heard('Cy', 3, 80),
      ]);
      expect(await phone.quiet(), ['Cy']);
    });
  });

  group('never removed:', () {
    final marks = <String, Future<void> Function(_Phone phone, String key)>{
      'anyone in a group': (phone, key) =>
          GroupEditor(store, phone.key).add('Family', members: {key}),
      'anyone in a group on another radio': (_, key) =>
          GroupEditor(store, _key(9)).add('Family', members: {key}),
      'someone who wrote to you': (phone, key) => store.saveIncoming(
        phone.key,
        ContactMessage(
          senderPrefix: Uint8List.fromList(List.filled(6, 2)),
          pathLength: pathUnknown,
          type: TextType.plain,
          timestamp: 1700000000,
          text: 'hello',
        ),
      ),
      'someone you wrote to': (phone, key) => store.saveWaiting(
        phone.key,
        thread: Threads.direct(key),
        body: 'on my way',
      ),
      'someone with a saved message': (phone, key) => db
          .into(db.bookmarks)
          .insert(
            BookmarksCompanion.insert(
              radioKey: phone.key,
              thread: Threads.direct(key),
              title: 'Old',
              body: 'the gate code',
              sentAt: 1700000000,
              savedAt: 0,
            ),
          ),
      'someone whose chat you muted': (phone, key) =>
          store.setAlerts(phone.key, Threads.direct(key), ChatAlerts.none),
      'someone you have a draft for': (phone, key) =>
          store.saveDraft(phone.key, Threads.direct(key), 'are you'),
      'who gets your SOS': (phone, key) => phone.container
          .read(safetyProvider.notifier)
          .setTarget(Threads.direct(key)),
      'a trip contact': (phone, key) =>
          phone.container.read(safetyProvider.notifier).addTripContact(key),
      'who got your last check-in': (_, key) => store.saveSetting(
        checkInRecordSetting,
        CheckInRecord(
          kind: CheckInKind.ok,
          at: now,
          text: 'OK',
          sends: [(thread: Threads.direct(key), messageId: null)],
        ).toJson(),
      ),
      'who a scheduled message is for': (phone, key) => phone.container
          .read(scheduledMessagesProvider.notifier)
          .add(
            radioKey: phone.key,
            thread: Threads.direct(key),
            title: 'Old',
            text: 'setting off now',
            at: now.add(const Duration(hours: 3)),
          ),
      'someone you wrote a note about': (phone, key) async {
        await recordSighting(
          db,
          phone.key,
          nodeKey: key,
          at: now.subtract(const Duration(days: 60)),
        );
        expect(await phone.quiet(), ['Old'], reason: 'only heard so far');
        await saveJournalNotes(db, phone.key, key, note: 'near the bridge');
      },
      'someone you gave a colour': (_, key) =>
          saveNodeLook(store, key, NodeColour(nodeColours.first)),
      'someone you said you know': (phone, key) async =>
          saveKnownName(store, (await store.contact(phone.key, key))!),
      'someone you blocked': (phone, key) =>
          phone.container.read(blockingProvider).blockKey(key),
      'someone you asked for readings': (phone, key) =>
          store.saveTelemetry(phone.key, key, [1, 116, 1, 150]),
      'another radio of your own': (_, key) => db
          .into(db.radios)
          .insert(
            RadiosCompanion.insert(
              publicKey: key,
              name: 'Spare',
              lastConnectedAt: 0,
            ),
          ),
      'someone the zone alerts watch': (_, _) => store.saveSetting(
        ZoneSettings.key,
        const ZoneSettings(enabled: true, favouritesOnly: false).encode(),
      ),
      'someone whose chat is open': (phone, key) async => phone.container
          .read(openThreadProvider.notifier)
          .open(Threads.direct(key)),
      'someone you are following': (phone, key) async {
        final follow = phone.container.read(followProvider.notifier);
        addTearDown(follow.stop);
        follow.start(radioKey: phone.key, nodeKey: key, name: 'Old');
      },
      'a repeater or room you are logged in to': (phone, key) async => phone
          .container
          .read(serverRolesProvider.notifier)
          .set(key, ServerRole.admin),
    };
    for (final MapEntry(key: who, value: mark) in marks.entries) {
      test(who, () async {
        final phone = await connect([
          heard('New', 1, 0),
          heard('Old', 2, 40, latitude: 35.3),
        ]);
        expect(await phone.quiet(), ['Old'], reason: 'would go otherwise');
        await mark(phone, _key(2));
        expect(await phone.quiet(), isEmpty);
        await phone.cleaner.start(30, [_key(2)]);
        expect(phone.onRadio, {1, 2});
      });
    }

    for (final (who, flag) in [
      ('a favourite', 1),
      ('someone allowed to ask for this radio\'s battery', contactFlagBattery),
      ('someone allowed to control this radio', contactFlagRemoteCommands),
    ]) {
      test(who, () async {
        final phone = await connect([
          heard('New', 1, 0),
          heard('Old', 2, 40, flags: flag),
        ]);
        expect(await phone.quiet(), isEmpty);
        await phone.cleaner.start(30, [_key(2)]);
        expect(phone.onRadio, {1, 2});
      });
    }

    test('a repeater on the way to someone who stays', () async {
      final phone = await connect([
        heard('New', 1, 0, route: [2, 2, 5, 5], hashBytes: 2),
        heard('On the way', 2, 40, type: NodeType.repeater),
        heard('Elsewhere', 3, 40, type: NodeType.repeater),
        heard('Gone', 4, 41, route: [3]),
        heard('Person whose key fits', 5, 42),
      ]);
      expect(await phone.quiet(), [
        'Person whose key fits',
        'Gone',
        'Elsewhere',
      ]);
    });
  });

  test('what the app worked out by itself keeps nobody', () async {
    final phone = await connect(newAndOld());
    await store.saveSetting(
      hopNamesSetting,
      jsonEncode({
        'ties': {
          '02': {'key': _key(2), 'at': 1},
        },
      }),
    );
    expect(await phone.quiet(), ['Old']);
  });

  group('turning it on', () {
    test('it is off to begin with, and then removes nobody', () async {
      final phone = await connect(newAndOld());
      expect((await phone.state()).days, 0);
      now = now.add(const Duration(days: 1));
      await phone.cleaner.look();
      expect(phone.onRadio, {1, 2});
      expect(await store.setting('node_cleanup:${phone.key}'), isNull);
    });

    test('removes who was agreed to, and nobody else', () async {
      final phone = await connect([
        heard('New', 1, 0),
        heard('Shown', 2, 40),
        heard('Not shown', 3, 41),
      ]);
      await phone.cleaner.start(30, [_key(2)]);
      expect(phone.onRadio, {1, 3});
      expect(await phone.removed(), ['Shown']);
      final state = await phone.state();
      expect(state.days, 30);
      expect(state.checked!.isAtSameMomentAs(now), isTrue);
    });

    test('someone heard while it asked stays', () async {
      final phone = await connect(newAndOld());
      final shown = await phone.cleaner.quietFor(30);
      await recordSighting(db, phone.key, nodeKey: _key(2), at: now);
      await phone.cleaner.start(30, [
        for (final q in shown) q.contact.publicKey,
      ]);
      expect(phone.onRadio, {1, 2});
    });

    test('chats stay on the phone', () async {
      final phone = await connect(newAndOld());
      await store.saveSetting('unrelated', 'kept');
      final id = await store.saveWaiting(
        phone.key,
        thread: Threads.channel(1),
        body: 'hi',
      );
      await phone.turnOn();
      expect(phone.onRadio, {1});
      expect((await store.message(id))!.body, 'hi');
      expect(await store.setting('unrelated'), 'kept');
    });

    test('what is needed to add someone back is kept', () async {
      final phone = await connect([
        heard('New', 1, 0),
        heard(
          'Ridge',
          2,
          40,
          type: NodeType.repeater,
          lastAdvert: seconds(41),
          latitude: 35.25,
        ),
      ]);
      await phone.turnOn();
      final gone = (await phone.state()).removed.single;
      expect(gone.at.isAtSameMomentAs(now), isTrue);
      expect(gone.node.publicKey, _key(2));
      expect(gone.node.name, 'Ridge');
      expect(gone.node.type, NodeType.repeater.value);
      expect(gone.node.latitude, 35.25);
      expect(gone.node.lastAdvert, seconds(41));
      expect(gone.node.heardAt ~/ 1000, seconds(40));
    });

    test('turning it off keeps the list of who went', () async {
      final phone = await connect(newAndOld());
      await phone.turnOn();
      await stopCleanup(store, phone.key);
      final state = await phone.state();
      expect(state.days, 0);
      expect(state.waitsUntil, isNull);
      expect(await phone.removed(), ['Old']);
    });

    test('someone removed twice is listed once', () async {
      final phone = await connect(newAndOld());
      await phone.turnOn();
      phone.radio.contacts.add(heard('Old name', 2, 40));
      await phone.sync.stop();
      final again = await connect(phone.radio.contacts.toList());
      await again.turnOn();
      expect(await again.removed(), ['Old name']);
    });
  });

  group('rounds by itself', () {
    /// Turned on with nobody to remove, and [someone] who will be too old a
    /// day later.
    Future<_Phone> soon({Duration pause = Duration.zero}) async {
      final phone = await connect([
        heard('New', 1, 0),
        heard('Soon', 2, 29),
      ], pause: pause);
      await phone.turnOn();
      expect(phone.onRadio, {1, 2});
      return phone;
    }

    /// Someone is heard on this phone now, so silence isn't the reason.
    Future<void> hearSomeone(_Phone phone) =>
        recordSighting(db, phone.key, nodeKey: _key(1), at: now);

    test('removes someone once they are too old', () async {
      final phone = await soon();
      now = now.add(const Duration(hours: 25));
      await hearSomeone(phone);
      await phone.cleaner.look();
      expect(phone.onRadio, {1});
      expect(await phone.removed(), ['Soon']);
      expect((await phone.state()).checked!.isAtSameMomentAs(now), isTrue);
    });

    test('looks as soon as the radio connects', () async {
      final phone = await soon();
      await phone.sync.stop();
      now = now.add(const Duration(hours: 25));
      final again = await connect([heard('New', 1, 0), heard('Soon', 2, 30)]);
      expect(again.onRadio, {1});
    });

    test('looks at most every six hours', () async {
      final phone = await soon();
      now = now.add(const Duration(hours: 23, minutes: 30));
      await hearSomeone(phone);
      await phone.cleaner.look();
      expect(phone.onRadio, {1, 2}, reason: 'not quite 30 days');
      now = now.add(const Duration(hours: 5, minutes: 59));
      await hearSomeone(phone);
      await phone.cleaner.look();
      expect(phone.onRadio, {1, 2}, reason: 'too soon to look again');
      now = now.add(const Duration(minutes: 1));
      await phone.cleaner.look();
      expect(phone.onRadio, {1});
    });

    test('five at a time, then a pause', () async {
      final phone = await connect([
        heard('New', 1, 0),
        for (var i = 2; i < 10; i++) heard('Old $i', i, 100 - i),
      ], pause: const Duration(days: 1));
      phone.turnOn().ignore();
      await pumpEventQueue(times: 600);
      expect(phone.onRadio, {1, 7, 8, 9});
    });

    test('turning it off stops a round halfway', () async {
      final phone = await connect([
        heard('New', 1, 0),
        for (var i = 2; i < 10; i++) heard('Old $i', i, 100 - i),
      ]);
      final answer = phone.link.onSend!;
      phone.link.onSend = (frame) {
        if (frame[0] == CommandCode.removeContact && frame[1] == 4) {
          stopCleanup(store, phone.key).ignore();
        }
        return answer(frame);
      };
      await phone.turnOn();
      expect(phone.onRadio, {1, 5, 6, 7, 8, 9});
      expect((await phone.state()).days, 0);
      expect(await phone.removed(), ['Old 4', 'Old 3', 'Old 2']);
    });
  });

  group('trouble', () {
    /// Turned on, with someone who has just become too old.
    Future<_Phone> on(int days) async {
      final phone = await connect([
        heard('New', 1, 0),
        heard('Ann', 2, 5),
        heard('Bo', 3, 6),
      ]);
      await phone.turnOn(days);
      expect(phone.onRadio, {1, 2, 3});
      return phone;
    }

    Future<void> hearSomeone(_Phone phone) =>
        recordSighting(db, phone.key, nodeKey: _key(1), at: now);

    test('a phone clock that was never set changes nothing', () async {
      final phone = await on(7);
      final before = await store.setting('node_cleanup:${phone.key}');
      now = DateTime.utc(1980, 1, 6);
      await phone.cleaner.look();
      expect(await store.setting('node_cleanup:${phone.key}'), before);
      expect(phone.onRadio, {1, 2, 3});
    });

    for (final days in cleanupChoices.skip(1)) {
      test('a clock weeks ahead wipes nobody at $days days', () async {
        final phone = await on(days);
        now = now.add(const Duration(days: 200));
        await hearSomeone(phone);
        await phone.cleaner.look();
        expect(phone.onRadio, {1, 2, 3});
        expect(
          (await phone.state()).waitsUntil!.isAtSameMomentAs(
            now.add(Duration(days: days)),
          ),
          isTrue,
        );

        // Nor on the next rounds, until they've had their days.
        for (var i = 0; i < days - 1; i++) {
          now = now.add(const Duration(days: 1));
          await hearSomeone(phone);
          await phone.cleaner.look();
        }
        expect(phone.onRadio, {1, 2, 3});
        now = now.add(const Duration(days: 1));
        await hearSomeone(phone);
        await phone.cleaner.look();
        expect(phone.onRadio, {1});
      });
    }

    test('a week without the radio wipes nobody at 7 days', () async {
      final phone = await on(7);
      await phone.sync.stop();
      now = now.add(const Duration(days: 7));
      final again = await connect([
        heard('New', 1, 0),
        heard('Ann', 2, 12),
        heard('Bo', 3, 13),
      ]);
      expect(again.onRadio, {1, 2, 3});
      expect((await again.state()).waitsUntil, isNotNull);
    });

    test('a clock put back starts the count over', () async {
      final phone = await on(7);
      now = now.subtract(const Duration(days: 60));
      await phone.cleaner.look();
      expect((await phone.state()).since!.isAtSameMomentAs(now), isTrue);
      expect(phone.onRadio, {1, 2, 3});
    });

    test('saying yes again removes who was agreed to, and waits on', () async {
      final phone = await on(7);
      now = now.add(const Duration(days: 60));
      await hearSomeone(phone);
      await phone.cleaner.look();
      expect(phone.onRadio, {1, 2, 3});
      await phone.turnOn(30);
      expect(phone.onRadio, {1});
      expect(
        (await phone.state()).waitsUntil!.isAtSameMomentAs(
          now.add(const Duration(days: 30)),
        ),
        isTrue,
      );
    });

    test('turning it off and on does not end the wait', () async {
      final phone = await on(7);
      now = now.add(const Duration(days: 60));
      await phone.cleaner.look();
      await stopCleanup(store, phone.key);
      await phone.cleaner.start(7, const []);
      now = now.add(const Duration(days: 1));
      await hearSomeone(phone);
      await phone.cleaner.look();
      expect(phone.onRadio, {1, 2, 3});
    });

    test('a radio that was off for weeks wipes nobody', () async {
      // Turned on again before it has heard anyone.
      final phone = await connect([heard('Ann', 2, 21), heard('Bo', 3, 22)]);
      await phone.turnOn(7);
      expect(phone.onRadio, {2, 3});
      now = now.add(cleanupEvery);
      await recordSighting(db, phone.key, nodeKey: _key(2), at: now);
      await phone.cleaner.look();
      expect(phone.onRadio, {2, 3}, reason: 'Bo has had no time to be heard');
      expect((await phone.state()).waitsUntil, isNotNull);
    });

    test('one time still to come hides no silence', () async {
      final phone = await connect([
        heard('Ahead', 1, -90),
        heard('Ann', 2, 40),
        heard('Bo', 3, 41),
      ]);
      expect(await phone.quiet(14), isEmpty, reason: 'nobody was in reach');
      await phone.turnOn(14);
      expect((await phone.state()).waitsUntil, isNotNull);
    });

    test('someone the radio heard under a wrong clock stays', () async {
      final phone = await connect([heard('New', 1, 0), heard('Bo', 3, 29)]);
      await phone.turnOn();
      // Heard again while the radio's clock stood at its starting time, which
      // a sync of what changed since doesn't show.
      phone.radio.contacts[1] = contactFrame(
        'Bo',
        keyByte: 3,
        lastModified: 1772323200 + 3600,
      );
      now = now.add(const Duration(days: 3));
      await hearSomeone(phone);
      await phone.cleaner.look();
      expect(phone.onRadio, {1, 3});
    });

    test('nobody goes when the contacts cannot be read again', () async {
      final phone = await connect([heard('New', 1, 0), heard('Bo', 3, 29)]);
      await phone.turnOn();
      phone.link.onSend = (_) => [
        [ResponseCode.error, 1],
      ];
      now = now.add(const Duration(days: 3));
      await hearSomeone(phone);
      await expectLater(
        phone.cleaner.look(),
        throwsA(isA<RadioRequestException>()),
      );
      expect(phone.onRadio, {1, 3});
      expect((await phone.state()).checked!.isBefore(now), isTrue);
    });

    test('an error stops the round, and the rest go next time', () async {
      final phone = await connect([
        heard('New', 1, 0),
        heard('Ann', 2, 60),
        heard('Bo', 3, 50),
        heard('Cy', 4, 40),
      ]);
      final answer = phone.link.onSend;
      refuse(phone, 3);
      await expectLater(phone.turnOn(), throwsA(isA<RadioRejected>()));
      expect(phone.onRadio, {1, 3, 4});
      expect(await phone.removed(), ['Ann']);

      phone.link.onSend = answer;
      now = now.add(cleanupEvery);
      await hearSomeone(phone);
      await phone.cleaner.look();
      expect(phone.onRadio, {1});
      expect(await phone.removed(), ['Cy', 'Bo', 'Ann']);
    });

    test('losing the radio stops the round', () async {
      final phone = await connect([
        heard('New', 1, 0),
        heard('Ann', 2, 60),
        heard('Bo', 3, 50),
      ]);
      final answer = phone.link.onSend!;
      phone.link.onSend = (frame) {
        if (frame[0] != CommandCode.removeContact || frame[1] != 3) {
          return answer(frame);
        }
        phone.link.drop();
        return const [];
      };
      await expectLater(phone.turnOn(), throwsA(isA<RadioDisconnected>()));
      expect(phone.onRadio, {1, 3});
      expect(await phone.removed(), ['Ann']);
      expect((await phone.state()).days, 30, reason: 'still on');
    });

    test('someone another app already removed is no error', () async {
      final phone = await connect([
        heard('New', 1, 0),
        heard('Ann', 2, 60),
        heard('Bo', 3, 50),
      ]);
      phone.radio.contacts.removeWhere((c) => c[1] == 2);
      await phone.turnOn();
      expect(phone.onRadio, {1});
      expect(await phone.removed(), ['Bo', 'Ann']);
    });

    test('a setting that cannot be read counts as off', () {
      for (final raw in ['', 'nonsense', '[]', '{}', '{"days":"7"}']) {
        expect(CleanupState.decode(raw).days, 0, reason: raw);
      }
    });
  });

  test('each radio has its own choice and its own list', () async {
    final first = await connect(newAndOld());
    final second = await connect([
      heard('New', 1, 0),
      heard('Old', 2, 40),
      heard('Older', 3, 50),
    ], radioKey: List.filled(32, 0x77));
    expect(second.key, isNot(first.key));
    await second.turnOn();
    expect(second.onRadio, {1});
    expect(await second.removed(), ['Old', 'Older']);

    expect((await first.state()).days, 0);
    expect(first.onRadio, {1, 2});
    expect(await store.contact(first.key, _key(2)), isNotNull);
    now = now.add(const Duration(days: 1));
    await first.cleaner.look();
    expect(first.onRadio, {1, 2});
  });
}
