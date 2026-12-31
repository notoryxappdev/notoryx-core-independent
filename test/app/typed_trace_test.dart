import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/typed_trace.dart';
import 'package:notoryx_core/radio/radio.dart';

void main() {
  TypedPath read(String text, [int size = 1]) =>
      readTypedPath(text, radioIdBytes: size);

  test('IDs can be separated by anything a person would use', () {
    for (final text in [
      'A1, B2, C3',
      'a1 b2 c3',
      'a1→b2→c3',
      'a1 -> b2 -> c3',
      'a1/b2/c3',
      'a1-b2-c3',
      ' a1\u2013b2,,c3\n',
      'a1b2c3',
    ]) {
      final typed = read(text);
      expect(typed.ids, ['a1', 'b2', 'c3'], reason: text);
      expect(typed.problem, isNull);
    }
    expect(read('').ids, isEmpty);
    expect(read('').problem, isNull);
  });

  test('an unbroken row is cut at the width the radio uses', () {
    expect(read('a1b2c3d4', 2).ids, ['a1b2', 'c3d4']);
    expect(read('a1b2c3', 2).problem, TypedPathProblem.oddLength);
    expect(read('a1b2, c3d4', 1).idBytes, 2);
    expect(read('a1b2c3 d4e5f6', 1).ids, ['a1b2c3', 'd4e5f6']);
  });

  test('names, uneven and too many IDs are refused', () {
    expect(read('Ridge Relay').problem, TypedPathProblem.notHex);
    expect(read('a1 b2c3').problem, TypedPathProblem.mixed);
    expect(read('a1b 2c3').problem, TypedPathProblem.oddLength);
    expect(read('a1b2c3d4 a1b2c3d4').problem, TypedPathProblem.oddLength);
    expect(read(List.filled(64, 'a1').join(' ')).problem, isNull);
    expect(
      read(List.filled(65, 'a1').join(' ')).problem,
      TypedPathProblem.tooLong,
    );
  });

  test('there and back turns n repeaters into 2n - 1 stops', () {
    final plan = planTypedTrace(
      ['a1', 'b2', 'c3'],
      roundTrip: true,
      knownKeys: const [],
    ) as TypedTraceReady;
    expect(plan.hops.map(toHex), ['a1', 'b2', 'c3', 'b2', 'a1']);
    expect(plan.hashBytes, 1);
    final one = planTypedTrace(
      ['a1', 'b2'],
      roundTrip: false,
      knownKeys: const [],
    ) as TypedTraceReady;
    expect(one.hops, hasLength(2));
  });

  test('3 byte IDs are filled in to 4 from the one node that has them', () {
    final keys = ['a1b2c3d4'.padRight(64, '0'), 'ffeedd11', 'ffeedd22'];
    TypedTracePlan plan(String id) =>
        planTypedTrace([id], roundTrip: false, knownKeys: keys);
    final ready = plan('a1b2c3') as TypedTraceReady;
    expect(ready.hops.map(toHex), ['a1b2c3d4']);
    expect(ready.hashBytes, 4);
    expect(
      (plan('010203') as TypedTraceRefused).problem,
      TypedTraceProblem.idNotKnown,
    );
    expect(
      (plan('ffeedd') as TypedTraceRefused).problem,
      TypedTraceProblem.idShared,
    );
  });

  test('a trace never grows past what the radio takes', () {
    TypedTracePlan plan(int count, {required bool back}) => planTypedTrace(
      List.filled(count, 'a1'),
      roundTrip: back,
      knownKeys: const [],
    );
    expect(plan(64, back: false), isA<TypedTraceReady>());
    expect(plan(32, back: true), isA<TypedTraceReady>());
    expect(plan(33, back: true), isA<TypedTraceRefused>());
    final long = 'a1b2c3d4'.padRight(64, '0');
    // 21 IDs of 4 bytes there and back: 41 × 4 + 10 is 174 bytes.
    expect(
      planTypedTrace(
        List.filled(21, 'a1b2c3'),
        roundTrip: true,
        knownKeys: [long],
      ),
      isA<TypedTraceRefused>(),
    );
  });
}
