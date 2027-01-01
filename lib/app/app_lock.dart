/// Locking the app behind the phone's fingerprint, face or screen lock, the
/// app's own PIN, or either.
///
/// The lock only covers the screen. The radio connection, SOS repeats and
/// check-in reminders keep running behind it.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import 'app_pin.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'quiet_call.dart';

const appLockSetting = 'app_lock';

/// How long the app can be away before it locks again.
const appLockChoices = <Duration>[
  Duration.zero,
  Duration(minutes: 1),
  Duration(minutes: 5),
  Duration(minutes: 15),
];

const appLockDefault = Duration(minutes: 1);

/// What opens the lock.
enum LockMethod {
  /// The phone's fingerprint, face or screen lock.
  phone,

  /// The app's own PIN.
  pin,

  /// The PIN pad, with a button for the phone's unlock.
  either,
}

/// What came of asking the phone who is holding it.
enum AuthResult {
  success,
  failed,

  /// The phone has no lock set, so there's nothing to check against.
  unavailable,
}

typedef AppAuthenticator = Future<AuthResult> Function();

Future<AuthResult> _askPhone() async {
  final auth = LocalAuthentication();
  try {
    if (!await auth.isDeviceSupported()) return AuthResult.unavailable;
    final ok = await auth.authenticate(
      localizedReason: 'Unlock NOTORYX Independent',
      persistAcrossBackgrounding: true,
    );
    return ok ? AuthResult.success : AuthResult.failed;
  } on LocalAuthException catch (e) {
    return switch (e.code) {
      LocalAuthExceptionCode.noCredentialsSet ||
      LocalAuthExceptionCode.noBiometricHardware => AuthResult.unavailable,
      _ => AuthResult.failed,
    };
  } on PlatformException {
    return AuthResult.failed;
  } on MissingPluginException {
    // Linux has no unlock to ask for. The app's own PIN still works there.
    return AuthResult.unavailable;
  }
}

final appAuthenticatorProvider = Provider<AppAuthenticator>((ref) => _askPhone);

/// The clock the lock's timeout runs on.
final appLockClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

final class AppLockState {
  const AppLockState({
    this.loaded = false,
    this.enabled = false,
    this.timeout = appLockDefault,
    this.locked = false,
    this.method = LockMethod.phone,
  });

  /// False until the setting is read. Nothing shows until then, so a locked
  /// app can't flash its chats at launch.
  final bool loaded;
  final bool enabled;
  final Duration timeout;
  final bool locked;

  /// The method chosen. Without a PIN set, the lock falls back to the
  /// phone's unlock whatever this says: see [AppLock.pinInUse].
  final LockMethod method;

  AppLockState copyWith({
    bool? enabled,
    Duration? timeout,
    bool? locked,
    LockMethod? method,
  }) => AppLockState(
    loaded: true,
    enabled: enabled ?? this.enabled,
    timeout: timeout ?? this.timeout,
    locked: locked ?? this.locked,
    method: method ?? this.method,
  );
}

/// Reads whether the lock is on, from the stored [raw] setting.
({bool enabled, Duration timeout, LockMethod method}) parseAppLock(
  String? raw,
) {
  const off = (
    enabled: false,
    timeout: appLockDefault,
    method: LockMethod.phone,
  );
  if (raw == null) return off;
  try {
    final json = jsonDecode(raw) as Map<String, Object?>;
    return (
      enabled: json['enabled'] == true,
      timeout: Duration(seconds: json['seconds']! as int),
      method: LockMethod.values.asNameMap()[json['method']] ?? LockMethod.phone,
    );
  } on Object {
    return off;
  }
}

class AppLock extends Notifier<AppLockState> {
  DateTime? _leftAt;
  bool _asking = false;

  /// When the duress PIN last opened the app.
  DateTime? _coveredAt;

  @override
  AppLockState build() {
    Future.microtask(_load);
    return const AppLockState();
  }

  Future<void> _load() async {
    final raw = await ref.read(storeProvider).setting(appLockSetting);
    if (!ref.mounted) return;
    final saved = parseAppLock(raw);
    state = state.copyWith(
      enabled: saved.enabled,
      timeout: saved.timeout,
      locked: saved.enabled,
      method: saved.method,
    );
  }

  Future<void> _save() => ref
      .read(storeProvider)
      .saveSetting(
        appLockSetting,
        jsonEncode({
          'enabled': state.enabled,
          'seconds': state.timeout.inSeconds,
          if (state.method != LockMethod.phone) 'method': state.method.name,
        }),
      );

