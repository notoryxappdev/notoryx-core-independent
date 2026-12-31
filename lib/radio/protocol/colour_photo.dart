/// Colour photos over the mesh, the second version of this app's photo
/// format (see mesh_photo.dart for the grey one).
///
/// A "📷 Colour photo #id" post says who sent it, then the picture follows
/// in numbered channel datagrams, ended by a recovery piece that stands in
/// for any one that gets lost. Older versions of this app, and other apps,
/// show the post as text and pass over the datagrams, because the mark at
/// their start isn't one they know.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

import 'colour_codec.dart';
import 'mesh_photo.dart';

const _magic = [0x4E, 0x58, 0x03]; // "NX", colour photo piece
const _headerBytes = 3 + 4 + 1 + 1;

/// Picture bytes in every piece but the last, which may hold fewer.
const colourPieceBytes = photoPieceRoom - _headerBytes;

/// The most pieces a colour photo may have, without the recovery piece.
const maxColourPieces = 12;

/// In front of the picture: how many bytes there are in all, then the start
/// of their SHA-256, so a wrong or changed piece is noticed.
const _streamHeader = 4;

/// The sizes on offer: the longest side in pixels, and how many pieces the
/// picture may fill.
enum ColourPhotoSize {
  small(96, 3),
  medium(128, 5),
  large(160, 8);

  const ColourPhotoSize(this.side, this.pieces);

  final int side;
  final int pieces;
}

/// The shapes a photo can be cut to. Nothing is ever stretched.
enum PhotoShape {
  /// As it is, unless it is more than twice as long as it is wide.
  whole(null),
  square(1),
  wide(4 / 3),
  tall(3 / 4);

  const PhotoShape(this.ratio);

  /// Width over height, or null to keep the photo's own.
  final double? ratio;
}

/// The post that goes before the pieces. Plain words, because apps that
/// can't show the picture show this.
String colourCaption(int id) =>
    '📷 Colour photo #${id.toRadixString(16).padLeft(8, '0')} '
    '(needs a newer version of the app)';

/// The photo id in a colour photo's caption, or null.
int? colourPhotoIdIn(String text) {
  final m = RegExp(r'^📷 Colour photo #([0-9a-f]{8})( \(.*\))?$')
      .firstMatch(text.trim());
  return m == null ? null : int.parse(m[1]!, radix: 16);
}

/// The id of the photo, grey or colour, that [text] is the caption of.
int? anyPhotoIdIn(String text) => photoIdIn(text) ?? colourPhotoIdIn(text);

/// What a photo's pieces are filed under on this device: its [id] together
/// with the [secret] of the channel it came on, so it belongs to that
/// channel wherever the radio keeps it, and nobody on another channel can
/// add to it.
int photoFileKey(List<int> secret, int id, {required bool colour}) {
  final hash = ByteData.sublistView(
    Uint8List.fromList(sha256.convert(secret).bytes),
  ).getUint32(0);
  // Never 0, which is what photos from before this had.
  final channel = (hash & 0x3FFFFFFF) | 1;
  return (colour ? 1 << 62 : 0) | channel << 32 | (id & 0xFFFFFFFF);
}

/// The channel part of a [photoFileKey]; 0 for a photo from before those.
int photoFileChannel(int key) => (key >> 32) & 0x3FFFFFFF;

/// The longest side a photo is kept at while it is cut and sized.
const openPhotoSide = 640;

/// [source] (any common picture format) the right way up and no bigger than
/// needed, or null if it can't be read.
img.Image? openPhoto(Uint8List source) {
  final img.Image? decoded;
  try {
    decoded = img.decodeImage(source);
  } on Object {
    return null; // A damaged file.
  }
  if (decoded == null || decoded.width < 1 || decoded.height < 1) return null;
  final photo = img.bakeOrientation(decoded);
  if (math.max(photo.width, photo.height) <= openPhotoSide) return photo;
  final wide = photo.width >= photo.height;
  return img.copyResize(
    // A picture with a colour table can't be averaged as it is.
    photo.convert(format: img.Format.uint8, numChannels: 4, withPalette: false),
    width: wide ? openPhotoSide : null,
    height: wide ? null : openPhotoSide,
    interpolation: img.Interpolation.average,
  );
}

