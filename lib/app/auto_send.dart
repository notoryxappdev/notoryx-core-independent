/// What everything the app sends by itself has in common: automatic replies
/// and automation rules share one allowance, and keep still at the same
/// moments.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';
import 'mesh_alerts.dart' show updatingFirmwareProvider;
import 'network_scan.dart';
import 'safety.dart';

/// Most automatic messages in any hour, whatever sends them.
const autoSendHourlyLimit = 20;

/// Counts the messages the app sent by itself in the last hour. It isn't
/// part of the connection, so changing radio doesn't start it over.
final class AutoSendBudget {
  final _sent = <DateTime>[];

  /// How many went out in the [time] before [now], an hour at most.
  int sentIn(Duration time, DateTime now) {
    // One that is still to come was noted while the clock was wrong.
    _sent.removeWhere(
      (t) => t.isAfter(now) || now.difference(t) >= const Duration(hours: 1),
    );
    return _sent.where((t) => now.difference(t) < time).length;
  }

  /// Whether another message may go out at [now].
  bool hasRoom(DateTime now) =>
      sentIn(const Duration(hours: 1), now) < autoSendHourlyLimit;

  void note(DateTime now) => _sent.add(now);
}

final autoSendBudgetProvider = Provider<AutoSendBudget>(
  (ref) => AutoSendBudget(),
);

/// Why nothing may be sent automatically now.
enum AutoSendHold {
  /// This phone is calling for help, which comes before everything else.
  sos,

  /// The radio is on another network's settings or getting new firmware.
  busy,
}

/// Why nothing may be sent automatically now, or null when it may.
Future<AutoSendHold?> autoSendHold(Ref ref) async {
  if ((await ref.read(safetyProvider.future)).sosActive) {
    return AutoSendHold.sos;
  }
  if (ref.read(updatingFirmwareProvider)) return AutoSendHold.busy;
  final scan = ref.read(networkScanProvider);
  if (scan.running || scan.problem == ScanProblem.notRestored) {
    return AutoSendHold.busy;
  }
  final radioKey = ref.read(radioKeyProvider);
  // A scan that was cut short: the radio isn't on its own settings yet.
  final pending =
      radioKey != null &&
      await ref.read(storeProvider).setting(scanRestoreSetting(radioKey)) !=
          null;
  return pending ? AutoSendHold.busy : null;
}
