// A small file can say it is a picture of any size. Nothing that came from
// someone else may reach the phone's decoder before its size is known.
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:notoryx_core/app/link_preview.dart';
import 'package:notoryx_core/app/map_cache.dart';
import 'package:notoryx_core/app/node_look.dart';
import 'package:notoryx_core/app/photo_making.dart';
import 'package:notoryx_core/app/picture_check.dart';

import '../support/test_pictures.dart';

final class _OneTile extends Fake implements MapCachingProvider {
  _OneTile(this.bytes);

  final Uint8List bytes;

  @override
  Future<CachedMapTile?> getTile(String url) async => (
    bytes: bytes,
    metadata: CachedMapTileMetadata(
      staleAt: DateTime.timestamp(),
      lastModified: null,
      etag: null,
    ),
  );
}

void main() {
  final small = img.Image(width: 40, height: 30);
  final bomb = sizedJpeg(65000, 65000);

  test('reads the size of each kind', () {
    PictureSize? size(List<int> b) => pictureSize(Uint8List.fromList(b));
    expect(size(img.encodeJpg(small)), (
      kind: PictureKind.jpeg,
      width: 40,
      height: 30,
    ));
    expect(size(img.encodePng(small))!.width, 40);
    expect(size(img.encodeGif(small)), (
      kind: PictureKind.gif,
      width: 40,
      height: 30,
    ));
    expect(size(sizedWebp(5000, 7)), (
      kind: PictureKind.webp,
      width: 5000,
      height: 7,
    ));
  });

  test('the largest of all sizes in a file counts', () {
    // A second frame header, and a GIF frame beyond its small screen.
    final twice = Uint8List.fromList([
      ...sizedJpeg(8, 8).take(21),
      ...sizedJpeg(9000, 8).skip(2),
    ]);
    expect(pictureSize(twice)!.width, 9000);
    final gif = Uint8List.fromList([
      ...'GIF89a'.codeUnits, 1, 0, 1, 0, 0, 0, 0, //
      0x2C, 0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF, 0, 2, 0, 0x3B,
    ]);
    expect(pictureSize(gif)!.height, 0xFFFF);
  });

  test('too large, cut short or unknown is nothing', () {
    expect(checkedPicture(bomb), isNull);
    final png = img.encodePng(small);
    for (var n = 0; n < 24; n++) {
      expect(checkedPicture(png.sublist(0, n)), isNull, reason: '$n bytes');
    }
    expect(checkedPicture(Uint8List.fromList('BM......'.codeUnits)), isNull);
    expect(checkedPicture(Uint8List(0)), isNull);
    expect(checkedPicture(png), png);
    expect(checkedPicture(png, only: {PictureKind.jpeg}), isNull);
  });

  test('a grey photo is a small JPEG or damaged', () {
    PhotoProgress shown(List<int> file) => showGrey([
      (index: 0, count: 1, variant: 0, data: Uint8List.fromList(file)),
    ])!.progress;
    expect(shown(img.encodeJpg(small)), PhotoProgress.whole);
    expect(shown(sizedJpeg(4000, 4000)), PhotoProgress.damaged);
    expect(shown(img.encodePng(small)), PhotoProgress.damaged);
    expect(showGrey(const []), isNull);
  });

  test('a real one among wrong grey pieces is found', () {
    final real = img.encodeJpg(small);
    final found = showGrey([
      (index: 0, count: 1, variant: 0, data: Uint8List.fromList([1, 2])),
      (index: 0, count: 1, variant: 1, data: real),
    ]);
    expect(found!.picture, real);
  });

  test('pictures behind links, whoever fetched them', () async {
    var bytes = bomb;
    final app = ProviderContainer(
      overrides: [
        linkImageFetcherProvider.overrideWithValue((_) async => bytes),
      ],
    );
    addTearDown(app.dispose);
    expect(await app.read(linkImageProvider('https://a.test').future), isNull);
    bytes = img.encodePng(small);
    expect(await app.read(linkImageProvider('https://b.test').future), bytes);
  });

  test('a contact picture from a backup', () {
    expect(NodeLook.decode(NodePhoto(bomb).encode()), isNull);
    final jpeg = squareAvatarJpeg(img.encodePng(testPictures()['face']!))!;
    expect(NodeLook.decode(NodePhoto(jpeg).encode()), isA<NodePhoto>());
  });

  test('map tiles, fetched and saved', () async {
    Future<Uint8List> fetch(List<int> body) => OfflineTileClient(
      KeepStaleTiles(_OneTile(bomb)),
      MockClient((_) async => http.Response.bytes(body, 200)),
    ).readBytes(Uri.parse('https://tiles.test/1.png'));
    final tile = img.encodePng(img.Image(width: 256, height: 256));
    expect(await fetch(tile), tile);
    for (final bad in [
      bomb,
      sizedJpeg(2000, 2000),
      '<html>'.codeUnits,
      Uint8List(maxFetchedTileBytes + 1),
    ]) {
      await expectLater(fetch(bad), throwsA(isA<http.ClientException>()));
    }
    expect(await KeepStaleTiles(_OneTile(bomb)).getTile('x'), isNull);
    expect(await KeepStaleTiles(_OneTile(tile)).getTile('x'), isNotNull);
  });
}