/// [photo] cut to [shape]. [slide] picks which part stays: 0 the left or
/// top, 1 the right or bottom.
img.Image cutPhoto(img.Image photo, PhotoShape shape, {double slide = 0.5}) {
  final own = photo.width / photo.height;
  final ratio = shape.ratio ?? own.clamp(0.5, 2.0);
  final width = (photo.height * ratio).round().clamp(1, photo.width);
  final height = (photo.width / ratio).round().clamp(1, photo.height);
  final part = slide.clamp(0.0, 1.0);
  return img.copyCrop(
    photo,
    x: ((photo.width - width) * part).round(),
    y: ((photo.height - height) * part).round(),
    width: width,
    height: height,
  );
}

/// [photo] scaled to [size], as plain colours. A see-through part comes out
/// white.
RgbPicture shrinkPhoto(img.Image photo, ColourPhotoSize size) {
  final wide = photo.width >= photo.height;
  final short = math.max(
    minCodecSide,
    (size.side * math.min(photo.width, photo.height)) ~/
        math.max(photo.width, photo.height),
  );
  final (w, h) = wide ? (size.side, short) : (short, size.side);
  final small = img.copyResize(
    photo.convert(format: img.Format.uint8, numChannels: 4, withPalette: false),
    width: w,
    height: h,
    interpolation: img.Interpolation.average,
  );
  final rgb = Uint8List(w * h * 3);
  var at = 0;
  for (final p in small) {
    final a = p.a / 255;
    for (final c in [p.r, p.g, p.b]) {
      rgb[at++] = (c * a + 255 * (1 - a)).round().clamp(0, 255);
    }
  }
  return (width: w, height: h, rgb: rgb);
}

/// [picture] as the bytes that are cut into pieces, filling at most as many
/// as [size] allows.
Uint8List encodeColourPhoto(RgbPicture picture, ColourPhotoSize size) {
  final body = encodeColour(
    picture,
    size.pieces * colourPieceBytes - _streamHeader,
  );
  final total = body.length + _streamHeader;
  final check = sha256.convert(body).bytes;
  return Uint8List.fromList([
    total & 0xFF,
    total >> 8,
    check[0],
    check[1],
    ...body,
  ]);
}

/// [stream] cut into datagram payloads, with a [recovery] piece at the end.
List<Uint8List> colourPieces(int id, Uint8List stream, {bool recovery = true}) {
  final count = (stream.length / colourPieceBytes).ceil();
  if (count < 1 || count > maxColourPieces) {
    throw ArgumentError.value(stream.length, 'stream', 'length');
  }
  Uint8List piece(int index, List<int> data) =>
      photoPiece(id, index, count, data, colour: true);
  final parts = [
    for (var i = 0; i < count; i++)
      Uint8List.sublistView(
        stream,
        i * colourPieceBytes,
        math.min((i + 1) * colourPieceBytes, stream.length),
      ),
  ];
  return [
    for (final (i, part) in parts.indexed) piece(i, part),
    // One piece alone gets the same again, which is what this makes.
    if (recovery) piece(count, _mix(parts)),
  ];
}

/// Where a piece, colour or grey, says how many there are.
const pieceCountAt = _headerBytes - 1;

/// Piece [index] of [count] of a photo with [data], as it goes on the air.
Uint8List photoPiece(
  int id,
  int index,
  int count,
  List<int> data, {
  required bool colour,
}) => Uint8List.fromList([
  ...colour ? _magic : greyMagic,
  id & 0xFF,
  (id >> 8) & 0xFF,
  (id >> 16) & 0xFF,
  (id >> 24) & 0xFF,
  index,
  count,
  ...data,
]);

