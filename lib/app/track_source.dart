/// Where a recorded track gets its places from: this device's GPS, or the
/// one in the connected radio, for a computer or tablet without GPS.
library;

import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
    if (gps == null || gps == '0') {
      throw const TrackRadioException(TrackRadioProblem.noGps);
    }
    final key = state.radio.key;

    Future<TrackFix?> ask() async {
      final now = ref.read(connectionProvider);
      if (now is! Connected ||
          now.radio.key != key ||
          now.sync.session.away != null ||
          ref.read(coverModeProvider)) {
        return null;
      }
      try {
        final readings = await now.sync.requestTelemetry();
        return readings == null ? null : trackFixIn(readings);
      } on Object catch (e) {
        if (ref.mounted) ref.read(connectionLogProvider).add('track: $e');
        return null;
      }
    }

    Timer? timer;
    late final StreamController<TrackFix> out;
    Future<void> tick() async {
      final fix = await ask();
      if (fix != null && !out.isClosed) out.add(fix);
    }

    out = StreamController<TrackFix>(
      onListen: () {
        timer = Timer.periodic(trackRadioEvery, (_) => unawaited(tick()));
        unawaited(tick());
      },
      onCancel: () {
        timer?.cancel();
        unawaited(out.close());
      },
    );
    return out.stream;
  },
);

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
