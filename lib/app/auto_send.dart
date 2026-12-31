/// What everything the app sends by itself has in common: automatic replies
/// and automation rules share one allowance, and keep still at the same
/// moments.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'mesh_alerts.dart' show updatingFirmwareProvider;
import 'network_scan.dart';
import 'safety.dart';

/// Most automatic messages in any hour, whatever sends them.
const autoSendHourlyLimit = 20;

const autoSentSetting = 'automation.sent';

/// Counts the messages the app sent by itself in the last hour. It isn't
/// part of the connection, so changing radio doesn't start it over, and with
/// a [MeshStore] it is kept when the app closes.
final class AutoSendBudget {
  AutoSendBudget([this._store]);

  final MeshStore? _store;
  final _sent = <DateTime>[];

  /// Done when what was sent before the app closed is counted too.
  late final Future<void> loaded = _load();

  Future<void> _load() async {
    try {
      final raw = await _store?.setting(autoSentSetting);
      if (raw == null) return;
      _sent.addAll([
        for (final at in jsonDecode(raw) as List)
          if (at is int) DateTime.fromMillisecondsSinceEpoch(at),
      ]);
    } on Object {
      // Unreadable: it counts from now.
    }
  }

  Future<void> _save() async {
    await loaded;
    try {
      await _store?.saveSetting(
        autoSentSetting,
        jsonEncode([for (final t in _sent) t.millisecondsSinceEpoch]),
      );
    } on Object {
      // It still counts until the app closes.
    }
  }

  /// How many went out in the [time] before [now], an hour at most.
  int sentIn(Duration time, DateTime now) {
    // One that is still to come counts too: the clock was set back, or
    // [now] was read before it went out.
    return _sent.where((t) => now.difference(t).abs() < time).length;
  }

  /// Whether another message may go out at [now].
  bool hasRoom(DateTime now) =>
      sentIn(const Duration(hours: 1), now) < autoSendHourlyLimit;

  void note(DateTime now) {
    _sent
      ..removeWhere((t) => now.difference(t).abs() >= const Duration(hours: 1))
      ..add(now);
    if (_store != null) unawaited(_save());
  }
}

final autoSendBudgetProvider = Provider<AutoSendBudget>(
  (ref) => AutoSendBudget(ref.watch(storeProvider)),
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
  final safety = await ref.read(safetyProvider.future);
  // No waiting from here on, so what it says is so when it returns.
  if (safety.sosActive ||
      (ref.read(safetyProvider).value?.sosActive ?? false) ||
      ref.read(callingForHelpProvider).isOn(ref.read(safetyClockProvider)())) {
    return AutoSendHold.sos;
  }
  if (ref.read(updatingFirmwareProvider)) return AutoSendHold.busy;
  final away =
      ref.read(networkScanProvider).running ||
      ref.read(awayFromHomeNetworkProvider) != null;
  return away ? AutoSendHold.busy : null;
}
