/// Logging in to repeaters and room servers: passwords kept on the phone,
/// trying again when no answer comes, saying why a login did not work,
/// logging back in after the radio link returns, and fixing a repeater's
/// clock from the time it reports when it answers.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../data/data.dart';
import '../radio/radio.dart';

// Saved passwords

/// Where saved passwords are kept: a name and a text for each. Tests
/// replace this through [loginVaultProvider].
abstract interface class LoginVault {
  /// Every entry whose name starts with [prefix], by full name.
  Future<Map<String, String>> readAll(String prefix);

  Future<void> write(String name, String value);

  Future<void> delete(String name);
}

/// The platform's secure storage, the same place the database key lives.
final class SecureLoginVault implements LoginVault {
  const SecureLoginVault();

  static const _storage = FlutterSecureStorage();

  @override
  Future<Map<String, String>> readAll(String prefix) async => {
    for (final e in (await _storage.readAll()).entries)
      if (e.key.startsWith(prefix)) e.key: e.value,
  };

  @override
  Future<void> write(String name, String value) =>
      _storage.write(key: name, value: value);

  @override
  Future<void> delete(String name) => _storage.delete(key: name);
}

final loginVaultProvider = Provider<LoginVault>(
  (ref) => const SecureLoginVault(),
);

/// A repeater or room server with a saved password. The password itself is
/// only read when it is needed.
typedef SavedLogin = ({String publicKey, DateTime savedAt});

/// The most saved passwords kept. Saving one more forgets the oldest.
const savedLoginsMax = 128;

const _vaultPrefix = 'notoryx_rlogin_v1_';

String _vaultName(String publicKey) =>
    '$_vaultPrefix${publicKey.toLowerCase()}';

({String password, DateTime savedAt})? _readEntry(String raw) {
  try {
    final json = jsonDecode(raw);
    if (json case {'p': final String password, 'at': final int at}) {
      return (
        password: password,
        savedAt: DateTime.fromMillisecondsSinceEpoch(at),
      );
    }
  } on FormatException {
    // Not ours, or damaged: as good as not saved.
  }
  return null;
}

final savedLoginsProvider =
    AsyncNotifierProvider<SavedLogins, List<SavedLogin>>(SavedLogins.new);

/// The saved passwords, by the server's full public key. The list has the
/// newest first and never holds a password.
class SavedLogins extends AsyncNotifier<List<SavedLogin>> {
  LoginVault get _vault => ref.read(loginVaultProvider);

  @override
  Future<List<SavedLogin>> build() => _list();

  Future<Map<String, ({String password, DateTime savedAt})>> _entries() async {
    try {
      final all = await _vault.readAll(_vaultPrefix);
      return {
        for (final e in all.entries)
          e.key.substring(_vaultPrefix.length): ?_readEntry(e.value),
      };
    } on Object {
      // No secure storage on this device: nothing is saved.
      return const {};
    }
  }

  Future<List<SavedLogin>> _list() async {
    final entries = await _entries();
    return [
      for (final e in entries.entries)
        (publicKey: e.key, savedAt: e.value.savedAt),
    ]..sort((a, b) => b.savedAt.compareTo(a.savedAt));
  }

  Future<void> _refresh() async {
    final list = await _list();
    if (ref.mounted) state = AsyncData(list);
  }

  /// The password saved for [publicKey], or null.
  Future<String?> passwordFor(String publicKey) async =>
      (await _entries())[publicKey.toLowerCase()]?.password;

  /// Saves [password] for [publicKey]. Gives false when this device could
  /// not store it safely; nothing is written anywhere else then.
  Future<bool> save(String publicKey, String password, DateTime now) async {
    try {
      await _vault.write(
        _vaultName(publicKey),
        jsonEncode({'p': password, 'at': now.millisecondsSinceEpoch}),
      );
      final list = await _list();
      for (final old in list.skip(savedLoginsMax)) {
        await _vault.delete(_vaultName(old.publicKey));
      }
    } on Object {
      return false;
    }
    await _refresh();
    return true;
  }

  /// Forgets the password saved for [publicKey].
  Future<void> forget(String publicKey) async {
    try {
      await _vault.delete(_vaultName(publicKey));
    } on Object {
      // Nothing was there to forget.
    }
    await _refresh();
  }

