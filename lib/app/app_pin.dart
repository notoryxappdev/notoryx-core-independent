/// The app's own PIN and the duress PIN: the rules for choosing one, how it
/// is kept, and the wait after wrong tries.
///
/// A PIN is never stored. What is kept, in the device's secure storage, is a
/// random salt and the PBKDF2-HMAC-SHA256 result for it. Wrong tries are
/// counted there too, so closing the app doesn't reset the wait.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pointycastle/export.dart';

import '../data/data.dart';
import '../data/secure_storage.dart';
import 'app_lock.dart' show appLockClockProvider, pinAfterStartOverSetting;
import 'connection.dart' show storeProvider;

const pinMinLength = 4;
const pinMaxLength = 8;

/// PBKDF2 rounds for a newly set PIN. Each stored PIN remembers its own
/// count, so this can be raised later without anyone setting theirs again.
const pinRounds = 100000;

/// Wrong tries allowed before a wait starts.
const pinFreeTries = 5;

/// The first wait. Each wrong try after it doubles the wait.
const pinFirstWait = Duration(seconds: 30);

/// The longest wait.
const pinLongestWait = Duration(minutes: 15);

/// Why a PIN can't be used.
enum PinProblem {
  /// Not 4 to 8 digits.
  length,

  /// One digit repeated, such as 0000.
  allSame,

  /// A straight run up or down, such as 1234 or 8765.
  run,

  /// The same as the other PIN.
  sameAsOther,

  /// So near the other PIN that one slip gives that one.
  tooClose,
}

/// What is wrong with [pin] as a new PIN, or null when it can be used.
PinProblem? checkNewPin(String pin) {
  if (pin.length < pinMinLength ||
      pin.length > pinMaxLength ||
      !RegExp(r'^[0-9]+$').hasMatch(pin)) {
    return PinProblem.length;
  }
  final digits = [for (final c in pin.codeUnits) c - 0x30];
  if (digits.every((d) => d == digits.first)) return PinProblem.allSame;
  bool steps(int by) {
    for (var i = 1; i < digits.length; i++) {
      if (digits[i] - digits[i - 1] != by) return false;
    }
    return true;
  }

  if (steps(1) || steps(-1)) return PinProblem.run;
  return null;
}

/// How long to wait after [wrong] wrong tries in a row.
Duration pinWaitAfter(int wrong) {
  if (wrong < pinFreeTries) return Duration.zero;
  // Past ten doublings it is far over the cap, and shifting further would
  // overflow.
  final doublings = min(wrong - pinFreeTries, 10);
  final wait = pinFirstWait * (1 << doublings);
  return wait > pinLongestWait ? pinLongestWait : wait;
}

/// The PBKDF2-HMAC-SHA256 result for [pin] with [salt].
Uint8List derivePin(String pin, Uint8List salt, int rounds) {
  final kdf = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
    ..init(Pbkdf2Parameters(salt, rounds, 32));
  return kdf.process(Uint8List.fromList(utf8.encode(pin)));
}

