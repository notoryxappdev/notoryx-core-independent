import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'collected.dart';
import 'connection_log.dart';
import 'cover_mode.dart';
import 'heard_twice.dart';
import 'message_filters.dart';
import 'node_choices.dart';
import 'radio_connector.dart';
import 'channel_conflicts.dart';
import 'slot_settings.dart';
import 'try_counts.dart';

/// Where the app is with its radio.
sealed class RadioConnectionState {
  const RadioConnectionState();
}

final class Disconnected extends RadioConnectionState {
  const Disconnected({this.error});

  /// Why the last attempt or connection ended, if it wasn't the user.
  final String? error;
}

/// A first connection the person asked for.
final class Connecting extends RadioConnectionState {
  const Connecting(this.target);

  final RadioTarget target;
}

final class Connected extends RadioConnectionState {
  const Connected({
    required this.radio,
    required this.sync,
    required this.target,
  });

  final ConnectedRadio radio;
  final MeshSync sync;
  final RadioTarget target;
}

/// Getting the last radio back: at launch, or after the link dropped. Chats
/// stay readable from storage meanwhile.
final class Reconnecting extends RadioConnectionState {
  const Reconnecting({
    required this.target,
    required this.radioKey,
    required this.radioName,
    this.attempt = 0,
    this.error,
  });

  final RadioTarget target;
  final String radioKey;
  final String radioName;

  /// Failed tries so far.
  final int attempt;

  /// Why the last try failed.
  final String? error;
}

/// Looking through a radio's saved chats, contacts and map with no radio
/// attached. Nothing goes out, and no connection is being attempted.
final class ViewingSaved extends RadioConnectionState {
  const ViewingSaved({
    required this.radioKey,
    required this.radioName,
    this.error,
  });

  /// Why the last attempt or connection ended, if it wasn't the user.
  final String? error;

  final String radioKey;
  final String radioName;
}

final databaseProvider = Provider<MeshDatabase>((ref) {
  final db = MeshDatabase.open();
  ref.onDispose(db.close);
  return db;
});

final storeProvider = Provider<MeshStore>(
  (ref) => MeshStore(ref.watch(databaseProvider)),
);

final connectionLogProvider = Provider<ConnectionLog>((ref) {
  final log = ConnectionLog(ref.watch(storeProvider));
  ref.onDispose(log.dispose);
  return log;
});

final radioConnectorProvider = Provider<RadioConnector>(
  (ref) => DeviceRadioConnector(log: ref.watch(connectionLogProvider).add),
);

/// Waits between reconnect tries; the last one repeats until it works.
final reconnectDelaysProvider = Provider<List<Duration>>(
  (ref) => const [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
  ],
);

/// One radio with everything that belongs to it, for handing it over between
/// the place in use and the others while it stays connected.
final class HeldRadio {
  const HeldRadio({
    required this.target,
    required this.radioKey,
    required this.radioName,
    this.newKey,
    this.attempt,
  });

  final RadioTarget target;
  final String radioKey;
  final String radioName;

  /// The key it has had since it was given another identity, when what is
  /// saved for it still stands under [radioKey].
  final String? newKey;

  /// Its open connection. Null while it isn't connected.
  final RadioAttempt? attempt;
}

/// Every connection the app has open or is making, to the radio in use and
/// to the others alike.
final radioAttemptsProvider = Provider<RadioAttempts>((ref) => RadioAttempts());

/// Keeps connections out of each other's way: never two to one radio, and
/// one Bluetooth radio being opened at a time.
final class RadioAttempts {
  final _all = <RadioAttempt>{};
  final _waiting = <({bool first, Completer<void> turn})>[];
  bool _opening = false;

  /// Longest to wait for an earlier attempt at the same radio to be gone.
  static const olderLimit = Duration(seconds: 30);

  /// Longest to wait for another Bluetooth radio to be opened.
  static const _firstLimit = Duration(seconds: 15);
  static const _turnLimit = Duration(minutes: 1);

  /// Starts an attempt at [target], which counts until it is over.
  RadioAttempt begin(RadioTarget target) {
    final own = RadioAttempt._(target);
    own._older.addAll([
      for (final a in _all)
        if (a.address == own.address) a.over,
    ]);
    _all.add(own);
    unawaited(own.over.whenComplete(() => _all.remove(own)));
    return own;
  }

