import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/message_filters.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/open_check_ins.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/shared_items.dart';
import 'package:notoryx_core/app/spam_filter.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/protocol/open_check_in.dart';
import 'package:notoryx_core/radio/protocol/signed_post.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

/// A check-in datagram's payload, laid out as the format says.
List<int> checkInBytes({
  int version = 1,
  int kind = 1,
  int status = 1,
  int? flags,
  int id = 0x0A1B,
  int sentAt = 1798620000,
  List<int> key = const [0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6],
  double? latitude,
  double? longitude,
  List<int>? nameBytes,
  String name = 'Sam',
  List<int>? noteBytes,
  String note = '',
}) {
  final n = nameBytes ?? utf8.encode(name);
  return [
    version,
    kind,
    status,
    flags ?? (latitude == null ? 0 : 1),
    ...u16(id),
    ...u32(sentAt),
    ...key,
    if (latitude != null) ...[
      ...i32((latitude * 1e6).round()),
      ...i32((longitude! * 1e6).round()),
    ],
    n.length,
    ...n,
    ...noteBytes ?? utf8.encode(note),
  ];
}

/// The frame a radio hands over for a channel datagram.
List<int> channelDataFrame(
  List<int> payload, {
  int channel = 1,
  int dataType = openCheckInDataType,
}) => [
  ResponseCode.channelData,
  ...[0, 0, 0],
  channel,
  pathUnknown,
  ...u16(dataType),
  payload.length,
  ...payload,
];

class _Connection extends ConnectionController {
  _Connection(this._first);

  final RadioConnectionState _first;

  @override
  RadioConnectionState build() => _first;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  TestWidgetsFlutterBinding.ensureInitialized();