  /// Forgets every saved password.
  Future<void> forgetAll() async {
    try {
      for (final name in (await _vault.readAll(_vaultPrefix)).keys) {
        await _vault.delete(name);
      }
    } on Object {
      // As above.
    }
    await _refresh();
  }
}

/// A repeater's admin password that was just changed from this phone.
typedef PasswordChange = ({String publicKey, String password});

/// Tells open pages about a changed admin password. Nothing is kept: a page
/// that is not listening at that moment does not need to know.
final passwordChangesProvider = Provider<StreamController<PasswordChange>>((
  ref,
) {
  final changes = StreamController<PasswordChange>.broadcast();
  ref.onDispose(changes.close);
  return changes;
});

// Trying to log in

/// Why a login did not work, for the help shown under it.
enum LoginTrouble {
  /// The phone has no radio connected, or lost it on the way.
  notConnected,

  /// The radio would not send the request.
  radioRefused,

  /// The server answered that the password is wrong.
  passwordRefused,

  /// No answer, and the request went along a saved path.
  silentOnPath,

  /// No answer, and the request was flooded.
  silentOnFlood,
}

sealed class LoginOutcome {
  const LoginOutcome(this.attempts);

  /// How many requests were sent.
  final int attempts;
}

final class LoginAccepted extends LoginOutcome {
  const LoginAccepted(this.role, super.attempts, {this.serverTime});

  final ServerRole role;

  /// The server's clock in seconds since 1970, or null if it did not say.
  final int? serverTime;
}

final class LoginGaveUp extends LoginOutcome {
  const LoginGaveUp(this.trouble, super.attempts);

  final LoginTrouble trouble;
}

/// One login request. Gives the answer and whether the request was flooded,
/// or null when there is no radio to send it. May throw a
/// [RadioRequestException].
typedef LoginTry = Future<({LoginResult result, bool flooded})?> Function();

/// How many times one press of Log in asks before giving up.
const loginAttempts = 5;

/// Time added to the radio's own estimate for each login answer.
final loginExtraWaitProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 2),
);

/// Asks up to [attempts] times. Stops at once when the server accepts or
/// refuses, when the radio will not send, or when the radio is gone.
/// [onAttempt] hears the number of each request before it goes out, and
/// [stop] is asked before each one whether to give up quietly.
Future<LoginOutcome> tryLogin(
  LoginTry attempt, {
  int attempts = loginAttempts,
  void Function(int number)? onAttempt,
  bool Function()? stop,
}) async {
  var sent = 0;
  var flooded = false;
  for (var n = 1; n <= attempts; n++) {
    if (stop?.call() ?? false) break;
    onAttempt?.call(n);
    try {
      final answer = await attempt();
      if (answer == null) return LoginGaveUp(LoginTrouble.notConnected, sent);
      sent = n;
      flooded = answer.flooded;
      switch (answer.result) {
        case LoggedIn(:final role, :final serverTime):
          return LoginAccepted(role, n, serverTime: serverTime);
        case LoginRefused():
          return LoginGaveUp(LoginTrouble.passwordRefused, n);
        case LoginNoReply():
          break;
      }
    } on RadioDisconnected {
      return LoginGaveUp(LoginTrouble.notConnected, sent);
    } on RadioRequestException {
      return LoginGaveUp(LoginTrouble.radioRefused, sent);
    }
  }
  return LoginGaveUp(
    flooded ? LoginTrouble.silentOnFlood : LoginTrouble.silentOnPath,
    sent,
  );
}

// Logging back in

/// How long to wait before each try at logging back in after the radio
/// link returns. After the last one it stops.
final reloginDelaysProvider = Provider<List<Duration>>(
  (ref) => const [
    Duration(seconds: 3),
    Duration(seconds: 10),
    Duration(seconds: 30),
  ],
);

/// The longest one try at logging back in waits for its answer.
const reloginWait = Duration(seconds: 20);

