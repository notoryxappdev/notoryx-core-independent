import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/route_history.dart';
import 'package:notoryx_core/app/route_note.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

final _now = DateTime.utc(2026, 12, 31, 12);

Contact _contact({int? length = 1, Duration changed = Duration.zero}) =>
    Contact(
      radioKey: 'r',
      publicKey: '42'.padRight(64, '0'),
      name: 'Sam',
      type: NodeType.chat.value,
      flags: 0,
      outPathLength: length ?? pathUnknown,
      outPath: Uint8List.fromList([0x11, ...List.filled(63, 0)]),
      lastAdvert: 0,
      lastModified: _now.subtract(changed).millisecondsSinceEpoch ~/ 1000,
    );

RouteDoubt? _doubt(
  Contact contact, {
  int tries = 0,
  int worked = 0,
  Duration? lastWorked,
  List<Duration?> heard = const [],
}) => routeDoubt(
  contact,
  RouteHistory(
    routes: {
      if (tries > 0)
        routeKey(contact.publicKey, ['11'], 1): (
          tries: tries,
          worked: worked,
          lastWorked: lastWorked == null ? null : _now.subtract(lastWorked),
        ),
    },
  ),
  heard: [for (final ago in heard) ago == null ? null : _now.subtract(ago)],
  now: _now,
);

void main() {
  const long = Duration(days: 5), short = Duration(hours: 5);

  test('a route with no sign of life for three days is old', () {
    expect(_doubt(_contact(changed: long), heard: [long]), RouteDoubt.old);
    expect(_doubt(_contact(changed: long), heard: [long, short]), isNull);
    expect(
      _doubt(_contact(changed: long), tries: 1, worked: 1, lastWorked: short),
      isNull,
    );
    // It was only just learned or set.
    expect(_doubt(_contact(changed: short), heard: [long]), isNull);
  });

  test('a route that fails more often than not is said to, from two tries', () {
    expect(_doubt(_contact(), tries: 1), isNull);
    expect(_doubt(_contact(), tries: 2, worked: 1), isNull);
    expect(_doubt(_contact(), tries: 2), RouteDoubt.failing);
    expect(_doubt(_contact(), tries: 5, worked: 2), RouteDoubt.failing);
  });

  test('without a route there is nothing to say', () {
    expect(
      _doubt(_contact(length: null, changed: long), heard: [long]),
      isNull,
    );
  });
}