  group('reading a datagram', () {
    test('with a position, a name and a note', () {
      final c = OpenCheckIn.parse(
        checkInBytes(
          status: 2,
          kind: 7,
          latitude: 46.5,
          longitude: -7.25,
          note: 'Twisted ankle',
        ),
      )!;
      expect(c.status, OpenCheckInStatus.needsHelp);
      expect(c.kind, 7);
      expect(c.id, 0x0A1B);
      expect(c.tag, '0A1B');
      expect(c.sentAt, 1798620000);
      expect(c.senderPrefix, 'a1b2c3d4e5f6');
      expect(c.latitude, 46.5);
      expect(c.longitude, -7.25);
      expect(c.name, 'Sam');
      expect(c.sender, 'Sam');
      expect(c.note, 'Twisted ankle');
      expect(
        c.text,
        'CHECK-IN: Needs help. Twisted ankle 46.500000,-7.250000 [fs:0A1B]',
      );
      // The chat offers "Show on map" for what this finds.
      expect(sharedPosition(c.text)!.latitude, 46.5);
      expect(sharedPosition(c.text)!.longitude, -7.25);
    });

    test('with nothing but a status', () {
      final c = OpenCheckIn.parse(checkInBytes(name: '', id: 7))!;
      expect(c.latitude, isNull);
      expect(c.name, isEmpty);
      expect(c.sender, 'A1B2C3D4E5F6');
      expect(c.note, isEmpty);
      expect(c.text, 'CHECK-IN: Safe. [fs:0007]');
    });

    test('every status has its words', () {
      expect(
        [
          for (var s = 1; s <= 4; s++)
            OpenCheckIn.parse(checkInBytes(status: s))!.status.words,
        ],
        ['Safe', 'Needs help', 'On the way', 'At the meeting point'],
      );
    });

    test('cut short at any length it is dropped, never thrown', () {
      for (final withPosition in [false, true]) {
        final full = checkInBytes(
          latitude: withPosition ? 1.5 : null,
          longitude: withPosition ? 2.5 : null,
          name: 'Ridge Relay',
          note: 'All well here',
        );
        // Everything up to the end of the name has to be there.
        final needed = full.length - 'All well here'.length;
        for (var length = 0; length <= full.length; length++) {
          final got = OpenCheckIn.parse(full.sublist(0, length));
          if (length < needed) {
            expect(got, isNull, reason: 'length $length');
          } else {
            expect(got, isNotNull, reason: 'length $length');
            expect(got!.name, 'Ridge Relay');
            expect(
              got.note,
              'All well here'.substring(0, length - needed).trim(),
            );
          }
        }
      }
    });

    test('a note cut inside a character is dropped', () {
      final full = checkInBytes(note: 'Café');
      expect(OpenCheckIn.parse(full), isNotNull);
      expect(OpenCheckIn.parse(full.sublist(0, full.length - 1)), isNull);
    });

    test('malformed or unknown ones are dropped', () {
      expect(OpenCheckIn.parse(const []), isNull);
      expect(OpenCheckIn.parse(checkInBytes(version: 2)), isNull);
      expect(OpenCheckIn.parse(checkInBytes(version: 0)), isNull);
      expect(OpenCheckIn.parse(checkInBytes(status: 0)), isNull);
      expect(OpenCheckIn.parse(checkInBytes(status: 5)), isNull);
      expect(OpenCheckIn.parse(checkInBytes(id: 0)), isNull);
      expect(OpenCheckIn.parse(checkInBytes(flags: 2)), isNull);
      expect(OpenCheckIn.parse(checkInBytes(flags: 0x81)), isNull);
      expect(
        OpenCheckIn.parse(checkInBytes(nameBytes: List.filled(25, 0x41))),
        isNull,
      );
      expect(
        OpenCheckIn.parse(checkInBytes(nameBytes: List.filled(24, 0x41))),
        isNotNull,
      );
      expect(
        OpenCheckIn.parse(checkInBytes(noteBytes: List.filled(81, 0x41))),
        isNull,
      );
      expect(
        OpenCheckIn.parse(checkInBytes(noteBytes: List.filled(80, 0x41))),
        isNotNull,
      );
      expect(OpenCheckIn.parse(checkInBytes(nameBytes: [0xFF, 0xFE])), isNull);
      expect(OpenCheckIn.parse(checkInBytes(noteBytes: [0xC3])), isNull);
      expect(
        OpenCheckIn.parse(checkInBytes(latitude: 91, longitude: 0)),
        isNull,
      );
      expect(
        OpenCheckIn.parse(checkInBytes(latitude: 0, longitude: -181)),
        isNull,
      );
      // The flag says a position follows, and it doesn't.
      expect(OpenCheckIn.parse(checkInBytes(flags: 1, name: 'Sam')), isNull);
    });

    test('names and notes are cleaned up', () {
      final c = OpenCheckIn.parse(
        checkInBytes(name: 'Sam: \u0007Base\n', note: 'line one\r\nline two'),
      )!;
      expect(c.name, 'Sam Base');
      expect(c.note, 'line one line two');
    });

    test('random bytes never throw', () {
      final random = Random(46);
      for (var i = 0; i < 5000; i++) {
        final bytes = [
          // Often a right start, so the later fields get tried too.
          if (i.isEven) ...[1, random.nextInt(4), 1 + random.nextInt(4)],
          for (var n = random.nextInt(120); n > 0; n--) random.nextInt(256),
        ];
        final got = OpenCheckIn.parse(bytes);
        if (got != null) {
          expect(got.id, isNot(0));
          expect(openCheckInTextId(got.text), got.id);
        }
      }
    });
  });

