import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  const least = Duration(seconds: 7);

  test('keeps to what the radio asks for until enough is known', () {
    final times = AnswerTimes();
    for (var i = 0; i < AnswerTimes.enoughForContact - 1; i++) {
      times.answered('a', '2', 6000);
    }
    expect(times.waitFor('a', '2', least: least), least);
    times.answered('a', '2', 6000);
    expect(times.waitFor('a', '2', least: least), const Duration(seconds: 9));
    // Another route, another time.
    expect(times.waitFor('a', '3', least: least), least);
  });

  test('someone new gets the time of others as far away', () {
    final times = AnswerTimes();
    for (var i = 0; i < AnswerTimes.enoughForWay; i++) {
      times.answered('n$i', '4', 8000);
    }
    expect(
      times.waitFor('new', '4', least: least),
      const Duration(seconds: 12),
    );
  });

  test('is never shorter than asked for, and has an upper limit', () {
    final times = AnswerTimes();
    for (var i = 0; i < 20; i++) {
      times
        ..answered('quick', '0', 500)
        ..answered('slow', 'f', 300000);
    }
    expect(times.waitFor('quick', '0', least: least), least);
    expect(times.waitFor('slow', 'f', least: least), least * 2);
    expect(
      times.waitFor('slow', 'f', least: const Duration(seconds: 50)),
      AnswerTimes.longest,
    );
    expect(
      times.waitFor('slow', 'f', least: const Duration(seconds: 90)),
      const Duration(seconds: 90),
    );
  });

  test('one who is gone says nothing about others as far away', () {
    final times = AnswerTimes();
    for (var i = 0; i < 20; i++) {
      times.unanswered('gone', '1', 14000);
    }
    expect(times.usual('gone', '1'), const Duration(seconds: 14));
    expect(times.usual('other', '1'), isNull);
  });

  test('survives being stored, and nonsense', () {
    final times = AnswerTimes();
    for (var i = 0; i < 10; i++) {
      times.answered('a', 'f', 6000);
    }
    final again = AnswerTimes.decode(times.encode());
    expect(again.usual('a', 'f'), const Duration(seconds: 6));
    expect(AnswerTimes.decode('[1').usual('a', 'f'), isNull);
    expect(AnswerTimes.decode('{"a|f":[9,-4]}').usual('a', 'f'), isNull);
  });

  test('does not grow for ever', () {
    final times = AnswerTimes();
    for (var i = 0; i < 2000; i++) {
      times.answered('contact $i', 'f', 6000);
    }
    expect(times.encode().length, lessThan(20000));
    expect(times.usual('new', 'f'), isNotNull);
  });
}
