/// The number of unread messages on the app's icon, on iPhone and Mac.
/// Android counts the notifications by itself.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'alert_choices.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'radios.dart';

/// Puts a number on the app's icon, or takes it away with 0. Null where the
/// system has no such thing. Tests replace this.
final iconBadgeSetterProvider = Provider<Future<void> Function(int count)?>(
  (ref) => switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.macOS => (
      count,
    ) => const MethodChannel('notoryx/badge').invokeMethod<void>('set', count),
    _ => null,
  },
);

/// The number to show. Nothing under the cover, or when alerts may say
/// nothing. Null while that isn't known yet: the icon stays as it is.
final iconBadgeCountProvider = Provider<int?>((ref) {
  if (ref.watch(coverModeProvider)) return 0;
  final choices = ref.watch(alertChoicesProvider).value;
  if (choices == null) return null;
  return choices.shows == AlertShows.nothing ? 0 : ref.watch(allUnreadProvider);
});

/// Keeps the icon's number up to date while the app runs.
final iconBadgeProvider = Provider<void>((ref) {
  final set = ref.watch(iconBadgeSetterProvider);
  if (set == null) return;
  ref.listen(iconBadgeCountProvider, fireImmediately: true, (_, count) {
    if (count == null) return;
    set(count).catchError((Object e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('icon number: $e');
    }).ignore();
  });
});