  group('reading the text twin', () {
    test('finds the id only in a text that starts and ends right', () {
      expect(openCheckInTextId('CHECK-IN: Safe. [fs:0A1B]'), 0x0A1B);
      expect(openCheckInTextId('CHECK-IN: all fine [fs:00ff] '), 0xFF);
      expect(openCheckInTextId('CHECK-IN: Safe. [fs:0000]'), isNull);
      expect(openCheckInTextId('CHECK-IN: Safe.'), isNull);
      expect(openCheckInTextId('Safe. [fs:0A1B]'), isNull);
      expect(openCheckInTextId('CHECK-IN: Safe. [fs:0A1B] and more'), isNull);
      expect(openCheckInTextId('CHECK-IN: Safe. [fs:XYZ1]'), isNull);
      expect(openCheckInTextId('Check-in: I’m OK. [fs:0A1B]'), isNull);
    });

    test('reads the status from words it knows', () {
      OpenCheckInStatus? status(String words) =>
          openCheckInTextStatus('CHECK-IN: $words [fs:0001]');
      expect(status('Safe.'), OpenCheckInStatus.safe);
      expect(status('NEEDS HELP now'), OpenCheckInStatus.needsHelp);
      expect(status('Need help'), OpenCheckInStatus.needsHelp);
      expect(status('On the way.'), OpenCheckInStatus.onTheWay);
      expect(status('At the meeting point.'), OpenCheckInStatus.atMeetingPoint);
      expect(status('Something else'), isNull);
      // Only the exact words are a call for help.
      expect(status('NEEDS HELP.'), OpenCheckInStatus.needsHelp);
      expect(status('Needless to say, buy now'), isNull);
      expect(status('Need a lift'), isNull);
      expect(status('Needs helpers for the stall'), isNull);
      expect(
        openCheckInNeedsHelp('CHECK-IN: Needless offers [fs:0001]'),
        isFalse,
      );
      expect(openCheckInTextStatus('Needs help'), isNull);
      expect(openCheckInNeedsHelp('CHECK-IN: Needs help. [fs:0001]'), isTrue);
      expect(openCheckInNeedsHelp('CHECK-IN: Safe. [fs:0001]'), isFalse);
      expect(openCheckInNeedsHelp('Needs help'), isFalse);
    });

    test('a position goes in before the id, once', () {
      final added = openCheckInWithPosition(
        'CHECK-IN: Safe. At the hut [fs:0A1B]',
        46.5,
        -7.25,
      );
      expect(added, 'CHECK-IN: Safe. At the hut 46.500000,-7.250000 [fs:0A1B]');
      expect(openCheckInTextId(added), 0x0A1B);
      expect(openCheckInWithPosition(added, 1, 2), added);
    });
  });

  group('no filter hides safety traffic', () {
    Message post(String body, int id) => Message(
      id: id,
      radioKey: 'r',
      kind: MessageKind.channel,
      thread: 'c:1',
      outgoing: false,
      body: body,
      senderName: 'Sam',
      sentAt: 0,
      storedAt: 0,
      status: MessageStatus.values.first,
      attempts: 0,
      textType: 0,
    );

    test('a call for help from another app, and this app’s own texts', () {
      for (final body in [
        'CHECK-IN: Needs help. [fs:0A1B]',
        'Check-in: I’m OK. Position 46.50000,7.25000',
        'SOS - I need help. Position unknown.',
        'I’m safe now - SOS over. Position unknown.',
        'Missed check-in (due 09:00). No reply from me. Last known position unknown.',
      ]) {
        expect(neverHidden(body), isTrue, reason: body);
        expect(canHide(post(body, 1)), isFalse, reason: body);
        expect(
          spamRepeats([for (var i = 1; i <= 5; i++) post(body, i)]),
          isEmpty,
          reason: body,
        );
      }
    });

    test('other check-ins and ordinary posts can still be hidden', () {
      for (final body in ['CHECK-IN: Safe. [fs:0A1B]', 'Buy now']) {
        expect(neverHidden(body), isFalse, reason: body);
        expect(canHide(post(body, 1)), isTrue, reason: body);
        expect(spamRepeats([for (var i = 1; i <= 4; i++) post(body, i)]), {
          3,
          4,
        }, reason: body);
      }
    });
  });

