import 'dart:math';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/busy_channels.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  const trail = (radioKey: 'r', thread: 'c:1');
  const second = Duration(seconds: 1);
  final start = DateTime.utc(2026, 12, 30, 9);
  late DateTime now;
  late BusyChannels busy;
  late int id;

  setUp(() {
    now = start;
    busy = BusyChannels(() => now);
    id = 0;
  });

  /// One more post, numbered from 1. Whether it alerts on its own.
  bool post([RadioChat channel = trail]) => busy.alertsAlone(channel, ++id);

  void goTo(Duration sinceStart) => now = start.add(sinceStart);

  test('the sixth post within ten minutes is counted', () {
    expect([for (var i = 0; i < 5; i++) post()], everyElement(isTrue));
    expect(busy.untilDue, isNull);
    expect(post(), isFalse);
    expect(busy.untilDue, summaryAfter);
  });

  test('five posts in ten minutes are not a busy channel', () {
    // One every two minutes: the sixth comes exactly ten minutes after the
    // first, which is no longer "within ten minutes".
    for (var i = 0; i < 30; i++) {
      goTo(Duration(minutes: 2 * i));
      expect(post(), isTrue, reason: 'post ${i + 1}');
    }
    goTo(const Duration(minutes: 60) - second);
    expect(post(), isFalse, reason: 'a second too soon after the first');
  });

  test('counted posts are summed up together after fifteen minutes', () {
    for (var i = 0; i < 6; i++) {
      post();
    }
    goTo(const Duration(minutes: 8));
    post();
    goTo(summaryAfter - second);
    expect(busy.takeDue(), isEmpty);
    expect(busy.untilDue, second);
    goTo(summaryAfter);
    expect(busy.untilDue, Duration.zero);
    expect(busy.takeDue(), {
      trail: {6, 7},
    });
    expect(busy.takeDue(), isEmpty, reason: 'only once');
    expect(busy.untilDue, isNull);
  });

  test('the next summary waits for its own fifteen minutes', () {
    for (var i = 0; i < 6; i++) {
      post();
    }
    for (var minute = 1; minute < 15; minute++) {
      goTo(Duration(minutes: minute));
      expect(post(), isFalse);
    }
    goTo(summaryAfter);
    expect(busy.takeDue()[trail], hasLength(15));
    goTo(const Duration(minutes: 16));
    expect(post(), isFalse);
    goTo(const Duration(minutes: 31) - second);
    expect(busy.takeDue(), isEmpty);
    goTo(const Duration(minutes: 31));
    expect(busy.takeDue(), {
      trail: {21},
    });
  });

  test('posts alert one by one again once the channel is calm', () {
    for (var i = 0; i < 8; i++) {
      post();
    }
    goTo(busyWindow - second);
    expect(post(), isFalse);
    // Four of the last five posts are ten minutes old now, one is not.
    goTo(busyWindow);
    expect(post(), isTrue);
    // What was counted before is still summed up.
    goTo(summaryAfter);
    expect(busy.takeDue(), {
      trail: {6, 7, 8, 9},
    });
  });

  test('a channel that never calms down stays summed up', () {
    for (var i = 0; i < 5; i++) {
      expect(post(), isTrue);
    }
    for (var minute = 1; minute < 120; minute++) {
      goTo(Duration(minutes: minute));
      expect(post(), isFalse, reason: 'minute $minute');
    }
  });

  test('channels and radios are kept apart', () {
    const other = (radioKey: 'r', thread: 'c:2');
    const otherRadio = (radioKey: 's', thread: 'c:1');
    for (var i = 0; i < 6; i++) {
      post();
    }
    expect(post(other), isTrue);
    expect(post(otherRadio), isTrue);
    goTo(const Duration(minutes: 5));
    for (var i = 0; i < 4; i++) {
      expect(post(other), isTrue);
    }
    expect(post(other), isFalse);
    expect(busy.untilDue, const Duration(minutes: 10), reason: 'the first');
    goTo(summaryAfter);
    expect(busy.takeDue().keys, [trail]);
    expect(busy.untilDue, const Duration(minutes: 5));
    goTo(const Duration(minutes: 20));
    expect(busy.takeDue().keys, [other]);
  });

  test('what a summary told about counts in the next one too', () {
    for (var i = 0; i < 7; i++) {
      post();
    }
    goTo(summaryAfter);
    expect(busy.takeDue()[trail], {6, 7});
    // One comes in while the summary is being made. It must not be lost.
    for (var i = 0; i < 6; i++) {
      post();
    }
    busy.told(trail, [7]); // 6 was read
    goTo(const Duration(minutes: 30));
    expect(busy.takeDue(), {
      trail: {7, 13},
    });
  });

  test('being told about does not make a post wait again', () {
    for (var i = 0; i < 6; i++) {
      post();
    }
    goTo(summaryAfter);
    busy.told(trail, busy.takeDue()[trail]!);
    expect(busy.untilDue, isNull);
    goTo(const Duration(days: 1));
    expect(busy.takeDue(), isEmpty);
  });

  test('a clock set back or ahead leaves nothing waiting', () {
    for (var i = 0; i < 6; i++) {
      post();
    }
    goTo(const Duration(days: -400));
    expect(busy.untilDue, Duration.zero);
    expect(busy.takeDue(), {
      trail: {6},
    });
    // The posts it remembers are in the future now. They don't count.
    expect(post(), isTrue);

    for (var i = 0; i < 5; i++) {
      post();
    }
    goTo(const Duration(days: 400));
    expect(busy.takeDue()[trail], isNotEmpty);
    expect(post(), isTrue);
  });

  test('keeps its promises through a day of random traffic', () {
    final random = Random(7);
    const channels = [
      trail,
      (radioKey: 'r', thread: 'c:2'),
      (radioKey: 's', thread: 'c:1'),
    ];
    final alone = {for (final c in channels) c: <DateTime>[]};
    final summed = {for (final c in channels) c: <DateTime>[]};
    final waiting = {for (final c in channels) c: <int, DateTime>{}};

    void sumUp() {
      for (final MapEntry(key: channel, value: ids) in busy.takeDue().entries) {
        expect(ids, waiting[channel]!.keys.toSet(), reason: 'none forgotten');
        final last = summed[channel]!.lastOrNull;
        if (last != null) {
          expect(now.difference(last), greaterThanOrEqualTo(summaryAfter));
        }
        summed[channel]!.add(now);
        waiting[channel]!.clear();
      }
    }

    while (now.difference(start) < const Duration(days: 1)) {
      // Quiet and hectic hours take turns.
      final hectic = now.hour.isEven;
      final gap = Duration(seconds: 1 + random.nextInt(hectic ? 60 : 900));
      final next = now.add(gap);
      // The app looks when something is due, not only when a post comes in.
      while (busy.untilDue != null && !now.add(busy.untilDue!).isAfter(next)) {
        now = now.add(busy.untilDue!);
        sumUp();
      }
      now = next;
      final channel = channels[random.nextInt(channels.length)];
      if (post(channel)) {
        final times = alone[channel]!..add(now);
        final recent = times.where((t) => now.difference(t) < busyWindow);
        expect(recent.length, lessThanOrEqualTo(busyAfter));
      } else {
        waiting[channel]![id] = now;
      }
      for (final since in waiting.values.expand((w) => w.values)) {
        expect(now.difference(since), lessThan(summaryAfter));
      }
    }
    // It was a day with both.
    for (final c in channels) {
      expect(alone[c]!.length, greaterThan(50));
      expect(summed[c]!.length, greaterThan(10));
    }
  });

  test('the setting is on unless it was turned off', () async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    final store = MeshStore(db);
    await setBusyChannels(store, on: false);
    expect(await store.setting(busyChannelsSetting), '0');
    await setBusyChannels(store, on: true);
    expect(await store.setting(busyChannelsSetting), isNull);
  });
}
