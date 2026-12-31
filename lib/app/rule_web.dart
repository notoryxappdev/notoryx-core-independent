/// The web requests automation rules make: where they may go, what they say,
/// and keeping them short.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show InternetAddress, InternetAddressType;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// The longest an address can be.
const maxRuleAddress = 500;

/// The time a request gets, answer included.
const ruleWebTimeout = Duration(seconds: 10);

/// How many times a server may send a request on to another page of its own.
const _maxRedirects = 3;

/// Makes the client for a request. Tests replace it.
final ruleWebClientProvider = Provider<http.Client Function()>(
  (ref) => http.Client.new,
);

/// Whether [host] is on this phone's own network: a private address, or a
/// name ending in `.local`, which only that network answers for.
bool isLocalHost(String host) {
  final name = host.toLowerCase();
  if (name == 'localhost' || name.endsWith('.local')) return true;
  final address = InternetAddress.tryParse(name);
  if (address == null) return false;
  final b = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) return _isLocalV4(b);
  // An IPv4 address written as an IPv6 one.
  if (b.take(10).every((x) => x == 0) && b[10] == 0xFF && b[11] == 0xFF) {
    return _isLocalV4(b.sublist(12));
  }
  return address.isLoopback ||
      b[0] & 0xFE == 0xFC ||
      (b[0] == 0xFE && b[1] & 0xC0 == 0x80);
}

bool _isLocalV4(List<int> b) =>
    b[0] == 10 ||
    b[0] == 127 ||
    (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
    (b[0] == 192 && b[1] == 168) ||
    (b[0] == 169 && b[1] == 254);

/// The address in [text], or null when a rule may not call it: it has to be
/// https, or http on the local network, and have no name and password in it.
Uri? ruleWebAddress(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty || trimmed.length > maxRuleAddress) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  final fine =
      uri.isScheme('https') || (uri.isScheme('http') && isLocalHost(uri.host));
  return fine ? uri.removeFragment() : null;
}

/// Everything a request says.
String ruleWebBody({
  required String rule,
  required DateTime at,
  required int? battery,
  required String? node,
  required String? text,
}) => jsonEncode({
  'rule': rule,
  'time': at.toUtc().toIso8601String(),
  'battery': battery,
  'node': node,
  'text': text,
});

/// Posts [body] to [address]. True when the server took it. The answer
/// itself is never read, so its size doesn't matter, and it's sent on only
/// within the same server.
Future<bool> callRuleWeb(http.Client client, Uri address, String body) async {
  final deadline = Completer<Never>();
  // Listened to below at every step; this keeps a late one from going
  // unhandled.
  deadline.future.ignore();
  final timer = Timer(
    ruleWebTimeout,
    () => deadline.completeError(TimeoutException('web request')),
  );
  var to = address;
  try {
    for (var step = 0; step <= _maxRedirects; step++) {
      final request = http.Request('POST', to)
        ..followRedirects = false
        ..headers['Content-Type'] = 'application/json; charset=utf-8'
        ..body = body;
      final response = await Future.any([
        client.send(request),
        deadline.future,
      ]);
      unawaited(
        response.stream.listen((_) {}, onError: (Object _) {}).cancel(),
      );
      final status = response.statusCode;
      if (status >= 200 && status < 300) return true;
      if (!const [301, 302, 307, 308].contains(status)) return false;
      final where = Uri.tryParse(response.headers['location'] ?? '');
      if (where == null) return false;
      final next = to.resolveUri(where);
      if (next.host != to.host ||
          ruleWebAddress('$next') == null ||
          (to.isScheme('https') && !next.isScheme('https'))) {
        return false;
      }
      to = next;
    }
    return false;
  } on Object {
    // The error can hold the address, so it isn't kept.
    return false;
  } finally {
    timer.cancel();
    client.close();
  }
}
