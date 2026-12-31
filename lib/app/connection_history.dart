/// What the connection did, read from the connection log: each change with
/// when it happened and why.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';
import 'cover_mode.dart';

/// Where the connection went.
enum LinkChange { connecting, connected, reconnecting, disconnected }

/// Why it went there.
enum LinkCause {
  /// The person tapped Connect, Disconnect, Reconnect or Try now.
  person,

  /// The link broke by itself.
  dropped,

  /// The app is getting the last radio back.
  automatic,

  /// It didn't work.
  failed,

  unknown,
}

typedef LinkEvent = ({DateTime at, LinkChange change, LinkCause cause});

/// The changes in [log], a connection log with the oldest entry first.
/// Neither names nor addresses are in them.
List<LinkEvent> connectionHistory(List<String> log) {
  final out = <LinkEvent>[];
  var cause = LinkCause.unknown;
  for (final line in log) {
    if (line.length < 21) continue;
    final at = DateTime.tryParse(line.substring(0, 19));
    if (at == null) continue;
    final text = line.substring(21);
    final change = switch (text) {
      _ when text.startsWith('state: connected to ') => LinkChange.connected,
      _ when text.startsWith('state: connecting to ') => LinkChange.connecting,
      _ when text.startsWith('state: reconnecting to ') =>
        LinkChange.reconnecting,
      _ when text.startsWith('state: disconnected') => LinkChange.disconnected,
      _ => null,
    };
    if (change != null) {
      out.add((at: at, change: change, cause: cause));
      // Getting a radio back can take many tries, all for the same reason.
      if (change != LinkChange.reconnecting &&
          change != LinkChange.connecting) {
        cause = LinkCause.unknown;
      }
      continue;
    }
    cause = switch (text) {
      'disconnect tapped' ||
      'reconnect tapped' ||
      'try now tapped' => LinkCause.person,
      'app started' => LinkCause.automatic,
      _ when text.startsWith('connect tapped') => LinkCause.person,
      _ when text.startsWith('link dropped') => LinkCause.dropped,
      _ when text.startsWith('connect failed') => LinkCause.failed,
      _ when text.startsWith('next try in') => LinkCause.automatic,
      _ => cause,
    };
  }
  return out;
}

/// The connection's history as it grows, oldest first. Empty under the
/// cover.
final connectionHistoryProvider = StreamProvider.autoDispose<List<LinkEvent>>((
  ref,
) {
  Stream<List<LinkEvent>> real() async* {
    final log = ref.watch(connectionLogProvider);
    await log.load();
    yield connectionHistory(log.entries);
    yield* log.changes.map(connectionHistory);
  }

  return uncovered(ref, const [], real);
});
