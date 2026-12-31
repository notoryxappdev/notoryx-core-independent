/// Asking the analyzer server for things: one place for how it is reached,
/// how much it may answer and how it says no.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'capped_fetch.dart';

/// Makes the client for a request. Tests and the demo replace it.
final analyzerClientProvider = Provider<http.Client Function()>(
  (ref) => http.Client.new,
);

/// Why the server gave no answer that can be used.
enum AnalyzerProblem { unreachable, tooMany }

final class AnalyzerException implements Exception {
  const AnalyzerException(this.problem, {this.retryAfter});

  final AnalyzerProblem problem;

  /// How long the server asks to be left alone, if it said.
  final Duration? retryAfter;

  @override
  String toString() => 'AnalyzerException(${problem.name})';
}

/// The JSON at [uri], or null when the server doesn't know it (404).
/// Throws only [AnalyzerException].
Future<Object?> askAnalyzer(
  http.Client client,
  Uri uri, {
  required int maxBytes,
  Duration timeout = const Duration(seconds: 15),
  CancelSwitch? cancel,
}) async {
  const failed = AnalyzerException(AnalyzerProblem.unreachable);
  final Fetched reply;
  try {
    reply = await fetchCapped(
      client,
      http.Request('GET', uri)..headers['accept'] = 'application/json',
      maxBytes: maxBytes,
      timeout: timeout,
      cancel: cancel ?? CancelSwitch(),
    );
  } on FetchException {
    throw failed;
  }
  if (reply.status == 404) return null;
  if (reply.status == 429 || reply.status == 503) {
    final seconds = int.tryParse(reply.headers['retry-after'] ?? '');
    throw AnalyzerException(
      AnalyzerProblem.tooMany,
      retryAfter: seconds == null || seconds < 0
          ? null
          : Duration(seconds: seconds.clamp(0, 24 * 3600)),
    );
  }
  if (reply.status != 200) throw failed;
  try {
    return jsonDecode(utf8.decode(reply.bytes)) ?? (throw failed);
  } on FormatException {
    throw failed;
  }
}
