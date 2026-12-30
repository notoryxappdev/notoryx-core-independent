/// Turning on "repeat for others" often means changing frequency. These
/// keep the LoRa settings from before, so turning it off can go back.
///
/// They are kept even when the radio's answer to the move gets lost, since
/// it may have moved anyway. So the frequency it moved to is kept with them:
/// going back only makes sense from there.
library;

import 'dart:convert';

import '../radio/radio.dart';

String repeatEarlierSetting(String radioKey) => 'repeat_earlier:$radioKey';

/// [self]'s LoRa settings, to keep while the radio is on [movedToMhz].
String encodeLora(SelfInfo self, {required double movedToMhz}) => jsonEncode({
  'mhz': self.frequencyMhz,
  'khz': self.bandwidthKhz,
  'sf': self.spreadingFactor,
  'cr': self.codingRate,
  'to': movedToMhz,
});

/// The kept LoRa settings with repeating off, for a radio now on [nowMhz].
/// Null when there are none, when they can't be read, or when the radio has
/// been moved somewhere else since.
SetRadioParams? decodeLora(String? raw, {required double nowMhz}) {
  if (raw == null) return null;
  try {
    if (jsonDecode(raw)
        case {
          'mhz': final num mhz,
          'khz': final num khz,
          'sf': final int sf,
          'cr': final int cr,
          'to': final num movedTo,
        }
        when (movedTo - nowMhz).abs() < 0.001) {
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
