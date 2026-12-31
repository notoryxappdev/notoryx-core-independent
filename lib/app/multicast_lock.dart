/// Asks the phone to let group traffic through on Wi-Fi. Android drops it
/// unless an app asks, and has one switch for the whole app, so everyone who
/// needs it says so here.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Turns the phone's own switch on or off. Tests replace it.
final multicastSwitchProvider = Provider<void Function(bool on)>(
  (ref) => (on) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      const MethodChannel('notoryx/multicast')
          .invokeMethod<void>(on ? 'hold' : 'release')
          .catchError((Object _) {
            // No handler here (tests): the group may stay silent.
          });
    } on Object {
      // No platform to ask.
    }
  },
);

/// Keeps the switch on for as long as anyone needs it.
final class MulticastLock {
  MulticastLock(this._switch);

  final void Function(bool on) _switch;
  final _holders = <String>{};

  /// [who] needs group traffic, or has stopped needing it.
  void set(String who, {required bool hold}) {
    final before = _holders.isNotEmpty;
    hold ? _holders.add(who) : _holders.remove(who);
    if (_holders.isNotEmpty != before) _switch(!before);
  }
}

final multicastLockProvider = Provider<MulticastLock>(
  (ref) => MulticastLock(ref.watch(multicastSwitchProvider)),
);
