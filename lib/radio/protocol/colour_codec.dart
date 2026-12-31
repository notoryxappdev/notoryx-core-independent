/// A small colour picture codec made for the mesh, where a picture has to
/// fit in a handful of packets.
///
/// Brightness is kept at full size and colour at half the width and height.
/// Each is split into a rough picture and finer and finer detail (a wavelet
/// transform), and the numbers go out from the most important bit down, so
/// the bytes can be cut anywhere: more bytes only make the picture sharper,
/// and the first part of a picture already shows all of it, roughly. What a
/// bit is likely to be is guessed from the ones around it (binary arithmetic
/// coding), with whole numbers only, so every phone guesses the same.
///
/// Decoding is safe with any bytes at all: the size is checked first, all
/// loops are bounded by it, and nothing is read outside the input.
library;

import 'dart:math' as math;
import 'dart:typed_data';

/// The smallest and largest side the codec takes, in pixels.
const minCodecSide = 16;
const maxCodecSide = 176;

/// Bytes of the picture's own header: width, height and its first bit.
const codecHeaderBytes = 3;

/// A picture as red, green and blue bytes, row by row.
typedef RgbPicture = ({int width, int height, Uint8List rgb});

/// [picture] in at most [maxBytes], header included. Throws [ArgumentError]
/// for a size the codec doesn't take or no room for anything.
Uint8List encodeColour(RgbPicture picture, int maxBytes) {
  final (:width, :height, :rgb) = picture;
  if (!_sizeOk(width, height) || rgb.length != width * height * 3) {
    throw ArgumentError.value((width, height), 'picture', 'size');
  }
  if (maxBytes < codecHeaderBytes + 8) {
    throw ArgumentError.value(maxBytes, 'maxBytes', 'too small');
  }
  final parts = _split(picture);
  var top = 0;
  for (final part in parts) {
    for (final m in part.magnitude) {
      top = math.max(top, m.bitLength);
    }
  }
  top = math.min(top, _maxBits);
  // One symbol can finish more than one byte, so the last try may be a
  // little over. Then it stops earlier.
  for (var room = maxBytes - codecHeaderBytes - 2; ; room--) {
    final coder = _Coder.encode(stopAfter: room);
    for (final part in parts) {
      part.forget();
    }
    _code(coder, parts, top);
    final body = coder.finish();
    if (body.length + codecHeaderBytes <= maxBytes) {
      return Uint8List.fromList([width, height, top, ...body]);
    }
  }
}

/// The picture in [bytes], or null if they can't be one. Bytes cut off at
/// the end give a rougher picture; say so with [cut].
RgbPicture? decodeColour(Uint8List bytes, {bool cut = false}) {
  if (bytes.length < codecHeaderBytes + 2) return null;
  final (width, height, top) = (bytes[0], bytes[1], bytes[2]);
  if (!_sizeOk(width, height) || top > _maxBits) return null;
  final parts = [for (var c = 0; c < 3; c++) _Part.empty(c, width, height)];
  final body = Uint8List.sublistView(bytes, codecHeaderBytes);
  _code(_Coder.decode(body, cut: cut), parts, top);
  return _join(parts, width, height);
}

bool _sizeOk(int width, int height) =>
    width >= minCodecSide &&
    height >= minCodecSide &&
    width <= maxCodecSide &&
    height <= maxCodecSide;

/// The most bits a number in the transformed picture may have.
const _maxBits = 14;

/// What the last bit of a transformed number stands for.
const _step = 2.0;

/// How much smaller colour detail counts than brightness.
const _colourWeight = 1.4;

// The parts of a picture

/// One rectangle of numbers of the same fineness and direction.
final class _Band {
  const _Band(
    this.x,
    this.y,
    this.width,
    this.height, {
    required this.level,
    required this.kind,
  });

  final int x;
  final int y;
  final int width;
  final int height;

  /// 0 for the finest detail, more for coarser.
  final int level;

  /// 0 the rough picture, 1 detail across, 2 detail down, 3 both.
  final int kind;
}

