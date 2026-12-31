/// Trail areas kept on the phone: downloading them, the list of them, and
/// finding a route or a place in them with no signal.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/data.dart';
import 'capped_fetch.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'places.dart';
import 'range_rings.dart' show metresBetween;
import 'text_folding.dart';
import 'trail_data.dart';
import 'trail_router.dart';

/// The largest area that can be downloaded, in square kilometres.
const maxTrailSquareKm = 2500.0;

/// The room all trail areas may take together.
const maxTrailStorage = 500 * 1000 * 1000;

/// The most areas kept.
const maxTrailAreas = 100;

/// The longest name an area can have.
const maxTrailAreaName = 60;

/// The largest answer that's read, unpacked.
const maxTrailReply = 48 * 1024 * 1024;

/// The most points looked through for one route.
const maxRouteTrailPoints = 2500000;

/// How long a download may take: the service itself stops at 90 seconds.
const trailDownloadTimeout = Duration(seconds: 120);

/// What the app calls itself to the map data service, whose rules ask for a
/// name. It says nothing about the person.
const trailUserAgent = 'NOTORYX-Independent trail download';

final _trailServer = Uri.https('overpass-api.de', '/api/interpreter');

const _areasKey = 'trails:areas';

/// One downloaded area.
final class TrailArea {
  const TrailArea({
    required this.id,
    required this.name,
    required this.box,
    required this.reach,
    required this.bytes,
    required this.points,
    required this.places,
    required this.saved,
  });

  /// Names its files. Digits only.
  final String id;
  final String name;

  /// The part of the map that was asked for.
  final TrailBox box;

  /// The box all its trails are in. A trail that leaves [box] is kept
  /// whole, so this is a little bigger.
  final TrailBox reach;

  /// The size of its files.
  final int bytes;

  /// How many points its trails have.
  final int points;

  /// How many named places it has.
  final int places;

  final DateTime saved;

  static List<double> _list(TrailBox b) => [b.south, b.west, b.north, b.east];

  static TrailBox? _box(Object? json) {
    if (json
        case [final num south, final num west, final num north, final num east]
        when south <= north && west <= east) {
      return (
        south: south.toDouble(),
        west: west.toDouble(),
        north: north.toDouble(),
        east: east.toDouble(),
      );
    }
    return null;
  }

  Map<String, Object?> _toJson() => {
    'id': id,
    'name': name,
    'box': _list(box),
    'reach': _list(reach),
    'bytes': bytes,
    'points': points,
    'places': places,
    'saved': saved.millisecondsSinceEpoch,
  };

  static TrailArea? _fromJson(Object? json) {
    if (json
        case {
          'id': final String id,
          'name': final String name,
          'bytes': final int bytes,
          'points': final int points,
          'places': final int places,
          'saved': final int saved,
        }
        // The id becomes a file name, so nothing but digits gets through.
        when RegExp(r'^\d{1,20}$').hasMatch(id) && bytes >= 0 && points >= 0) {
      final box = _box(json['box']), reach = _box(json['reach']);
      if (box == null || reach == null) return null;
      return TrailArea(
        id: id,
        name: name,
        box: box,
        reach: reach,
        bytes: bytes,
        points: points,
        places: places,
        saved: DateTime.fromMillisecondsSinceEpoch(saved),
      );
    }
    return null;
  }
}

List<TrailArea> _decodeAreas(String? raw) {
  if (raw == null) return const [];
  try {
    final json = jsonDecode(raw);
    return [
      if (json is List)
        for (final entry in json) ?TrailArea._fromJson(entry),
    ];
  } on FormatException {
    return const [];
  }
}

/// The downloaded areas, newest first.
final trailAreasProvider = StreamProvider<List<TrailArea>>(
  (ref) => uncovered(
    ref,
    const [],
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(_areasKey)
        .map((m) => _decodeAreas(m[''])),
  ),
);

/// Folder the trail files are in. Tests replace this.
final trailDirProvider = FutureProvider<Directory>((ref) async {
  final support = await getApplicationSupportDirectory();
  return Directory(p.join(support.path, 'trails')).create(recursive: true);
});

/// Makes the connection a download uses. Tests replace this.
final trailClientProvider = Provider<http.Client Function()>(
  (ref) => http.Client.new,
);

/// Runs heavy work away from the screen. Tests replace this to run it
/// where they are.
final trailWorkerProvider = Provider<Future<T> Function<T>(T Function() work)>(
  (ref) => _away,
);

Future<T> _away<T>(T Function() work) => Isolate.run(work);