/// Logs back in with [password] after the radio link returned: waits, asks
/// once, and tries again after each of [delays] while no answer comes.
/// Gives null without sending anything when [password] is blank, or when
/// [stop] says the page is gone or the link dropped again.
Future<LoginOutcome?> logBackIn({
  required String password,
  required LoginTry attempt,
  required List<Duration> delays,
  bool Function()? stop,
}) async {
  if (password.isEmpty) return null;
  LoginOutcome? last;
  var sent = 0;
  for (final delay in delays) {
    await Future<void>.delayed(delay);
    if (stop?.call() ?? false) return null;
    final outcome = await tryLogin(attempt, attempts: 1);
    sent += outcome.attempts;
    switch (outcome) {
      case LoginAccepted(:final role, :final serverTime):
        return LoginAccepted(role, sent, serverTime: serverTime);
      case LoginGaveUp(:final trouble):
        last = LoginGaveUp(trouble, sent);
        if (trouble != LoginTrouble.silentOnPath &&
            trouble != LoginTrouble.silentOnFlood) {
          return last;
        }
    }
  }
  return last;
}

/// Whether a console [reply] reads like the server no longer knows this
/// phone's radio, so logging in again may help.
bool looksLoggedOut(String reply) {
  final text = reply.toLowerCase();
  return text.contains('not logged in') ||
      text.contains('login required') ||
      text.contains('log in first') ||
      text.contains('not authori') ||
      text.contains('unauthori') ||
      text.contains('permission denied') ||
      text.contains('access denied');
}

/// Counts questions a server left unanswered or turned down since it last
/// answered one. After a login that worked, two in a row are a sign that
/// the server has dropped the login.
final class LoginDoubt {
  bool _loggedIn = false;
  int _misses = 0;

  /// How many misses in a row raise the doubt.
  static const limit = 2;

  /// Whether to offer logging in again.
  bool get raised => _loggedIn && _misses >= limit;

  /// A login worked just now.
  void loggedIn() {
    _loggedIn = true;
    _misses = 0;
  }

  /// The person logged out, so nothing is expected to answer.
  void loggedOut() {
    _loggedIn = false;
    _misses = 0;
  }

  /// The server answered a question properly.
  void answered() => _misses = 0;

  /// A question got silence, or an answer that [looksLoggedOut].
  void missed() {
    if (_loggedIn) _misses++;
  }
}

// Clock

/// What to do about a repeater's clock after logging in.
enum ClockAction {
  /// Leave it alone.
  nothing,

  /// Set it now.
  sync,

  /// Tell the person it is off and offer to set it.
  offer,
}

/// A clock this far off is set when syncing after login is on.
const clockSyncAbove = Duration(minutes: 1);

/// A clock this far off is pointed out when syncing after login is off.
const clockNoticeAbove = Duration(minutes: 5);

/// How far the repeater's clock is ahead of [now] (negative: behind), or
/// null when it did not report its time.
Duration? clockDrift(int? repeaterTime, DateTime now) => repeaterTime == null
    ? null
    : Duration(seconds: repeaterTime - now.millisecondsSinceEpoch ~/ 1000);

/// Decides from the time in the login answer. With [autoSync] on, a clock
/// that is off by more than a minute either way, or unknown, is set. With
/// it off, one that is off by more than five minutes is pointed out.
ClockAction clockActionAfterLogin({
  required int? repeaterTime,
  required DateTime now,
  required bool autoSync,
}) {
  final drift = clockDrift(repeaterTime, now)?.abs();
  if (autoSync) {
    return drift == null || drift > clockSyncAbove
        ? ClockAction.sync
        : ClockAction.nothing;
  }
  return drift != null && drift > clockNoticeAbove
      ? ClockAction.offer
      : ClockAction.nothing;
}

/// The console command that sets a repeater's clock to [now].
String clockSyncCommand(DateTime now) =>
    'time ${now.millisecondsSinceEpoch ~/ 1000}';

/// How setting the clock went.
enum ClockSyncResult {
  /// The repeater took the new time.
  set,

  /// The repeater is ahead and will not go back; it has to restart first.
  backwards,

  /// The repeater answered something else.
  failed,

  /// Nothing came back in time.
  noReply,

  /// The command could not be sent.
  notSent,
}

/// Reads the repeater's answer to [clockSyncCommand].
ClockSyncResult readClockReply(String reply) {
  final text = reply.toLowerCase();
  if (text.contains('backwards')) return ClockSyncResult.backwards;
  if (text.contains('ok')) return ClockSyncResult.set;
  return ClockSyncResult.failed;
}

const _clockOffSetting = 'rclock_sync_off_v1';

/// The most repeaters remembered with clock syncing turned off.
const clockOffMax = 128;

