/// Putting a repeater in firmware update mode over the mesh, and finding
/// it over Bluetooth afterwards.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';
import 'radio_connector.dart';
import 'repeater_command_line.dart';
import 'repeater_settings.dart';

/// Tells a repeater to leave the mesh and wait for new firmware over
/// Bluetooth. Only nRF52 boards update this way.
const startOtaCommand = 'start ota';

/// Whether a Bluetooth device called [name] looks like a board waiting for
/// firmware. Boards in update mode say so in their name.
bool looksLikeUpdateMode(String name) {
  final n = name.toLowerCase();
  return n.contains('dfu') || n.contains('ota');
}

/// How sending the command went.
enum OtaStartOutcome {
  /// The repeater said it is going into update mode.
  started,

  /// It answered with something else; it probably can't update this way.
  refused,

  /// No answer. It may have restarted into update mode before it could
  /// reply, so looking for it is still worth it.
  noReply,

  /// The radio could not send the command.
  notSent,
}

/// The outcome and what the repeater said, if anything.
typedef OtaStart = ({OtaStartOutcome outcome, String reply});

/// Sends the update command once and judges the answer.
Future<OtaStart> startRepeaterOta(RepeaterCommandLine line) async {
  final reply = await line.ask(startOtaCommand);
  return switch (reply) {
    CommandAnswered(:final text) => (
      outcome: parseSetReply(text) == SetResult.refused
          ? OtaStartOutcome.refused
          : OtaStartOutcome.started,
      reply: text.trim(),
    ),
    CommandNoReply() => (outcome: OtaStartOutcome.noReply, reply: ''),
    CommandNotSent() => (outcome: OtaStartOutcome.notSent, reply: ''),
  };
}

/// Scans for every Bluetooth device nearby, for finding the repeater in
/// update mode. Tests replace it.
final repeaterOtaScanProvider = Provider<Stream<BleTarget> Function()>(
  (ref) =>
      () => ref.read(radioConnectorProvider).scanBluetooth(all: true),
);

/// Whether this device can write firmware over Bluetooth. Null asks the
/// platform; tests set it.
final repeaterOtaCanFlashProvider = Provider<bool?>((ref) => null);
