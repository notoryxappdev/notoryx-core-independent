/// The app's own PIN and the duress PIN: the rules for choosing one, how it
/// is kept, and the wait after wrong tries.
///
/// A PIN is never stored. What is kept, in the device's secure storage, is a
/// random salt and the PBKDF2-HMAC-SHA256 result for it. Wrong tries are
/// counted there too, so closing the app doesn't reset the wait.
library;

import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pointycastle/export.dart';

import 'app_lock.dart' show appLockClockProvider;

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

/// Where the PIN records are kept.
abstract interface class PinVault {
  Future<String?> read(String name);
  Future<void> write(String name, String value);
  Future<void> delete(String name);
}

/// The device's secure storage.
final class SecurePinVault implements PinVault {
  const SecurePinVault();

  static const _storage = FlutterSecureStorage();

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

  @override
  Future<PinSetup> build() => _read();

  /// Which PINs exist. Secure storage that can't be read counts as none,
  /// the same as a PIN that has gone missing: the lock then falls back to
  /// the phone's unlock.
  Future<PinSetup> _read() async {
    final vault = ref.read(pinVaultProvider);
    try {
      return PinSetup(
        hasPin: PinRecord.decode(await vault.read(appPinName)) != null,
        hasDuress: PinRecord.decode(await vault.read(duressPinName)) != null,
      );
    } on Object {
      return const PinSetup();
    }
  }

  Future<void> _refresh() async {
    final setup = await _read();
    if (ref.mounted) state = AsyncData(setup);
  }

  /// The wait still running from earlier wrong tries.
  Future<Duration> waitLeft() async =>
      PinTries.decode(await _vault.read(pinTriesName)).waitLeft(_now);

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
  Future<PinAnswer> check(String pin) async {
    final before = PinTries.decode(await _vault.read(pinTriesName));
    final left = before.waitLeft(_now);
    if (left > Duration.zero) return (match: PinMatch.waiting, wait: left);

    final wrong = before.wrong + 1;
    final wait = pinWaitAfter(wrong);
    await _vault.write(
      pinTriesName,
      PinTries(
        wrong: wrong,
        until: wait == Duration.zero ? null : _now.add(wait),
      ).encode(),
    );

    final app = PinRecord.decode(await _vault.read(appPinName));
    final duress = PinRecord.decode(await _vault.read(duressPinName));
    final [isReal, isDuress] = await Future.wait([
      _matches(pin, app),
      _matches(pin, duress),
    ]);
    if (!isReal && !isDuress) return (match: PinMatch.wrong, wait: wait);
    await _vault.write(pinTriesName, const PinTries().encode());
    return (
      match: isReal ? PinMatch.real : PinMatch.duress,
      wait: Duration.zero,
    );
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
  Future<PinProblem?> setPin(String pin) =>
      _set(pin, appPinName, duressPinName);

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
    await _refresh();
  }
}

final appPinProvider = AsyncNotifierProvider<AppPin, PinSetup>(AppPin.new);
