import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/route_history.dart';
import 'package:notoryx_core/app/route_planner.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

final now = DateTime(2026, 12, 30, 12);

Contact contact({
  List<int>? path = const [0x11, 0x22],
  NodeType type = NodeType.chat,
}) => Contact(
  radioKey: 'r',
  publicKey: '42aa'.padRight(64, '0'),
  name: 'Sam',
  type: type.value,
  flags: 0,
  outPathLength: path?.length ?? pathUnknown,
  outPath: Uint8List.fromList(path ?? const []),
  lastAdvert: 0,
  lastModified: 0,
);

Message message(
  MessageStatus status, {
  int id = 1,
  bool? flooded,
  int attempts = 1,
}) => Message(
  id: id,
  radioKey: 'r',
  thread: Threads.direct('42aa'.padRight(64, '0')),
  kind: MessageKind.direct,
  body: 'hi',
  outgoing: true,
  sentAt: 0,
  storedAt: 0,
  status: status,
  attempts: attempts,
  textType: 0,
  flooded: flooded,
);

RouteOption current(RouteHistory history, {Contact? to}) => routeOptions(
  to ?? contact(),
  const [],
  history: history,
  now: now,
).firstWhere((o) => o.source == RouteSource.current);

void main() {
  final key = routeKey(contact().publicKey, ['11', '22'], 1);

  test('an unknown route scores in the middle, with its reasons', () {
    final option = current(const RouteHistory());
    final r = option.reasons;
    expect(r.linkPoints, 14, reason: '20, less 3 for each of two links');
    expect(r.unmeasured, 2, reason: 'the last one to a person is left out');
    expect(r.deliveryPoints, 15);
    expect(r.lengthPoints, 14);
    expect(r.recencyPoints, 0);
    expect(option.score, 43);
  });

  test('measured links and deliveries make the score', () {
    var history = const RouteHistory().withLinks({
      linkKey('', '11'): 10,
      linkKey('22', '11'): -2.5,
    }, now.subtract(const Duration(days: 2)));
    for (final ok in [true, true, true, false]) {
      history = history.withTry(
        key,
        worked: ok,
        now: now.subtract(const Duration(days: 3)),
      );
    }
    final r = current(history).reasons;
    expect(r.weakestSnr, -2.5);
    expect(r.linkPoints, 20, reason: '-2.5 dB is half way up');
    expect((r.worked, r.tries, r.deliveryPoints), (3, 4, 23));
    expect(r.recencyPoints, 5, reason: 'within the week');
    // The strongest and the weakest that count.
    int points(double snr) => current(
      const RouteHistory().withLinks({
        linkKey('', '11'): snr,
        linkKey('11', '22'): snr,
      }, now),
    ).reasons.linkPoints;
    expect([points(-30), points(-15), points(10), points(14)], [0, 0, 40, 40]);
  });

  test('readings older than 30 days no longer count', () {
    final history = const RouteHistory().withLinks({
      linkKey('', '11'): 10,
      linkKey('11', '22'): 10,
    }, now.subtract(const Duration(days: 31)));
    expect(current(history).reasons.weakestSnr, isNull);
    expect(history.withLinks({'x|y': 1}, now).links.keys, ['x|y']);
  });

  test('flooding is suggested once a route never gets through', () {
    var history = const RouteHistory();
    List<RouteOption> options() =>
        routeOptions(contact(), const [], history: history, now: now);
    for (var i = 0; i < 2; i++) {
      history = history.withTry(key, worked: false, now: now);
    }
    expect(suggestedRoute(options()), isNull);
    history = history.withTry(key, worked: false, now: now);
    expect(suggestedRoute(options())!.source, RouteSource.flood);
    history = history.withTry(key, worked: true, now: now);
    expect(suggestedRoute(options()), isNull);
  });

  test('survives saving, and old tries fade', () {
    var history = const RouteHistory().withLinks({'a|b': 3.5}, now);
    for (var i = 0; i < 20; i++) {
      history = history.withTry('k', worked: false, now: now);
    }
    history = history.withTry('k', worked: true, now: now);
    expect(history.routes['k']!.tries, 11);
    final again = RouteHistory.decode(history.encode());
    expect(again.links, history.links);
    expect(again.routes, history.routes);
    expect(RouteHistory.decode('nonsense').links, isEmpty);
    expect(RouteHistory.decode('{"links":[1],"routes":4}').routes, isEmpty);
  });

  test('the lists stop growing', () {
    var history = const RouteHistory().withLinks({
      for (var i = 0; i < maxLinkReadings + 9; i++) '$i|x': 1,
    }, now);
    expect(history.links, hasLength(maxLinkReadings));
    for (var i = 0; i < maxRouteRecords + 9; i++) {
      history = history.withTry('$i', worked: true, now: now);
    }
    expect(history.routes, hasLength(maxRouteRecords));
    expect(history.routes.keys.last, '${maxRouteRecords + 8}');
  });

  test('a route that was never tried does not count as failing', () {
    final contacts = {contact().publicKey: contact()};
    final counter = DeliveryCounter();
    expect(
      counter.take([message(MessageStatus.sent, flooded: true)], contacts),
      isEmpty,
    );
    expect(
      counter.take([message(MessageStatus.failed, flooded: true)], contacts),
      [(key: floodKey(contact().publicKey), worked: false)],
    );
    // One that did go along the route first still counts.
    counter.take([
      message(MessageStatus.sent, id: 2, flooded: false),
    ], contacts);
    expect(
      counter.take([
        message(MessageStatus.delivered, id: 2, flooded: true, attempts: 2),
      ], contacts),
      [
        (key: key, worked: false),
        (key: floodKey(contact().publicKey), worked: true),
      ],
    );
  });

  test('a trace to a repeater measures the link to it too', () {
    TraceData trace(List<double> snrs, double last) => TraceData(
      tag: 1,
      authCode: 0,
      hashBytes: 1,
      hashes: const [],
      snrs: snrs,
      finalSnr: last,
    );
    expect(
      measuredLinks(
        contact(path: [0x11], type: NodeType.repeater),
        trace([4, -14, -9], 2),
      ),
      {linkKey('', '11'): 2.0, linkKey('11', '42'): -14.0},
    );
    expect(measuredLinks(contact(path: null), trace([1], 1)), isEmpty);
  });

  test('deliveries count for the route in use when they left', () {
    final counter = DeliveryCounter();
    final to = {contact().publicKey: contact()};
    expect(counter.take([message(MessageStatus.sent)], to), isEmpty);
    // The route changed before the answer came.
    final moved = {
      contact().publicKey: contact(path: [0x33]),
    };
    expect(counter.take([message(MessageStatus.delivered)], moved), [
      (key: key, worked: true),
    ]);
    expect(
      counter.take([message(MessageStatus.delivered)], moved),
      isEmpty,
      reason: 'only once',
    );
    // It took a flood to get this one through: the route itself failed.
    counter.take([message(MessageStatus.sent, id: 2)], to);
    expect(
      counter.take([
        message(MessageStatus.delivered, id: 2, flooded: true),
      ], to),
      [
        (key: key, worked: false),
        (key: floodKey(contact().publicKey), worked: true),
      ],
    );
    // Nothing is made up for one that was already over when first seen.
    expect(counter.take([message(MessageStatus.failed, id: 3)], to), isEmpty);
  });

  test('a later try on another route gets the credit, the first the blame', () {
    final counter = DeliveryCounter();
    final to = {contact().publicKey: contact()};
    final moved = {
      contact().publicKey: contact(path: [0x33]),
    };
    counter.take([message(MessageStatus.sent)], to);
    expect(counter.take([message(MessageStatus.sent, attempts: 3)], moved), [
      (key: routeKey(contact().publicKey, ['11', '22'], 1), worked: false),
    ]);
    expect(
      counter.take([message(MessageStatus.delivered, attempts: 3)], moved),
      [
        (key: routeKey(contact().publicKey, ['33'], 1), worked: true),
      ],
    );
  });
}
