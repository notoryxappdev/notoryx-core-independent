import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'alert_choices.dart';
import 'app_lock.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'language.dart';
import 'radios.dart';
import '../l10n/l10n.dart';

/// Keeps the app running in the background while it holds a radio, and
/// asks Android's battery saver to leave it alone. Does nothing off Android.
abstract interface class BackgroundKeeper {
  /// Starts, or updates, the ongoing "connected" notification.
  Future<void> start(String text);

  /// Lets the app be stopped in the background again.
  Future<void> stop();

  /// Whether the battery saver is set to leave the app alone.
  Future<bool> batteryUnrestricted();

  /// Asks the person to let the app run in the background.
  Future<void> requestBatteryUnrestricted();
}

/// Talks to `KeepAliveService` in the Android app.
final class AndroidBackgroundKeeper implements BackgroundKeeper {
  AndroidBackgroundKeeper(this._l10n);

  /// The app's texts in its current language, for what Android's settings
  /// call the notification.
  final AppLocalizations Function() _l10n;

  static const _channel = MethodChannel('notoryx/keep_alive');

  @override
  Future<void> start(String text) => _channel.invokeMethod<void>('start', {
    'text': text,
    'name': _l10n().pdevNoticeName,
    'about': _l10n().pdevNoticeAbout,
  });

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');

  @override
  Future<bool> batteryUnrestricted() async =>
      await _channel.invokeMethod<bool>('batteryUnrestricted') ?? true;

  @override
  Future<void> requestBatteryUnrestricted() =>
      _channel.invokeMethod<void>('requestBatteryUnrestricted');

  /// Puts the app behind the others, as the phone's Home button does.
  static Future<void> toBackground() =>
      _channel.invokeMethod<void>('toBackground');
}

/// Platforms that don't stop a connected app in the background.
final class NoBackgroundKeeper implements BackgroundKeeper {
  const NoBackgroundKeeper();

  @override
  Future<void> start(String text) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<bool> batteryUnrestricted() async => true;

  @override
  Future<void> requestBatteryUnrestricted() async {}
}

final keepAliveProvider = Provider<BackgroundKeeper>(
  (ref) => Platform.isAndroid
      ? AndroidBackgroundKeeper(() => ref.read(appL10nProvider))
      : const NoBackgroundKeeper(),
);

/// Puts the app in the background and leaves it running, or null where a
/// Back button doesn't close apps.
final toBackgroundProvider = Provider<Future<void> Function()?>(
  (ref) => Platform.isAndroid ? AndroidBackgroundKeeper.toBackground : null,
);

/// Whether leaving the app would end the link to a radio: one is connected
/// or being got back, in use or beside it.
final holdsRadioProvider = Provider<bool>((ref) {
  final state = ref.watch(connectionProvider);
  return state is Connected ||
      state is Reconnecting ||
      ref.watch(otherRadiosProvider).any((r) => r.live);
});

/// The notification text for [state], or null when nothing needs keeping.
String? keepAliveText(RadioConnectionState state, [AppLocalizations? l10n]) =>
    switch (state) {
      Connected(:final radio) =>
        l10n?.connectedTo(radio.self.name) ?? 'Connected to ${radio.self.name}',
      Reconnecting(:final radioName) =>
        l10n?.reconnectingTo(radioName) ?? 'Reconnecting to $radioName',
      Connecting() || Disconnected() || ViewingSaved() => null,
    };

/// [keepAliveText] with the radios [others] beside the one in use. It names
/// none of them, and is there until the last one is let go of.
String? keepAliveTextForAll(
  RadioConnectionState state,
  List<OtherRadio> others,
  AppLocalizations l10n,
) {
  if (others.isEmpty) return keepAliveText(state, l10n);
  // By key: for a moment while they trade places, one can be in both.
  final connected = <String?>{}, all = <Object?>{};
  final live = keepAliveText(state, l10n) != null;
  if (state case Connected(:final radio)) {
    connected.add(radio.key);
    all.add(radio.key);
  } else if (state case Reconnecting(:final radioKey)) {
    all.add(radioKey);
  }
  for (final r in others) {
    all.add(r.radioKey ?? r.id);
    if (r.connected) connected.add(r.radioKey);
  }
  if (!live && !others.any((r) => r.live)) return null;
  return l10n.mradioKeepAlive(connected.length, all.length);
}

/// [keepAliveTextForAll] under the cover: what one radio alone would say, as
/// nobody may see that there are others.
String? keepAliveTextCovered(
  RadioConnectionState state,
  List<OtherRadio> others,
  AppLocalizations l10n,
) =>
    keepAliveText(state, l10n) ??
    (others.any((r) => r.live) ? l10n.mradioConnected : null);

/// How many unread messages the notification may tell of. None under the
/// cover or with the app lock on: it can be read on the lock screen. None
/// either when alerts may not show everything there, or until that is known.
final keepAliveUnreadProvider = Provider<int>(
  (ref) =>
      ref.watch(coverModeProvider) ||
          ref.watch(appLockProvider.select((l) => !l.loaded || l.enabled)) ||
          ref.watch(alertChoicesProvider.select((c) => c.value?.shows)) !=
              AlertShows.everything
      ? 0
      : ref.watch(allUnreadProvider),
);

/// Holds the app in the background while a radio is connected or being
/// got back, and lets it go once the person disconnects.
final keepAliveWatcherProvider = Provider<void>((ref) {
  final keepAlive = ref.read(keepAliveProvider);
  final log = ref.read(connectionLogProvider);
  String? shown;
  void apply(RadioConnectionState state) {
    final say = ref.read(coverModeProvider)
        ? keepAliveTextCovered
        : keepAliveTextForAll;
    final l10n = ref.read(appL10nProvider);
    var text = say(state, ref.read(otherRadiosProvider), l10n);
    final unread = ref.read(keepAliveUnreadProvider);
    if (text != null && unread > 0) text = '$text · ${l10n.widUnread(unread)}';
    if (text == shown) return;
    if ((text == null) != (shown == null)) {
      log.add('background service: ${text == null ? 'off' : 'on'}');
    }
    shown = text;
    final call = text == null ? keepAlive.stop() : keepAlive.start(text);
    unawaited(call.catchError((Object e) => log.add('background service: $e')));
  }

  apply(ref.read(connectionProvider));
  ref.listen(connectionProvider, (_, next) => apply(next));
  void again(Object? _, Object? _) => apply(ref.read(connectionProvider));
  ref
    ..listen(otherRadiosProvider, again)
    ..listen(coverModeProvider, again)
    ..listen(keepAliveUnreadProvider, again);
});

/// Whether the battery saver may stop the app in the background, checked
/// again whenever this is refreshed.
final batteryRestrictedProvider = FutureProvider<bool>(
  (ref) async => !await ref.read(keepAliveProvider).batteryUnrestricted(),
);

/// Setting set once the person says not to ask about the battery saver.
const batteryPromptDismissedSetting = 'battery_prompt_dismissed';

/// Whether to ask about the battery saver: it's restricting the app and
/// the person hasn't said "not now".
final batteryPromptProvider = FutureProvider<bool>((ref) async {
  final store = ref.read(storeProvider);
  if (await store.setting(batteryPromptDismissedSetting) != null) return false;
  return ref.watch(batteryRestrictedProvider.future);
});
