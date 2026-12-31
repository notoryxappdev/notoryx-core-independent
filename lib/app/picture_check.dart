/// A look at a picture's size before anything draws it.
///
/// A few bytes can say they are a picture of a gigabyte, and the phone's own
/// decoder makes that much room without asking. So whatever came from
/// someone else, over the mesh or from the internet, is read here first.
/// Only the sizes a file gives are read, every place it gives one.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

enum PictureKind { jpeg, png, gif, webp }

/// What a picture says about itself: the widest and highest of the whole
/// and all of its frames.
typedef PictureSize = ({PictureKind kind, int width, int height});

/// The most dots a picture from the internet may have, about what a phone's
/// camera makes. Four bytes each once drawn.
const maxPictureDots = 16 * 1000 * 1000;

/// The most a map tile measures across.
const maxTileSide = 1024;

/// The most bytes of one map tile.
const maxFetchedTileBytes = 4 * 1000 * 1000;

/// [bytes] if they are a picture of a known kind that is no larger than
/// [maxSide] either way and has no more than [maxDots], else null.
Uint8List? checkedPicture(
  Uint8List? bytes, {
  int maxSide = 1 << 14,
  int maxDots = maxPictureDots,
  Set<PictureKind>? only,
}) {
  if (bytes == null) return null;
  final size = pictureSize(bytes);
  if (size == null ||
      size.width < 1 ||
      size.height < 1 ||
      size.width > maxSide ||
      size.height > maxSide ||
      size.width * size.height > maxDots ||
      !(only?.contains(size.kind) ?? true)) {
    return null;
  }
  return bytes;
}

/// The size [bytes] give, or null when they are no picture of a kind known
/// here, or a broken one.
PictureSize? pictureSize(Uint8List bytes) {
  try {
    if (_starts(bytes, const [0xFF, 0xD8, 0xFF])) return _jpeg(bytes);
    if (_starts(bytes, const [0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10])) {
      return _png(bytes);
    }
    if (_says(bytes, 0, 'GIF8')) return _gif(bytes);
    if (_says(bytes, 0, 'RIFF') && _says(bytes, 8, 'WEBP')) {
      return _webp(bytes);
    }
  } on RangeError {
    return null; // It ends too early.
  }
  return null;
}

bool _starts(Uint8List b, List<int> with_, [int at = 0]) {
  if (b.length < at + with_.length) return false;
  for (var i = 0; i < with_.length; i++) {
    if (b[at + i] != with_[i]) return false;
  }
  return true;
}

bool _says(Uint8List b, int at, String text) => _starts(b, text.codeUnits, at);

/// Keeps the largest of all sizes seen.
final class _Largest {
  _Largest(this._bytes) : _data = ByteData.sublistView(_bytes);

  final Uint8List _bytes;
  final ByteData _data;
  int width = 0;
  int height = 0;

  void see(int w, int h) {
    width = math.max(width, w);
    height = math.max(height, h);
  }

  int u8(int at) => _bytes[at];
  int big16(int at) => _data.getUint16(at);
  int big32(int at) => _data.getUint32(at);
  int small16(int at) => _data.getUint16(at, Endian.little);
  int small32(int at) => _data.getUint32(at, Endian.little);
  int small24(int at) => small16(at) | u8(at + 2) << 16;

  PictureSize? as(PictureKind kind) => width == 0 || height == 0
      ? null
      : (kind: kind, width: width, height: height);
}

PictureSize? _jpeg(Uint8List bytes) {
  final out = _Largest(bytes);
  var at = 2;
  while (at + 4 <= bytes.length) {
    if (bytes[at] != 0xFF) return null;
    final mark = bytes[at + 1];
    if (mark == 0xFF) {
      at++; // Filling.
      continue;
    }
    if (mark == 0xDA || mark == 0xD9) break; // The picture itself, the end.
    if (mark == 0x01 || (mark >= 0xD0 && mark <= 0xD8)) {
      at += 2;
      continue;
    }
    final length = out.big16(at + 2);
    if (length < 2) return null;
    final frame =
        mark >= 0xC0 &&
        mark <= 0xCF &&
        mark != 0xC4 &&
        mark != 0xC8 &&
        mark != 0xCC;
    if (frame) out.see(out.big16(at + 7), out.big16(at + 5));
    at += 2 + length;
  }
  return out.as(PictureKind.jpeg);
}