  group('showing them', () {
    late MeshDatabase db;
    late MeshStore store;
    late DateTime now;
    late OpenCheckIns checkIns;
    // The test radio's key starts 01 02 03 04 05 06.
    final self = decodeFrame(selfInfoFrame()) as SelfInfo;
    final radioKey = self.publicKey.hex;
    const thread = 'c:1';

    setUp(() async {
      now = DateTime.utc(2026, 12, 30, 9);
      db = MeshDatabase.inMemory();
      store = MeshStore(db, clock: () => now);
      checkIns = OpenCheckIns(store, clock: () => now);
      await store.rememberRadio(self);
      addTearDown(db.close);
    });

    int seconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

    ChannelData data(List<int> payload, {int channel = 1}) =>
        decodeFrame(channelDataFrame(payload, channel: channel)) as ChannelData;

    Future<List<Message>> shown() =>
        store.channelPosts(radioKey: radioKey, thread: thread);

    test('one becomes a channel message nobody vouches for', () async {
      final stored = await checkIns.heard(
        radioKey,
        data(
          checkInBytes(
            status: 3,
            sentAt: seconds(now) - 60,
            latitude: 46.5,
            longitude: 7.25,
            note: 'Back by five',
          ),
        ),
      );
      expect(stored, isNotNull);
      final [m] = await shown();
      expect(m.id, stored!.id);
      expect(m.kind, MessageKind.channel);
      expect(m.senderName, 'Sam');
      expect(
        m.body,
        'CHECK-IN: On the way. Back by five 46.500000,7.250000 [fs:0A1B]',
      );
      expect(m.sentAt, seconds(now) - 60);
      expect(m.outgoing, isFalse);
      expect(m.signer, isNull);
      expect(m.signatureValid, isNull);
    });

    test('with no name the sender is the start of the key', () async {
      await checkIns.heard(radioKey, data(checkInBytes(name: '')));
      expect((await shown()).single.senderName, 'A1B2C3D4E5F6');
    });

    test('a time more than a day off gives way to when it came', () async {
      await checkIns.heard(
        radioKey,
        data(checkInBytes(id: 1, sentAt: seconds(now) - 86400 - 60)),
      );
      await checkIns.heard(
        radioKey,
        data(checkInBytes(id: 2, sentAt: seconds(now) + 86400 + 60)),
      );
      await checkIns.heard(
        radioKey,
        data(checkInBytes(id: 3, sentAt: seconds(now) - 86400 + 60)),
      );
      expect(
        [for (final m in await shown()) m.sentAt],
        [seconds(now), seconds(now), seconds(now) - 86400 + 60],
      );
    });

    test('malformed ones, other data types and your own are dropped', () async {
      expect(await checkIns.heard(radioKey, data(const [1, 2, 3])), isNull);
      expect(
        await checkIns.heard(radioKey, data(checkInBytes(status: 9))),
        isNull,
      );
      expect(
        await checkIns.heard(
          radioKey,
          decodeFrame(channelDataFrame(checkInBytes(), dataType: 0xFF47))
              as ChannelData,
        ),
        isNull,
      );
      expect(
        await checkIns.heard(
          radioKey,
          data(checkInBytes(key: const [1, 2, 3, 4, 5, 6])),
        ),
        isNull,
      );
      expect(await shown(), isEmpty);
    });

    test('the same datagram twice is shown once', () async {
      final bytes = checkInBytes(sentAt: seconds(now) - 86400 * 3);
      expect(await checkIns.heard(radioKey, data(bytes)), isNotNull);
      now = now.add(const Duration(minutes: 5));
      expect(await checkIns.heard(radioKey, data(bytes)), isNull);
      expect(await shown(), hasLength(1));
    });

    test('a datagram adds its position to the text that came first', () async {
      final text = channelPost(
        'Sam: CHECK-IN: Needs help. Stuck at the ford [fs:0A1B]',
        seconds(now),
        slot: 1,
      );
      expect(await checkIns.alreadyShown(radioKey, text), isFalse);
      await store.saveIncoming(radioKey, text);
      now = now.add(const Duration(minutes: 1));
      final stored = await checkIns.heard(
        radioKey,
        data(checkInBytes(status: 2, latitude: 46.5, longitude: 7.25)),
      );
      expect(stored, isNull);
      final [m] = await shown();
      expect(
        m.body,
        'CHECK-IN: Needs help. Stuck at the ford 46.500000,7.250000 [fs:0A1B]',
      );
      // A third copy changes nothing more.
      await checkIns.heard(
        radioKey,
        data(checkInBytes(status: 2, latitude: 1, longitude: 2)),
      );
      expect((await shown()).single.body, m.body);
    });

    test('the text that comes after its datagram is not shown again', () async {
      await checkIns.heard(radioKey, data(checkInBytes()));
      now = now.add(const Duration(minutes: 30));
      expect(
        await checkIns.alreadyShown(
          radioKey,
          channelPost('Sam: CHECK-IN: SAFE [fs:0a1b]', seconds(now), slot: 1),
        ),
        isTrue,
      );
      // Another id, another channel and ordinary posts are let through.
      for (final post in [
        channelPost('Sam: CHECK-IN: SAFE [fs:0A1C]', seconds(now), slot: 1),
        channelPost('Sam: CHECK-IN: SAFE [fs:0A1B]', seconds(now)),
        channelPost('Sam: see you there', seconds(now), slot: 1),
      ]) {
        expect(await checkIns.alreadyShown(radioKey, post), isFalse);
      }
    });

    test('a stranger using the id first hides nobody’s call', () async {
      final theirs = channelPost(
        'Mal: CHECK-IN: Safe. [fs:0A1B]',
        seconds(now),
        slot: 1,
      );
      await store.saveIncoming(radioKey, theirs);
      // Sam's real one, with the same number, still comes through whole.
      final text = channelPost(
        'Sam: CHECK-IN: Needs help. [fs:0A1B]',
        seconds(now),
        slot: 1,
      );
      expect(await checkIns.alreadyShown(radioKey, text), isFalse);
      final stored = await checkIns.heard(
        radioKey,
        data(
          checkInBytes(
            status: 2,
            sentAt: seconds(now),
            latitude: 46.5,
            longitude: 7.25,
          ),
        ),
      );
      expect(stored, isNotNull);
      expect(stored!.senderName, 'Sam');
      expect(stored.body, 'CHECK-IN: Needs help. 46.500000,7.250000 [fs:0A1B]');
      // The stranger's message was left as it was.
      final posts = await shown();
      expect(posts, hasLength(2));
      expect(posts.first.body, 'CHECK-IN: Safe. [fs:0A1B]');
      // Now Sam's own text is the twin of what is shown.
      expect(await checkIns.alreadyShown(radioKey, text), isTrue);
    });

    test('a new status under the same id is shown too', () async {
      await checkIns.heard(radioKey, data(checkInBytes(sentAt: seconds(now))));
      now = now.add(const Duration(minutes: 10));
      expect(
        await checkIns.alreadyShown(
          radioKey,
          channelPost(
            'Sam: CHECK-IN: Needs help. [fs:0A1B]',
            seconds(now),
            slot: 1,
          ),
        ),
        isFalse,
      );
      expect(
        await checkIns.heard(
          radioKey,
          data(checkInBytes(status: 2, sentAt: seconds(now))),
        ),
        isNotNull,
      );
      expect(await shown(), hasLength(2));
    });

    test('nobody else can put a position on a message', () async {
      await store.saveIncoming(
        radioKey,
        channelPost(
          'Sam: CHECK-IN: Needs help. [fs:0A1B]',
          seconds(now),
          slot: 1,
        ),
      );
      // Same number and status, another name: a message of its own.
      final stored = await checkIns.heard(
        radioKey,
        data(
          checkInBytes(
            status: 2,
            name: 'Mal',
            sentAt: seconds(now),
            latitude: 1,
            longitude: 2,
          ),
        ),
      );
      expect(stored?.senderName, 'Mal');
      final posts = await shown();
      expect(posts.first.senderName, 'Sam');
      expect(posts.first.body, 'CHECK-IN: Needs help. [fs:0A1B]');
    });

    test('a position that comes late is not added', () async {
      await store.saveIncoming(
        radioKey,
        channelPost(
          'Sam: CHECK-IN: Needs help. [fs:0A1B]',
          seconds(now),
          slot: 1,
        ),
      );
      now = now.add(const Duration(minutes: 2, seconds: 1));
      final stored = await checkIns.heard(
        radioKey,
        data(
          checkInBytes(
            status: 2,
            sentAt: seconds(now),
            latitude: 1,
            longitude: 2,
          ),
        ),
      );
      // Still the same check-in, so it isn't shown twice.
      expect(stored, isNull);
      expect((await shown()).single.body, 'CHECK-IN: Needs help. [fs:0A1B]');
    });

    test('after an hour the same id is a new check-in', () async {
      await checkIns.heard(radioKey, data(checkInBytes(sentAt: seconds(now))));
      now = now.add(const Duration(minutes: 61));
      expect(
        await checkIns.alreadyShown(
          radioKey,
          channelPost('Sam: CHECK-IN: Safe. [fs:0A1B]', seconds(now), slot: 1),
        ),
        isFalse,
      );
      expect(
        await checkIns.heard(
          radioKey,
          data(checkInBytes(sentAt: seconds(now))),
        ),
        isNotNull,
      );
      expect(await shown(), hasLength(2));
    });
  });

