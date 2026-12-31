/// Ground heights from the free Open-Meteo elevation service: asked for in
/// batches, tried again when the network drops out, and remembered for a
/// day so that looking twice doesn't ask twice.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

/// The most points the service takes in one request.
const elevationBatch = 100;

/// The most points one look-up may ask for. A whole coverage estimate needs
/// 1081.
const elevationMaxPoints = 2000;

/// How many heights are remembered before the oldest are let go.
const elevationCacheSize = 20000;

/// How long a height is remembered.
const elevationCacheAge = Duration(hours: 24);

/// How many times a request is tried before giving up.
const elevationTries = 4;

/// The wait before the second try. It doubles each time.
const elevationFirstWait = Duration(milliseconds: 300);

/// The most bytes a reply may have. A hundred heights need under 2 KB.
const _maxReplyBytes = 64 * 1024;

/// Why heights couldn't be fetched.
enum ElevationProblem implements Exception {
  /// No connection, or the service didn't answer in time.
  offline,

  /// The service is asking everyone to slow down.
  busy,

  /// The service answered with something that isn't a list of heights, or
  /// refused the question.
  badReply,

  /// More points than [elevationMaxPoints].
  tooMany,

  /// The person, or a newer look-up, stopped it.
  cancelled,
}

/// Lets a look-up be stopped part way.
final class ElevationCancel {
  final _done = Completer<void>();

  bool get cancelled => _done.isCompleted;

  /// Completes when [cancel] is called.
  Future<void> get whenCancelled => _done.future;

  void cancel() {
    if (!_done.isCompleted) _done.complete();
  }
}

/// What the service sent back.
typedef ElevationReply = ({int status, String body});

/// Asks the service once for the heights of up to [elevationBatch] points.
/// Throws when there's no connection. Tests replace this.
typedef ElevationFetch = Future<ElevationReply> Function(
  List<LatLng> points,
  ElevationCancel stop,
);

final elevationFetchProvider = Provider<ElevationFetch>((ref) => _askOpenMeteo);

/// Waits between tries. Tests replace this so they don't have to.
final elevationWaitProvider = Provider<Future<void> Function(Duration)>(
  (ref) =>
      (time) => Future<void>.delayed(time),
);

/// The clock the memory of heights goes by. Tests replace this.
final elevationClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// The one place the app gets ground heights from.
final elevationClientProvider = Provider<ElevationClient>(
  (ref) => ElevationClient(
    fetch: ref.watch(elevationFetchProvider),
    wait: ref.watch(elevationWaitProvider),
    clock: ref.watch(elevationClockProvider),
  ),
);

Future<ElevationReply> _askOpenMeteo(
  List<LatLng> points,
  ElevationCancel stop,
) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  unawaited(stop.whenCancelled.then((_) => client.close(force: true)));
  try {
    final request = await client.getUrl(elevationUri(points));
    final response = await request.close().timeout(const Duration(seconds: 15));
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 15))) {
      bytes.add(chunk);
      if (bytes.length > _maxReplyBytes) throw ElevationProblem.badReply;
    }
    return (
      status: response.statusCode,
      body: utf8.decode(bytes.takeBytes(), allowMalformed: true),
    );
  } finally {
    client.close(force: true);
  }
}

/// The question for [points], with positions to about a metre.
Uri elevationUri(List<LatLng> points) {
  String list(double Function(LatLng) pick) =>
      points.map((p) => pick(p).toStringAsFixed(5)).join(',');
  return Uri.https('api.open-meteo.com', '/v1/elevation', {
    'latitude': list((p) => p.latitude),
    'longitude': list((p) => p.longitude),
  });
}

/// The heights in a reply's [body], null where the service has none, or
/// null altogether if it isn't [count] heights.
List<double?>? parseElevations(String body, int count) {
  Object? reply;
  try {
    // A place without data comes back as nan, which isn't proper JSON.
    reply = jsonDecode(
      body.replaceAll(RegExp(r'\bnan\b', caseSensitive: false), 'null'),
    );
  } on FormatException {
    return null;
  }
  if (reply is! Map) return null;
  final list = reply['elevation'];
  if (list is! List || list.length != count) return null;
  final out = <double?>[];
  for (final v in list) {
    if (v != null && v is! num) return null;
    final metres = (v as num?)?.toDouble();
    // Nowhere on land is lower or higher than this: it's a filler value.
    final real = metres != null && metres > -600 && metres < 9000;
    out.add(real ? metres : null);
  }
  return out;
}