  /// Runs [open] once the earlier attempts at the same radio are over and no
  /// other Bluetooth radio is being opened. The radio in use goes [first],
  /// and doesn't wait long for the others. [open] is only called while
  /// [wanted].
  Future<RadioLink?> open(
    RadioAttempt own,
    Future<RadioLink> Function() open, {
    required bool first,
    required bool Function() wanted,
  }) async {
    if (own._older.isNotEmpty) {
      // Two links to the same radio would get in each other's way: closing
      // the one that isn't wanted would close the other too.
      await Future.wait(own._older)
          .timeout(olderLimit, onTimeout: () => const []);
      if (!wanted()) return null;
    }
    if (!own.address.startsWith('ble ')) return open();
    var hasTurn = await _takeTurn(first: first);
    void pass() {
      if (hasTurn) _passTurn();
      hasTurn = false;
    }

    // The person never waits for a radio they gave up on.
    if (first) own._onGivenUp = pass;
    try {
      if (own.givenUp || !wanted()) return null;
      return await open();
    } finally {
      pass();
    }
  }

  Future<bool> _takeTurn({required bool first}) async {
    if (!_opening) return _opening = true;
    final mine = (first: first, turn: Completer<void>());
    _waiting.add(mine);
    await mine.turn.future.timeout(
      first ? _firstLimit : _turnLimit,
      onTimeout: () {},
    );
    if (_waiting.remove(mine)) return false; // gone on without it
    return true;
  }

  void _passTurn() {
    final next =
        _waiting.where((w) => w.first).firstOrNull ?? _waiting.firstOrNull;
    if (next == null) {
      _opening = false;
      return;
    }
    _waiting.remove(next);
    next.turn.complete();
  }
}

/// The radios connected beside the one in use, as the connection sees them.
abstract interface class OtherRadios {
  /// Whether one of them is reached at [target].
  bool holds(RadioTarget target);

  /// Puts the one at [target] in use. False when that can't be now, or when
  /// it has to be connected to like any other. Then it isn't held any more.
  Future<bool> bringForward(RadioTarget target);

  /// Closes the one with [radioKey], if there is one: the person connected
  /// to that same radio in another way.
  Future<void> letGoOf(String radioKey);
}

final connectionProvider =
    NotifierProvider<ConnectionController, RadioConnectionState>(
      ConnectionController.new,
    );

/// Opens, syncs and closes the one radio connection, and gets it back on
/// its own: at launch it reconnects to the last radio, and when the link
/// drops it keeps trying with growing waits. Disconnecting on purpose stops
/// both until the person connects again.
class ConnectionController extends Notifier<RadioConnectionState> {
  /// Setting that holds the last radio, as JSON.
  static const lastRadioSetting = 'last_radio';

  /// The connection in use or being made. An attempt that is no longer this
  /// one closes what it opened itself, and nothing else.
  RadioAttempt? _current;

  Timer? _retry;

  /// The radio last connected this run, for saving the reconnect setting.
  String? _lastKey;

  /// The key the radio has had since the person gave it another identity.
  /// What is saved for it stands under the earlier one until it connects.
  String? _newKey;
  String? get newKey => _newKey;

  String? _lastName;
  RadioTarget? _lastTarget;

  /// The other radios, when the app looks after several.
  OtherRadios? others;

  /// Bumped whenever the person takes over, so a reconnect in flight knows
  /// its result is no longer wanted.
  int _generation = 0;

  // Kept, so that work cut short by the end of the app can still say so.
  late final ConnectionLog _log = ref.read(connectionLogProvider);

  @override
  RadioConnectionState build() {
    _log;
    ref.onDispose(() {
      _retry?.cancel();
      _generation++;
      _teardown();
    });
    Future.microtask(_resumeLastRadio);
    return const Disconnected();
  }

  @override
  set state(RadioConnectionState value) {
    if (value.runtimeType != super.state.runtimeType) {
      _log.add('state: ${_describeState(value)}');
    }
    super.state = value;
  }

  static String _describeState(RadioConnectionState s) => switch (s) {
    Disconnected(:final error) =>
      'disconnected${error == null ? '' : ' ($error)'}',
    Connecting(:final target) => 'connecting to ${target.label}',
    Connected(:final radio) => 'connected to ${radio.self.name}',
    Reconnecting(:final target) => 'reconnecting to ${target.label}',
    ViewingSaved(:final radioName) => 'viewing saved data of $radioName',
  };