  group('off the radio', () {
    late MeshDatabase db;
    late MeshStore store;
    late FakeRadioLink link;
    late ScriptedRadio radio;
    late MeshSync sync;
    late FakeNotifier notifier;
    late String key;
    late Duration ahead;
    final announced = <Message>[];
    const thread = 'c:1';

    setUp(() async {
      ahead = Duration.zero;
      announced.clear();
      notifier = FakeNotifier();
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      link = FakeRadioLink();
      radio = ScriptedRadio(link);
      sync = MeshSync(RadioSession(link), store);
      final connected = await sync.start();
      key = connected.key;
      final listening = sync.incoming.listen(announced.add);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          storeProvider.overrideWithValue(store),
          messageNotifierProvider.overrideWithValue(notifier),
          foregroundCheckProvider.overrideWithValue(() => false),
          safetyClockProvider.overrideWithValue(
            () => DateTime.now().add(ahead),
          ),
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
        await listening.cancel();
        await sync.stop();
        await db.close();
      });
    });

    int nowSeconds() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

    Future<void> receive(List<List<int>> frames) async {
      radio.queue.addAll(frames);
      link.emit([PushCode.messagesWaiting]);
      await pumpEventQueue(times: 200);
    }

    Future<List<Message>> shown() =>
        store.channelPosts(radioKey: key, thread: thread);

