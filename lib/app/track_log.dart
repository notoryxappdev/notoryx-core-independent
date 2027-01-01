/// Recording a walk from the phone's GPS or the radio's, and exporting it as
/// GPX. Nothing goes over the mesh for it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import 'connection.dart';
import 'language.dart';
import 'range_rings.dart' show metresBetween;
import 'sharing.dart' show FileSaver;
import 'track_source.dart';

/// One GPS reading.
typedef TrackFix = ({double latitude, double longitude, double? altitude});

/// The phone's moving position, or an error when location isn't allowed.
/// Tests replace this.
final trackFixesProvider = Provider<Stream<TrackFix> Function()>(
  (ref) => () async* {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const TrackLocationException();
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw const TrackLocationException();
    }
    final LocationSettings settings = Platform.isAndroid
        ? AndroidSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: trackMinMetres,
            // Keeps GPS running with the screen off.
            foregroundNotificationConfig: ForegroundNotificationConfig(
              notificationTitle: ref.read(appL10nProvider).trackNoticeTitle,
              notificationText: ref.read(appL10nProvider).trackNoticeText,
              enableWakeLock: true,
            ),
          )
        : const LocationSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: trackMinMetres,
          );
    yield* Geolocator.getPositionStream(locationSettings: settings).map(
      (p) => (
        latitude: p.latitude,
        longitude: p.longitude,
        altitude: p.altitude == 0 ? null : p.altitude,
      ),
    );
  },
);

/// Metres moved before another point is stored.
const trackMinMetres = 10;

/// Location is off or not allowed.
final class TrackLocationException implements Exception {
  const TrackLocationException();

  @override
  String toString() =>
      'Location is off or not allowed for NOTORYX Independent.';
}

/// The id of the track being recorded, or null.
final trackRecorderProvider = NotifierProvider<TrackRecorder, int?>(
  TrackRecorder.new,
);

class TrackRecorder extends Notifier<int?> {
  StreamSubscription<TrackFix>? _fixes;

  /// Set from the tap until the track is there, so that a second tap in
  /// between doesn't start another one.
  bool _starting = false;

  @override
  int? build() {
    ref.onDispose(() => unawaited(_fixes?.cancel()));
    return null;
  }

  /// Starts a new track named [name] with places from [source]. Any earlier
  /// unfinished track is ended.
  Future<void> start(
    String name, {
    TrackSource source = TrackSource.device,
  }) async {
    if (_starting || state != null) return;
    _starting = true;
    final store = ref.read(storeProvider);
    final Stream<TrackFix> fixes;
    final int id;
    try {
      // The radio is asked first whether it can, which takes a moment.
      fixes = source == TrackSource.radio
          ? await ref.read(radioTrackFixesProvider)()
          : ref.read(trackFixesProvider)();
      await store.endOpenTracks();
      id = await store.startTrack(name);
      state = id;
    } finally {
      _starting = false;
    }
    final failed = Completer<void>();
    TrackFix? last;
    _fixes = fixes.listen(
      (fix) {
        // A radio at rest says the same place every minute. The phone
        // leaves those out by itself.
        if (source == TrackSource.radio) {
          final from = last;
          if (from != null &&
              metresBetween(
                    LatLng(from.latitude, from.longitude),
                    LatLng(fix.latitude, fix.longitude),
                  ) <
                  trackMinMetres) {
            return;
          }
          last = fix;
        }
        final saved = store.addTrackPoint(
          id,
          latitude: fix.latitude,
          longitude: fix.longitude,
          altitude: fix.altitude,
        );
        unawaited(
          saved.catchError((Object e) {
            ref.read(connectionLogProvider).add('track: $e');
          }),
        );
      },
      onError: (Object e) {
        if (!failed.isCompleted) failed.completeError(e);
      },
    );
    // A refused permission arrives straight away; report it to the caller.
    await Future.any([
      failed.future,
      Future<void>.delayed(const Duration(milliseconds: 300)),
    ]).catchError((Object e) async {
      await stop();
      await store.deleteTrack(id);
      throw e;
    });
  }