/// Where [id]'s trails are in [dir].
String trailLinesPath(String dir, String id) => p.join(dir, '$id.trails');

/// Where [id]'s places are in [dir].
String trailPlacesPath(String dir, String id) => p.join(dir, '$id.places');

/// Why an area couldn't be downloaded.
enum TrailDownloadProblem {
  cancelled,
  noConnection,
  tooSlow,

  /// The service is busy, or gave up part way.
  busy,

  /// The area has more trails than the app can take.
  tooMuch,

  /// There are no trails there.
  nothing,

  /// The answer made no sense.
  broken,

  /// No room left under [maxTrailStorage] or [maxTrailAreas].
  full,

  /// The phone wouldn't save the files.
  notSaved,
}

/// How far a download is. Null in [trailDownloadProvider] when there's
/// none.
typedef TrailDownload = ({String name, int bytes, bool reading});

/// The download going on now, if any. It goes on when its screen is left.
final trailDownloadProvider = NotifierProvider<TrailDownloader, TrailDownload?>(
  TrailDownloader.new,
);

/// Downloads areas, one at a time.
class TrailDownloader extends Notifier<TrailDownload?> {
  CancelSwitch? _cancel;

  @override
  TrailDownload? build() {
    ref.onDispose(() => _cancel?.cancel());
    return null;
  }

  /// Stops the download. Nothing of it is kept.
  void cancel() => _cancel?.cancel();

  /// Downloads the trails in [box] as an area called [name]. Null when it
  /// worked, otherwise why it didn't. Does nothing while another download
  /// is going on.
  Future<TrailDownloadProblem?> download(TrailBox box, String name) async {
    if (state != null) return TrailDownloadProblem.busy;
    final cancel = _cancel = CancelSwitch();
    state = (name: name, bytes: 0, reading: false);
    final client = ref.read(trailClientProvider)();
    final store = ref.read(storeProvider);
    final worker = ref.read(trailWorkerProvider);
    final id = '${DateTime.now().microsecondsSinceEpoch}';
    Directory? dir;
    var kept = false;
    try {
      final areas = _decodeAreas(await store.setting(_areasKey));
      if (!_hasRoom(areas, 0)) return TrailDownloadProblem.full;
      final request = http.Request('POST', _trailServer)
        ..headers['User-Agent'] = trailUserAgent
        ..bodyFields = {'data': trailQuery(box)};
      final reply = await fetchCapped(
        client,
        request,
        maxBytes: maxTrailReply,
        timeout: trailDownloadTimeout,
        cancel: cancel,
        onBytes: (bytes) {
          if (!ref.mounted) return;
          // Once every 100 kB is plenty for a line of text.
          if (bytes - (state?.bytes ?? 0) < 100000) return;
          state = (name: name, bytes: bytes, reading: false);
        },
      );
      if (reply.status == 429 || reply.status >= 500) {
        return TrailDownloadProblem.busy;
      }
      if (reply.status != 200) return TrailDownloadProblem.broken;
      if (ref.mounted) {
        state = (name: name, bytes: reply.bytes.length, reading: true);
      }
      final packed = await _pack(worker, reply.bytes);
      cancel.check();
      final bytes = packed.lines.length + packed.places.length;
      final folder = await ref.read(trailDirProvider.future);
      dir = folder;
      await _write(trailLinesPath(folder.path, id), packed.lines);
      await _write(trailPlacesPath(folder.path, id), packed.places);
      cancel.check();
      final area = TrailArea(
        id: id,
        name: _areaName(name),
        box: box,
        reach: packed.reach,
        bytes: bytes,
        points: packed.points,
        places: packed.count,
        saved: DateTime.now(),
      );
      await store.changeSetting(_areasKey, (raw) {
        final now = _decodeAreas(raw);
        kept = _hasRoom(now, bytes);
        return kept ? _encodeAreas([area, ...now]) : raw;
      });
      return kept ? null : TrailDownloadProblem.full;
    } on FetchException catch (e) {
      return switch (e.problem) {
        FetchProblem.cancelled => TrailDownloadProblem.cancelled,
        FetchProblem.noConnection => TrailDownloadProblem.noConnection,
        FetchProblem.tooSlow => TrailDownloadProblem.tooSlow,
        FetchProblem.tooBig => TrailDownloadProblem.tooMuch,
      };
    } on TrailReadException catch (e) {
      return switch (e.problem) {
        TrailReadProblem.broken => TrailDownloadProblem.broken,
        TrailReadProblem.incomplete => TrailDownloadProblem.busy,
        TrailReadProblem.tooMuch => TrailDownloadProblem.tooMuch,
        TrailReadProblem.nothing => TrailDownloadProblem.nothing,
      };
    } on Object {
      return TrailDownloadProblem.notSaved;
    } finally {
      client.close();
      if (!kept && dir != null) await _deleteFiles(dir.path, id);
      _cancel = null;
      if (ref.mounted) state = null;
    }
  }

