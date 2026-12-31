// The connection's history, read from the log.
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection_history.dart';

void main() {
  test('says what happened and why, without names', () {
    final events = connectionHistory([
      '2026-12-31T08:00:00  app started',
      '2026-12-31T08:00:01  state: reconnecting to Ridge Relay',
      '2026-12-31T08:00:05  state: connected to Ridge Relay',
      '2026-12-31T08:10:00  link dropped while connected',
      '2026-12-31T08:10:00  state: reconnecting to Ridge Relay',
      '2026-12-31T08:10:09  next try in 5 s',
      '2026-12-31T08:10:14  state: reconnecting to Ridge Relay',
      '2026-12-31T08:10:20  state: connected to Ridge Relay',
      '2026-12-31T08:20:00  disconnect tapped',
      '2026-12-31T08:20:00  state: disconnected',
      '2026-12-31T08:21:00  connect tapped: Ridge Relay',
      '2026-12-31T08:21:00  state: connecting to Ridge Relay',
      '2026-12-31T08:21:30  connect failed: timeout',
      '2026-12-31T08:21:30  state: disconnected (timeout)',
      'not a log line at all, just some text',
      '',
    ]);
    expect(
      [for (final e in events) (e.change, e.cause)],
      [
        (LinkChange.reconnecting, LinkCause.automatic),
        (LinkChange.connected, LinkCause.automatic),
        (LinkChange.reconnecting, LinkCause.dropped),
        (LinkChange.reconnecting, LinkCause.automatic),
        (LinkChange.connected, LinkCause.automatic),
        (LinkChange.disconnected, LinkCause.person),
        (LinkChange.connecting, LinkCause.person),
        (LinkChange.disconnected, LinkCause.failed),
      ],
    );
    expect(events.first.at, DateTime(2026, 12, 31, 8, 0, 1));
    expect('$events', isNot(contains('Ridge')));
  });
}
