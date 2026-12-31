/// Checks for the three problems people have most, made from what this app
/// already knows. Nothing is sent over the radio.
library;

import 'dart:async';

import 'package:drift/drift.dart'
    show BooleanExpressionOperators, ComparableExpr;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:universal_ble/universal_ble.dart';

import '../data/data.dart';
import '../presets/area_presets_provider.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'connection_history.dart';
import 'cover_mode.dart';
import 'node_journal.dart';
import 'packet_log.dart';
import 'safety.dart' show safetyClockProvider;
import 'stale_nodes.dart';

/// What the person needs help with.
enum Trouble { notDelivered, cannotConnect, hearNobody }

enum CheckState { ok, problem, unknown }

/// One thing that is looked at.
enum CheckId {
  connected,
  route,
  heardLately,
  inRange,
  bluetooth,
  otherApp,
  nearby,
  otherLink,
  noise,
  area,
  antenna,
}

/// What a check found. [names] are the people it is about, [value] a
/// reading or the name of an area.
final class TroubleCheck {
  const TroubleCheck(
    this.id,
    this.state, {
    this.names = const [],
    this.value,
    this.contact,
    this.denied = false,
  });

  final CheckId id;
  final CheckState state;
  final List<String> names;
  final String? value;

  /// The first person it is about, to open what puts it right.
  final Contact? contact;

  /// For Bluetooth: it is on, but this app may not use it.
  final bool denied;
}

/// Whether Bluetooth can be used.
enum BluetoothAccess { on, off, denied, unknown }

/// Asks the phone about Bluetooth, without asking the person anything.
/// Tests replace this.
final bluetoothAccessProvider = Provider<Future<BluetoothAccess> Function()>(
  (ref) =>
      () => lookAtBluetooth(
        platform: defaultTargetPlatform,
        allowed: UniversalBle.hasPermissions,
        state: UniversalBle.getBluetoothAvailabilityState,
      ),
);

/// Whether Bluetooth can be used, from whether this app is [allowed] to and
/// the [state] the system gives. The permission goes first: Android says
/// "on" without it, and on a Mac asking for the state would bring up the
/// system's question.
Future<BluetoothAccess> lookAtBluetooth({
  required TargetPlatform platform,
  required Future<bool> Function() allowed,
  required Future<AvailabilityState> Function() state,
}) async {
  if (!await allowed()) {
    switch (platform) {
      case TargetPlatform.android:
        return BluetoothAccess.denied;
      case TargetPlatform.macOS:
        // Refused, or never asked: it doesn't say which.
        return BluetoothAccess.unknown;
      default:
        // An iPhone tells the two apart without asking.
        break;
    }
  }
  return switch (await state()) {
    AvailabilityState.poweredOn => BluetoothAccess.on,
    AvailabilityState.poweredOff => BluetoothAccess.off,
    AvailabilityState.unauthorized => BluetoothAccess.denied,
    _ => BluetoothAccess.unknown,
  };
}

/// Noise louder than this, in dBm, drowns out weak signals.
const noisyAbove = -100;

/// A noise reading older than this says nothing about now.
const noiseReadingLasts = Duration(minutes: 10);

const _messagedWithin = Duration(days: 7);
const _heardWithin = Duration(days: 1);
const _inRangeWithin = Duration(hours: 1);

/// Where to begin: the first problem, or else the first thing the app
/// can't look at by itself. Null when all is well.
CheckId? startHere(List<TroubleCheck> checks) =>
    checks.where((c) => c.state == CheckState.problem).firstOrNull?.id ??
    checks.where((c) => c.state == CheckState.unknown).firstOrNull?.id;

/// Looks into one problem. Asking again looks again.
final troubleChecksProvider = FutureProvider.autoDispose
    .family<List<TroubleCheck>, Trouble>((ref, trouble) async {
      // Looked at again when the connection comes or goes, though not each
      // time a setting changes.
      final sync = ref.watch(
        connectionProvider.select((c) => c is Connected ? c.sync : null),
      );
      final radioKey = ref.watch(radioKeyProvider) ?? '';
      final covered = ref.watch(coverModeProvider);
      final now = ref.read(safetyClockProvider)();
      final connected = TroubleCheck(
        CheckId.connected,
        sync == null ? CheckState.problem : CheckState.ok,
      );
      switch (trouble) {
        case Trouble.notDelivered:
          final people = covered || radioKey.isEmpty
              ? const <Contact>[]
              : await _written(ref, radioKey, now);
          return [
            connected,
            _route(people),
            await _heardLately(ref, people, radioKey, now),
            await _inRange(ref, sync, radioKey, now),
          ];
        case Trouble.cannotConnect:
          final access = await ref
              .read(bluetoothAccessProvider)()
              .catchError((Object _) => BluetoothAccess.unknown);
          // A radio that answers proves the rest.
          final proven = sync == null ? CheckState.unknown : CheckState.ok;
          return [
            connected,
            TroubleCheck(CheckId.bluetooth, switch (access) {
              BluetoothAccess.on => CheckState.ok,
              BluetoothAccess.unknown => CheckState.unknown,
              _ => CheckState.problem,
            }, denied: access == BluetoothAccess.denied),
            TroubleCheck(CheckId.nearby, proven),
            TroubleCheck(CheckId.otherApp, proven),
            TroubleCheck(CheckId.otherLink, proven),
          ];
        case Trouble.hearNobody:
          return [
            connected,
            const TroubleCheck(CheckId.antenna, CheckState.unknown),
            _area(ref),
            await _noise(ref, sync, radioKey, now),
            await _inRange(ref, sync, radioKey, now),
          ];
      }
    });