List<String> _clockOff(String? raw) {
  if (raw == null) return const [];
  try {
    final json = jsonDecode(raw);
    return json is List ? [...json.whereType<String>()] : const [];
  } on FormatException {
    return const [];
  }
}

/// Whether [publicKey]'s clock is set after each login. On unless turned
/// off for that repeater.
Future<bool> syncsClockAfterLogin(MeshStore store, String publicKey) async =>
    !_clockOff(await store.setting(_clockOffSetting))
        .contains(publicKey.toLowerCase());

/// Turns setting the clock after login on or off for [publicKey].
Future<void> setSyncClockAfterLogin(
  MeshStore store,
  String publicKey, {
  required bool on,
}) => store.changeSetting(_clockOffSetting, (now) {
  final key = publicKey.toLowerCase();
  final off = [
    for (final k in _clockOff(now))
      if (k != key) k,
    if (!on) key,
  ];
  if (off.isEmpty) return null;
  return jsonEncode(
    off.length > clockOffMax ? off.sublist(off.length - clockOffMax) : off,
  );
});

// One command with its answer

final _tagged = RegExp(r'^([0-9A-F]{2})\|');

/// A two character tag for a console command, so its answer can be told
/// from others.
String commandTag(Random random) =>
    random.nextInt(256).toRadixString(16).toUpperCase().padLeft(2, '0');

/// The answer to a command sent with [tag] among console [lines] stored
/// after message [sentId], without the tag. An answer with no tag at all,
/// as old firmware gives, counts too; one with another tag does not.
String? answerTo(
  List<Message> lines, {
  required int sentId,
  required String tag,
}) {
  for (final m in lines) {
    if (m.outgoing || m.id <= sentId) continue;
    final found = _tagged.firstMatch(m.body);
    if (found == null) return m.body;
    if (found[1] == tag) return m.body.substring(found.end);
  }
  return null;
}

/// How long the clock command waits for its answer.
final clockReplyWaitProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 20),
);

/// Sets [server]'s clock to [now] and reads its answer.
Future<ClockSyncResult> syncRepeaterClock(
  MeshSync sync,
  MeshStore store,
  PublicKey server, {
  required DateTime now,
  required Duration wait,
  Random? random,
}) async {
  final radioKey = sync.radio?.key;
  if (radioKey == null) return ClockSyncResult.notSent;
  final tag = commandTag(random ?? Random());
  final int sentId;
  try {
    sentId = await sync.sendCommand(
      server,
      '$tag|${clockSyncCommand(now)}',
      now: now,
    );
  } on RadioRequestException {
    return ClockSyncResult.notSent;
  } on ArgumentError {
    return ClockSyncResult.notSent;
  }
  try {
    final reply = await store
        .watchThread(radioKey, Threads.direct(server.hex), console: true)
        .map((lines) => answerTo(lines, sentId: sentId, tag: tag))
        .where((answer) => answer != null)
        .first
        .timeout(wait);
    return readClockReply(reply!);
  } on TimeoutException {
    return ClockSyncResult.noReply;
  }
}

/// Whether to offer logging in again to the server with this public key.
final loginDoubtProvider = NotifierProvider.autoDispose
    .family<LoginDoubtNotifier, bool, String>(LoginDoubtNotifier.new);

/// A [LoginDoubt] the server's page and its cards share.
class LoginDoubtNotifier extends Notifier<bool> {
  LoginDoubtNotifier(this.publicKey);

  final String publicKey;
  final _doubt = LoginDoubt();

  /// Tags of commands typed in the console. Answers to other tags are
  /// judged where the question was asked, so none counts twice.
  final _typed = <String>{};

  @override
  bool build() => false;

  /// A command went out from the console under [tag].
  void typed(String tag) => _typed.add(tag);

  /// Whether a console line under [tag] answers something typed there.
  /// Each tag counts once; old firmware sends none back.
  bool takeTyped(String? tag) => tag == null || _typed.remove(tag);

  /// A question got [reply], or silence when null.
  void asked(String? reply) =>
      reply == null || looksLoggedOut(reply) ? missed() : answered();

  void loggedIn() {
    _doubt.loggedIn();
    state = _doubt.raised;
  }

  void loggedOut() {
    _doubt.loggedOut();
    state = _doubt.raised;
  }

  void answered() {
    _doubt.answered();
    state = _doubt.raised;
  }

  void missed() {
    _doubt.missed();
    state = _doubt.raised;
  }
}
