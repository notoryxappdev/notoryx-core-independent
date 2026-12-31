import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/check_in_alarm.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';

import '../support/fake_notifier.dart';

typedef _Scheduled = ({
  DateTime at,
  String title,
  String body,
  ChatLink chat,
  String? radioKey,
});

/// Records what the phone was asked to do.
class _FakeAlarm implements CheckInAlarm {
  /// Every call in order: a time for a schedule, null for a cancel.
  final calls = <DateTime?>[];
  final scheduled = <_Scheduled>[];

  /// What the phone holds now.
  _Scheduled? pending;

  @override
  Future<void> schedule({
    required DateTime at,
    required String title,
    required String body,
    required ChatLink chat,
    String? radioKey,
  }) async {
    calls.add(at);
    pending = (
      at: at,
      title: title,
      body: body,
      chat: chat,
      radioKey: radioKey,
    );
    scheduled.add(pending!);
  }

  @override
  Future<void> cancel() async {
    calls.add(null);
    pending = null;
  }

  @override
  Future<bool> waiting() async => pending != null;
}

class _Saved extends ConnectionController {
  @override
  RadioConnectionState build() =>
      const ViewingSaved(radioKey: 'aa11', radioName: 'Test radio');
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late ProviderContainer container;
  late _FakeAlarm alarm;
  late FakeNotifier notifier;
  var now = DateTime(2026, 12, 30, 9);