  Future<void> connect(RadioTarget target) async {
    if (state is Connecting || state is Connected) return;
    _log.add('connect tapped: ${target.label}');
    if (others case final others? when others.holds(target)) {
      if (await others.bringForward(target)) return;
      if (state is Connecting || state is Connected) return;
      // It stays where it is: a second link would cut the first one off.
      if (others.holds(target)) {
        _log.add('not now');
        if (state is Disconnected) state = const Disconnected(error: _notNow);
        return;
      }
    }
    _retry?.cancel();
    final generation = ++_generation;
    state = Connecting(target);
    await _teardown();
    try {
      await _open(target, generation);
    } on Object catch (error) {
      _log.add('connect failed: $error');
      if (!_stale(generation)) state = Disconnected(error: _describe(error));
    }
  }

  /// Lets go of the radio in use, or being reconnected, and connects to
  /// [target]. If that fails it goes back to the radio that was in use, and
  /// [switchFailureProvider] says so. That radio stays the one the app goes
  /// to at launch until the new one has connected.
  Future<void> switchTo(RadioTarget target) async {
    final back = switch (state) {
      Connected(:final radio, :final target) => Reconnecting(
        target: target,
        radioKey: radio.key,
        radioName: radio.self.name,
      ),
      final Reconnecting now => Reconnecting(
        target: now.target,
        radioKey: now.radioKey,
        radioName: now.radioName,
      ),
      _ => null,
    };
    if (back == null) return connect(target);
    if (others case final others? when others.holds(target)) {
      if (await others.bringForward(target)) return;
      if (others.holds(target)) {
        ref
            .read(switchFailureProvider.notifier)
            .report(name: target.label, back: back.radioName, error: _notNow);
        return;
      }
    }
    _log.add('switch tapped: ${target.label}');
    _retry?.cancel();
    final generation = ++_generation;
    state = Connecting(target);
    await _teardown();
    try {
      await _open(target, generation);
    } on Object catch (error) {
      _log.add('switch failed: $error');
      if (_stale(generation)) return;
      ref
          .read(switchFailureProvider.notifier)
          .report(
            name: target.label,
            back: back.radioName,
            error: _describe(error),
          );
      state = back;
      await _tryReconnect(back, generation);
    }
  }

  /// Disconnects and stays disconnected, including after a restart.
  Future<void> disconnect() async {
    _log.add('disconnect tapped');
    _retry?.cancel();
    final generation = ++_generation;
    await _teardown();
    // Another radio may have been asked for meanwhile; that wins.
    if (_stale(generation)) return;
    await _saveLast(autoConnect: false, generation: generation);
    if (!_stale(generation)) state = const Disconnected();
  }

  /// Whether the person, or the end of the app, has overtaken what began as
  /// [generation].
  bool _stale(int generation) => !ref.mounted || generation != _generation;

  /// Puts [next] in use and gives back the radio that was, still connected
  /// if it was. Null when none was in use. Nothing is closed or opened in
  /// between, so what either radio is doing goes on.
  HeldRadio? trade(HeldRadio next) {
    _log.add('switching to ${next.radioName}');
    _retry?.cancel();
    final generation = ++_generation;
    final HeldRadio? given;
    switch (state) {
      case Connected(:final radio, :final sync, :final target):
        given = HeldRadio(
          target: target,
          radioKey: radio.key,
          radioName: sync.radio?.self.name ?? radio.self.name,
          newKey: _newKey,
          attempt: _current,
        );
        _current = null;
      case Reconnecting(:final target, :final radioKey, :final radioName):
        given = HeldRadio(
          target: target,
          radioKey: radioKey,
          radioName: radioName,
          newKey: _newKey,
        );
        unawaited(_teardown());
      case _:
        given = null;
        unawaited(_teardown());
    }
    _lastKey = next.radioKey;
    _newKey = next.newKey;
    _lastName = next.radioName;
    _lastTarget = next.target;
    // Everything that follows the connection sees one radio go and another
    // come, as when the person connects to another one.
    state = ViewingSaved(radioKey: next.radioKey, radioName: next.radioName);
    final sync = next.attempt?.sync, radio = sync?.radio;
    if (sync != null && radio != null) {
      _current = next.attempt;
      state = Connected(radio: radio, sync: sync, target: next.target);
      if (next.attempt?.link case final link?) {
        unawaited(link.done.then((_) => _onLinkDropped(link)));
      }
    } else {
      final reconnecting = Reconnecting(
        target: next.target,
        radioKey: next.radioKey,
        radioName: next.radioName,
      );
      state = reconnecting;
      unawaited(_tryReconnect(reconnecting, generation));
    }
    return given;
  }