  static bool _hasRoom(List<TrailArea> areas, int bytes) =>
      areas.length < maxTrailAreas &&
      areas.fold(bytes, (sum, a) => sum + a.bytes) < maxTrailStorage;
}

String _areaName(String name) =>
    String.fromCharCodes(name.trim().runes.take(maxTrailAreaName));

String? _encodeAreas(List<TrailArea> areas) =>
    areas.isEmpty ? null : jsonEncode([for (final a in areas) a._toJson()]);

typedef _Packed = ({
  Uint8List lines,
  Uint8List places,
  TrailBox reach,
  int points,
  int count,
});

/// On its own so the work sent to the other isolate holds only [bytes].
Future<_Packed> _pack(
  Future<T> Function<T>(T Function() work) worker,
  Uint8List bytes,
) => worker(() {
  final reading = readTrailReply(bytes);
  return (
    lines: packTrailLines(reading.lines),
    places: packTrailPlaces(reading.places),
    reach: reading.lines.box!,
    points: reading.lines.points,
    count: reading.places.length,
  );
});

/// Writes beside the file first, so a crash never leaves half a file under
/// its real name.
Future<void> _write(String path, List<int> bytes) async {
  final beside = File('$path.part');
  await beside.writeAsBytes(bytes, flush: true);
  await beside.rename(path);
}

Future<void> _deleteFiles(String dir, String id) async {
  for (final path in [trailLinesPath(dir, id), trailPlacesPath(dir, id)]) {
    for (final file in [File(path), File('$path.part')]) {
      try {
        if (file.existsSync()) await file.delete();
      } on FileSystemException {
        // Left behind; nothing lists it.
      }
    }
  }
}

/// Deletes a downloaded area and its files.
Future<void> deleteTrailArea(MeshStore store, Directory dir, String id) async {
  await store.changeSetting(
    _areasKey,
    (raw) => _encodeAreas([
      for (final a in _decodeAreas(raw))
        if (a.id != id) a,
    ]),
  );
  await _deleteFiles(dir.path, id);
}

/// The trails of the area with this id, for drawing. Null when its file is
/// missing or damaged.
final trailLinesProvider = FutureProvider.autoDispose
    .family<TrailLines?, String>((ref, id) async {
      final dir = await ref.watch(trailDirProvider.future);
      return _loadLines(
        ref.watch(trailWorkerProvider),
        trailLinesPath(dir.path, id),
      );
    });

Future<TrailLines?> _loadLines(
  Future<T> Function<T>(T Function() work) worker,
  String path,
) => worker(() => _readLines(path));

TrailLines? _readLines(String path) {
  try {
    return unpackTrailLines(File(path).readAsBytesSync());
  } on FileSystemException {
    return null;
  }
}

/// Every named place in the downloaded areas, each once.
final trailPlacesProvider = FutureProvider.autoDispose<List<TrailPlace>>((
  ref,
) async {
  final areas = ref.watch(trailAreasProvider).value ?? const [];
  if (areas.isEmpty) return const [];
  final dir = await ref.watch(trailDirProvider.future);
  return _loadPlaces(ref.watch(trailWorkerProvider), [
    for (final a in areas) trailPlacesPath(dir.path, a.id),
  ]);
});

Future<List<TrailPlace>> _loadPlaces(
  Future<T> Function<T>(T Function() work) worker,
  List<String> paths,
) => worker(() {
  final all = <TrailPlace>{};
  for (final path in paths) {
    try {
      all.addAll(unpackTrailPlaces(File(path).readAsBytesSync()) ?? const []);
    } on FileSystemException {
      // A missing file has no places.
    }
  }
  return all.toList();
});

/// Something found by name: a downloaded place, or one of the person's own
/// waypoints, whose [kind] is null.
typedef TrailFind = ({String name, LatLng at, TrailPlaceKind? kind});

