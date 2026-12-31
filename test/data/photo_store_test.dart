// Mesh photos are filed under their channel's key, go with the chat and the
// channel, and are capped; sending keeps to one channel and one region.
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/radio/protocol/signed_post.dart';
import 'package:notoryx_core/data/data.dart';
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
    await sync.sendColourPhoto(1, stream, gap: Duration.zero);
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
    await sync.sendColourPhoto(1, stream, recovery: false, gap: Duration.zero);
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
      gap: const Duration(milliseconds: 50),
    );
    final failed = expectLater(sending, throwsStateError);
    // Before the first piece, which waits out its airtime.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await sync.leaveChannel(1);
    await failed;
    expect(pieces, 0);
  });

  test('nothing goes to an empty slot', () async {
    await expectLater(
      sync.sendColourPhoto(2, stream, gap: Duration.zero),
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
    await sync.sendColourPhoto(1, stream, gap: Duration.zero);
    final post = (await db.select(db.messages).get()).single;
    await store.deleteMessages([post.id]);
    expect(await all(), isEmpty);

    await sync.sendColourPhoto(1, stream, gap: Duration.zero);
    expect(await all(), isNotEmpty);
    final later = MeshStore(
      db,
      clock: () => DateTime.now().add(const Duration(days: 90)),
    );
    expect(await later.deleteOldChannelMessages(const Duration(days: 30)), 1);
    expect(await all(), isEmpty);
  });

  test('only so many photos are kept, the newest ones', () async {
    for (var i = 0; i < MeshStore.photosKept + 5; i++) {
      await store.savePhotoChunk(
        key,
        photoFileKey(_trail, i, colour: true),
        0,
        4,
        [1],
      );
    }
    final files = {for (final c in await all()) c.photoId};
    expect(files, hasLength(MeshStore.photosKept));
    expect(files, isNot(contains(photoFileKey(_trail, 0, colour: true))));
    expect(files, contains(photoFileKey(_trail, 204, colour: true)));
  });
}
