/// Where a recorded track gets its places from: this device's GPS, or the
/// one in the connected radio, for a computer or tablet without GPS.
library;

import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart' show MeshSync;
import '../radio/radio.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'follow.dart' show positionIn;
import 'track_log.dart';

enum TrackSource { device, radio }

const trackSourceSetting = 'track.source';

/// The person's choice. A computer running Linux has no GPS the app can
/// use, so the radio is the first choice there.
final trackSourceProvider = NotifierProvider<TrackSourceChoice, TrackSource>(
  TrackSourceChoice.new,
);

class TrackSourceChoice extends Notifier<TrackSource> {
  bool _chosen = false;

  @override
  TrackSource build() {
    unawaited(_load());
    return defaultTargetPlatform == TargetPlatform.linux
        ? TrackSource.radio
        : TrackSource.device;
  }

  Future<void> _load() async {
    final saved = await ref.read(storeProvider).setting(trackSourceSetting);
    if (!ref.mounted || _chosen) return;
    state = TrackSource.values.asNameMap()[saved] ?? state;
  }

  Future<void> choose(TrackSource source) async {
    _chosen = true;
    state = source;
    await ref.read(storeProvider).saveSetting(trackSourceSetting, source.name);
  }
}

/// Why the radio can't say where it is.
enum TrackRadioProblem { notConnected, noGps }

final class TrackRadioException implements Exception {
  const TrackRadioException(this.problem);

  final TrackRadioProblem problem;

  @override
  String toString() => 'track from the radio: ${problem.name}';
}

/// How often the radio is asked.
const trackRadioEvery = Duration(minutes: 1);

/// The radio a running track gets its places from, and whether its GPS was
/// gone or off when it was last asked. Null without such a track.
typedef TrackRadio = ({String key, bool noGps});

final trackRadioProvider = NotifierProvider<TrackRadioInUse, TrackRadio?>(
  TrackRadioInUse.new,
);

class TrackRadioInUse extends Notifier<TrackRadio?> {
  @override
  TrackRadio? build() => null;

  void _set(TrackRadio? radio) {
    if (ref.mounted) state = radio;
  }
}

/// Why the running track gets no places from its radio just now, or null
/// while all is well.
final trackPausedProvider = Provider<TrackRadioProblem?>((ref) {
  final radio = ref.watch(trackRadioProvider);
  if (radio == null) return null;
  final now = ref.watch(connectionProvider);
  if (now is! Connected || now.radio.key != radio.key) {
    return TrackRadioProblem.notConnected;
  }
  return radio.noGps ? TrackRadioProblem.noGps : null;
});

/// Checks that the radio in use has a GPS that is on, then gives its places
/// from now on. Throws [TrackRadioException] when it can't.
///
/// The radio is asked over the cable, Bluetooth or Wi-Fi: nothing goes over
/// the air. Another radio connected later is not asked, because the track
/// would jump to wherever that one is.
final radioTrackFixesProvider = Provider<Future<Stream<TrackFix>> Function()>(
  (ref) => () async {
    final state = ref.read(connectionProvider);
    if (state is! Connected || state.sync.session.away != null) {
      throw const TrackRadioException(TrackRadioProblem.notConnected);
    }
    final gps = (await state.sync.customSettings())['gps'];
    // Without a GPS a radio answers with the position typed in for it.
    if (!_gpsOn(gps)) {
      throw const TrackRadioException(TrackRadioProblem.noGps);
    }
    final key = state.radio.key;
    final inUse = ref.read(trackRadioProvider.notifier);

    /// Whether [sync] may still be asked for this track.
    bool mayAsk(MeshSync sync) {
      if (!ref.mounted || ref.read(coverModeProvider)) return false;
      final now = ref.read(connectionProvider);
      return now is Connected &&
          identical(now.sync, sync) &&
          now.radio.key == key &&
          sync.session.away == null;
    }

    Timer? timer;
    late final StreamController<TrackFix> out;

    Future<TrackFix?> ask() async {
      final now = ref.read(connectionProvider);
      if (now is! Connected || !mayAsk(now.sync)) return null;
      final sync = now.sync;
      try {
        // Switched off on the way, the radio would go on answering with a
        // stored position. No list at all means the question got lost.
        final settings = await sync.customSettings();
        if (settings.isEmpty || !mayAsk(sync)) return null;
        final on = _gpsOn(settings['gps']);
        if (out.isClosed) return null;
        inUse._set((key: key, noGps: !on));
        if (!on) return null;
        final readings = await sync.requestTelemetry();
        if (readings == null || !mayAsk(sync)) return null;
        return trackFixIn(readings);
      } on Object catch (e) {
        if (ref.mounted) ref.read(connectionLogProvider).add('track: $e');
        return null;
      }
    }

    var asking = false;
    Future<void> tick() async {
      if (asking) return;
      asking = true;
      final fix = await ask().whenComplete(() => asking = false);
      if (fix != null && !out.isClosed) out.add(fix);
    }

    out = StreamController<TrackFix>(
      onListen: () {
        inUse._set((key: key, noGps: false));
        timer = Timer.periodic(trackRadioEvery, (_) => unawaited(tick()));
        unawaited(tick());
      },
      onCancel: () {
        timer?.cancel();
        inUse._set(null);
        unawaited(out.close());
      },
    );
    return out.stream;
  },
);

bool _gpsOn(String? setting) => setting != null && setting != '0';

/// The place in a radio's own [readings], or null without one.
@visibleForTesting
TrackFix? trackFixIn(List<LppReading> readings) {
  final at = positionIn(readings);
  if (at == null) return null;
  double? altitude;
  for (final r in readings) {
    if (r.kind == LppKind.gps && r.values.length > 2 && r.values[2] != 0) {
      altitude = r.values[2];
      break;
    }
  }
  return (latitude: at.latitude, longitude: at.longitude, altitude: altitude);
}
