/// Whether a contact's own switches decide which readings they get, or the
/// radio's setting for everyone does.
library;

import '../radio/radio.dart';

/// The three kinds of reading a contact can ask for.
enum ReadingKind {
  battery(contactFlagBattery),
  position(contactFlagLocation),
  sensors(contactFlagSensors);

  const ReadingKind(this.flag);

  /// The bit for it in a contact's flags.
  final int flag;
}

/// What decides whether a reading goes out to one contact.
enum ReadingRule {
  /// Their own switch does.
  theirs,

  /// The radio gives it to nobody, whatever their switch says.
  nobody,

  /// The radio gives it to every contact, whatever their switch says.
  everyone,

  /// They don't get the battery level, and this only goes out with it.
  needsBattery,
}

/// What decides about [kind] for a contact with [flags], on a radio that
/// shares readings by [modes].
ReadingRule readingRule(
  ReadingKind kind,
  ({int base, int location, int environment}) modes,
  int flags,
) {
  final sharing = TelemetrySharing.fromBits(switch (kind) {
    ReadingKind.battery => modes.base,
    ReadingKind.position => modes.location,
    ReadingKind.sensors => modes.environment,
  });
  if (sharing == TelemetrySharing.nobody) return ReadingRule.nobody;
  if (kind != ReadingKind.battery) {
    final battery = switch (TelemetrySharing.fromBits(modes.base)) {
      TelemetrySharing.nobody => false,
      TelemetrySharing.chosen => flags & contactFlagBattery != 0,
      TelemetrySharing.everyone => true,
    };
    // Turning their own switch on brings the battery level along, so only
    // the radio's setting can stand in the way of that.
    final theirsCanBringIt =
        sharing == TelemetrySharing.chosen &&
        TelemetrySharing.fromBits(modes.base) == TelemetrySharing.chosen &&
        flags & kind.flag == 0;
    if (!battery && !theirsCanBringIt) return ReadingRule.needsBattery;
  }
  return sharing == TelemetrySharing.everyone
      ? ReadingRule.everyone
      : ReadingRule.theirs;
}

/// A contact's [flags] after switching [kind]. Position and sensors only go
/// out together with the battery level, so they bring it along, and where
/// the battery level is up to the switch they go off with it.
int withReading(
  int flags,
  ReadingKind kind, {
  required bool on,
  required int batteryMode,
}) {
  if (on) return flags | kind.flag | contactFlagBattery;
  final chosen =
      TelemetrySharing.fromBits(batteryMode) == TelemetrySharing.chosen;
  return flags &
      ~kind.flag &
      (kind == ReadingKind.battery && chosen
          ? ~(contactFlagLocation | contactFlagSensors)
          : ~0);
}