/// The contacts written to lately.
Future<List<Contact>> _written(Ref ref, String radioKey, DateTime now) async {
  final store = ref.read(storeProvider);
  final sent = await store
      .watchOutgoingDirectSince(
        radioKey,
        now.subtract(_messagedWithin).millisecondsSinceEpoch,
      )
      .first;
  final threads = {for (final m in sent) m.thread};
  return [
    for (final c in await store.contacts(radioKey))
      if (threads.contains('d:${c.publicKey}')) c,
  ];
}

TroubleCheck _route(List<Contact> people) {
  final without = [
    for (final c in people)
      if (c.outPathLength == pathUnknown) c,
  ];
  return TroubleCheck(
    CheckId.route,
    people.isEmpty
        ? CheckState.unknown
        : without.isEmpty
        ? CheckState.ok
        : CheckState.problem,
    names: [for (final c in without) c.name],
    contact: without.firstOrNull,
  );
}

Future<TroubleCheck> _heardLately(
  Ref ref,
  List<Contact> people,
  String radioKey,
  DateTime now,
) async {
  final db = ref.read(databaseProvider);
  final store = ref.read(storeProvider);
  final quiet = <String>[];
  for (final c in people) {
    final times = [
      await journalLastHeard(db, radioKey, c.publicKey),
      await store.lastIncomingAt(radioKey, 'd:${c.publicKey}'),
      plausibleHeard(advertTime(c.lastAdvert), now),
    ];
    if (!times.any((t) => t != null && now.difference(t) <= _heardWithin)) {
      quiet.add(c.name);
    }
  }
  return TroubleCheck(
    CheckId.heardLately,
    people.isEmpty
        ? CheckState.unknown
        : quiet.isEmpty
        ? CheckState.ok
        : CheckState.problem,
    names: quiet,
  );
}

/// Whether anyone in range was heard. A packet that came through repeaters
/// counts too: the last of them is in range.
Future<TroubleCheck> _inRange(
  Ref ref,
  MeshSync? sync,
  String radioKey,
  DateTime now,
) async {
  bool recent(DateTime at) => now.difference(at).abs() <= _inRangeWithin;
  var state = CheckState.unknown;
  if (ref.read(packetLogProvider).any((p) => recent(p.at))) {
    state = CheckState.ok;
  } else if (radioKey.isNotEmpty) {
    final db = ref.read(databaseProvider);
    final since = now.subtract(_inRangeWithin).millisecondsSinceEpoch;
    final seen =
        await (db.select(db.journalSightings)
              ..where(
                (s) =>
                    s.radioKey.equals(radioKey) &
                    s.at.isBiggerOrEqualValue(since),
              )
              ..limit(1))
            .get();
    if (seen.isNotEmpty) {
      state = CheckState.ok;
    } else if (sync != null) {
      // Silence only means something once it has gone on for a while.
      final log = ref.read(connectionLogProvider);
      await log.load();
      final last = connectionHistory(log.entries).lastOrNull;
      if (last != null &&
          last.change == LinkChange.connected &&
          now.difference(last.at) >= _inRangeWithin) {
        state = CheckState.problem;
      }
    }
  }
  return TroubleCheck(CheckId.inRange, state);
}

/// The noise the radio hears, asked for now if the last reading is old.
Future<TroubleCheck> _noise(
  Ref ref,
  MeshSync? sync,
  String radioKey,
  DateTime now,
) async {
  if (sync == null) {
    return const TroubleCheck(CheckId.noise, CheckState.unknown);
  }
  final samples = await ref.read(storeProvider).watchRadioStats(radioKey).first;
  final last = samples.lastOrNull;
  final fresh =
      last != null &&
      now.difference(DateTime.fromMillisecondsSinceEpoch(last.at)).abs() <
          noiseReadingLasts;
  final dbm = fresh
      ? last.noiseFloor
      : (await sync.sampleRadioStats())?.noiseFloor;
  // Nought is what a radio says before it has measured anything.
  if (dbm == null || dbm == 0) {
    return const TroubleCheck(CheckId.noise, CheckState.unknown);
  }
  return TroubleCheck(
    CheckId.noise,
    dbm > noisyAbove ? CheckState.problem : CheckState.ok,
    value: '$dbm',
  );
}

TroubleCheck _area(Ref ref) {
  final area = ref.watch(activeAreaProvider);
  final radio = ref.watch(radioSettingsProvider);
  if (area == null || radio == null) {
    return const TroubleCheck(CheckId.area, CheckState.unknown);
  }
  return TroubleCheck(
    CheckId.area,
    area.changesFrom(radio).isEmpty ? CheckState.ok : CheckState.problem,
    value: area.name,
  );
}