/// Brightness or one of the two colour differences.
final class _Part {
  _Part(this.index, this.width, this.height, this.magnitude, this.negative)
    : known = Int32List(width * height),
      visited = Uint8List(width * height),
      levels = _levelsFor(width, height) {
    final sizes = [(width, height)];
    for (var i = 0; i < levels; i++) {
      final (w, h) = sizes.last;
      sizes.add(((w + 1) ~/ 2, (h + 1) ~/ 2));
    }
    final (w, h) = sizes.last;
    bands.add(_Band(0, 0, w, h, level: levels - 1, kind: 0));
    for (var i = levels - 1; i >= 0; i--) {
      final (w, h) = sizes[i];
      final (lw, lh) = sizes[i + 1];
      bands
        ..add(_Band(lw, 0, w - lw, lh, level: i, kind: 1))
        ..add(_Band(0, lh, lw, h - lh, level: i, kind: 2))
        ..add(_Band(lw, lh, w - lw, h - lh, level: i, kind: 3));
    }
  }

  factory _Part.empty(int index, int pictureWidth, int pictureHeight) {
    final half = index > 0;
    final w = half ? (pictureWidth + 1) ~/ 2 : pictureWidth;
    final h = half ? (pictureHeight + 1) ~/ 2 : pictureHeight;
    return _Part(index, w, h, Int32List(w * h), Uint8List(w * h));
  }

  /// 0 brightness, 1 and 2 colour.
  final int index;
  final int width;
  final int height;

  /// How big each number is, and whether it is below zero. While decoding
  /// the sizes stay zero and [known] fills up.
  final Int32List magnitude;
  final Uint8List negative;

  /// What both sides know of each size so far.
  final Int32List known;
  final Uint8List visited;
  final int levels;
  final bands = <_Band>[];

  void forget() {
    known.fillRange(0, known.length, 0);
    visited.fillRange(0, visited.length, 0);
  }
}

int _levelsFor(int width, int height) {
  var side = math.min(width, height);
  var levels = 0;
  while (side > 5 && levels < 5) {
    side = (side + 1) ~/ 2;
    levels++;
  }
  return levels;
}

// Colour and detail

List<_Part> _split(RgbPicture picture) {
  final (:width, :height, :rgb) = picture;
  final planes = [
    Float64List(width * height),
    Float64List(width * height),
    Float64List(width * height),
  ];
  for (var i = 0; i < width * height; i++) {
    final (r, g, b) = (rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2]);
    planes[0][i] = 0.299 * r + 0.587 * g + 0.114 * b - 128;
    planes[1][i] = -0.168736 * r - 0.331264 * g + 0.5 * b;
    planes[2][i] = 0.5 * r - 0.418688 * g - 0.081312 * b;
  }
  return [
    _analyse(0, planes[0], width, height),
    for (var c = 1; c < 3; c++)
      _analyse(
        c,
        _halve(planes[c], width, height),
        (width + 1) ~/ 2,
        (height + 1) ~/ 2,
      ),
  ];
}

Float64List _halve(Float64List full, int width, int height) {
  final (w, h) = ((width + 1) ~/ 2, (height + 1) ~/ 2);
  final out = Float64List(w * h);
  for (var y = 0; y < h; y++) {
    final y1 = math.min(y * 2 + 1, height - 1);
    for (var x = 0; x < w; x++) {
      final x1 = math.min(x * 2 + 1, width - 1);
      out[y * w + x] =
          (full[y * 2 * width + x * 2] +
              full[y * 2 * width + x1] +
              full[y1 * width + x * 2] +
              full[y1 * width + x1]) /
          4;
    }
  }
  return out;
}

double _stepOf(int index) => index == 0 ? _step : _step / _colourWeight;