  /// The app went to the background.
  void left() {
    // The phone's own unlock prompt also sends the app to the background.
    if (_asking) return;
    _leftAt ??= ref.read(appLockClockProvider)();
  }

  /// The app came back. Locks if it was away long enough.
  void returned() {
    final left = _leftAt;
    _leftAt = null;
    if (_asking || left == null || !state.enabled) return;
    final now = ref.read(appLockClockProvider)();
    // Just after the duress PIN any look away locks, so that someone who
    // mistyped gets the pad back in time for the real one. It does so
    // whatever that PIN is set to do, as it would show otherwise.
    final covered = _coveredAt;
    final justCovered =
        covered != null && now.difference(covered).abs() < quietWait;
    if (justCovered || now.difference(left) >= state.timeout) {
      state = state.copyWith(locked: true);
    }
  }

  Future<AuthResult> _ask() async {
    _asking = true;
    try {
      return await ref.read(appAuthenticatorProvider)();
    } finally {
      _asking = false;
      _leftAt = null;
    }
  }

  /// Whether the PIN pad is what opens the lock: a PIN method is chosen and
  /// a PIN exists. A PIN can go missing without the setting changing, for
  /// example after a backup is restored on another phone. The lock then
  /// uses the phone's unlock, or the person would be shut out for good.
  /// Secure storage that can't be read is not a missing PIN: the PIN pad
  /// stays, so a storage hiccup can't swap a PIN lock for the phone's.
  Future<bool> pinInUse() async {
    if (state.method == LockMethod.phone) return false;
    try {
      return (await ref.read(appPinProvider.future)).hasPin;
    } on Object {
      return true;
    }
  }

  /// Asks the phone, and unlocks on success. A phone with no lock set any
  /// more unlocks too, or the person would be shut out of their own data,
  /// but not while an app PIN guards the lock. Does nothing when only the
  /// PIN opens it. The cover, if it is up, stays up: only the real PIN
  /// takes it down.
  Future<bool> unlock() async {
    if (_asking) return false;
    final pin = await pinInUse();
    if (pin && state.method == LockMethod.pin) return false;
    final result = await _ask();
    if (result == AuthResult.failed) return false;
    if (result == AuthResult.unavailable && pin) return false;
    state = state.copyWith(locked: false);
    return true;
  }

  /// Tries [pin] at the lock. The app PIN opens the app as it is. The
  /// duress PIN opens it with the cover up. Both take the same steps here,
  /// so nothing on the way shows which one it was.
  Future<PinAnswer> unlockWithPin(String pin) async {
    final answer = await ref.read(appPinProvider.notifier).check(pin);
    if (!ref.mounted) return answer;
    final cover = ref.read(coverModeProvider.notifier);
    switch (answer.match) {
      case PinMatch.real:
        _coveredAt = null;
        cover.drop();
        // Also when the cover wasn't up yet again after a restart.
        ref.read(quietCallProvider.notifier).opened();
        state = state.copyWith(locked: false);
      case PinMatch.duress:
        _coveredAt = ref.read(appLockClockProvider)();
        cover.raise();
        ref.read(quietCallProvider.notifier).secondPinUsed();
        state = state.copyWith(locked: false);
      case PinMatch.wrong || PinMatch.waiting:
        break;
    }
    return answer;
  }

  /// Asks the phone who is holding it, for a change to the lock's settings.
  Future<AuthResult> askPhone() => _ask();

  /// Saves a change the screen has already checked the owner for.
  Future<void> apply({bool? enabled, LockMethod? method}) async {
    state = state.copyWith(enabled: enabled, method: method, locked: false);
    await _save();
  }

  /// Locks the app now.
  void lockNow() {
    if (state.enabled) state = state.copyWith(locked: true);
  }

  /// Turns the lock on or off. Both need the phone's unlock. Returns what
  /// happened, so the screen can explain a refusal.
  Future<AuthResult> setEnabled(bool on) async {
    final result = await _ask();
    final allowed =
        result == AuthResult.success ||
        (!on && result == AuthResult.unavailable);
    if (allowed) {
      state = state.copyWith(enabled: on, locked: false);
      await _save();
    }
    return result;
  }

  Future<void> setTimeout(Duration timeout) async {
    state = state.copyWith(timeout: timeout);
    await _save();
  }
}

final appLockProvider = NotifierProvider<AppLock, AppLockState>(AppLock.new);