/// Whether [a] and [b] are the same, taking the same time whichever byte
/// differs.
bool sameBytes(List<int> a, List<int> b) {
  var diff = a.length ^ b.length;
  final shared = min(a.length, b.length);
  for (var i = 0; i < shared; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// Works out a PIN's stored form. The app's own runs on another isolate,
/// because 100,000 rounds take about a second and would freeze the screen.
typedef PinDeriver = Future<Uint8List> Function(
  String pin,
  Uint8List salt,
  int rounds,
);

Future<Uint8List> _deriveAside(String pin, Uint8List salt, int rounds) =>
    Isolate.run(() => derivePin(pin, salt, rounds));

final pinDeriverProvider = Provider<PinDeriver>((ref) => _deriveAside);

/// Rounds for a newly set PIN. Tests use fewer to run quickly.
final pinRoundsProvider = Provider<int>((ref) => pinRounds);

/// Random bytes for salts.
final pinRandomProvider = Provider<Random>((ref) => Random.secure());

final _running = Stopwatch()..start();

/// How long the app has been running. Changing the phone's clock doesn't
/// move it, so a wait can't be skipped by setting the clock forward.
final pinUptimeProvider = Provider<Duration Function()>(
  (ref) =>
      () => _running.elapsed,
);

/// Where the PIN records are kept.
abstract interface class PinVault {
  Future<String?> read(String name);
  Future<void> write(String name, String value);
  Future<void> delete(String name);
}

/// The device's secure storage.
final class SecurePinVault implements PinVault {
  const SecurePinVault();

  static const _storage = secureStorage;

  @override
  Future<String?> read(String name) => _storage.read(key: name);

  @override
  Future<void> write(String name, String value) =>
      _storage.write(key: name, value: value);

  @override
  Future<void> delete(String name) => _storage.delete(key: name);
}

final pinVaultProvider = Provider<PinVault>((ref) => const SecurePinVault());

const appPinName = 'notoryx_app_pin';
const duressPinName = 'notoryx_duress_pin';
const pinTriesName = 'notoryx_pin_tries';

String _hex(List<int> bytes) =>
    [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

Uint8List _unhex(String hex) => Uint8List.fromList([
  for (var i = 0; i + 1 < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

/// One PIN as it is kept: never the digits.
final class PinRecord {
  const PinRecord({
    required this.salt,
    required this.hash,
    required this.rounds,
  });

  final Uint8List salt;
  final Uint8List hash;
  final int rounds;

  String encode() => jsonEncode({
    'v': 1,
    'salt': _hex(salt),
    'hash': _hex(hash),
    'rounds': rounds,
  });

  /// The record in [raw], or null when there is none or it can't be read.
  static PinRecord? decode(String? raw) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      final rounds = json['rounds']! as int;
      final salt = _unhex(json['salt']! as String);
      final hash = _unhex(json['hash']! as String);
      if (rounds < 1 || salt.isEmpty || hash.length != 32) return null;
      return PinRecord(salt: salt, hash: hash, rounds: rounds);
    } on Object {
      return null;
    }
  }
}

/// Wrong tries so far, and when the next try is allowed.
final class PinTries {
  const PinTries({this.wrong = 0, this.until});

  final int wrong;
  final DateTime? until;

  String encode() =>
      jsonEncode({'wrong': wrong, 'until': until?.millisecondsSinceEpoch});

  static PinTries decode(String? raw) {
    if (raw == null) return const PinTries();
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      final until = json['until'] as int?;
      return PinTries(
        wrong: json['wrong']! as int,
        until: until == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(until),
      );
    } on Object {
      return const PinTries();
    }
  }

  /// How long is left to wait at [now]. Never more than the longest wait,
  /// so a phone clock that was set back can't shut its owner out for good.
  Duration waitLeft(DateTime now) {
    final until = this.until;
    if (until == null || !until.isAfter(now)) return Duration.zero;
    final left = until.difference(now);
    return left > pinLongestWait ? pinLongestWait : left;
  }
}

/// What an entered PIN turned out to be.
enum PinMatch {
  /// The app PIN.
  real,

  /// The duress PIN.
  duress,

  /// Neither.
  wrong,

  /// Not looked at, because a wait after wrong tries is still running.
  waiting,
}

/// The answer to one try, with the wait that is running after it.
typedef PinAnswer = ({PinMatch match, Duration wait});

/// Which PINs are set.
final class PinSetup {
  const PinSetup({this.hasPin = false, this.hasDuress = false});

  final bool hasPin;
  final bool hasDuress;
}

/// Sets, checks and removes the two PINs.
class AppPin extends AsyncNotifier<PinSetup> {
  PinVault get _vault => ref.read(pinVaultProvider);
  DateTime get _now => ref.read(appLockClockProvider)();
  Duration get _uptime => ref.read(pinUptimeProvider)();

  /// When the running wait ends, by the app's own running time. Kept in
  /// memory beside the stored time, and whichever is later counts.
  Duration? _waitUntilUptime;

  Completer<void>? _checking;
  bool _unreadable = false;

  /// Whether the last try was wrong only because secure storage didn't
  /// answer.
  bool get unreadable => _unreadable;

  /// Done when the try that is being worked out now has its answer. Null
  /// when there is none.
  Future<void>? get checking => _checking?.future;

  @override
  Future<PinSetup> build() => _read();

  /// Which PINs exist. A PIN that has gone missing counts as none, and the
  /// lock then falls back to the phone's unlock. Secure storage that can't
  /// be read is an error instead, never "no PIN": a storage hiccup must not
  /// open a PIN lock.
  Future<PinSetup> _read() async {
    final vault = ref.read(pinVaultProvider);
    return PinSetup(
      hasPin: PinRecord.decode(await vault.read(appPinName)) != null,
      hasDuress: PinRecord.decode(await vault.read(duressPinName)) != null,
    );
  }

  Future<void> _refresh() async {
    final setup = await AsyncValue.guard(_read);
    if (ref.mounted) state = setup;
  }

  /// The stored count. A wait that ends further off than the longest wait
  /// can only come from a phone clock that was set back, so it is cut to a
  /// fresh wait from now and written back. Otherwise it would keep
  /// starting over until the clock caught up.
  Future<PinTries> _tries() async {
    final tries = PinTries.decode(await _vault.read(pinTriesName));
    final until = tries.until;
    if (until == null || until.difference(_now) <= pinLongestWait) {
      return tries;
    }
    final wait = pinWaitAfter(tries.wrong);
    final fixed = PinTries(
      wrong: tries.wrong,
      until: wait == Duration.zero ? null : _now.add(wait),
    );
    await _vault.write(pinTriesName, fixed.encode());
    return fixed;
  }

  /// The wait left for [tries]: by the phone's clock or by the app's own
  /// running time, whichever is longer.
  Duration _left(PinTries tries) {
    final byClock = tries.waitLeft(_now);
    final until = _waitUntilUptime;
    final byUptime = until == null ? Duration.zero : until - _uptime;
    return byUptime > byClock ? byUptime : byClock;
  }

  /// The wait still running from earlier wrong tries.
  Future<Duration> waitLeft() async {
    try {
      return _left(await _tries());
    } on Object {
      return Duration.zero;
    }
  }

  Future<bool> _matches(String pin, PinRecord? record) async {
    // With no record, the same work is still done against a stand-in, so a
    // try takes as long whether or not a duress PIN exists.
    final r =
        record ??
        PinRecord(
          salt: Uint8List(16),
          hash: Uint8List(32),
          rounds: ref.read(pinRoundsProvider),
        );
    final got = await ref.read(pinDeriverProvider)(pin, r.salt, r.rounds);
    final same = sameBytes(got, r.hash);
    return same && record != null;
  }

  /// Checks one try. Both PINs are always worked out, side by side, so
  /// neither the time taken nor anything stored tells them apart. A wrong
  /// try is counted before the answer is known, so stopping the app in the
  /// middle of a try doesn't get it back.
  ///
  /// With [realOnly], for a change to the lock or a look behind the cover,
  /// the duress PIN is a wrong try like any other: it is counted and it
  /// doesn't clear the count. Otherwise knowing the duress PIN would give
  /// endless tries at the real one, and a "wrong" PIN that never leads to a
  /// wait would show itself to be the duress PIN.
  ///
  /// Secure storage that can't be read opens nothing: the try comes back
  /// as wrong, without being counted. Only a spoiled count or a
  /// spoiled duress PIN doesn't keep the owner out: see [_triesSoFar] and
  /// [_duressRecord].
  Future<PinAnswer> check(String pin, {bool realOnly = false}) async {
    final checking = _checking = Completer<void>();
    try {
      final answer = await _check(pin, realOnly);
      _unreadable = false;
      return answer;
    } on Object {
      _unreadable = true;
      return (match: PinMatch.wrong, wait: Duration.zero);
    } finally {
      checking.complete();
      if (identical(_checking, checking)) _checking = null;
      // Storage that failed earlier may be readable again by now.
      if (ref.mounted && state.hasError) await _refresh();
    }
  }

  /// The stored count. One that can't be read while the PIN can would shut
  /// the owner out for good, so it counts as many wrong tries instead: this
  /// one is looked at, and one more wrong one means the longest wait.
  Future<PinTries> _triesSoFar() async {
    try {
      return await _tries();
    } on Object {
      await _vault.read(appPinName);
      return const PinTries(wrong: 100);
    }
  }

  /// The duress PIN's record, asked for twice. One that still can't be read
  /// counts as none: the app PIN must open the app all the same, and any
  /// other PIN is a wrong try that is counted, so this gives no free tries.
  Future<PinRecord?> _duressRecord() async {
    for (var i = 0; i < 2; i++) {
      try {
        return PinRecord.decode(await _vault.read(duressPinName));
      } on Object {
        continue;
      }
    }
    return null;
  }

  /// Whether there is an app PIN, asked anew. Null when that can't be read.
  Future<bool?> hasPinNow() async {
    final bool has;
    try {
      has = PinRecord.decode(await _vault.read(appPinName)) != null;
    } on Object {
      return null;
    }
    if (ref.mounted && state.value?.hasPin != has) await _refresh();
    return has;
  }

  Future<PinAnswer> _check(String pin, bool realOnly) async {
    final before = await _triesSoFar();
    final left = _left(before);
    if (left > Duration.zero) return (match: PinMatch.waiting, wait: left);

    // Read before the try is counted: storage that fails here is no try.
    final app = PinRecord.decode(await _vault.read(appPinName));
    final duress = await _duressRecord();
    final wrong = before.wrong + 1;
    final wait = pinWaitAfter(wrong);
    await _vault.write(
      pinTriesName,
      PinTries(
        wrong: wrong,
        until: wait == Duration.zero ? null : _now.add(wait),
      ).encode(),
    );

    final [isReal, isDuress] = await Future.wait([
      _matches(pin, app),
      _matches(pin, duress),
    ]);
    if (isReal || (isDuress && !realOnly)) {
      await _vault.write(pinTriesName, const PinTries().encode());
      _waitUntilUptime = null;
      return (
        match: isReal ? PinMatch.real : PinMatch.duress,
        wait: Duration.zero,
      );
    }
    _waitUntilUptime = wait == Duration.zero ? null : _uptime + wait;
    return (match: PinMatch.wrong, wait: wait);
  }

  Future<PinRecord> _make(String pin) async {
    final random = ref.read(pinRandomProvider);
    final salt = Uint8List.fromList([
      for (var i = 0; i < 16; i++) random.nextInt(256),
    ]);
    final rounds = ref.read(pinRoundsProvider);
    return PinRecord(
      salt: salt,
      hash: await ref.read(pinDeriverProvider)(pin, salt, rounds),
      rounds: rounds,
    );
  }

  Future<PinProblem?> _set(String pin, String name, String other) async {
    final problem = checkNewPin(pin);
    if (problem != null) return problem;
    if (await _matches(pin, PinRecord.decode(await _vault.read(other)))) {
      return PinProblem.sameAsOther;
    }
    await _vault.write(name, (await _make(pin)).encode());
    await _refresh();
    return null;
  }

  /// Sets or replaces the app PIN. Returns what is wrong with [pin], or
  /// null once it is saved. The caller has already checked who is asking.
  Future<PinProblem?> setPin(String pin) async {
    final problem = await _set(pin, appPinName, duressPinName);
    if (problem == null && startedOverBefore) {
      // It took the place of one from before, so none of those turns up.
      await ref
          .read(storeProvider)
          .saveSetting(pinAfterStartOverSetting, 'done');
    }
    return problem;
  }

  /// Sets or replaces the duress PIN. It needs an app PIN to stand beside.
  Future<PinProblem?> setDuress(String pin) async {
    if (PinRecord.decode(await _vault.read(appPinName)) == null) {
      throw StateError('A duress PIN needs an app PIN first.');
    }
    return _set(pin, duressPinName, appPinName);
  }

  /// Removes the duress PIN.
  Future<void> removeDuress() async {
    await _vault.delete(duressPinName);
    await _refresh();
  }

  /// Removes the app PIN, and the duress PIN with it, since a duress PIN
  /// alone would open nothing.
  Future<void> removePin() async {
    await _vault.delete(appPinName);
    await _vault.delete(duressPinName);
    await _vault.delete(pinTriesName);
    _waitUntilUptime = null;
    await _refresh();
  }
}

final appPinProvider = AsyncNotifierProvider<AppPin, PinSetup>(AppPin.new);
