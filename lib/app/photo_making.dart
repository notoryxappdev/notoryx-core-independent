/// Getting a photo ready for the mesh: picking one, trying the sizes, and
/// what each costs; and putting received ones back together. The work is
/// done away from the screen's thread.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../radio/protocol/airtime.dart';
import '../radio/protocol/colour_photo.dart';
import '../radio/protocol/mesh_photo.dart';
import '../radio/protocol/photo_sets.dart';
import '../radio/radio.dart';
import 'picture_check.dart';

export '../radio/protocol/colour_photo.dart'
    show ColourPhotoSize, PhotoProgress, PhotoShape, anyPhotoIdIn;

/// Whether there is a camera the app can take a photo with.
final photoCameraProvider = Provider<bool>(
  (ref) =>
      (Platform.isAndroid || Platform.isIOS) &&
      ImagePicker().supportsImageSource(ImageSource.camera),
);

/// Asks for a photo from the gallery, or one taken now; null if the person
/// backs out. Tests replace this.
final photoPickerProvider =
    Provider<Future<Uint8List?> Function({required bool camera})>(
      (ref) => ({required camera}) async {
        if (Platform.isAndroid || Platform.isIOS) {
          final photo = await ImagePicker().pickImage(
            source: camera ? ImageSource.camera : ImageSource.gallery,
            // Plenty for the mesh, and spares the phone a huge picture. It
            // also turns the iPhone's own format into one the app can read.
            maxWidth: 1600,
            maxHeight: 1600,
            imageQuality: 90,
            requestFullMetadata: false,
          );
          return photo?.readAsBytes();
        }
        final file = await FilePicker.pickFile(type: FileType.image);
        return file?.readAsBytes();
      },
    );

/// How a photo can go out.
enum PhotoLook {
  small(ColourPhotoSize.small),
  medium(ColourPhotoSize.medium),
  large(ColourPhotoSize.large),

  /// The first format, which older versions of this app can show too.
  grey(null);

  const PhotoLook(this.size);

  /// Null for grey.
  final ColourPhotoSize? size;
}

/// A photo ready to go out in one [look].
typedef MadePhoto = ({
  PhotoLook look,

  /// What is cut into pieces.
  Uint8List bytes,

  /// A picture file of exactly what the others get.
  Uint8List preview,
  int width,
  int height,
});

/// [photo] cut to [shape] and made in every look it fits. Null for one that
/// can't be made small enough.
Map<PhotoLook, MadePhoto> makePhotos(
  img.Image photo,
  PhotoShape shape,
  double slide,
) {
  final cut = cutPhoto(photo, shape, slide: slide);
  final out = <PhotoLook, MadePhoto>{};
  for (final look in PhotoLook.values) {
    if (look.size case final size?) {
      final bytes = encodeColourPhoto(shrinkPhoto(cut, size), size);
      // Through the same way in as a received one, so what is shown is
      // what arrives.
      final pieces = [
        for (final p in colourPieces(0, bytes, recovery: false))
          parseColourPiece(p)!.data,
      ];
      final picture = assembleColour({
        ...pieces.asMap(),
      }, pieces.length).picture!;
      out[look] = (
        look: look,
        bytes: bytes,
        preview: pictureAsPng(picture),
        width: picture.width,
        height: picture.height,
      );
    } else if (greyJpeg(cut) case final jpeg?) {
      final size = img.decodeJpg(jpeg)!;
      out[look] = (
        look: look,
        bytes: jpeg,
        preview: jpeg,
        width: size.width,
        height: size.height,
      );
    }
  }
  return out;
}

/// What sending a photo costs: every packet that goes out, the post in
/// front and the recovery piece too, and the time they are on the air. The
/// time is zero when the radio's settings make no sense.
typedef PhotoCost = ({int packets, int bytes, Duration airtime});

/// Works out [PhotoCost] for [photo] from [radio].
PhotoCost photoCost(
  MadePhoto photo,
  SelfInfo radio, {
  required bool recovery,
  required bool region,
}) {
  final grey = photo.look == PhotoLook.grey;
  final pieces = grey
      ? photoChunks(1, photo.bytes)
      : colourPieces(1, photo.bytes, recovery: recovery);
  final caption = grey ? photoCaption(1) : colourCaption(1);
  var airtime = loraAirtime(
    channelPacketBytes(
      utf8.encode(caption).length,
      utf8.encode(radio.name).length,
      region: region,
    ),
    radio,
  );
  for (final p in pieces) {
    airtime += loraAirtime(
      channelDataPacketBytes(p.length, region: region),
      radio,
    );
  }
  return (
    packets: pieces.length + 1,
    bytes: photo.bytes.length,
    airtime: airtime,
  );
}

/// Reads a picked file into a photo, or null if it isn't one.
final photoOpenerProvider = Provider<Future<img.Image?> Function(Uint8List)>(
  (ref) =>
      (bytes) => _away(() => openPhoto(bytes)),
);

/// [makePhotos], away from the screen's thread.
final photoMakerProvider =
    Provider<
      Future<Map<PhotoLook, MadePhoto>> Function(img.Image, PhotoShape, double)
    >(
      (ref) =>
          (photo, shape, slide) => _away(() => makePhotos(photo, shape, slide)),
    );

/// Puts the received pieces of a colour photo together (see [showColour]).
final photoAssemblerProvider =
    Provider<Future<FoundPhoto<Uint8List>?> Function(List<StoredPiece> pieces)>(
      (ref) =>
          (pieces) => _away(() => showColour(pieces)),
    );

/// The colour photo in [pieces] as a picture file, as far as it has come, or
/// null without any.
FoundPhoto<Uint8List>? showColour(List<StoredPiece> pieces) {
  final found = bestPhoto(pieces, assembleColour);
  return found == null
      ? null
      : (
          progress: found.progress,
          picture: switch (found.picture) {
            final picture? => pictureAsPng(picture),
            null => null,
          },
          have: found.have,
          count: found.count,
        );
}

/// The most a received grey photo may measure. They go out at [photoSide].
const maxGreySide = 2 * photoSide;

/// The grey photo in [pieces], or null without any. It has nothing to check
/// it by, but whatever isn't a small JPEG is damaged.
FoundPhoto<Uint8List>? showGrey(List<StoredPiece> pieces) =>
    bestPhoto(pieces, (choice, count) {
      final whole = assemblePhoto(choice, count);
      if (whole == null) {
        return (progress: PhotoProgress.waiting, picture: null);
      }
      final jpeg = checkedPicture(
        whole,
        maxSide: maxGreySide,
        only: const {PictureKind.jpeg},
      );
      return (
        progress: jpeg == null ? PhotoProgress.damaged : PhotoProgress.whole,
        picture: jpeg,
      );
    });

Future<T> _away<T>(T Function() work) => Isolate.run(work);