  /// Stops recording and closes the track.
  Future<void> stop() async {
    await _fixes?.cancel();
    _fixes = null;
    if (state == null) return;
    state = null;
    await ref.read(storeProvider).endOpenTracks();
  }
}

/// Saves a finished GPX file. Tests replace this.
final trackFileSaverProvider =
    Provider<Future<bool> Function(String name, Uint8List bytes)>(
      (ref) =>
          (name, bytes) async =>
              await FilePicker.saveFile(
                fileName: name,
                bytes: bytes,
                dialogTitle: ref.read(appL10nProvider).pdevSaveFile,
              ) !=
              null,
    );

/// Length of the line through [points], in metres.
double trackLengthMetres(List<TrackPoint> points) {
  var total = 0.0;
  for (var i = 1; i < points.length; i++) {
    total += metresBetween(
      LatLng(points[i - 1].latitude, points[i - 1].longitude),
      LatLng(points[i].latitude, points[i].longitude),
    );
  }
  return total;
}

/// How far apart the places in a rounded track are, in metres.
const trackRoundedMetres = 100.0;

/// [points] moved to the nearest corner of a grid of about
/// [trackRoundedMetres], for handing out a track without the exact places.
/// Stays at one corner become one point, and heights are left out: together
/// with a map they would give the place away again.
List<TrackPoint> roundedTrack(List<TrackPoint> points) {
  // A degree of latitude is about 111.2 km everywhere.
  const step = 0.0009;
  final out = <TrackPoint>[];
  for (final p in points) {
    final lat = (p.latitude / step).round() * step;
    // Degrees of longitude get narrower towards the poles. Worked out from
    // the rounded latitude, so that neighbours share the same corners.
    final narrow = math.max(math.cos(lat * math.pi / 180), 0.01);
    final wide = step / narrow;
    final lon = (p.longitude / wide).round() * wide;
    final latitude = double.parse(lat.toStringAsFixed(5));
    final longitude = double.parse(lon.clamp(-180, 180).toStringAsFixed(5));
    if (out.lastOrNull case final last?
        when last.latitude == latitude && last.longitude == longitude) {
      continue;
    }
    out.add(
      TrackPoint(
        id: p.id,
        track: p.track,
        at: p.at,
        latitude: latitude,
        longitude: longitude,
      ),
    );
  }
  return out;
}

/// [track] as a GPX 1.1 document.
@visibleForTesting
String gpxFor(Track track, List<TrackPoint> points) {
  const escape = HtmlEscape(HtmlEscapeMode.element);
  String time(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
  final out = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln(
      '<gpx version="1.1" creator="NOTORYX Independent" '
      'xmlns="http://www.topografix.com/GPX/1/1">',
    )
    ..writeln('  <trk>')
    ..writeln('    <name>${escape.convert(track.name)}</name>')
    ..writeln('    <trkseg>');
  for (final p in points) {
    out.writeln('      <trkpt lat="${p.latitude}" lon="${p.longitude}">');
    if (p.altitude case final ele?) out.writeln('        <ele>$ele</ele>');
    out
      ..writeln('        <time>${time(p.at)}</time>')
      ..writeln('      </trkpt>');
  }
  out
    ..writeln('    </trkseg>')
    ..writeln('  </trk>')
    ..writeln('</gpx>');
  return out.toString();
}

/// Hands [track] over as a file to [give], which is asked with the way to
/// save it, and returns its answer. With [rounded] the exact places stay
/// here.
Future<bool?> exportTrack(
  WidgetRef ref,
  Track track, {
  bool rounded = false,
  Future<bool?> Function(FileSaver save, String name, Uint8List bytes)? give,
}) async {
  final save = ref.read(trackFileSaverProvider);
  final all = await ref.read(storeProvider).watchTrackPoints(track.id).first;
  final points = rounded ? roundedTrack(all) : all;
  final safe = track.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-');
  final name = '$safe.gpx';
  final bytes = utf8.encode(gpxFor(track, points));
  return give == null ? save(name, bytes) : give(save, name, bytes);
}
