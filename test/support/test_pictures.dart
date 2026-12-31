import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Made up pictures to try photo code on, 640 by 480, by name.
Map<String, img.Image> testPictures() => {
  'hills at dusk': _paint((x, y) {
    final ridge = 0.55 + 0.12 * math.sin(x * 5) + 0.04 * math.sin(x * 23);
    final near = 0.78 + 0.07 * math.sin(x * 9 + 2);
    if (y > near) {
      final leaf = 14 * math.sin(x * 190) * math.sin(y * 170);
      return (46 + leaf, 74 + leaf, 38 + leaf);
    }
    if (y > ridge) return (84, 74, 104);
    if (math.pow(x - 0.7, 2) + math.pow(y - 0.38, 2) < 0.006) {
      return (255, 226, 150);
    }
    return (250 - 170 * (1 - y), 150 - 40 * (1 - y), 110 + 90 * (1 - y));
  }),
  'red tent by a lake': _paint((x, y) {
    final left = (x - 0.3).abs();
    if (y > 0.45 && y < 0.8 && left < (y - 0.45) * 0.7) {
      return left < 0.03 ? (70, 16, 20) : (206, 44, 36);
    }
    if (y > 0.6) {
      return x > 0.55
          ? (40, 110 + 30 * math.sin(y * 160), 160)
          : (96 + 20 * math.sin(x * 220), 130, 60);
    }
    if (y > 0.35 + 0.2 * math.sin(x * 3)) return (60, 90, 70);
    return (150, 190, 230);
  }),
  'face': _paint((x, y) {
    double off(double cx, double cy, double rx, double ry) =>
        (math.pow((x - cx) / rx, 2) + math.pow((y - cy) / ry, 2)).toDouble();
    if (off(0.42, 0.42, 0.025, 0.03) < 1 || off(0.58, 0.42, 0.025, 0.03) < 1) {
      return (40, 28, 24);
    }
    if (off(0.5, 0.64, 0.08, 0.025) < 1) return (170, 60, 66);
    if (off(0.5, 0.5, 0.19, 0.32) < 1) {
      final shade = 40 * (x - 0.4);
      return (228 - shade, 178 - shade, 146 - shade);
    }
    if (off(0.5, 0.42, 0.24, 0.36) < 1) return (72, 44, 30);
    if (y > 0.84) return (36, 74, 140);
    return (196, 200, 188);
  }),
  'trail sign': _paint((x, y) {
    if (y > 0.25 && y < 0.6 && x > 0.15 && x < 0.85) {
      final stroke = (x * 12) % 1 < 0.4 && y > 0.34 && y < 0.5;
      return stroke ? (250, 246, 220) : (108, 70, 36);
    }
    if ((x - 0.5).abs() < 0.03 && y > 0.6) return (90, 60, 34);
    final leaf = 40 * math.sin(x * 97 + y * 31) * math.sin(y * 113);
    return (70 + leaf, 120 + leaf, 56 + leaf / 2);
  }),
  'map': _paint((x, y) {
    if ((y - 0.5 - 0.2 * math.sin(x * 6)).abs() < 0.03) return (90, 150, 220);
    if ((x - 0.4 - 0.1 * math.sin(y * 9)).abs() < 0.012) return (230, 120, 40);
    if ((x * 10) % 1 < 0.04 || (y * 7.5) % 1 < 0.04) return (190, 190, 180);
    return x + y > 1.1 ? (206, 226, 178) : (240, 236, 220);
  }),
};

img.Image _paint((num, num, num) Function(double x, double y) colour) {
  final out = img.Image(width: 640, height: 480);
  for (final p in out) {
    final (r, g, b) = colour(p.x / 640, p.y / 480);
    p.setRgb(r.clamp(0, 255), g.clamp(0, 255), b.clamp(0, 255));
  }
  return out;
}

/// How close [b] is to [a], both of one size, in decibels. More is closer:
/// under 20 is poor, 30 is good for a small picture.
double closeness(img.Image a, img.Image b) {
  var sum = 0.0;
  for (final p in a) {
    final q = b.getPixel(p.x, p.y);
    sum +=
        math.pow(p.r - q.r, 2) +
        math.pow(p.g - q.g, 2) +
        math.pow(p.b - q.b, 2);
  }
  final mean = sum / (a.width * a.height * 3);
  return mean == 0 ? 99 : 10 * math.log(255 * 255 / mean) / math.ln10;
}

/// The start of a JPEG that says it is [width] by [height], with nothing in
/// it.
Uint8List sizedJpeg(int width, int height) => Uint8List.fromList([
  0xFF, 0xD8, 0xFF, 0xC0, 0, 17, 8, //
  height >> 8, height & 0xFF, width >> 8, width & 0xFF, //
  3, 1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0, 0xFF, 0xD9,
]);

/// The start of a WebP that says it is [width] by [height].
Uint8List sizedWebp(int width, int height) => Uint8List.fromList([
  ...'RIFF'.codeUnits, 22, 0, 0, 0, ...'WEBPVP8X'.codeUnits, //
  10, 0, 0, 0, 0, 0, 0, 0, //
  for (final n in [width - 1, height - 1]) ...[
    n & 0xFF,
    n >> 8 & 0xFF,
    n >> 16 & 0xFF,
  ],
]);