_Part _analyse(int index, Float64List data, int width, int height) {
  final part = _Part(
    index,
    width,
    height,
    Int32List(width * height),
    Uint8List(width * height),
  );
  var (w, h) = (width, height);
  final line = Float64List(math.max(width, height));
  for (var l = 0; l < part.levels; l++) {
    for (var y = 0; y < h; y++) {
      _forward(data, y * width, 1, w, line);
    }
    for (var x = 0; x < w; x++) {
      _forward(data, x, width, h, line);
    }
    (w, h) = ((w + 1) ~/ 2, (h + 1) ~/ 2);
  }
  final step = _stepOf(index);
  for (var i = 0; i < data.length; i++) {
    final size = (data[i].abs() / step).floor();
    part.magnitude[i] = math.min(size, (1 << _maxBits) - 1);
    part.negative[i] = data[i] < 0 ? 1 : 0;
  }
  return part;
}

RgbPicture _join(List<_Part> parts, int width, int height) {
  final planes = [for (final part in parts) _rebuild(part)];
  final rgb = Uint8List(width * height * 3);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final l = planes[0][y * width + x] + 128;
      final cb = _between(planes[1], parts[1], x, y);
      final cr = _between(planes[2], parts[2], x, y);
      final at = (y * width + x) * 3;
      rgb[at] = _byte(l + 1.402 * cr);
      rgb[at + 1] = _byte(l - 0.344136 * cb - 0.714136 * cr);
      rgb[at + 2] = _byte(l + 1.772 * cb);
    }
  }
  return (width: width, height: height, rgb: rgb);
}

int _byte(double v) => v.round().clamp(0, 255);

/// The colour at full size pixel ([x], [y]), smoothed between the four
/// nearest of the half size [plane].
double _between(Float64List plane, _Part part, int x, int y) {
  final x0 = x ~/ 2, y0 = y ~/ 2;
  final x1 = (x0 + (x.isOdd ? 1 : -1)).clamp(0, part.width - 1);
  final y1 = (y0 + (y.isOdd ? 1 : -1)).clamp(0, part.height - 1);
  final w = part.width;
  return (9 * plane[y0 * w + x0] +
          3 * plane[y0 * w + x1] +
          3 * plane[y1 * w + x0] +
          plane[y1 * w + x1]) /
      16;
}

Float64List _rebuild(_Part part) {
  final step = _stepOf(part.index);
  final data = Float64List(part.known.length);
  for (var i = 0; i < data.length; i++) {
    final size = part.known[i];
    if (size == 0) continue;
    // The bits that never came are taken as a bit under half.
    final open = part.visited[i];
    final guess = (size + (1 << open) * 0.45) * step;
    data[i] = part.negative[i] == 1 ? -guess : guess;
  }
  final sizes = [(part.width, part.height)];
  for (var l = 1; l < part.levels; l++) {
    final (w, h) = sizes.last;
    sizes.add(((w + 1) ~/ 2, (h + 1) ~/ 2));
  }
  final line = Float64List(math.max(part.width, part.height));
  for (final (w, h) in sizes.reversed) {
    for (var x = 0; x < w; x++) {
      _backward(data, x, part.width, h, line);
    }
    for (var y = 0; y < h; y++) {
      _backward(data, y * part.width, 1, w, line);
    }
  }
  return data;
}

// The 9/7 wavelet, by lifting. Scaled so that every number counts the same
// towards the error.

const _a = -1.586134342059924;
const _b = -0.052980118572961;
const _c = 0.882911075530934;
const _d = 0.443506852043971;
const _k = 1.149604398860241;

void _lift(Float64List v, int n, int first, double by) {
  for (var i = first; i < n; i += 2) {
    final before = i > 0 ? v[i - 1] : v[1];
    final after = i + 1 < n ? v[i + 1] : v[n - 2];
    v[i] += by * (before + after);
  }
}

void _forward(Float64List data, int at, int stride, int n, Float64List v) {
  if (n < 2) return;
  for (var i = 0; i < n; i++) {
    v[i] = data[at + i * stride];
  }
  _lift(v, n, 1, _a);
  _lift(v, n, 0, _b);
  _lift(v, n, 1, _c);
  _lift(v, n, 0, _d);
  final low = (n + 1) ~/ 2;
  for (var i = 0; i < n; i++) {
    final to = i.isEven ? i ~/ 2 : low + i ~/ 2;
    data[at + to * stride] = i.isEven ? v[i] * _k : v[i] / _k;
  }
}

