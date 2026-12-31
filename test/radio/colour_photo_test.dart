import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notoryx_core/radio/protocol/colour_codec.dart';
import 'package:notoryx_core/radio/protocol/colour_photo.dart';
import 'package:notoryx_core/radio/protocol/mesh_photo.dart';
import 'package:notoryx_core/radio/protocol/signed_post.dart';

import '../support/test_pictures.dart';

img.Image asImage(RgbPicture p) => img.Image.fromBytes(
  width: p.width,
  height: p.height,
  bytes: p.rgb.buffer,
  numChannels: 3,
);

Map<int, Uint8List> byNumber(Iterable<Uint8List> pieces) => {
  for (final p in pieces.map((p) => parseColourPiece(p)!)) p.index: p.data,
};

void main() {
  final pictures = testPictures();
  final secret = List.filled(16, 7);

  test('every size stays in its packets and is closer than the grey one', () {
    final table = StringBuffer('\n');
    for (final MapEntry(key: name, value: source) in pictures.entries) {
      final truth = img.copyResize(
        source,
        width: 160,
        height: 120,
        interpolation: img.Interpolation.average,
      );
      img.Image full(img.Image small) => img.copyResize(
        small,
        width: 160,
        height: 120,
        interpolation: img.Interpolation.linear,
      );
      final jpeg = greyJpeg(source)!;
      final grey = closeness(
        truth,
        full(img.decodeJpg(jpeg)!.convert(numChannels: 3)),
      );
      table.write(
        '${name.padRight(20)} grey ${jpeg.length} bytes '
        '${photoChunks(0, jpeg).length} pieces ${grey.toStringAsFixed(1)} dB',
      );
      for (final size in ColourPhotoSize.values) {
        final small = shrinkPhoto(source, size);
        expect((small.width, small.height), (size.side, size.side * 3 ~/ 4));
        final stream = encodeColourPhoto(small, size);
        final pieces = colourPieces(1, stream);
        expect(pieces.length, lessThanOrEqualTo(size.pieces + 1));
        for (final p in pieces) {
          expect(p.length, lessThanOrEqualTo(photoPieceRoom));
        }
        final back = assembleColour(byNumber(pieces), pieces.length - 1);
        expect(back.progress, PhotoProgress.whole);
        final own = closeness(asImage(small), asImage(back.picture!));
        final whole = closeness(truth, full(asImage(back.picture!)));
        expect(own, greaterThan(22), reason: '$name ${size.name}');
        expect(whole, greaterThan(grey + 1), reason: '$name ${size.name}');
        table.write(
          ' | ${size.name} ${stream.length} b ${pieces.length} p '
          '${whole.toStringAsFixed(1)} (own size ${own.toStringAsFixed(1)})',
        );
      }
      table.writeln();
    }
    printOnFailure('$table');
    // Kept for the record: flutter test --name 'every size' -r expanded.
    // ignore: avoid_print
    if (const bool.fromEnvironment('photoTable')) print(table);
  });

  test('one lost piece is made up for, whichever it is', () {
    final small = shrinkPhoto(pictures['face']!, ColourPhotoSize.medium);
    final pieces = colourPieces(
      9,
      encodeColourPhoto(small, ColourPhotoSize.medium),
    );
    final count = pieces.length - 1;
    final whole = assembleColour(byNumber(pieces), count).picture!.rgb;
    for (var lost = 0; lost <= count; lost++) {
      final got = byNumber(pieces)..remove(lost);
      final photo = assembleColour(got, count);
      expect(photo.progress, PhotoProgress.whole, reason: 'without $lost');
      expect(photo.picture!.rgb, whole);
    }
  });

  test('the first pieces already show a rough picture', () {
    final small = shrinkPhoto(
      pictures['hills at dusk']!,
      ColourPhotoSize.large,
    );
    final pieces = colourPieces(
      9,
      encodeColourPhoto(small, ColourPhotoSize.large),
    );
    final count = pieces.length - 1;
    var last = 0.0;
    for (final n in [1, 3, count]) {
      final photo = assembleColour(byNumber(pieces.take(n)), count);
      expect(
        photo.progress,
        n == count ? PhotoProgress.whole : PhotoProgress.rough,
      );
      final close = closeness(asImage(small), asImage(photo.picture!));
      expect(close, greaterThan(last));
      last = close;
    }
    // Without the first piece there is nothing to go on.
    expect(
      assembleColour(byNumber(pieces.skip(2).take(2)), count).progress,
      PhotoProgress.waiting,
    );
    expect(assembleColour({}, count).progress, PhotoProgress.waiting);
  });

  test('pieces that do not belong together are not shown as a photo', () {
    final a = colourPieces(
      1,
      encodeColourPhoto(
        shrinkPhoto(pictures['map']!, ColourPhotoSize.small),
        ColourPhotoSize.small,
      ),
    );
    final b = colourPieces(
      1,
      encodeColourPhoto(
        shrinkPhoto(pictures['face']!, ColourPhotoSize.small),
        ColourPhotoSize.small,
      ),
    );
    final mixed = {...byNumber(a), 1: byNumber(b)[1]!};
    final photo = assembleColour(mixed, a.length - 1);
    expect(photo.progress, PhotoProgress.damaged);
    expect(photo.picture, isNull);
  });

  test('a plain picture takes one packet, and still has its spare', () {
    final plain = img.Image(width: 300, height: 300)
      ..clear(img.ColorRgb8(20, 120, 200));
    final stream = encodeColourPhoto(
      shrinkPhoto(plain, ColourPhotoSize.large),
      ColourPhotoSize.large,
    );
    final pieces = colourPieces(3, stream);
    expect(pieces, hasLength(2));
    final photo = assembleColour(byNumber([pieces.last]), 1);
    expect(photo.progress, PhotoProgress.whole);
    final p = photo.picture!;
    expect((p.width, p.height), (160, 160));
    expect(p.rgb[0], closeTo(20, 6));
    expect(p.rgb[1], closeTo(120, 6));
    expect(p.rgb[2], closeTo(200, 6));
  });

  test('photos are cut, never stretched, and turned the right way up', () {
    final wide = img.Image(width: 400, height: 100);
    Uint8List png(img.Image i) => img.encodePng(i);
    for (final (shape, size) in [
      (PhotoShape.whole, (200, 100)),
      (PhotoShape.square, (100, 100)),
      (PhotoShape.wide, (133, 100)),
      (PhotoShape.tall, (75, 100)),
    ]) {
      final cut = cutPhoto(openPhoto(png(wide))!, shape);
      expect((cut.width, cut.height), size, reason: shape.name);
    }
    img.fillRect(
      wide,
      x1: 300,
      y1: 0,
      x2: 399,
      y2: 99,
      color: img.ColorRgb8(255, 0, 0),
    );
    expect(
      cutPhoto(
        openPhoto(png(wide))!,
        PhotoShape.square,
        slide: 1,
      ).getPixel(50, 50).r,
      255,
    );
    expect(
      cutPhoto(
        openPhoto(png(wide))!,
        PhotoShape.square,
        slide: 0,
      ).getPixel(50, 50).r,
      0,
    );

    final turned = img.Image(width: 80, height: 40)
      ..exif.imageIfd.orientation = 6;
    final upright = openPhoto(img.encodeJpg(turned))!;
    expect((upright.width, upright.height), (40, 80));
    final small = shrinkPhoto(upright, ColourPhotoSize.small);
    expect((small.width, small.height), (48, 96));

    expect(openPhoto(Uint8List.fromList([1, 2, 3])), isNull);
    expect(openPhoto(Uint8List(0)), isNull);
    final huge = openPhoto(png(img.Image(width: 3000, height: 1000)))!;
    expect((huge.width, huge.height), (openPhotoSide, 213));
  });

  test('what is see-through comes out white', () {
    final clear = img.Image(width: 64, height: 64, numChannels: 4);
    expect(
      shrinkPhoto(clear, ColourPhotoSize.small).rgb.every((v) => v == 255),
      isTrue,
    );
  });

  test('older versions show the post and pass over the pieces', () {
    final caption = colourCaption(0xabc);
    expect(photoIdIn(caption), isNull);
    expect(colourPhotoIdIn(caption), 0xabc);
    expect(anyPhotoIdIn(caption), 0xabc);
    expect(anyPhotoIdIn(photoCaption(5)), 5);
    expect(colourPhotoIdIn(photoCaption(5)), isNull);
    expect(colourPhotoIdIn('📷 Colour photo of the summit'), isNull);
    final pieces = colourPieces(
      1,
      encodeColourPhoto(
        shrinkPhoto(pictures['map']!, ColourPhotoSize.small),
        ColourPhotoSize.small,
      ),
    );
    for (final p in pieces) {
      expect(parsePhotoChunk(p), isNull);
      expect(decodePostSignature(p), isNull);
    }
    final grey = photoChunks(1, greyJpeg(pictures['map']!)!);
    expect(grey.every((c) => c.length <= photoPieceRoom), isTrue);
    expect(grey.every((c) => parseColourPiece(c) == null), isTrue);
  });

  test('a photo is filed under its channel and kind', () {
    final other = List.filled(16, 8);
    final keys = {
      photoFileKey(secret, 5, colour: true),
      photoFileKey(secret, 5, colour: false),
      photoFileKey(other, 5, colour: true),
      photoFileKey(secret, 6, colour: true),
      5,
    };
    expect(keys, hasLength(5));
    expect(keys.every((k) => k > 0), isTrue);
    expect(
      photoFileChannel(photoFileKey(secret, 5, colour: true)),
      photoFileChannel(photoFileKey(secret, 0xFFFFFFFF, colour: false)),
    );
    expect(photoFileChannel(5), 0);
  });

  test('a picture made by an earlier build still decodes the same', () {
    // Phones with different versions talk to each other: if this changes,
    // the format needs a new mark at the start of its pieces.
    final picture = (
      width: 24,
      height: 16,
      rgb: Uint8List.fromList([
        for (var y = 0; y < 16; y++)
          for (var x = 0; x < 24; x++) ...[x * 10, y * 15, (x + y) * 6],
      ]),
    );
    final bytes = encodeColour(picture, 60);
    expect(
      toHex(bytes),
      '1810080f3a1bfebb72b0f703f7c6412ddf6fce41067627187b2fb2606c5722920b1f'
      '362974c15b5d46839587fa267bce9133e10720ceca71e5c123',
    );
    expect(
      sha256.convert(decodeColour(bytes)!.rgb).toString().substring(0, 16),
      '9a45d048e3fed972',
    );
  });

  group('hostile bytes', () {
    final random = math.Random(4);
    Uint8List noise(int n) =>
        Uint8List.fromList([for (var i = 0; i < n; i++) random.nextInt(256)]);

    test('never crash or hang the decoder', () {
      final watch = Stopwatch()..start();
      var slowest = 0;
      void go(Uint8List bytes) {
        for (final cut in [false, true]) {
          final before = watch.elapsedMilliseconds;
          final p = decodeColour(bytes, cut: cut);
          if (p != null) {
            expect(p.width, inInclusiveRange(minCodecSide, maxCodecSide));
            expect(p.height, inInclusiveRange(minCodecSide, maxCodecSide));
            expect(p.rgb, hasLength(p.width * p.height * 3));
          }
          slowest = math.max(slowest, watch.elapsedMilliseconds - before);
        }
      }

      for (var i = 0; i < 40; i++) {
        go(noise(random.nextInt(400)));
        final sized = noise(20 + random.nextInt(1800));
        sized[0] = 16 + random.nextInt(161);
        sized[1] = 16 + random.nextInt(161);
        sized[2] = random.nextInt(15);
        go(sized);
      }
      // The longest there can be: biggest picture, every bit, all alike.
      for (final fill in [0, 0xFF, 0x55]) {
        go(
          Uint8List.fromList([
            maxCodecSide,
            maxCodecSide,
            14,
            ...List.filled(1848, fill),
          ]),
        );
      }
      expect(decodeColour(Uint8List.fromList([255, 255, 14, 1, 2, 3])), isNull);
      expect(decodeColour(Uint8List.fromList([96, 72, 99, 1, 2, 3])), isNull);
      expect(slowest, lessThan(3000));
    });

    test('changed photos are noticed', () {
      final good = colourPieces(
        1,
        encodeColourPhoto(
          shrinkPhoto(pictures['face']!, ColourPhotoSize.small),
          ColourPhotoSize.small,
        ),
        recovery: false,
      );
      for (var i = 0; i < 30; i++) {
        final bad = [for (final p in good) Uint8List.fromList(p)];
        final piece = bad[random.nextInt(bad.length)];
        piece[9 + random.nextInt(piece.length - 9)] ^= 1 + random.nextInt(255);
        expect(
          assembleColour(byNumber(bad), good.length).progress,
          PhotoProgress.damaged,
        );
      }
    });

    test('pieces of any kind are refused or put together safely', () {
      for (var i = 0; i < 2000; i++) {
        final payload = noise(random.nextInt(200));
        if (payload.length > 9) {
          payload.setAll(0, [0x4E, 0x58, 0x03]);
          if (i.isEven) payload[8] = 1 + random.nextInt(12);
          if (i % 4 == 0) payload[7] = random.nextInt(payload[8] + 1);
        }
        final p = parseColourPiece(payload);
        if (p == null) continue;
        expect(p.count, inInclusiveRange(1, maxColourPieces));
        expect(p.index, inInclusiveRange(0, p.count));
        expect(p.data.length, lessThanOrEqualTo(colourPieceBytes));
        if (i % 40 == 0) assembleColour({p.index: p.data}, p.count);
      }
      expect(
        assembleColour({0: noise(900)}, 1).progress,
        PhotoProgress.damaged,
      );
      expect(assembleColour({40: noise(9)}, 3).progress, PhotoProgress.damaged);
      expect(assembleColour({}, 0).progress, PhotoProgress.damaged);
      expect(assembleColour({}, 9999).progress, PhotoProgress.damaged);
      expect(assembleColour({0: noise(3)}, 1).progress, PhotoProgress.damaged);
    });
  });
}

String toHex(Uint8List bytes) =>
    [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();
