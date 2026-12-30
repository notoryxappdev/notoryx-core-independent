/// Turning on "repeat for others" often means changing frequency. These
/// keep the LoRa settings from before, so turning it off can go back.
library;

import 'dart:convert';

import '../radio/radio.dart';

String repeatEarlierSetting(String radioKey) => 'repeat_earlier:$radioKey';

/// [self]'s LoRa settings, to keep.
String encodeLora(SelfInfo self) => jsonEncode({
  'mhz': self.frequencyMhz,
  'khz': self.bandwidthKhz,
  'sf': self.spreadingFactor,
  'cr': self.codingRate,
});

/// The kept LoRa settings with repeating off, or null when [raw] is
/// missing or unreadable.
SetRadioParams? decodeLora(String? raw) {
  if (raw == null) return null;
  try {
    if (jsonDecode(raw) case {
      'mhz': final num mhz,
      'khz': final num khz,
      'sf': final int sf,
      'cr': final int cr,
    }) {
      return SetRadioParams(
        frequencyMhz: mhz.toDouble(),
        bandwidthKhz: khz.toDouble(),
        spreadingFactor: sf,
        codingRate: cr,
        clientRepeat: false,
      );
    }
  } on FormatException {
    // Written by something else: nothing to go back to.
  }
  return null;
}

/// [self]'s LoRa settings as a command, on [frequencyMhz] if given.
SetRadioParams loraWith(
  SelfInfo self, {
  required bool repeat,
  double? frequencyMhz,
}) => SetRadioParams(
  frequencyMhz: frequencyMhz ?? self.frequencyMhz,
  bandwidthKhz: self.bandwidthKhz,
  spreadingFactor: self.spreadingFactor,
  codingRate: self.codingRate,
  clientRepeat: repeat,
);