    test('datagram then text gives one message, announced once', () async {
      await receive([
        channelDataFrame(
          checkInBytes(sentAt: nowSeconds(), latitude: 46.5, longitude: 7.25),
        ),
        channelMessageFrame('Sam: CHECK-IN: Safe. [fs:0A1B]', channel: 1),
      ]);
      final [m] = await shown();
      expect(m.senderName, 'Sam');
      expect(m.body, 'CHECK-IN: Safe. 46.500000,7.250000 [fs:0A1B]');
      expect([for (final a in announced) a.id], [m.id]);
      expect(notifier.shown, hasLength(1));
    });

    test('text then datagram gives one message with the position', () async {
      await receive([
        channelMessageFrame('Sam: CHECK-IN: Safe. [fs:0A1B]', channel: 1),
      ]);
      await receive([
        channelDataFrame(
          checkInBytes(sentAt: nowSeconds(), latitude: 46.5, longitude: 7.25),
        ),
      ]);
      final [m] = await shown();
      expect(m.body, 'CHECK-IN: Safe. 46.500000,7.250000 [fs:0A1B]');
      expect(announced, hasLength(1));
    });

    test('this radio’s own and broken ones change nothing', () async {
      await receive([
        // The scripted radio's key starts 01 02 03 04 05 06.
        channelDataFrame(checkInBytes(key: const [1, 2, 3, 4, 5, 6])),
        channelDataFrame(const [1, 1]),
        channelDataFrame(checkInBytes(status: 77)),
      ]);
      expect(await shown(), isEmpty);
      expect(announced, isEmpty);
      expect(notifier.shown, isEmpty);
    });

