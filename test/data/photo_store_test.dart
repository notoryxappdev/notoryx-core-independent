// Mesh photos are filed under their channel's key, go with the chat and the
// channel, and are capped; sending keeps to one channel and one region.
import 'dart:async';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/photo_making.dart' show showColour;
import 'package:notoryx_core/radio/protocol/photo_sets.dart';
import 'package:notoryx_core/radio/protocol/signed_post.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/protocol/airtime.dart';
import 'package:notoryx_core/radio/protocol/colour_photo.dart';
import 'package:notoryx_core/radio/protocol/mesh_photo.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';
import '../support/test_pictures.dart';

final _trail = List.filled(16, 0x11);

List<int> _dataFrame(List<int> payload, {int channel = 1}) => [
  ResponseCode.channelData,
  ...[0, 0, 0],
  channel,
  pathUnknown,
  ...u16(signedPostDataType),
  payload.length,
  ...payload,
];

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late FakeRadioLink link;
  late ScriptedRadio radio;
  late MeshDatabase db;
  late MeshStore store;
  late MeshSync sync;
  late String key;
  final stream = encodeColourPhoto(
    shrinkPhoto(testPictures()['face']!, ColourPhotoSize.small),
    ColourPhotoSize.small,
  );

  setUp(() async {
    link = FakeRadioLink();
    radio = ScriptedRadio(link);
    final answer = link.onSend!;
    link.onSend = (f) =>
        f[0] == CommandCode.sendChannelData ? [okFrame()] : answer(f);
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
    sync = MeshSync(RadioSession(link), store);
    key = (await sync.start(now: DateTime.utc(2026, 12, 29))).key;
  });

  tearDown(() async {
    await sync.stop();
    await db.close();
  });

  Future<List<PhotoChunk>> all() => db.select(db.photoChunks).get();

  Future<void> hear(List<int> frame) async {
    radio.queue.add(frame);
    link.emit([PushCode.messagesWaiting]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  test('a sent photo goes out as one post and its pieces', () async {
    await sync.sendColourPhoto(1, stream, hold: () => null, gap: Duration.zero);
    final post = (await db.select(db.messages).get()).single;
    final id = colourPhotoIdIn(post.body)!;
    expect(post.thread, 'c:1');
    final sent = [
      for (final f in link.sent)
        if (f[0] == CommandCode.sendChannelData) f,
    ];
    final pieces = colourPieces(id, stream, recovery: true);
    expect(sent, hasLength(pieces.length));
    for (final (i, f) in sent.indexed) {
      expect(f[1], 1);
      expect(f.sublist(5), pieces[i]);
    }
    // Kept here under the channel's key, spare piece and all.
    final file = photoFileKey(_trail, id, colour: true);
    final kept = await store.watchPhoto(key, file).first;
    expect(kept, hasLength(pieces.length));
    expect(await all(), hasLength(pieces.length));
  });

  test('without the spare piece there is one packet less', () async {
    await sync.sendColourPhoto(
      1,
      stream,
      recovery: false,
      hold: () => null,
      gap: Duration.zero,
    );
    final id = colourPhotoIdIn(
      (await db.select(db.messages).get()).single.body,
    )!;
    expect(
      link.sentCodes.where((c) => c == CommandCode.sendChannelData),
      hasLength(colourPieces(id, stream, recovery: true).length - 1),
    );
  });

  test('sending stops when another channel takes the slot', () async {
    final answer = link.onSend!;
    var pieces = 0;
    link.onSend = (f) {
      if (f[0] == CommandCode.sendChannelData) pieces++;
      return answer(f);
    };
    final sending = sync.sendColourPhoto(
      1,
      stream,
      hold: () => null,
      gap: const Duration(milliseconds: 50),
    );
    final failed = expectLater(sending, throwsStateError);
    // Before the first piece, which waits out its airtime.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await sync.leaveChannel(1);
    await failed;
    expect(pieces, 0);
  });

  test(
    'a piece leaves room for the radio to be quiet after the last',
    () async {
      final at = <int, DateTime>{};
      final answer = link.onSend!;
      link.onSend = (f) {
        at[f[0]] = DateTime.now();
        return answer(f);
      };
      final jpeg = Uint8List.fromList(List.filled(20, 7));
      await sync.sendPhoto(
        1,
        jpeg,
        hold: () => null,
        gap: const Duration(milliseconds: 1),
      );
      final airtime = loraAirtime(
        channelDataPacketBytes(photoChunks(1, jpeg).single.length),
        sync.radio!.self,
      );
      expect(airtime, greaterThan(Duration.zero));
      expect(
        at[CommandCode.sendChannelData]!.difference(
          at[CommandCode.sendChannelText]!,
        ),
        greaterThanOrEqualTo(airtime * 2 + const Duration(milliseconds: 500)),
      );
    },
  );

  test('nothing goes to an empty slot', () async {
    await expectLater(
      sync.sendColourPhoto(2, stream, hold: () => null, gap: Duration.zero),
      throwsArgumentError,
    );
    expect(await all(), isEmpty);
    expect(link.sentCodes, isNot(contains(CommandCode.sendChannelData)));
  });

  test('received pieces are filed by channel key, not slot', () async {
    final colour = colourPieces(9, stream, recovery: true);
    final grey = photoChunks(9, Uint8List.fromList(List.filled(300, 7)));
    await hear(_dataFrame(colour.first));
    await hear(_dataFrame(grey.first));
    await hear(_dataFrame(colour.first, channel: 0));
    // A slot with nothing in it.
    await hear(_dataFrame(colour.first, channel: 2));
    final files = {for (final c in await all()) c.photoId};
    expect(files, {
      photoFileKey(_trail, 9, colour: true),
      photoFileKey(_trail, 9, colour: false),
      photoFileKey(List.filled(16, 0x8b), 9, colour: true),
    });
  });

  test('photos go when their channel does, others stay', () async {
    final pieces = colourPieces(9, stream, recovery: true);
    await hear(_dataFrame(pieces.first));
    await hear(_dataFrame(pieces.first, channel: 0));
    expect(await all(), hasLength(2));
    await sync.leaveChannel(1);
    expect(
      {for (final c in await all()) c.photoId},
      {photoFileKey(List.filled(16, 0x8b), 9, colour: true)},
    );
  });

  test('photos wait while the person decides which channel to keep', () async {
    await hear(_dataFrame(colourPieces(9, stream, recovery: true).first));
    await sync.stop();
    // Another device put something else in the slot.
    final other = FakeRadioLink();
    ScriptedRadio(other).channels[1] = ('#lake', List.filled(16, 0x33));
    sync = MeshSync(RadioSession(other), store);
    await sync.start(now: DateTime.utc(2026, 12, 30));
    expect(await all(), hasLength(1));
    await sync.keepRadioChannel(1);
    expect(await all(), isEmpty);
  });

  test('photos go with their post, and when old posts are cleared', () async {
    await sync.sendColourPhoto(1, stream, hold: () => null, gap: Duration.zero);
    final post = (await db.select(db.messages).get()).single;
    await store.deleteMessages([post.id]);
    expect(await all(), isEmpty);

    await sync.sendColourPhoto(1, stream, hold: () => null, gap: Duration.zero);
    expect(await all(), isNotEmpty);
    final later = MeshStore(
      db,
      clock: () => DateTime.now().add(const Duration(days: 90)),
    );
    expect(await later.deleteOldChannelMessages(const Duration(days: 30)), 1);
    expect(await all(), isEmpty);
  });

  group('room for photos', () {
    // One piece each, which is all that counts here.
    Future<void> piece(int id, {List<int>? secret}) => store.savePhotoChunk(
      key,
      photoFileKey(secret ?? _trail, id, colour: true),
      0,
      4,
      [1],
    );
    Future<void> own(int id) => store.saveOutgoing(
      key,
      thread: 'c:1',
      body: colourCaption(id),
      sentAt: 1000 + id,
    );
    Future<Set<int>> kept() async => {
      for (final c in await all()) c.photoId & 0xFFFFFFFF,
    };

    test('a flood of pieces without posts pushes nothing else out', () async {
      await own(1);
      await piece(1);
      await hear(channelMessageFrame('Sam: ${colourCaption(2)}', channel: 1));
      await piece(2);
      await piece(3, secret: List.filled(16, 0x8b));
      for (var i = 0; i < MeshStore.photosKept + 5; i++) {
        await piece(100 + i);
      }
      final files = await kept();
      expect(files, containsAll([1, 2, 3]));
      expect(files, hasLength(3 + MeshStore.photosWithoutPost));
      expect(files, contains(100 + MeshStore.photosKept + 4));
      expect(files, isNot(contains(100)));
    });

    test('with too many, other people’s go before the person’s own', () async {
      await own(1);
      await piece(1);
      for (var i = 0; i < MeshStore.photosKept + 3; i++) {
        await store.saveIncoming(
          key,
          channelPost('Sam: ${colourCaption(100 + i)}', 5000 + i, slot: 1),
        );
        await piece(100 + i);
      }
      final files = await kept();
      expect(files, hasLength(MeshStore.photosKept));
      expect(files, contains(1));
      expect(files, isNot(contains(100)));
      expect(files, contains(100 + MeshStore.photosKept + 2));
    });

    test('one photo can’t take up room without end', () async {
      for (var count = 1; count <= 12; count++) {
        for (var i = 0; i < count; i++) {
          await store.savePhotoChunk(
            key,
            photoFileKey(_trail, 1, colour: true),
            i,
            count,
            [1],
          );
        }
      }
      expect(await all(), hasLength(MeshStore.piecesKept));
    });
  });

  group('someone else’s pieces under the same number', () {
    final file = photoFileKey(_trail, 9, colour: true);
    final pieces = colourPieces(9, stream, recovery: false);
    Future<FoundPhoto<Uint8List>?> shown() async => showColour([
      for (final c in await store.photoChunks(key, file))
        storedPiece(c.idx, c.count, c.data),
    ]);
    List<int> forged(int index, int count) => photoPiece(
      9,
      index,
      count,
      List.filled(colourPieceBytes, 0x5A),
      colour: true,
    );

    test('with another count don’t spoil it', () async {
      await hear(_dataFrame(forged(0, 1)));
      for (final p in pieces) {
        await hear(_dataFrame(p));
      }
      expect((await shown())!.progress, PhotoProgress.whole);
    });

    test('with the right count don’t either', () async {
      await hear(_dataFrame(forged(0, pieces.length)));
      await hear(_dataFrame(forged(1, pieces.length)));
      for (final p in pieces) {
        await hear(_dataFrame(p));
      }
      expect((await shown())!.progress, PhotoProgress.whole);
    });
  });

  group('a photo that stops partway', () {
    List<Uint8List> sentPieces() => [
      for (final f in link.sent)
        if (f[0] == CommandCode.sendChannelData) f.sublist(5),
    ];
    Future<Message> post() async => (await db.select(db.messages).get()).single;

    /// Makes the radio refuse every piece from number [n] on.
    void Function() refuseFrom(int n) {
      final answer = link.onSend!;
      var taken = 0;
      link.onSend = (f) => f[0] == CommandCode.sendChannelData && taken++ >= n
          ? [errorFrame(RadioErrorCode.tableFull)]
          : answer(f);
      return () => link.onSend = answer;
    }

    test('is marked as not sent, and goes on where it stopped', () async {
      final mend = refuseFrom(2);
      await expectLater(
        sync.sendColourPhoto(1, stream, hold: () => null, gap: Duration.zero),
        throwsA(isA<RadioRejected>()),
      );
      expect((await post()).status, MessageStatus.failed);
      mend();
      link.sent.clear();
      radio.sentTexts.clear();
      await sync.resend((await post()).id, gap: Duration.zero);
      final all = colourPieces(
        colourPhotoIdIn((await post()).body)!,
        stream,
        recovery: true,
      );
      expect(sentPieces(), all.skip(2).toList());
      expect(radio.sentTexts, isEmpty, reason: 'the caption is out already');
      expect((await post()).status, MessageStatus.sent);
    });

    test('goes out whole when not even its caption did', () async {
      radio.refusePosts = true;
      await expectLater(
        sync.sendPhoto(
          1,
          Uint8List.fromList(List.filled(300, 7)),
          hold: () => null,
          gap: Duration.zero,
        ),
        throwsA(isA<RadioRejected>()),
      );
      expect(sentPieces(), isEmpty);
      radio.refusePosts = false;
      await sync.resend((await post()).id, gap: Duration.zero);
      expect(radio.sentTexts, [(await post()).body]);
      expect(sentPieces(), hasLength(2));
    });

    test('is not sent after the app closed, and can go on later', () async {
      final sending = sync.sendColourPhoto(
        1,
        stream,
        hold: () => null,
        gap: const Duration(milliseconds: 10),
      );
      final cut = expectLater(sending, throwsA(anything));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      link.drop();
      await cut;
      await sync.stop();
      expect((await post()).status, MessageStatus.failed);
      link = FakeRadioLink();
      radio = ScriptedRadio(link);
      final answer = link.onSend!;
      link.onSend = (f) =>
          f[0] == CommandCode.sendChannelData ? [okFrame()] : answer(f);
      sync = MeshSync(RadioSession(link), store);
      await sync.start(now: DateTime.utc(2026, 12, 30));
      await sync.resend((await post()).id, gap: Duration.zero);
      expect(sentPieces(), isNotEmpty);
      expect((await post()).status, MessageStatus.sent);
    });

    test('stops for a call for help, and none starts during one', () async {
      PhotoStop? why;
      final answer = link.onSend!;
      link.onSend = (f) {
        // The SOS begins while the first piece goes out.
        if (f[0] == CommandCode.sendChannelData) why = PhotoStop.calling;
        return answer(f);
      };
      final stopped = throwsA(
        isA<PhotoStopped>().having((e) => e.why, 'why', PhotoStop.calling),
      );
      Future<void> send() =>
          sync.sendColourPhoto(1, stream, hold: () => why, gap: Duration.zero);
      await expectLater(send(), stopped);
      expect(sentPieces(), hasLength(1));
      final failed = await post();
      expect(failed.status, MessageStatus.failed);
      await expectLater(send(), stopped);
      await expectLater(sync.resend(failed.id, hold: () => why), stopped);
      expect(sentPieces(), hasLength(1));
      expect(await db.select(db.messages).get(), hasLength(1));
    });

    test('waits out a scan', () async {
      final answer = link.onSend!;
      link.onSend = (f) {
        if (f[0] == CommandCode.sendChannelData && sentPieces().length == 1) {
          sync.session.away = AwayReason.scanning;
        }
        return answer(f);
      };
      final sending = sync.sendColourPhoto(
        1,
        stream,
        hold: () => null,
        gap: Duration.zero,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(sentPieces(), hasLength(1));
      expect((await post()).status, MessageStatus.pending);
      sync.session.away = null;
      await sending;
      expect(
        sentPieces(),
        hasLength(colourPieces(1, stream, recovery: true).length),
      );
      expect((await post()).status, MessageStatus.sent);
    });

    test('ends quietly when its post is deleted', () async {
      final answer = link.onSend!;
      link.onSend = (f) {
        if (f[0] == CommandCode.sendChannelData && sentPieces().length == 1) {
          unawaited(post().then((m) => store.deleteMessages([m.id])));
        }
        return answer(f);
      };
      await sync.sendColourPhoto(
        1,
        stream,
        hold: () => null,
        gap: const Duration(milliseconds: 30),
      );
      expect(sentPieces().length, lessThan(3));
      expect(await store.setting('photos_left:$key'), isNull);
    });
  });
}
