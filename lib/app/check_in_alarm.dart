/// The check-in reminder as the phone itself keeps it, so it still comes
/// when the app is closed. The timer in the app does the rest while it runs.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// The notification plugin takes its times in this package's type and brings
// the package along, but doesn't hand the type on.
import 'package:timezone/timezone.dart' as tz;

import '../l10n/l10n.dart';
import 'connection.dart';
import 'language.dart';
import 'notifications.dart';
import 'safety.dart';
import 'safety_chats.dart';
import 'trip.dart';
import 'trip_ruok.dart';

/// Hands the check-in reminder to the phone. The app uses
/// [LocalCheckInAlarm]; tests swap in a fake.
abstract interface class CheckInAlarm {
  /// Asks the phone to show the reminder at [at], in place of any it was
  /// given before. It has the same id as the reminder the running app
  /// shows, so the two are never both on screen.
  Future<void> schedule({
    required DateTime at,
    required String title,
    required String body,
    required ChatLink chat,
    String? radioKey,
  });

  /// Takes back a reminder the phone hasn't shown yet.
  Future<void> cancel();

  /// Whether the phone still holds a reminder it hasn't shown. Also true
  /// where the phone can't tell or doesn't keep reminders at all.
  Future<bool> waiting();
}

final class LocalCheckInAlarm implements CheckInAlarm {
  LocalCheckInAlarm(this._l10n);

  /// The app's texts in its current language.
  final AppLocalizations Function() _l10n;
  final _plugin = FlutterLocalNotificationsPlugin();

  /// Where the phone can keep a notification for later.
  static bool get _supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS);

  @override
  Future<void> schedule({
    required DateTime at,
    required String title,
    required String body,
    required ChatLink chat,
    String? radioKey,
  }) async {
    if (!_supported) return;
    await _plugin.zonedSchedule(
      id: checkInReminderId,
      title: title,
      body: body,
      // One moment, not a time of day, so the zone doesn't matter and no
      // list of time zones has to be loaded.
      scheduledDate: tz.TZDateTime.fromMillisecondsSinceEpoch(
        tz.UTC,
        at.millisecondsSinceEpoch,
      ),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          AlertKind.safety.id,
          AlertKind.safety.label(_l10n()),
          icon: 'ic_notification',
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
          styleInformation: BigTextStyleInformation(body),
        ),
        iOS: const DarwinNotificationDetails(),
        macOS: const DarwinNotificationDetails(),
      ),
      // Near the time rather than on the second, which needs no extra
      // permission, and also while the phone sleeps.
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: NotificationPayload(
        chat: chat,
        id: checkInReminderId,
        radioKey: radioKey,
      ).encode(),
    );
  }

  @override
  Future<void> cancel() async {
    if (!_supported) return;
    await _plugin.cancel(id: checkInReminderId);
  }

  @override
  Future<bool> waiting() async {
    if (!_supported) return true;
    try {
      final held = await _plugin.pendingNotificationRequests();
      return held.any((n) => n.id == checkInReminderId);
    } on Object {
      return true;
    }
  }
}

final checkInAlarmProvider = Provider<CheckInAlarm>(
  (ref) => LocalCheckInAlarm(() => ref.read(appL10nProvider)),
);

/// Remembers which due time the person was last reminded of, as its
/// milliseconds. Stored, so closing the app doesn't bring a reminder that
/// was swiped away back for the same check-in.
const checkInRemindedSetting = 'check_in_reminded_for';

/// Remembers which due time the phone was last handed a reminder for.
const checkInHandedSetting = 'check_in_handed_for';

/// Whether the reminder for the check-in due at [due] was shown already, by
/// the running app or by the phone, even when it has been swiped away since.
Future<bool> checkInReminderShown(Ref ref, DateTime due) async {
  final store = ref.read(storeProvider);
  final at = '${due.millisecondsSinceEpoch}';
  if (await store.setting(checkInRemindedSetting) == at) return true;
  var shown = (await ref.read(messageNotifierProvider).showing()).contains(
    checkInReminderId,
  );
  // Handed to the phone and no longer held by it: the phone showed it.
  if (!shown && await store.setting(checkInHandedSetting) == at) {
    try {
      shown = !await ref.read(checkInAlarmProvider).waiting();
    } on Object {
      shown = false;
    }
  }
  if (shown) await store.saveSetting(checkInRemindedSetting, at);
  return shown;
}