/// All of [parts] laid over each other with exclusive or.
Uint8List _mix(Iterable<Uint8List> parts) {
  final out = Uint8List(colourPieceBytes);
  for (final part in parts) {
    for (var i = 0; i < part.length; i++) {
      out[i] ^= part[i];
    }
  }
  return out;
}

/// [payload] as a piece of a colour photo, or null. The recovery piece has
/// the number after the last.
PhotoPiece? parseColourPiece(Uint8List payload) {
  if (payload.length <= _headerBytes) return null;
  for (var i = 0; i < 3; i++) {
    if (payload[i] != _magic[i]) return null;
  }
  final id = ByteData.sublistView(payload, 3, 7).getUint32(0, Endian.little);
  final (index, count) = (payload[7], payload[8]);
  final data = Uint8List.sublistView(payload, _headerBytes);
  if (count < 1 || count > maxColourPieces || index > count) return null;
  // Only the last piece of the picture may be short.
  if (data.length > colourPieceBytes ||
      (index != count - 1 && data.length != colourPieceBytes)) {
    return null;
  }
  return (id: id, index: index, count: count, data: data);
}

/// How far a photo has come together.
enum PhotoProgress {
  /// Nothing can be shown yet.
  waiting,

  /// The start of it is here, so it shows, without its fine detail.
  rough,

  /// All here.
  whole,

  /// All here, but the pieces don't belong together.
  damaged,
}

/// A colour photo as far as its pieces allow.
typedef ColourPhoto = ({PhotoProgress progress, RgbPicture? picture});

/// Puts together the photo in [pieces] (data by number), of which there are
/// [count] without the recovery piece. Safe with any pieces at all.
ColourPhoto assembleColour(Map<int, Uint8List> pieces, int count) {
  const nothing = (progress: PhotoProgress.waiting, picture: null);
  const damaged = (progress: PhotoProgress.damaged, picture: null);
  if (count < 1 || count > maxColourPieces) return damaged;
  for (final MapEntry(:key, :value) in pieces.entries) {
    if (key < 0 || key > count || value.length > colourPieceBytes) {
      return damaged;
    }
  }
  final have = <int, Uint8List>{for (var i = 0; i < count; i++) i: ?pieces[i]};
  if (pieces[count] case final spare? when have.length == count - 1) {
    final lost = [
      for (var i = 0; i < count; i++)
        if (!have.containsKey(i)) i,
    ].single;
    have[lost] = _mix([...have.values, spare]);
  }
  final start = BytesBuilder();
  var next = 0;
  for (; have.containsKey(next); next++) {
    start.add(have[next]!);
  }
  final bytes = start.takeBytes();
  if (bytes.length < _streamHeader + codecHeaderBytes) {
    return have.length == count ? damaged : nothing;
  }
  final total = bytes[0] | bytes[1] << 8;
  if (total <= (count - 1) * colourPieceBytes ||
      total > count * colourPieceBytes) {
    return damaged;
  }
  final whole = next == count;
  if (whole) {
    if (bytes.length < total) return damaged;
    final body = Uint8List.sublistView(bytes, _streamHeader, total);
    final check = sha256.convert(body).bytes;
    if (check[0] != bytes[2] || check[1] != bytes[3]) return damaged;
    final picture = decodeColour(body);
    return picture == null
        ? damaged
        : (progress: PhotoProgress.whole, picture: picture);
  }
  final picture = decodeColour(
    Uint8List.sublistView(bytes, _streamHeader),
    cut: true,
  );
  return picture == null
      ? damaged
      : (progress: PhotoProgress.rough, picture: picture);
}

/// [picture] as a PNG file, for showing.
Uint8List pictureAsPng(RgbPicture picture) => img.encodePng(
  img.Image.fromBytes(
    width: picture.width,
    height: picture.height,
    bytes: picture.rgb.buffer,
    numChannels: 3,
  ),
);