void _backward(Float64List data, int at, int stride, int n, Float64List v) {
  if (n < 2) return;
  final low = (n + 1) ~/ 2;
  for (var i = 0; i < n; i++) {
    final from = i.isEven ? i ~/ 2 : low + i ~/ 2;
    v[i] = data[at + from * stride] * (i.isEven ? 1 / _k : _k);
  }
  _lift(v, n, 0, -_d);
  _lift(v, n, 1, -_c);
  _lift(v, n, 0, -_b);
  _lift(v, n, 1, -_a);
  for (var i = 0; i < n; i++) {
    data[at + i * stride] = v[i];
  }
}

// The order the bits go in, the same for both sides

/// Walks every number bit by bit from bit [top] down. While encoding the
/// bits come from the parts; while decoding they go into them.
void _code(_Coder coder, List<_Part> parts, int top) {
  final order = [
    for (var level = 5; level >= 0; level--)
      for (final part in parts)
        for (final band in part.bands)
          // Colour is half the size, so its bands line up one level finer.
          if (band.level + (part.index == 0 ? 0 : 1) == level) (part, band),
  ];
  for (var bit = top - 1; bit >= 0; bit--) {
    for (var pass = 0; pass < 3; pass++) {
      for (final (part, band) in order) {
        _pass(coder, part, parts.first, band, bit, pass);
        if (coder.done) return;
      }
    }
  }
}

/// How many bits of a size are still unknown is kept in `visited`, once it
/// is above zero; until then it says at which bit it was last looked at.
void _pass(
  _Coder coder,
  _Part part,
  _Part luma,
  _Band band,
  int bit,
  int pass,
) {
  final known = part.known;
  final visited = part.visited;
  final width = part.width;
  final colour = part.index > 0;
  final detail = band.kind > 0;
  final parentRow = detail && band.level + 1 < part.levels;
  for (var y = 0; y < band.height; y++) {
    for (var x = 0; x < band.width; x++) {
      final i = (band.y + y) * width + band.x + x;
      final size = known[i];
      if (pass == 1) {
        // One more bit of a number that is above zero.
        if (size == 0 || visited[i] != bit + 1) continue;
        final near = _near(known, i, x, y, band, width) >> bit;
        final one = coder.bit(
          (part.magnitude[i] >> bit) & 1,
          _Kind.finer,
          math.min(size >> (bit + 1), 3) * 6 + _few(near, _nearSteps5),
          math.min(bit, 7) * 2 + (colour ? 1 : 0),
          band.level * 4 + band.kind,
          0,
        );
        known[i] = size | (one << bit);
        visited[i] = bit;
        if (coder.done) return;
        continue;
      }
      if (size != 0 || (pass == 2 && visited[i] == bit + 16)) continue;
      final west = x > 0 ? known[i - 1] >> bit : 0;
      final east = x + 1 < band.width ? known[i + 1] >> bit : 0;
      final north = y > 0 ? known[i - width] >> bit : 0;
      final south = y + 1 < band.height ? known[i + width] >> bit : 0;
      var corners = 0;
      if (y > 0) {
        if (x > 0) corners += known[i - width - 1] >> bit;
        if (x + 1 < band.width) corners += known[i - width + 1] >> bit;
      }
      if (y + 1 < band.height) {
        if (x > 0) corners += known[i + width - 1] >> bit;
        if (x + 1 < band.width) corners += known[i + width + 1] >> bit;
      }
      final parent = parentRow
          ? known[((band.y + y) >> 1) * width + ((band.x + x) >> 1)] >> bit
          : 0;
      final near = 2 * (west + east + north + south) + corners;
      if (pass == 0 && near == 0 && parent == 0) continue;
      // Where brightness changes, colour often does too.
      var bright = 0;
      if (colour) {
        final (bx, by) = (band.x + x, band.y + y);
        if (bx < luma.width && by < luma.height) {
          bright = luma.known[by * luma.width + bx] >> bit;
        }
      }
      var across = west + east;
      var down = north + south;
      if (band.kind == 2) (across, down) = (down, across);
      final int sort = switch (band.kind) {
        0 => 0,
        3 => 2,
        _ => 1,
      };
      final one = coder.bit(
        part.magnitude[i] >> bit == 0 ? 0 : 1,
        pass == 0 ? _Kind.beside : _Kind.alone,
        (_few(near, _nearSteps) * 3 + sort) * 2 + (colour ? 1 : 0),
        _upTo2(across) * 27 +
            _upTo2(down) * 9 +
            _upTo2(corners) * 3 +
            _upTo2(parent),
        (band.level * 3 + part.index) * 4 + _few(parent, _parentSteps),
        (math.min(bright, 3) * 4 + _few(near, _nearSteps4)) * 3 + part.index,
      );
      if (one == 0) {
        visited[i] = bit + 16;
        if (coder.done) return;
        continue;
      }
      // Without its sign a number is no use.
      if (coder.done) return;
      known[i] = 1 << bit;
      visited[i] = bit;
      final h =
          _sign(part, i - 1, x > 0) + _sign(part, i + 1, x + 1 < band.width);
      final v =
          _sign(part, i - width, y > 0) +
          _sign(part, i + width, y + 1 < band.height);
      part.negative[i] = coder.bit(
        part.negative[i],
        _Kind.sign,
        (h.sign + 1) * 3 + v.sign + 1 + 9 * band.kind,
        ((h.sign + 1) * 3 + v.sign + 1) * 3 + part.index,
        band.kind == 0 ? 1 + part.index : 0,
        0,
      );
      if (coder.done) return;
    }
  }
}

