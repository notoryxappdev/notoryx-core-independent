/// Reading downloads safely: never more than a set size, never for longer
/// than a set time, and stoppable at any moment.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Why a download stopped.
enum FetchProblem { cancelled, noConnection, tooSlow, tooBig }

class FetchException implements Exception {
  const FetchException(this.problem);

  final FetchProblem problem;

  @override
  String toString() => 'FetchException(${problem.name})';
}

/// Lets a person stop a download.
class CancelSwitch {
  final _listeners = <void Function()>{};
  bool _pressed = false;

  bool get isCancelled => _pressed;

  /// How many are waiting for it to be pressed. Only tests ask.
  int get listeners => _listeners.length;

  /// Calls [then] when it is pressed, until the function this gives back is
  /// called. Whoever is done must call that: a download can last for
  /// thousands of requests, and each would hold on to its answer.
  void Function() onCancel(void Function() then) {
    // Each its own entry, even when the same function comes twice.
    void listener() => then();
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  /// Done when [wait] is, or as soon as this is pressed.
  Future<void> cutShort(Future<void> wait) async {
    if (_pressed) return;
    final pressed = Completer<void>();
    final remove = onCancel(pressed.complete);
    try {
      await Future.any([wait, pressed.future]);
    } finally {
      remove();
    }
  }

  void cancel() {
    if (_pressed) return;
    _pressed = true;
    final listeners = _listeners.toList();
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }

  /// Throws when it was pressed.
  void check() {
    if (isCancelled) throw const FetchException(FetchProblem.cancelled);
  }
}

/// A server's whole answer.
typedef Fetched = ({int status, Map<String, String> headers, Uint8List bytes});

/// Sends [request] and reads the answer, giving up past [maxBytes] or
/// after [timeout] in all. [onBytes] hears how much has come so far.
/// Throws only [FetchException].
Future<Fetched> fetchCapped(
  http.Client client,
  http.BaseRequest request, {
  required int maxBytes,
  required Duration timeout,
  required CancelSwitch cancel,
  void Function(int bytes)? onBytes,
}) async {
  cancel.check();
  final done = Completer<Fetched>();
  StreamSubscription<List<int>>? reading;
  void fail(FetchProblem problem) {
    if (!done.isCompleted) done.completeError(FetchException(problem));
  }

  final clock = Timer(timeout, () => fail(FetchProblem.tooSlow));
  final forget = cancel.onCancel(() => fail(FetchProblem.cancelled));

  Future<void> run() async {
    try {
      final response = await client.send(request);
      if (done.isCompleted) {
        unawaited(response.stream.listen((_) {}).cancel());
        return;
      }
      if ((response.contentLength ?? 0) > maxBytes) {
        unawaited(response.stream.listen((_) {}).cancel());
        fail(FetchProblem.tooBig);
        return;
      }
      final bytes = BytesBuilder(copy: false);
      reading = response.stream.listen(
        (chunk) {
          if (bytes.length + chunk.length > maxBytes) {
            fail(FetchProblem.tooBig);
            return;
          }
          bytes.add(chunk);
          onBytes?.call(bytes.length);
        },
        onError: (Object _) => fail(FetchProblem.noConnection),
        onDone: () {
          if (done.isCompleted) return;
          done.complete((
            status: response.statusCode,
            headers: response.headers,
            bytes: bytes.takeBytes(),
          ));
        },
        cancelOnError: true,
      );
    } on Object {
      // The error can hold the address, and with it a key: it isn't kept.
      fail(FetchProblem.noConnection);
    }
  }

  unawaited(run());
  try {
    return await done.future;
  } finally {
    forget();
    clock.cancel();
    unawaited(reading?.cancel());
  }
}

/// [bytes] unpacked, or null when they're damaged or come to more than
/// [maxBytes].
Uint8List? gunzipCapped(List<int> bytes, int maxBytes) {
  final out = _CappedSink(maxBytes);
  try {
    final unpack = gzip.decoder.startChunkedConversion(out);
    const step = 16 * 1024;
    for (var at = 0; at < bytes.length; at += step) {
      final end = at + step < bytes.length ? at + step : bytes.length;
      unpack.add(bytes.sublist(at, end));
      if (out.full) return null;
    }
    unpack.close();
  } on Object {
    return null;
  }
  return out.full ? null : out.bytes.takeBytes();
}

class _CappedSink implements Sink<List<int>> {
  _CappedSink(this._max);

  final int _max;
  final bytes = BytesBuilder(copy: false);
  bool full = false;

  @override
  void add(List<int> data) {
    if (full || bytes.length + data.length > _max) {
      full = true;
      return;
    }
    bytes.add(data);
  }

  @override
  void close() {}
}