  /// Remembers the radio put in use by [trade] as the last one.
  Future<void> rememberInUse() async {
    final target = _lastTarget;
    if (target == null || state is! Connected && state is! Reconnecting) return;
    await _saveLast(autoConnect: true, target: target, generation: _generation);
  }

  /// Opens what's saved for a radio, without connecting to anything.
  void viewSaved({
    required String radioKey,
    required String radioName,
    String? error,
  }) {
    if (state is! Disconnected && state is! ViewingSaved) return;
    state = ViewingSaved(
      radioKey: radioKey,
      radioName: radioName,
      error: error,
    );
  }

  /// Goes back to the connect screen from viewing saved data.
  void stopViewingSaved() {
    if (state is ViewingSaved) state = const Disconnected();
  }

  /// Skips the wait before the next reconnect try.
  void retryNow() {
    final current = state;
    if (current is! Reconnecting) return;
    // A try that is under way is as fast as it gets.
    if (_current case final now? when !now.givenUp) return;
    _log.add('try now tapped');
    _retry?.cancel();
    _tryReconnect(current, ++_generation);
  }

  /// Closes the link to a connected radio that no longer answers, and
  /// connects to it again.
  Future<void> reconnect() async {
    final current = state;
    if (current is! Connected) return;
    _log.add('reconnect tapped');
    await _startOver(current);
  }

  /// The connected radio's identity private key, for a backup. Throws when
  /// there is no radio or its firmware has key export turned off.
  Future<Uint8List> exportIdentityKey() {
    final current = state;
    if (current is! Connected) throw StateError('No radio is connected.');
    return current.sync.exportIdentityKey();
  }

  /// Gives the connected radio the identity in [key] (64 bytes), then shows
  /// its settings as read back.
  Future<void> importIdentityKey(List<int> key) =>
      changeRadio([ImportPrivateKey(key)]);

  /// Changes the connected radio's LoRa settings. Throws when there is no
  /// radio or it refuses the settings.
  Future<void> setRadioParams(SetRadioParams params) => changeRadio([params]);

  /// Sends settings changes to the connected radio and shows its settings as
  /// read back afterwards, also when a change is refused (which throws).
  ///
  /// During a network scan only the scan itself may do this, with
  /// [forScan]; for anyone else it throws [RadioAway].
  Future<void> changeRadio(
    List<RadioCommand> commands, {
    bool forScan = false,
  }) async {
    final current = state;
    if (current is! Connected) throw StateError('No radio is connected.');
    try {
      await (forScan
          ? RadioSession.whileAway(() => current.sync.changeRadio(commands))
          : current.sync.changeRadio(commands));
    } finally {
      final radio = current.sync.radio;
      if (radio != null && ref.mounted && state == current) {
        // Begun first: who hears of the new state asks for the key.
        final noted = _noteNewKey(radio, current.target);
        state = Connected(
          radio: radio,
          sync: current.sync,
          target: current.target,
        );
        await noted;
      }
    }
  }

  /// Remembers that the radio at [target] has another identity now, so that
  /// it isn't taken for another radio the next time.
  Future<void> _noteNewKey(ConnectedRadio radio, RadioTarget target) async {
    final key = radio.self.publicKey.hex;
    if (key == radio.key || key == _newKey) return;
    _newKey = key;
    try {
      await _saveLast(
        autoConnect: true,
        target: target,
        generation: _generation,
      );
    } on Object catch (error) {
      _log.add('could not save the last radio: $error');
    }
  }

  Future<void> _resumeLastRadio() async {
    _SavedRadio? saved;
    final generation = _generation;
    try {
      await _log.load();
      _log.add('app started');
      saved = await _loadLast();
    } on Object catch (error) {
      _log.add('could not read the last radio: $error');
      return;
    }
    if (saved == null) {
      _log.add('no last radio saved');
      return;
    }
    if (!saved.autoConnect) {
      _log.add('last radio ${saved.target.label}: auto-connect is off');
      return;
    }
    if (_stale(generation) ||
        (state is! Disconnected && state is! ViewingSaved)) {
      return;
    }
    final reconnecting = Reconnecting(
      target: saved.target,
      radioKey: saved.radioKey,
      radioName: saved.radioName,
    );
    state = reconnecting;
    _newKey = saved.newKey;
    _tryReconnect(reconnecting, generation);
  }