int _upTo2(int value) => value > 2 ? 2 : value;

int _sign(_Part part, int i, bool inside) =>
    !inside || part.known[i] == 0 ? 0 : (part.negative[i] == 1 ? -1 : 1);

int _near(Int32List known, int i, int x, int y, _Band band, int width) =>
    (x > 0 ? known[i - 1] : 0) +
    (x + 1 < band.width ? known[i + 1] : 0) +
    (y > 0 ? known[i - width] : 0) +
    (y + 1 < band.height ? known[i + width] : 0);

const _nearSteps = [0, 1, 2, 3, 4, 6, 8, 12, 20];
const _nearSteps5 = [0, 1, 2, 4, 8];
const _nearSteps4 = [0, 2, 6];
const _parentSteps = [0, 1, 3];

/// Which step of [steps] [value] falls in.
int _few(int value, List<int> steps) {
  for (var i = 0; i < steps.length; i++) {
    if (value <= steps[i]) return i;
  }
  return steps.length;
}

// Guessing bits

enum _Kind { beside, alone, finer, sign }

/// How many different surroundings each guess tells apart.
const _room = 256;

/// Codes bits by how likely they are. Four guesses, each from another look
/// at the surroundings, are weighed against each other, and the weights
/// follow whichever does best.
final class _Coder {
  _Coder.encode({required this.stopAfter}) : _in = null, _out = BytesBuilder() {
    _reset();
  }

  _Coder.decode(Uint8List body, {required bool cut})
    : _in = body,
      _out = null,
      // Bytes cut off can't be told from zeros, so stop before they count.
      stopAfter = math.max(body.length - (cut ? 4 : 1), 0) {
    _reset();
    for (var i = 0; i < 4; i++) {
      _value = (_value << 8) | _next();
    }
    if (stopAfter == 0) done = true;
  }

  final Uint8List? _in;
  final BytesBuilder? _out;

  /// Both sides stop once this many bytes are settled.
  final int stopAfter;
  bool done = false;

  int _low = 0;
  int _high = 0xFFFFFFFF;
  int _value = 0;
  int _at = 0;
  int _settled = 0;