/// Notes that the running app showed the reminder for the check-in due at
/// [due].
Future<void> noteCheckInReminded(Ref ref, DateTime due) => ref
    .read(storeProvider)
    .saveSetting(checkInRemindedSetting, '${due.millisecondsSinceEpoch}');

/// Takes the reminder back from the phone because the running app is about
/// to show it itself, so it doesn't come twice.
Future<void> takeBackCheckInAlarm(Ref ref) async {
  try {
    await ref.read(checkInAlarmProvider).cancel();
  } on Object catch (e) {
    if (ref.mounted) ref.read(connectionLogProvider).add('reminder: $e');
  }
}

/// Keeps the phone's copy of the check-in reminder in step with the timer:
/// set whenever the next check-in gets a time, also when the app starts
/// with one stored, replaced when that time moves, and taken back when the
/// timer stops.
final checkInAlarmKeeperProvider = Provider<void>((ref) {
  String? last;
  var first = true;
  // One change at a time, in the order they came.
  Future<void> queue = Future.value();

  Future<void> apply(SafetyState s, String? radioKey) async {
    final alarm = ref.read(checkInAlarmProvider);
    final notifier = ref.read(messageNotifierProvider);
    final due = s.due;
    if (due == null) {
      // After a missed check-in the reminder stays up; the phone has shown
      // its copy by then. Turning the timer off takes everything away.
      if (s.every != null) return;
      await alarm.cancel();
      await notifier.cancel([checkInReminderId]);
      await ref.read(storeProvider).removeSetting(checkInHandedSetting);
      return;
    }
    // Already due: the running app reminds now, and a reminder still up
    // from before the app closed is left alone.
    if (!due.isAfter(ref.read(safetyClockProvider)())) return;
    final l10n = ref.read(appL10nProvider);
    final target = s.chats.firstOrNull;
    final chat = target == null || radioKey == null
        // No chat to open: tapping it just brings the app up.
        ? (thread: '', title: '', isChannel: false)
        : await linkTo(
            ref.read(storeProvider),
            radioKey,
            target,
            name: s.targetName,
          );
    // A reminder for the time before this one is out of date.
    await notifier.cancel([checkInReminderId]);
    await alarm.cancel();
    await alarm.schedule(
      at: due,
      title: l10n.checkInDue,
      body: s.alertOnMiss && chat.thread.isNotEmpty
          ? l10n.checkInDueOrTold(
              chat.title,
              ref.read(checkInGraceProvider).inMinutes,
            )
          : l10n.checkInDueBody,
      chat: chat,
      radioKey: radioKey,
    );
    await ref
        .read(storeProvider)
        .saveSetting(checkInHandedSetting, '${due.millisecondsSinceEpoch}');
  }

  void follow() {
    final s = ref.read(safetyProvider).value;
    if (s == null) return;
    final radioKey = ref.read(radioKeyProvider);
    final now =
        '${s.due?.millisecondsSinceEpoch}|${s.every?.inMinutes}|'
        '${s.alertOnMiss}|${s.chats.firstOrNull}|$radioKey';
    if (!first && now == last) return;
    first = false;
    last = now;
    queue = queue.then((_) async {
      if (!ref.mounted) return;
      try {
        await apply(s, radioKey);
      } on Object catch (e) {
        if (ref.mounted) ref.read(connectionLogProvider).add('reminder: $e');
      }
    });
  }

  follow();
  ref.listen(safetyProvider, (_, _) => follow());
  ref.listen(radioKeyProvider, (_, _) => follow());
});

/// Everything that has to run for trips while the app does: the reminder
/// handed to the phone, the trip log, and the "Are you OK?" tally. The app
/// listens to this once.
final tripRunnersProvider = Provider<void>((ref) {
  ref.listen(checkInAlarmKeeperProvider, (_, _) {});
  ref.listen(tripRecorderProvider, (_, _) {});
  ref.listen(ruokWatcherProvider, (_, _) {});
});
