/// How good a signal is, rated the same way everywhere in the app.
library;

/// How a signal-to-noise ratio rates. Shown green, amber and red.
enum SignalGrade {
  good,
  fair,
  poor;

  /// Above this many dB a signal is good.
  static const goodAbove = -5.0;

  /// Above this many dB a signal is fair. Below it LoRa is near its limit.
  static const fairAbove = -12.0;

  static SignalGrade of(num snr) => switch (snr) {
    > goodAbove => good,
    > fairAbove => fair,
    _ => poor,
  };
}