  final _chance = Uint16List(_Kind.values.length * 4 * _room);
  final _seen = Uint8List(_Kind.values.length * 4 * _room);
  final _weight = Int32List(_Kind.values.length * 4);
  final _guess = Int32List(4);
  final _slot = Int32List(4);

  void _reset() {
    _chance.fillRange(0, _chance.length, 1 << 15);
    _weight.fillRange(0, _weight.length, 22000);
  }

  int _next() => _at < _in!.length ? _in[_at++] : 0;

  /// Puts out [bit], or finds it.
  int bit(int bit, _Kind kind, int a, int b, int c, int d) {
    final base = kind.index * 4 * _room;
    _slot[0] = base + a;
    _slot[1] = base + _room + b;
    _slot[2] = base + 2 * _room + c;
    _slot[3] = base + 3 * _room + d;
    final weights = kind.index * 4;
    var sum = 0;
    for (var i = 0; i < 4; i++) {
      final guess = _stretch[_chance[_slot[i]] >> 4];
      _guess[i] = guess;
      sum += guess * _weight[weights + i];
    }
    final chance = _squash(sum >> 16).clamp(1, 4095);
    // The part of the range that stands for a one.
    final middle = _low + ((_high - _low) >> 12) * chance;
    final int found;
    if (_in == null) {
      found = bit;
    } else {
      found = _value <= middle ? 1 : 0;
    }
    if (found == 1) {
      _high = middle;
    } else {
      _low = middle + 1;
    }
    while ((_low ^ _high) & 0xFF000000 == 0) {
      _out?.addByte(_high >> 24);
      _low = (_low << 8) & 0xFFFFFFFF;
      _high = ((_high << 8) & 0xFFFFFFFF) | 0xFF;
      if (_in != null) _value = ((_value << 8) & 0xFFFFFFFF) | _next();
      _settled++;
    }
    if (_settled >= stopAfter) done = true;
    // Learn from it.
    final wrong = (found << 12) - chance;
    for (var i = 0; i < 4; i++) {
      _weight[weights + i] += (_guess[i] * wrong * 12 + 0x8000) >> 16;
      final slot = _slot[i];
      final seen = _seen[slot];
      final now = _chance[slot];
      final target = found == 1 ? 65535 : 0;
      _chance[slot] = now + (target - now) * _speed[seen] ~/ 65536;
      if (seen < _speed.length - 1) _seen[slot] = seen + 1;
    }
    return found;
  }

  /// The bytes, ended so the other side stops at the same bit.
  Uint8List finish() {
    final out = _out!..addByte((_low >> 24) + 1);
    // Not stopped by the room running out: one byte more says so.
    if (!done) out.addByte(0);
    return out.takeBytes();
  }
}

/// How fast a chance moves the first times it is used, out of 65536.
final _speed = Int32List.fromList([
  for (var i = 0; i < 60; i++) 65536 * 2 ~/ (2 * i + 4),
]);

/// ln(p / (1 - p)) for a chance out of 4096, times 256. Worked out in whole
/// numbers from [_squash], so every phone has the same table.
final _stretch = () {
  final table = Int16List(4096);
  var at = 0;
  for (var x = -2047; x <= 2047; x++) {
    final p = _squash(x);
    for (; at <= p; at++) {
      table[at] = x;
    }
  }
  for (; at < 4096; at++) {
    table[at] = 2047;
  }
  return table;
}();

/// The other way: a chance out of 4096 from its logarithm times 256.
int _squash(int x) {
  if (x > 2047) return 4095;
  if (x < -2047) return 1;
  final part = x & 127;
  final i = (x >> 7) + 16;
  return (_curve[i] * (128 - part) + _curve[i + 1] * part + 64) >> 7;
}

const _curve = [
  1, 2, 3, 6, 10, 16, 27, 45, 73, 120, 194, 310, 488, 747, 1101, 1546, 2047, //
  2549, 2994, 3348, 3607, 3785, 3901, 3975, 4022, 4050, 4068, 4079, 4085,
  4089, 4092, 4093, 4094,
];