  /// Connects to [target]. Given [known], the key of the radio that was
  /// there, a USB radio that turns out to be another one is let go of.
  Future<void> _open(
    RadioTarget target,
    int generation, {
    String? known,
  }) async {
    final attempts = ref.read(radioAttemptsProvider);
    final own = _current = attempts.begin(target);
    bool stale() => own.givenUp || _stale(generation);
    try {
      final link = await attempts.open(
        own,
        () {
          _log.add('opening ${target.label}');
          return ref.read(radioConnectorProvider).open(target);
        },
        first: true,
        wanted: () => !stale(),
      );
      if (link == null) return await _drop(own);
      own.link = link;
      if (stale()) return await _drop(own);
      // Watch for the drop straight away, so one during setup isn't missed.
      unawaited(link.done.then((_) => _onLinkDropped(link)));
      // Its settings are found by its own key from here on.
      await ref.read(slotSettingsMovedProvider.future);
      if (stale()) return await _drop(own);
      final session = own.session = RadioSession(link);
      final sync = own.sync = MeshSync(
        session,
        ref.read(storeProvider),
        judge: ref.read(messageFiltersProvider).judge,
        readRetry: () => readTries(ref.read(storeProvider)),
        isOwnPing: ref.read(heardTwiceProvider).isPing,
        otherRoute: (contact) =>
            nextBestRoute(ref.read(databaseProvider), contact),
      );
      final radio = await sync.start(
        accept: (key) async {
          if (stale()) throw const RadioDisconnected();
          if (known != null && isOtherUsbRadio(target, {known, _newKey}, key)) {
            throw const UsbUnavailable(UsbProblem.other);
          }
          await others?.letGoOf(key);
        },
      );
      if (stale()) return await _drop(own);
      target = await targetToKeep(ref.read(radioConnectorProvider), target);
      if (stale()) return await _drop(own);
      _lastTarget = target;
      _lastName = radio.self.name;
      _lastKey = radio.key;
      _newKey = null;
      state = Connected(radio: radio, sync: sync, target: target);
      ref.read(collectedProvider).add(sync);
    } on Object {
      if (identical(_current, own)) _current = null;
      try {
        await own.end();
      } on Object catch (error) {
        _log.add('closing after a failed try: $error');
      }
      rethrow;
    }
    try {
      await _saveLast(
        autoConnect: true,
        target: target,
        generation: generation,
      );
    } on Object catch (error) {
      _log.add('could not save the last radio: $error');
    }
  }

  /// Closes what an attempt nobody waits for any more has opened.
  Future<void> _drop(RadioAttempt attempt) async {
    _log.add('no longer wanted; closing');
    await attempt.end();
  }

  Future<void> _onLinkDropped(RadioLink link) async {
    // Already replaced or closed.
    if (!ref.mounted || link != _current?.link) return;
    final current = state;
    _log.add('link dropped while ${_describeState(current)}');
    if (current is! Connected) return; // setup fails and retries on its own
    await _startOver(current, error: _radioDisconnected);
  }

  /// Lets go of the link to [from] and starts trying to get the radio back.
  Future<void> _startOver(Connected from, {String? error}) async {
    // Show it straight away; closing the old link can take a while.
    final reconnecting = Reconnecting(
      target: from.target,
      radioKey: from.radio.key,
      radioName: from.radio.self.name,
      error: error,
    );
    state = reconnecting;
    final generation = _generation;
    try {
      await _teardown();
    } on Object catch (error) {
      _log.add('closing the old link failed: $error');
    }
    if (_stale(generation)) return;
    _schedule(reconnecting, generation);
  }

  void _schedule(Reconnecting from, int generation) {
    final delays = ref.read(reconnectDelaysProvider);
    final wait = delays[from.attempt.clamp(0, delays.length - 1)];
    _log.add('next try in ${wait.inSeconds} s');
    _retry?.cancel();
    _retry = Timer(wait, () => _tryReconnect(from, generation));
  }

  Future<void> _tryReconnect(Reconnecting from, int generation) async {
    if (_stale(generation)) return;
    try {
      await _open(from.target, generation, known: from.radioKey);
    } on Object catch (error) {
      if (!ref.mounted) return;
      _log.add('reconnect failed: $error');
      if (_stale(generation)) return;
      final next = Reconnecting(
        target: from.target,
        radioKey: from.radioKey,
        radioName: from.radioName,
        attempt: from.attempt + 1,
        error: _describe(error),
      );
      state = next;
      _schedule(next, generation);
    }
  }

  /// Gives up the connection in use or being made.
  Future<void> _teardown() async {
    final attempt = _current;
    _current = null;
    await attempt?.giveUp();
  }