/// The places and [waypoints] whose name has [query] in it, at most [most].
/// Names that start with it come first. Capitals and accents don't matter.
List<TrailFind> searchTrailPlaces(
  String query, {
  required List<TrailPlace> places,
  List<Waypoint> waypoints = const [],
  int most = 30,
}) {
  final wanted = foldText(query);
  if (wanted.isEmpty) return const [];
  final starting = <TrailFind>[], holding = <TrailFind>[];
  void look(TrailFind find) {
    final name = foldText(find.name);
    if (name.startsWith(wanted)) {
      starting.add(find);
    } else if (name.contains(wanted)) {
      holding.add(find);
    }
  }

  for (final w in waypoints) {
    look((name: w.name, at: w.at, kind: null));
  }
  for (final place in places) {
    look((name: place.name, at: place.at, kind: place.kind));
  }
  return [...starting, ...holding].take(most).toList();
}

/// The areas to look through for a route: those around the start, and every
/// area that touches one of those, on and on. [skipped] says whether some
/// were left out to stay under [most] points.
@visibleForTesting
({List<TrailArea> areas, bool skipped}) areasForRoute(
  List<TrailArea> all,
  LatLng start,
  LatLng end, {
  int most = maxRouteTrailPoints,
}) {
  // Inside the square asked for counts too, even far from its trails: then
  // it's a trail that's missing, not an area.
  bool holds(TrailArea a, LatLng at) =>
      boxHolds(a.box, at) || boxHolds(widerBox(a.reach, trailReach), at);
  final joined = [
    for (final a in all)
      if (holds(a, start)) a,
  ];
  for (var i = 0; i < joined.length; i++) {
    for (final a in all) {
      if (!joined.contains(a) && boxesMeet(joined[i].reach, a.reach)) {
        joined.add(a);
      }
    }
  }
  final middle = LatLng(
    (start.latitude + end.latitude) / 2,
    (start.longitude + end.longitude) / 2,
  );
  double away(TrailArea a) => holds(a, start) || holds(a, end)
      ? 0
      : metresBetween(
          middle,
          LatLng(
            middle.latitude.clamp(a.reach.south, a.reach.north),
            middle.longitude.clamp(a.reach.west, a.reach.east),
          ),
        );
  joined.sort((a, b) => away(a).compareTo(away(b)));
  final out = <TrailArea>[];
  var points = 0;
  for (final a in joined) {
    // The first is always taken: one area is never too much.
    if (out.isNotEmpty && points + a.points > most) continue;
    out.add(a);
    points += a.points;
  }
  return (areas: out, skipped: out.length < joined.length);
}

/// Finds the shortest walk from [start] to [end] along the downloaded
/// trails, without holding up the screen. Never throws.
final trailRouteFinderProvider =
    Provider<Future<TrailRouteResult> Function(LatLng start, LatLng end)>(
      (ref) => (start, end) async {
        try {
          final all = await ref.read(trailAreasProvider.future);
          final (:areas, :skipped) = areasForRoute(all, start, end);
          if (areas.isEmpty) {
            return const NoTrailRoute(TrailRouteProblem.noArea);
          }
          final dir = await ref.read(trailDirProvider.future);
          final found = await _findRoute(
            ref.read(trailWorkerProvider),
            [for (final a in areas) trailLinesPath(dir.path, a.id)],
            start,
            end,
          );
          return switch (found) {
            NoTrailRoute(
              problem: TrailRouteProblem.notConnected ||
                  TrailRouteProblem.endTooFar,
            )
                when skipped =>
              const NoTrailRoute(TrailRouteProblem.tooMuchData),
            _ => found,
          };
        } on Object {
          return const NoTrailRoute(TrailRouteProblem.damaged);
        }
      },
    );

Future<TrailRouteResult> _findRoute(
  Future<T> Function<T>(T Function() work) worker,
  List<String> paths,
  LatLng start,
  LatLng end,
) => worker(() {
  final areas = [for (final path in paths) ?_readLines(path)];
  if (areas.isEmpty) return const NoTrailRoute(TrailRouteProblem.damaged);
  final found = TrailNetwork(areas).route(start, end);
  // A damaged file could be why nothing was found; say so.
  return found is NoTrailRoute && areas.length < paths.length
      ? const NoTrailRoute(TrailRouteProblem.damaged)
      : found;
});

/// The line to keep for [route], walked from [start] to [end]: with the
/// ground to and from the trail, and few enough points to be a saved route
/// without cutting its corners.
List<PlacePoint> trailRoutePoints(TrailRoute route, LatLng start, LatLng end) {
  final line = [
    if (route.startOffMetres >= 1) start,
    ...route.points,
    if (route.endOffMetres >= 1) end,
  ];
  return [
    for (final at in simplifyLine(line, math.min(maxRoutePoints, line.length)))
      PlacePoint(at.latitude, at.longitude),
  ];
}
