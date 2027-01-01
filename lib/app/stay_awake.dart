/// Keeps the phone from sleeping through a call for help that is due. With
/// the screen off a phone stops its processor after a while, and then no
/// timer of the app runs.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Shows nothing and never throws: what it does is only a help to the timers.
abstract interface class StayAwake {
  /// Keeps the processor running for [limit], in place of any time it was
  /// given before. Zero lets it sleep again.
  void hold(Duration limit);

  /// Has the phone wake up at [at], in place of any time it was given
  /// before, or not at all with null.
  void wakeAt(DateTime? at);

  /// Whether that is to the minute. Without the person's leave Android may
  /// take much longer. Null where there is nothing to allow.
  Future<bool?> onTime();

  /// Opens the phone's own page to allow that.
  Future<void> askOnTime();

  /// What to do when it woke up. Null for nothing any more.
  void onDue(void Function()? due);
}

/// Talks to `StayAwake` in the Android app.
final class AndroidStayAwake implements StayAwake {
  AndroidStayAwake();

  static const _channel = MethodChannel('notoryx/awake');

  void _ask(String method, int value) => unawaited(
    _channel.invokeMethod<void>(method, value).catchError((Object _) {}),
  );

  @override
  void hold(Duration limit) => _ask('hold', limit.inMilliseconds);

  @override
  void wakeAt(DateTime? at) => _ask('wakeAt', at?.millisecondsSinceEpoch ?? 0);

  @override
  Future<bool?> onTime() async {
    try {
      return await _channel.invokeMethod<bool>('onTime');
    } on Object {
      return null;
    }
  }

  @override
  Future<void> askOnTime() async => _ask('askOnTime', 0);

  @override
  void onDue(void Function()? due) => _channel.setMethodCallHandler(
    due == null
        ? null
        : (call) async {
            if (call.method == 'due') due();
          },
  );
}

/// Where the app can't keep a phone awake, or needn't.
final class NoStayAwake implements StayAwake {
  const NoStayAwake();

  @override
  void hold(Duration limit) {}

  @override
  void wakeAt(DateTime? at) {}

  @override
  Future<bool?> onTime() async => null;

  @override
  Future<void> askOnTime() async {}

  @override
  void onDue(void Function()? due) {}
}

final stayAwakeProvider = Provider<StayAwake>(
  (ref) => Platform.isAndroid ? AndroidStayAwake() : const NoStayAwake(),
);