/// Looks up ground heights, a batch at a time.
final class ElevationClient {
  ElevationClient({
    required this._fetch,
    Future<void> Function(Duration)? wait,
    DateTime Function()? clock,
  }) : _wait = wait ?? Future<void>.delayed,
       _clock = clock ?? DateTime.now;

  final ElevationFetch _fetch;
  final Future<void> Function(Duration) _wait;
  final DateTime Function() _clock;

  /// Oldest first, which is the order a map keeps.
  final _known = <String, ({double metres, DateTime at})>{};

  static String _key(LatLng p) =>
      '${p.latitude.toStringAsFixed(5)},${p.longitude.toStringAsFixed(5)}';

  double? _remembered(LatLng p) {
    final known = _known[_key(p)];
    if (known == null) return null;
    final age = _clock().difference(known.at);
    return age.isNegative || age >= elevationCacheAge ? null : known.metres;
  }

  void _remember(LatLng p, double metres) {
    final key = _key(p);
    _known
      ..remove(key)
      ..[key] = (metres: metres, at: _clock());
    while (_known.length > elevationCacheSize) {
      _known.remove(_known.keys.first);
    }
  }

  /// The ground height of each of [points] in metres above the sea, null
  /// where the service has none. [onProgress] is told the share done, from
  /// 0 to 1. Throws an [ElevationProblem] and nothing else.
  ///
  /// What arrived before a problem is remembered, so trying again only asks
  /// for the rest.
  Future<List<double?>> heights(
    List<LatLng> points, {
    ElevationCancel? stop,
    void Function(double done)? onProgress,
  }) async {
    if (points.length > elevationMaxPoints) throw ElevationProblem.tooMany;
    final cancel = stop ?? ElevationCancel();
    final heights = [for (final p in points) _remembered(p)];
    final missing = [
      for (var i = 0; i < points.length; i++)
        if (heights[i] == null) i,
    ];
    for (var from = 0; from < missing.length; from += elevationBatch) {
      onProgress?.call(1 - (missing.length - from) / points.length);
      final batch = missing.skip(from).take(elevationBatch).toList();
      final got = await _ask([for (final i in batch) points[i]], cancel);
      for (var i = 0; i < batch.length; i++) {
        final metres = got[i];
        heights[batch[i]] = metres;
        if (metres != null) _remember(points[batch[i]], metres);
      }
    }
    if (cancel.cancelled) throw ElevationProblem.cancelled;
    onProgress?.call(1);
    return heights;
  }

  Future<List<double?>> _ask(List<LatLng> batch, ElevationCancel stop) async {
    var problem = ElevationProblem.offline;
    var pause = elevationFirstWait;
    for (var attempt = 1; attempt <= elevationTries; attempt++) {
      if (attempt > 1) {
        await _orStopped(_wait(pause), stop);
        pause *= 2;
      }
      if (stop.cancelled) throw ElevationProblem.cancelled;
      try {
        final reply = await _orStopped(_fetch(batch, stop), stop);
        if (reply.status == HttpStatus.ok) {
          return parseElevations(reply.body, batch.length) ??
              (throw ElevationProblem.badReply);
        }
        if (reply.status != HttpStatus.tooManyRequests && reply.status < 500) {
          throw ElevationProblem.badReply;
        }
        problem = ElevationProblem.busy;
      } on ElevationProblem {
        rethrow;
      } on Object {
        // No connection, a time-out or a connection cut half way.
        if (stop.cancelled) throw ElevationProblem.cancelled;
        problem = ElevationProblem.offline;
      }
    }
    throw problem;
  }

  /// [work], or a [ElevationProblem.cancelled] as soon as [stop] says so.
  static Future<T> _orStopped<T>(Future<T> work, ElevationCancel stop) =>
      Future.any([
        work,
        stop.whenCancelled.then<T>((_) => throw ElevationProblem.cancelled),
      ]);
}