  Future<void> _saveLast({
    required bool autoConnect,
    required int generation,
    RadioTarget? target,
  }) async {
    final store = ref.read(storeProvider);
    final saved = target == null ? await _loadLast() : null;
    final chosen =
        target ?? (saved == null ? null : _lastTarget ?? saved.target);
    final key = _lastKey ?? saved?.radioKey;
    final name = _lastName ?? saved?.radioName;
    if (chosen == null || key == null || name == null) return;
    if (_stale(generation)) return;
    await store.saveSetting(
      lastRadioSetting,
      jsonEncode({
        'target': chosen.toJson(),
        'radioKey': key,
        'radioName': name,
        'newKey': ?_newKey,
        'autoConnect': autoConnect,
      }),
    );
  }

  Future<_SavedRadio?> _loadLast() async {
    final raw = await ref.read(storeProvider).setting(lastRadioSetting);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      final target = RadioTarget.fromJson(
        (json['target']! as Map).cast<String, Object?>(),
      );
      if (target == null) return null;
      return (
        target: target,
        radioKey: json['radioKey']! as String,
        radioName: json['radioName']! as String,
        newKey: json['newKey'] as String?,
        autoConnect: json['autoConnect'] == true,
      );
    } on Object {
      return null; // an unreadable setting just means no auto-connect
    }
  }

  static String _describe(Object error) => switch (error) {
    BluetoothUnavailable() => error.message,
    SerialPortNotAllowed() => _serialNotAllowed,
    UsbUnavailable(:final problem, details: null) => problem.text,
    UsbUnavailable(:final details) => '$_couldNotOpenUsb$details',
    RadioTimeout() => _radioDidNotAnswer,
    RadioUnexpectedReply() => _unexpectedReply,
    RadioDisconnected() || LinkClosedException() => _closedBeforeSetup,
    _ => '$_couldNotConnect$error',
  };
}

/// What to keep in a connection state about [error].
String describeRadioError(Object error) =>
    ConnectionController._describe(error);

// Connection errors are kept in English in the state and the connection
// log; [connectionErrorText] puts them in the app's language for display.
const _radioDisconnected = 'The radio disconnected.';
const _radioDidNotAnswer = 'The radio did not answer.';
const _closedBeforeSetup = 'The connection closed before setup finished.';
// Usually another app is talking to the same radio over Bluetooth.
const _unexpectedReply = "The radio didn't reply as expected.";
const _notNow = 'Not possible right now.';
const _serialNotAllowed =
    'This account is not allowed to use serial ports. Add it to the dialout '
    'group, then log out and in again.';
const _couldNotConnect = 'Could not connect: ';
const _couldNotOpenUsb = 'The USB radio could not be opened: ';

/// [error] from the connection state, in [l10n]'s language where known.
String connectionErrorText(AppLocalizations l10n, String error) =>
    switch (error) {
      _radioDisconnected => l10n.errRadioDisconnected,
      _notNow => l10n.mradioNotReady,
      _radioDidNotAnswer => l10n.errRadioDidNotAnswer,
      _closedBeforeSetup => l10n.errClosedBeforeSetup,
      _unexpectedReply => l10n.errRadioUnexpectedReply,
      _serialNotAllowed => l10n.linuxSerialNotAllowed('dialout'),
      BluetoothUnavailable.notAllowed => l10n.pdevBtDenied,
      BluetoothUnavailable.off => l10n.trblBtOff,
      BluetoothUnavailable.none => l10n.pdevBtNone,
      BluetoothUnavailable.notReady => l10n.pdevBtNotReady,
      _ when error == UsbProblem.gone.text => l10n.pdevUsbGone,
      _ when error == UsbProblem.other.text => l10n.pdevUsbOther,
      _ when error == UsbProblem.cantOpen.text => l10n.pdevUsbCantOpen,
      _ when error.startsWith(_couldNotOpenUsb) => l10n.pdevUsbCantOpen,
      _ => l10n.pdevCouldNotConnect,
    };

/// What the system said about [error], in its own words, or null when the
/// app's own text says it all. Only for a page that the person asks for it.
String? connectionErrorDetails(String error) {
  for (final start in const [_couldNotConnect, _couldNotOpenUsb]) {
    if (error.startsWith(start)) return error.substring(start.length);
  }
  return null;
}

/// Whether [error] from the connection state says that Bluetooth is off.
bool isBluetoothOff(String? error) => error == BluetoothUnavailable.off;

