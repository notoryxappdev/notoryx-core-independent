import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notoryx_core/app/photo_making.dart';
import 'package:notoryx_core/radio/protocol/airtime.dart';
import 'package:notoryx_core/radio/protocol/colour_photo.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/radio_frames.dart';
import '../support/test_pictures.dart';

void main() {
  final radio = decodeFrame(selfInfoFrame()) as SelfInfo;
  final photos = makePhotos(
    testPictures()['red tent by a lake']!,
    PhotoShape.whole,
    0.5,
  );

  test('every look is offered, with a true preview', () {
    expect(photos.keys, PhotoLook.values);
    for (final MapEntry(key: look, value: photo) in photos.entries) {
      final shown = img.decodeImage(photo.preview)!;
      expect((shown.width, shown.height), (photo.width, photo.height));
      if (look == PhotoLook.grey) {
        expect(photo.preview, photo.bytes);
        continue;
      }
      // What others get, pixel for pixel.
      final got = assembleColour({
        for (final p in colourPieces(5, photo.bytes, recovery: false))
          parseColourPiece(p)!.index: parseColourPiece(p)!.data,
      }, colourPieces(5, photo.bytes, recovery: false).length);
      expect(got.progress, PhotoProgress.whole);
      expect(pictureAsPng(got.picture!), photo.preview);
    }
  });

  test('the cost counts the post, the spare and the radio overhead', () {
    for (final photo in photos.values) {
      final plain = photoCost(photo, radio, recovery: false, region: false);
      final spare = photoCost(photo, radio, recovery: true, region: false);
      final region = photoCost(photo, radio, recovery: false, region: true);
      final grey = photo.look == PhotoLook.grey;
      expect(spare.packets, plain.packets + (grey ? 0 : 1));
      expect(plain.bytes, photo.bytes.length);
      // More than the photo's bytes alone would take in one go.
      final alone = loraAirtime(photo.bytes.length ~/ plain.packets, radio);
      expect(plain.airtime, greaterThan(alone * plain.packets));
      expect(region.airtime, greaterThanOrEqualTo(plain.airtime));
      if (!grey) expect(spare.airtime, greaterThan(plain.airtime));
    }
  });

  test('bigger looks cost more', () {
    int packets(PhotoLook look) =>
        photoCost(photos[look]!, radio, recovery: false, region: false).packets;
    expect(packets(PhotoLook.small), lessThan(packets(PhotoLook.medium)));
    expect(packets(PhotoLook.medium), lessThan(packets(PhotoLook.large)));
  });
}