PictureSize? _png(Uint8List bytes) {
  final out = _Largest(bytes);
  var at = 8;
  while (at + 8 <= bytes.length) {
    final length = out.big32(at);
    if (_says(bytes, at + 4, 'IHDR')) {
      out.see(out.big32(at + 8), out.big32(at + 12));
    } else if (_says(bytes, at + 4, 'fcTL')) {
      // A frame of a moving one.
      out.see(out.big32(at + 12), out.big32(at + 16));
    }
    at += 12 + length;
  }
  return out.as(PictureKind.png);
}

PictureSize? _gif(Uint8List bytes) {
  final out = _Largest(bytes);
  out.see(out.small16(6), out.small16(8));
  int table(int flags) => flags & 0x80 == 0 ? 0 : 3 << ((flags & 7) + 1);
  var at = 13 + table(bytes[10]);
  int past(int from) {
    var i = from;
    while (i < bytes.length && bytes[i] != 0) {
      i += bytes[i] + 1;
    }
    return i + 1;
  }

  while (at < bytes.length) {
    switch (bytes[at]) {
      case 0x21:
        at = past(at + 2);
      case 0x2C when at + 10 <= bytes.length:
        out.see(
          out.small16(at + 1) + out.small16(at + 5),
          out.small16(at + 3) + out.small16(at + 7),
        );
        at = past(at + 11 + table(bytes[at + 9]));
      default:
        at = bytes.length; // The end, or nothing that can be drawn.
    }
  }
  return out.as(PictureKind.gif);
}

PictureSize? _webp(Uint8List bytes) {
  final out = _Largest(bytes);
  var at = 12;
  while (at + 8 <= bytes.length) {
    final length = out.small32(at + 4);
    final body = at + 8;
    if (_says(bytes, at, 'VP8X')) {
      out.see(out.small24(body + 4) + 1, out.small24(body + 7) + 1);
    } else if (_says(bytes, at, 'ANMF')) {
      out.see(out.small24(body + 6) + 1, out.small24(body + 9) + 1);
      at = body + 16; // The frame's own parts follow inside.
      continue;
    } else if (_says(bytes, at, 'VP8 ')) {
      out.see(out.small16(body + 6) & 0x3FFF, out.small16(body + 8) & 0x3FFF);
    } else if (_says(bytes, at, 'VP8L')) {
      final bits = out.small32(body + 1);
      out.see((bits & 0x3FFF) + 1, (bits >> 14 & 0x3FFF) + 1);
    }
    at = body + length + (length & 1);
  }
  return out.as(PictureKind.webp);
}

/// [bytes] if they are a map tile of a sensible size, else null.
Uint8List? checkedTile(Uint8List? bytes) =>
    checkedPicture(bytes, maxSide: maxTileSide);

/// Fetches map tiles and lets only those through that [checkedTile] does.
/// Anything else ends as if there was no connection.
class CheckedTileClient extends http.BaseClient {
  CheckedTileClient(this._inner);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final reply = await _inner.send(request);
    if (reply.statusCode != 200) return reply;
    final bytes = BytesBuilder(copy: false);
    await for (final part in reply.stream) {
      bytes.add(part);
      if (bytes.length > maxFetchedTileBytes) {
        throw http.ClientException('map tile too big', request.url);
      }
    }
    final tile = checkedTile(bytes.takeBytes());
    if (tile == null) {
      throw http.ClientException('not a map tile', request.url);
    }
    return http.StreamedResponse(
      Stream.value(tile),
      reply.statusCode,
      contentLength: tile.length,
      request: reply.request,
      headers: reply.headers,
      isRedirect: reply.isRedirect,
      persistentConnection: reply.persistentConnection,
      reasonPhrase: reply.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