/// One try at a connection, from opening the link on, with all it opened.
final class RadioAttempt {
  RadioAttempt._(RadioTarget target)
    : address = switch (target) {
        BleTarget(:final deviceId) => 'ble $deviceId',
        UsbTarget(:final id) => 'usb $id',
        TcpTarget(:final host, :final port) => 'tcp $host:$port',
        DemoTarget() => 'demo',
      };

  /// What it connects to, whatever that is called.
  final String address;

  /// Ends of the attempts at the same radio that were made before.
  final _older = <Future<void>>[];

  RadioLink? link;
  RadioSession? session;
  MeshSync? sync;

  bool givenUp = false;
  void Function()? _onGivenUp;
  Future<void>? _closing;
  final _over = Completer<void>();

  /// Done once nothing of it is open any more.
  Future<void> get over => _over.future;

  /// Closes what is open. A link that is still being opened can't be: the
  /// attempt closes it when it comes, with [end].
  Future<void> giveUp() {
    givenUp = true;
    _onGivenUp?.call();
    return link == null ? Future.value() : end();
  }

  Future<void> end() {
    givenUp = true;
    return _closing ??= _close();
  }

  Future<void> _close() async {
    try {
      await sync?.stop();
    } finally {
      try {
        await session?.close();
      } finally {
        try {
          await link?.close();
        } finally {
          _over.complete();
        }
      }
    }
  }
}

/// A switch to the radio called [name] that didn't work out, with the app
/// going back to the one called [back].
typedef SwitchFailure = ({String name, String back, String error});

/// The last switch that failed this run, or null.
final switchFailureProvider = NotifierProvider<SwitchFailures, SwitchFailure?>(
  SwitchFailures.new,
);

class SwitchFailures extends Notifier<SwitchFailure?> {
  @override
  SwitchFailure? build() => null;

  // Two alike are still two.
  @override
  bool updateShouldNotify(SwitchFailure? previous, SwitchFailure? next) => true;

  void report({
    required String name,
    required String back,
    required String error,
  }) => state = (name: name, back: back, error: error);
}

typedef _SavedRadio = ({
  RadioTarget target,
  String radioKey,
  String radioName,
  String? newKey,
  bool autoConnect,
});

/// The radio whose chats are showing: the connected one, or the one being
/// reconnected. Null when there is none.
final radioKeyProvider = Provider<String?>(
  (ref) => switch (ref.watch(connectionProvider)) {
    Connected(:final radio) => radio.key,
    Reconnecting(:final radioKey) => radioKey,
    ViewingSaved(:final radioKey) => radioKey,
    _ => null,
  },
);

/// The name of that radio.
final radioNameProvider = Provider<String?>(
  (ref) => switch (ref.watch(connectionProvider)) {
    Connected(:final radio) => radio.self.name,
    Reconnecting(:final radioName) => radioName,
    ViewingSaved(:final radioName) => radioName,
    _ => null,
  },
);

/// Why the connected radio isn't on its own network, or null when it is or
/// there is none. While it isn't, messages wait and nobody else is asked
/// anything: see [RadioSession.away], which keeps to it.
final awayFromHomeNetworkProvider =
    NotifierProvider<AwayFromHomeNetwork, AwayReason?>(AwayFromHomeNetwork.new);

class AwayFromHomeNetwork extends Notifier<AwayReason?> {
  @override
  AwayReason? build() {
    final session = ref.watch(
      connectionProvider.select((s) => s is Connected ? s.sync.session : null),
    );
    if (session == null) return null;
    final sub = session.awayChanges.listen((away) => state = away);
    ref.onDispose(sub.cancel);
    return session.away;
  }
}

/// Every radio this phone has been connected to, most recent first.
final savedRadiosProvider = StreamProvider<List<Radio>>(
  (ref) => ref.watch(storeProvider).watchRadios(),
);

final contactsProvider = StreamProvider.family<List<Contact>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const [],
    () => ref.watch(storeProvider).watchContacts(radioKey),
  ),
);

/// Channel slots the radio changed since this device last saw them, waiting
/// for the user to choose a side.
final channelMismatchesProvider =
    StreamProvider.family<List<SlotMismatch>, String>(
      (ref, radioKey) => ref
          .watch(storeProvider)
          .watchSettingsWithPrefix(mismatchKey(radioKey))
          .map((m) => decodeMismatches(m['']))
          .distinct(_sameMismatches),
    );