    test('a call for help notifies even in a muted channel', () async {
      await store.setAlerts(key, thread, ChatAlerts.none);
      await receive([
        channelDataFrame(checkInBytes(id: 1, sentAt: nowSeconds())),
        channelMessageFrame('Ridge: hello all', channel: 1),
      ]);
      expect(notifier.shown, isEmpty);
      await receive([
        channelDataFrame(
          checkInBytes(id: 2, status: 2, sentAt: nowSeconds(), note: 'Hurt'),
        ),
      ]);
      final [n] = notifier.shown;
      expect(n.body, 'Sam: CHECK-IN: Needs help. Hurt [fs:0002]');
      expect(n.kind, AlertKind.safety);
    });

    test('a muted channel is broken into once in five minutes', () async {
      await store.setAlerts(key, thread, ChatAlerts.none);
      await store.setAlerts(key, 'c:2', ChatAlerts.none);
      await receive([
        channelMessageFrame('Kim: CHECK-IN: NEED HELP [fs:0003]', channel: 1),
      ]);
      expect(notifier.shown, hasLength(1));
      // More of them, under other numbers and names, stay quiet but are
      // all kept and shown in the chat.
      await receive([
        for (var i = 4; i < 9; i++)
          channelMessageFrame(
            'Mal $i: CHECK-IN: Needs help. [fs:000$i]',
            channel: 1,
          ),
      ]);
      expect(notifier.shown, hasLength(1));
      expect(await shown(), hasLength(6));
      // Another channel has its own count.
      await receive([
        channelMessageFrame('Lee: CHECK-IN: Need help [fs:0010]', channel: 2),
      ]);
      expect(notifier.shown, hasLength(2));
      ahead = const Duration(minutes: 5, seconds: 1);
      await receive([
        channelMessageFrame('Sam: CHECK-IN: Needs help [fs:0011]', channel: 1),
      ]);
      expect(notifier.shown, hasLength(3));
    });

    test('in a channel that isn’t muted every call for help alerts', () async {
      await receive([
        channelMessageFrame('Kim: CHECK-IN: NEED HELP [fs:0003]', channel: 1),
        channelMessageFrame('Lee: CHECK-IN: Need help [fs:0004]', channel: 1),
      ]);
      expect(notifier.shown, hasLength(2));
    });

    test('a dropped twin leaves nothing waiting for it', () async {
      // A signature for a post sent at the time the test frames carry.
      final signature = encodePostSignature((
        sentAt: 1700000000,
        signer: Uint8List(32),
        signature: Uint8List(64),
      ));
      await receive([
        channelDataFrame(checkInBytes(sentAt: nowSeconds())),
        channelDataFrame(signature, dataType: signedPostDataType),
      ]);
      expect(sync.keptForPosts, 1);
      await receive([
        channelMessageFrame('Sam: CHECK-IN: Safe. [fs:0A1B]', channel: 1),
      ]);
      expect(await shown(), hasLength(1));
      expect(sync.keptForPosts, 0);
    });
  });
}
