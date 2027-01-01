/// An advert to the nodes nearby whenever the radio's own GPS has moved it
/// far enough, for people who want to be seen on the way.
///
/// Off until the person switches it on for a radio, and then only while that
/// radio puts its position in its adverts anyway.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'auto_send.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'demo_mode.dart';
import 'safety.dart' show safetyClockProvider;

const _prefix = 'gps_advert:';

/// Settings key that holds whether [radioKey] adverts when it moves.
String gpsAdvertSetting(String radioKey) => '$_prefix$radioKey';

/// Settings key for the seconds between GPS readings, as last set in the
/// app. The radio doesn't tell it.
String gpsIntervalSetting(String radioKey) => 'gps_interval:$radioKey';

/// The least time between two of these adverts.
const gpsAdvertLeast = Duration(minutes: 1);

/// The least distance between two of them, in metres.
const gpsAdvertDistance = 100.0;

/// They take no more than this many of the hour's automatic messages, so
/// that someone driving leaves some for everything else.
const gpsAdvertShare = autoSendHourlyLimit ~/ 2;

/// Whether the radio with this key adverts when it moves.
final gpsAdvertProvider = StreamProvider.family<bool, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(gpsAdvertSetting(radioKey))
      .map((m) => m[''] == '1')
      .distinct(),
);

/// Turns it on or off for one radio.
Future<void> setGpsAdvert(
  MeshStore store,
  String radioKey, {
  required bool on,
}) => on
    ? store.saveSetting(gpsAdvertSetting(radioKey), '1')
    : store.removeSetting(gpsAdvertSetting(radioKey));

/// How often the radio is asked where it is. That stays between the phone
/// and the radio.
final gpsAdvertCheckEveryProvider = Provider<Duration>((ref) => gpsAdvertLeast);

/// Sends the adverts while it is on. Its value is the check itself, for
/// tests.
final gpsAdvertRunnerProvider = Provider<Future<void> Function()>((ref) {
  // Only the connection itself: each change of the radio's settings would
  // begin the count anew otherwise.
  final sync = ref.watch(
    connectionProvider.select((s) => s is Connected ? s.sync : null),
  );
  final radio = sync?.radio;
  if (sync == null || radio == null || ref.watch(demoModeProvider)) {
    return () async {};
  }
  final radioKey = radio.key;
  final on = ref.watch(
    gpsAdvertProvider(radioKey).select((v) => v.value ?? false),
  );
  if (!on) return () async {};

  // Where others last learned it was. Nobody is told just for connecting.
  var told = MeshSync.positionOf(radio.self);
  DateTime? last;
  var checking = false;

  Future<bool> still() async =>
      await autoSendHold(ref) != null ||
      !ref.mounted ||
      ref.read(coverModeProvider) ||
      sync.session.isClosed;

  Future<void> check() async {
    final clock = ref.read(safetyClockProvider);
    final store = ref.read(storeProvider);
    final interval =
        int.tryParse(await store.setting(gpsIntervalSetting(radioKey)) ?? '') ??
        0;
    final least = Duration(
      seconds: math.max(gpsAdvertLeast.inSeconds, math.min(interval, 86400)),
    );
    if (last case final at? when clock().difference(at).abs() < least) return;
    if (await still()) return;
    // A position typed in by hand isn't the radio moving.
    final gps = (await sync.customSettings())['gps'];
    if (gps == null || gps == '0') return;
    final self = await sync.session.request<SelfInfo>(
      AppStart(appName: sync.appName),
    );
    final here = MeshSync.positionOf(self);
    if (here == null || self.advertLocationPolicy != 1) return;
    final before = told;
    if (before == null) {
      told = here;
      return;
    }
    final moved = const Distance(roundResult: false).as(
      LengthUnit.Meter,
      LatLng(before.lat, before.lon),
      LatLng(here.lat, here.lon),
    );
    if (moved < gpsAdvertDistance) return;
    final budget = ref.read(autoSendBudgetProvider);
    await budget.loaded;
    // An SOS or the cover may have begun while the radio answered.
    if (await still()) return;
    final now = clock();
    if (!budget.hasRoom(now) ||
        budget.sentIn(const Duration(hours: 1), now) >= gpsAdvertShare) {
      return;
    }
    budget.note(now);
    last = now;
    await sync.sendAdvert();
    told = here;
  }

  Future<void> guarded() async {
    if (checking || !ref.mounted) return;
    checking = true;
    try {
      await check();
    } on Object catch (e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('gps advert: $e');
    } finally {
      checking = false;
    }
  }

  final timer = Timer.periodic(
    ref.watch(gpsAdvertCheckEveryProvider),
    (_) => unawaited(guarded()),
  );
  ref.onDispose(timer.cancel);
  return guarded;
});