bool _sameMismatches(List<SlotMismatch> a, List<SlotMismatch> b) =>
    encodeMismatches(a) == encodeMismatches(b);

final channelsProvider = StreamProvider.family<List<Channel>, String>(
  (ref, radioKey) => ref.watch(storeProvider).watchChannels(radioKey),
);

final conversationsProvider = StreamProvider.family<List<Message>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const [],
    () => ref.watch(storeProvider).watchConversations(radioKey),
  ),
);

/// How many messages a chat loads at a time, newest first.
const threadPage = 200;

/// The latest [newest] messages of a chat, oldest first. Each size is its
/// own query, dropped once the chat stops showing it.
final threadProvider = StreamProvider.autoDispose
    .family<List<Message>, ({String radioKey, String thread, int newest})>(
      (ref, id) => uncovered(
        ref,
        const [],
        () => ref
            .watch(storeProvider)
            .watchThread(id.radioKey, id.thread, newest: id.newest),
      ),
    );

/// Ids of direct messages still being resent.
final retryingProvider = StreamProvider<Set<int>>((ref) async* {
  final state = ref.watch(connectionProvider);
  if (state is! Connected) {
    yield const {};
    return;
  }
  yield state.sync.retrying;
  yield* state.sync.retryingChanges;
});

/// Ids of direct messages that wait for their turn on the connected radio.
final queuedProvider = StreamProvider<Set<int>>((ref) async* {
  final state = ref.watch(connectionProvider);
  if (state is! Connected) {
    yield const {};
    return;
  }
  yield state.sync.queued;
  yield* state.sync.queuedChanges;
});

/// Channel slots the connected radio didn't answer about, for which what was
/// saved here still counts.
final unreadSlotsProvider = StreamProvider<Set<int>>((ref) async* {
  final state = ref.watch(connectionProvider);
  if (state is! Connected) {
    yield const {};
    return;
  }
  yield state.sync.unreadSlots;
  yield* state.sync.unreadSlotChanges;
});

/// Unread incoming messages per thread.
final unreadCountsProvider = StreamProvider.family<Map<String, int>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const {},
    () => ref.watch(storeProvider).watchUnreadCounts(radioKey),
  ),
);

/// Threads that don't notify or count toward the Chats total.
/// Which messages notify, for each chat where not all of them do.
final chatAlertsProvider =
    StreamProvider.family<Map<String, ChatAlerts>, String>(
      (ref, radioKey) => ref.watch(storeProvider).watchAlerts(radioKey),
    );

/// The conversation on screen right now, if any. New messages there are
/// read as they arrive and don't notify.
final openThreadProvider = NotifierProvider<OpenThread, String?>(
  OpenThread.new,
);

class OpenThread extends Notifier<String?> {
  /// Every chat with a screen, the one in front last. One opened again from
  /// a notification is in here twice until its old screen has closed.
  final _open = <String>[];

  @override
  String? build() => null;

  void open(String thread) {
    _open.add(thread);
    state = thread;
  }

  /// Takes away one screen of [thread]. The chat under it is in front then.
  void close(String thread) {
    _open.remove(thread);
    if (ref.mounted) state = _open.lastOrNull;
  }
}

/// Nodes the radio heard but didn't add.
final discoveredProvider = StreamProvider.family<List<DiscoveredData>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const [],
    () => ref.watch(storeProvider).watchDiscovered(radioKey),
  ),
);

/// Roles from logging in to servers during this connection, by key.
final serverRolesProvider =
    NotifierProvider<ServerRoles, Map<String, ServerRole>>(ServerRoles.new);

class ServerRoles extends Notifier<Map<String, ServerRole>> {
  @override
  Map<String, ServerRole> build() {
    // Logins end with the connection.
    ref.watch(radioKeyProvider);
    return const {};
  }

  void set(String key, ServerRole? role) => state = {
    for (final e in state.entries)
      if (e.key != key) e.key: e.value,
    key: ?role,
  };
}

/// Console text exchanged with a server.
final consoleProvider =
    StreamProvider.family<List<Message>, ({String radioKey, String thread})>(
      (ref, id) => uncovered(
        ref,
        const [],
        () => ref
            .watch(storeProvider)
            .watchThread(id.radioKey, id.thread, console: true),
      ),
    );

final reachabilityProvider =
    StreamProvider.family<
      ContactReachability,
      ({String radioKey, String publicKey})
    >(
      (ref, id) =>
          ref.watch(storeProvider).watchReachability(id.radioKey, id.publicKey),
    );