  ProviderContainer open() => ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      safetyClockProvider.overrideWithValue(() => now),
      connectionProvider.overrideWith(_Saved.new),
      checkInAlarmProvider.overrideWithValue(alarm),
      messageNotifierProvider.overrideWithValue(notifier),
    ],
  );

  /// Lets the keeper catch up with the stored timer.
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await pumpEventQueue();
    }
  }

  Safety safety() => container.read(safetyProvider.notifier);

  setUp(() async {
    now = DateTime(2026, 12, 30, 9);
    db = MeshDatabase.inMemory();
    alarm = _FakeAlarm();
    notifier = FakeNotifier();
    container = open();
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  group('the reminder handed to the phone', () {
    setUp(() async {
      container.listen(checkInAlarmKeeperProvider, (_, _) {});
      await container.read(safetyProvider.future);
      await settle();
    });

    test('nothing is scheduled while the timer is off', () {
      expect(alarm.scheduled, isEmpty);
      expect(alarm.pending, isNull);
    });

    test('one is scheduled for the time the check-in is due', () async {
      await safety().setTarget('c:0');
      await safety().startTimer(const Duration(hours: 1));
      await settle();
      expect(alarm.scheduled.length, 1);
      final set = alarm.pending!;
      expect(set.at, now.add(const Duration(hours: 1)));
      expect(set.title, 'Check-in due');
      expect(
        set.body,
        'Open NOTORYX and check in, or Channel 0 is told in 15 minutes.',
      );
      expect(set.chat.thread, 'c:0');
      expect(set.radioKey, 'aa11');
    });

    test('says only to check in when nobody is told of a miss', () async {
      await safety().setTarget('c:0');
      await safety().setAlertOnMiss(false);
      await safety().startTimer(const Duration(hours: 1));
      await settle();
      expect(alarm.pending!.body, 'Open NOTORYX and check in.');
    });

    test('a new due time replaces the old reminder', () async {
      await safety().startTimer(const Duration(hours: 1));
      await settle();
      now = now.add(const Duration(minutes: 20));
      await safety().startTimer(const Duration(hours: 2));
      await settle();
      expect(alarm.scheduled.length, 2);
      expect(alarm.pending!.at, now.add(const Duration(hours: 2)));
      // The old one was taken back before the new one was set.
      final last = alarm.calls.length - 1;
      expect(alarm.calls[last], isNotNull);
      expect(alarm.calls[last - 1], isNull);
      // A reminder still on screen for the old time goes too.
      expect(notifier.gone, contains(checkInReminderId));
    });

    test('stopping the timer takes it back', () async {
      await safety().startTimer(const Duration(hours: 1));
      await settle();
      expect(alarm.pending, isNotNull);
      await safety().stopTimer();
      await settle();
      expect(alarm.pending, isNull);
      expect(alarm.scheduled.length, 1);
    });

    test(
      'changes that leave the due time alone schedule nothing new',
      () async {
        await safety().startTimer(const Duration(hours: 1));
        await settle();
        await safety().setQuietLimit(const Duration(hours: 4));
        await safety().addTripContact('b2' * 32);
        await safety().removeTripContact('b2' * 32);
        await settle();
        // The first recipient changed and changed back: set again each time,
        // but always for the same moment and never twice at once.
        expect(alarm.scheduled.map((s) => s.at).toSet().length, 1);
        expect(alarm.pending!.at, now.add(const Duration(hours: 1)));
      },
    );

    test('with no chat to open it still reminds', () async {
      await safety().startTimer(const Duration(hours: 1));
      await settle();
      expect(alarm.pending!.chat.thread, '');
      expect(alarm.pending!.body, 'Open NOTORYX and check in.');
    });
  });

  group('after a restart', () {
    Future<void> restart() async {
      container.dispose();
      alarm = _FakeAlarm();
      container = open();
      container.listen(checkInAlarmKeeperProvider, (_, _) {});
      await container.read(safetyProvider.future);
      await settle();
    }

    test('a stored due time is handed to the phone again', () async {
      await container.read(safetyProvider.future);
      await safety().startTimer(const Duration(hours: 2));
      now = now.add(const Duration(minutes: 30));
      await restart();
      expect(alarm.scheduled.length, 1);
      expect(alarm.pending!.at, DateTime(2026, 12, 30, 11));
    });

    test('one that is already due is left to the running app', () async {
      await container.read(safetyProvider.future);
      await safety().startTimer(const Duration(hours: 1));
      now = now.add(const Duration(hours: 3));
      await restart();
      expect(alarm.calls, isEmpty);
    });
  });

  group('the reminder of the running app', () {
    Future<void> comeDue() async {
      container.listen(checkInWatchdogProvider, (_, _) {});
      await container.read(safetyProvider.future);
      await safety().setTarget('c:0');
      await safety().setAlertOnMiss(false);
      await safety().startTimer(const Duration(hours: 1));
      await settle();
      now = now.add(const Duration(minutes: 61));
    }

    /// Any change makes the watchdog look at the clock again.
    Future<void> look() async {
      await safety().setQuietLimit(const Duration(hours: 4));
      await settle();
    }

    test('takes the phone’s copy back, then shows its own', () async {
      await comeDue();
      alarm.pending = (
        at: now,
        title: '',
        body: '',
        chat: (thread: '', title: '', isChannel: false),
        radioKey: null,
      );
      await look();
      expect(alarm.pending, isNull);
      expect(notifier.shown.single.id, checkInReminderId);
    });

    test('one swiped away is not shown again after a restart', () async {
      await comeDue();
      await look();
      expect(notifier.shown.single.id, checkInReminderId);
      // The person swipes it away and the app is closed and opened.
      notifier.gone.add(checkInReminderId);
      container.dispose();
      container = open();
      container.listen(checkInWatchdogProvider, (_, _) {});
      await container.read(safetyProvider.future);
      await settle();
      await look();
      expect(notifier.shown.length, 1);
    });

    test('the phone’s copy, swiped away, is not shown again', () async {
      container.listen(checkInAlarmKeeperProvider, (_, _) {});
      await comeDue();
      expect(alarm.pending, isNotNull);
      // The phone showed its copy, so it holds none, and it was swiped away.
      alarm.pending = null;
      await look();
      expect(notifier.shown, isEmpty);
      // The next check-in is reminded of as usual.
      await safety().startTimer(const Duration(hours: 1));
      await settle();
      now = now.add(const Duration(minutes: 61));
      await look();
      expect(notifier.shown.single.id, checkInReminderId);
    });

    test('shows nothing more when the phone already showed it', () async {
      await comeDue();
      // The phone's scheduled copy came up first, with the same id.
      await notifier.show(
        id: checkInReminderId,
        title: 'Check-in due',
        body: '',
        chat: (thread: 'c:0', title: 'Channel 0', isChannel: true),
        kind: AlertKind.safety,
      );
      await look();
      expect(notifier.shown.length, 1);
      expect(alarm.calls, isEmpty);
    });
  });
}
