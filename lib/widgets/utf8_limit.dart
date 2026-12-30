import 'package:flutter/services.dart';

/// Stops typing past a UTF-8 byte limit, as the radio stores bytes.
class Utf8LimitFormatter extends TextInputFormatter {
  Utf8LimitFormatter(this.maxBytes);

  final int maxBytes;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue old,
    TextEditingValue next,
  ) => _utf8Length(next.text) <= maxBytes ? next : old;

  static int _utf8Length(String s) {
    var n = 0;
    for (final r in s.runes) {
      n += r < 0x80
          ? 1
          : r < 0x800
          ? 2
          : r < 0x10000
          ? 3
          : 4;
    }
    return n;
  }
}
