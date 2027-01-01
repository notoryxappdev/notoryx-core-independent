/// Several radios connected at once, [maxRadios] at most.
///
/// How it is put together:
///
/// * [connectionProvider] still means one thing, the radio in use. Every
///   page and helper that reads it works as it always has, and with one
///   radio nothing here does anything.
/// * The other radios live in [RadiosController]. Each has its own link,
///   session, sync, waiting messages and reconnect timer. They all store in
///   the one database, where rows are kept apart by the radio's key.
/// * Using another radio trades places: the open link, with everything on
///   it, goes to [ConnectionController], and the one that was in use comes
///   here. Nothing is closed, so a message being sent keeps being sent. What
///   follows the connection sees one radio go and another one come.
/// * The other radios bring in messages, alert, and send what waits for
///   them. A call for help counts whichever radio hears it: those who watch
///   for one also listen to [otherRadiosIncomingProvider].
/// * A radio is known by its key. One that turns out to be here already is
///   turned down before anything is stored or taken off it.
/// * What a radio had kept while no phone was there comes in one go, and
///   never as news: see collected.dart. That is the same for all of them.
/// * [RadiosController.switchRefusal] says when changing the radio in use
///   would break something that is going on, such as an SOS. When the radio
///   in use is out of reach there is nothing to break, and an SOS goes on
///   with the other one.
/// * Under the cover nothing takes the place of the radio in use by itself.
/// * When the radio in use is disconnected by hand, a connected one takes
///   its place, so that an SOS always has a radio to go out on.
/// * The list is saved as one setting. If it can't be read there are no
///   other radios, and the last radio in use connects as before.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'collected.dart';
import 'connection.dart';
import 'coverage_capture.dart';
import 'cover_mode.dart';
import 'fleet_bulk.dart';
import 'heard_twice.dart';
import 'mesh_alerts.dart' show updatingFirmwareProvider;
import 'message_filters.dart';
import 'node_choices.dart';
import 'network_scan.dart' show networkScanProvider;
import 'notifications.dart';
import 'outbox.dart';
import 'quiet_call.dart';
import 'radio_connector.dart';
import 'remote_busy.dart';
import 'safety.dart';
import 'safety_radios.dart';
import 'try_counts.dart';
import 'wardrive.dart';

/// How many radios can be connected at once, with the one in use.
const maxRadios = 3;

/// Setting that holds the radios beside the one in use, as a JSON list.
const otherRadiosSetting = 'mradio_list';

/// Waits between tries to get another radio back. They grow longer than for
/// the radio in use, to save the battery. The last one repeats.
final otherRadioDelaysProvider = Provider<List<Duration>>(
  (ref) => const [
    Duration(seconds: 3),
    Duration(seconds: 10),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ],
);

/// How long after the one before it each further radio starts to connect
/// when the app opens.
final radioStaggerProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 3),
);

/// How long nothing is in use before a connected radio takes the place. Long
/// enough for the person to connect to another one, or to read why that
/// didn't work. While they are choosing, on the page to connect, it is
/// longer still.
final takeOverDelaysProvider =
    Provider<({Duration usual, Duration failed, Duration choosing})>(
      (ref) => const (
        usual: Duration(seconds: 1),
        failed: Duration(seconds: 8),
        choosing: Duration(minutes: 1),
      ),
    );

/// Whether the page to connect to a radio is open.
final choosingRadioProvider = NotifierProvider<ChoosingRadio, bool>(
  ChoosingRadio.new,
);

class ChoosingRadio extends Notifier<bool> {
  @override
  bool build() => false;

  void show(bool open) {
    if (ref.mounted) state = open;
  }
}

/// How long before an "I'm safe" that a radio didn't take is tried again.
final allClearAgainProvider = Provider<Duration>(
  (ref) => const Duration(minutes: 1),
);

/// Why something with the radios can't be done now.
enum RadioRefusal {
  /// There are [maxRadios] already.
  full,

  /// That radio is in the list.
  already,

  /// One radio is on USB, and only one can be.
  usb,
  sos,
  scan,
  wardrive,
  firmware,

  /// A repeater is being asked something or changed.
  busy,

  /// It is still being connected for the first time.
  notReady,
}

/// One of the radios beside the one in use, as pages show it.
final class OtherRadio {
  const OtherRadio({
    required this.id,
    required this.target,
    required this.state,
    this.radioKey,
    this.radioName,
    this.away = false,
  });

  /// Stays the same while the app runs.
  final int id;
  final RadioTarget target;

  /// [Disconnected] means it was paused, or never connected yet.
  final RadioConnectionState state;

  /// Null until it has connected once.
  final String? radioKey;
  final String? radioName;

  /// Whether a network scan left it off its own network.
  final bool away;

  bool get connected => state is Connected;

  /// Whether it is connected or being got back.
  bool get live => state is Connected || state is Reconnecting;

  /// Its sync while it's connected.
  MeshSync? get sync => switch (state) {
    Connected(:final sync) => sync,
    _ => null,
  };
}

/// The radios beside the one in use. [RadiosController] fills it in, so that
/// looking at it starts nothing.
final otherRadiosProvider = NotifierProvider<OtherRadioList, List<OtherRadio>>(
  OtherRadioList.new,
);

class OtherRadioList extends Notifier<List<OtherRadio>> {
  @override
  List<OtherRadio> build() => const [];

  void show(List<OtherRadio> radios) => state = List.unmodifiable(radios);
}

/// How many times another radio was put in use while the app ran. What was
/// opened for one radio can tell by it that another is in use now.
final radioSwitchesProvider = NotifierProvider<RadioSwitches, int>(
  RadioSwitches.new,
);

class RadioSwitches extends Notifier<int> {
  @override
  int build() => 0;

  void count() => state++;
}

final _otherIncomingProvider = Provider<StreamController<Message>>((ref) {
  final controller = StreamController<Message>.broadcast();
  ref.onDispose(controller.close);
  return controller;
});

/// What the radios beside the one in use receive, as it is stored.
final otherRadiosIncomingProvider = Provider<Stream<Message>>(
  (ref) => ref.watch(_otherIncomingProvider).stream,
);

/// Every name this person's radios go by, with [inUse] for the one in use.
final ownRadioNamesProvider = Provider.family<Set<String>, String>(
  (ref, inUse) => {
    inUse,
    ?ref.watch(radioNameProvider),
    for (final r in ref.watch(otherRadiosProvider)) ?r.radioName,
  },
);

/// What to call each radio, by its key, when there are two or more. Empty
/// with one, where nothing needs saying which.
final radioTitlesProvider = Provider<Map<String, String>>((ref) {
  final others = ref.watch(otherRadiosProvider);
  if (others.isEmpty) return const {};
  final names = {
    if (ref.watch(radioKeyProvider) case final key? when key.isNotEmpty)
      key: ref.watch(radioNameProvider) ?? '',
    for (final r in others) ?r.radioKey: r.radioName ?? r.target.label,
  };
  if (names.length < 2) return const {};
  final all = names.values.toList();
  return {
    for (final MapEntry(:key, value: name) in names.entries)
      key: all.where((n) => n == name).length > 1
          ? '$name (${key.length < 4 ? key : key.substring(0, 4)})'
          : name,
  };
});

/// Unread messages of one radio, outside its quieter chats.
final radioUnreadProvider = Provider.family<int, String>((ref, radioKey) {
  final unread = ref.watch(unreadCountsProvider(radioKey)).value ?? const {};
  final quieter = ref.watch(chatAlertsProvider(radioKey)).value ?? const {};
  return unread.entries
      .where((e) => !quieter.containsKey(e.key))
      .fold(0, (sum, e) => sum + e.value);
});

/// [radioUnreadProvider] of all the radios together.
final allUnreadProvider = Provider<int>(
  (ref) => {
    ?ref.watch(radioKeyProvider),
    for (final r in ref.watch(otherRadiosProvider)) ?r.radioKey,
  }.fold(0, (sum, key) => sum + ref.watch(radioUnreadProvider(key))),
);

/// Whether [a] and [b] lead to the same device.
bool sameTarget(RadioTarget a, RadioTarget b) => switch ((a, b)) {
  (BleTarget(deviceId: final x), BleTarget(deviceId: final y)) => x == y,
  (final UsbTarget x, final UsbTarget y) =>
    findUsb(
          [(id: x.id, identity: x.identity)],
          (id: y.id, identity: y.identity),
        ) !=
        null,
  (final TcpTarget x, final TcpTarget y) =>
    x.port == y.port && x.host.toLowerCase() == y.host.toLowerCase(),
  _ => false,
};

const _sameRadio = 'This radio is in the list already.';

/// [error] of another radio's state, in [l10n]'s language where known.
String otherRadioErrorText(AppLocalizations l10n, String error) =>
    error == _sameRadio ? l10n.mradioAlready : connectionErrorText(l10n, error);

/// A radio in the saved list.
typedef SavedOther = ({
  RadioTarget target,
  String radioKey,
  String radioName,
  String? newKey,
  bool autoConnect,
});

/// The saved list, each radio once. Anything unreadable counts as empty.
List<SavedOther> decodeOtherRadios(String? raw) {
  if (raw == null) return const [];
  try {
    final radios = <SavedOther>[];
    for (final entry in jsonDecode(raw) as List<Object?>) {
      final json = (entry! as Map).cast<String, Object?>();
      final target = RadioTarget.fromJson(
        (json['target']! as Map).cast<String, Object?>(),
      );
      final key = json['radioKey']! as String;
      if (target == null || key.isEmpty) continue;
      if (radios.any((r) => r.radioKey == key)) continue;
      radios.add((
        target: target,
        radioKey: key,
        radioName: json['radioName']! as String,
        newKey: json['newKey'] as String?,
        autoConnect: json['autoConnect'] == true,
      ));
    }
    return radios;
  } on Object {
    return const [];
  }
}

String encodeOtherRadios(List<SavedOther> radios) => jsonEncode([
  for (final r in radios)
    {
      'target': r.target.toJson(),
      'radioKey': r.radioKey,
      'radioName': r.radioName,
      'newKey': ?r.newKey,
      'autoConnect': r.autoConnect,
    },
]);

/// Starts when it is first read, and looks after the other radios from then
/// on. See the top of this file.
final radiosProvider = Provider<RadiosController>((ref) {
  final radios = RadiosController(ref);
  ref.onDispose(radios.close);
  return radios;
});

/// Thrown on the way to connecting when the result isn't wanted any more.
final class _NotWanted implements Exception {
  const _NotWanted();
}

/// Thrown when a radio turns out to be one that is here already.
final class _SameRadio implements Exception {
  const _SameRadio();
}

/// One radio beside the one in use, with everything that is its own.
final class _Place {
  _Place(this.id, this.target, {this.key, this.name, required this.state});

  final int id;
  RadioTarget target;
  String? key;
  String? name;

  /// See [HeldRadio.newKey].
  String? newKey;
  RadioConnectionState state;

  /// Whether it connects by itself.
  bool auto = true;

  /// The connection it has or is being given.
  RadioAttempt? attempt;
  RadioLink? get link => attempt?.link;
  RadioSession? get session => attempt?.session;
  MeshSync? get sync => attempt?.sync;

  Timer? retry;

  /// Waits to say an "I'm safe" that it couldn't yet.
  Timer? allClear;
  StreamSubscription<Message>? incoming;
  StreamSubscription<AwayReason?>? awayChanges;
  void Function()? stopOutbox;

  /// Bumped when a connection being made is no longer wanted.
  int generation = 0;

  SavedOther? get saved => switch ((key, name)) {
    (final key?, final name?) => (
      target: target,
      radioKey: key,
      radioName: name,
      newKey: newKey,
      autoConnect: auto,
    ),
    _ => null,
  };
}

/// Connects the radios beside the one in use, keeps them connected, and puts
/// another one in use.
class RadiosController implements OtherRadios {
  RadiosController(this._ref) {
    _connection.others = this;
    _ref.listen(connectionProvider, (_, next) => _onInUse(next));
    _onInUse(_ref.read(connectionProvider));
    // Under the cover nothing new goes out.
    _ref.listen(coverModeProvider, (_, covered) {
      _places.forEach(_updateOutbox);
      if (covered) {
        // Nor does what a bot had put in line while it was in use.
        for (final p in _places) {
          if (p.state case Connected(:final sync)) {
            unawaited(sync.dropAutomatic());
          }
        }
      }
      if (!covered && _nothingInUse) _takeOverSoon();
    });
    _ref.listen(choosingRadioProvider, (_, choosing) {
      if (!choosing && _nothingInUse) _takeOverSoon();
    });
    loaded = _load();
  }

  final Ref _ref;
  final _places = <_Place>[];
  int _nextId = 1;
  bool _closed = false;
  bool _switching = false;

  /// Ends when the saved list has been read.
  late final Future<void> loaded;

  /// The radio last in use this run.
  SavedOther? _lastInUse;
  Timer? _takeOver;

  Future<void> _saving = Future.value();

  ConnectionController get _connection =>
      _ref.read(connectionProvider.notifier);
  MeshStore get _store => _ref.read(storeProvider);
  void _log(String what) {
    if (!_closed) _ref.read(connectionLogProvider).add('other radios: $what');
  }

  void close() {
    _closed = true;
    _takeOver?.cancel();
    for (final p in _places) {
      p.generation++;
      unawaited(_teardown(p));
    }
    _places.clear();
  }

  // The list

  /// Reads the list again after a backup was restored over it. Nothing in
  /// it connects by itself until the app is opened again, as for the last
  /// radio in use.
  Future<void> readAgain() async {
    for (final p in _places) {
      p.generation++;
      unawaited(_teardown(p));
    }
    _places.clear();
    _lastInUse = null;
    _publish();
    await _load(connect: false);
  }

  Future<void> _load({bool connect = true}) async {
    final List<SavedOther> saved;
    final String? last;
    try {
      final raw = await _store.setting(otherRadiosSetting);
      if (raw == null || _closed) return;
      saved = decodeOtherRadios(raw);
      if (saved.isEmpty) _log('no other radios in the saved list');
      last = _keyOf(
        await _store.setting(ConnectionController.lastRadioSetting),
      );
    } on Object catch (e) {
      _log('could not read the list: $e');
      return;
    }
    if (_closed) return;
    for (final r in saved) {
      if (_places.length >= maxRadios - 1) break;
      if (r.radioKey == last || _isHere(r.radioKey)) continue;
      if (r.target is UsbTarget && _usbTaken) continue;
      final p =
          _Place(
              _nextId++,
              r.target,
              key: r.radioKey,
              name: r.radioName,
              state: const Disconnected(),
            )
            ..newKey = r.newKey
            ..auto = r.autoConnect;
      _places.add(p);
      if (!r.autoConnect || !connect) continue;
      _schedule(
        p,
        attempt: 0,
        wait: _ref.read(radioStaggerProvider) * _places.length,
      );
    }
    _publish();
  }

  static String? _keyOf(String? lastRadio) {
    if (lastRadio == null) return null;
    try {
      return (jsonDecode(lastRadio) as Map)['radioKey'] as String?;
    } on Object {
      return null;
    }
  }

  bool _isHere(String key) =>
      _inUse(_ref.read(connectionProvider))?.radioKey == key ||
      _places.any((p) => p.key == key);

  bool get _usbTaken =>
      _targetInUse(_ref.read(connectionProvider)) is UsbTarget ||
      _places.any((p) => p.target is UsbTarget);

  static RadioTarget? _targetInUse(RadioConnectionState state) =>
      switch (state) {
        Connecting(:final target) ||
        Connected(:final target) ||
        Reconnecting(:final target) => target,
        _ => null,
      };

  SavedOther? _inUse(RadioConnectionState state) => switch (state) {
    Connected(:final radio, :final target) => (
      target: target,
      radioKey: radio.key,
      radioName: radio.self.name,
      newKey: _connection.newKey,
      autoConnect: true,
    ),
    Reconnecting(:final target, :final radioKey, :final radioName) => (
      target: target,
      radioKey: radioKey,
      radioName: radioName,
      newKey: _connection.newKey,
      autoConnect: true,
    ),
    _ => null,
  };

  void _publish() {
    if (_closed) return;
    _ref.read(otherRadiosProvider.notifier).show([
      for (final p in _places)
        OtherRadio(
          id: p.id,
          target: p.target,
          state: p.state,
          radioKey: p.key,
          radioName: p.name,
          away: p.session?.away != null,
        ),
    ]);
  }

  /// Saves the list, after what is being saved already. While places are
  /// being traded, [alsoInUse] keeps the radio in use in it too, so that no
  /// radio is lost if the app stops halfway.
  Future<void> _save({SavedOther? alsoInUse}) {
    final list = [?alsoInUse, for (final p in _places) ?p.saved];
    return _saving = _saving.then((_) async {
      if (_closed) return;
      try {
        await (list.isEmpty
            ? _store.removeSetting(otherRadiosSetting)
            : _store.saveSetting(otherRadiosSetting, encodeOtherRadios(list)));
      } on Object catch (e) {
        _log('could not save the list: $e');
      }
    });
  }

  _Place? _place(int id) => _places.where((p) => p.id == id).firstOrNull;

  /// Adds the radio at [target] beside the one in use, or puts it in use
  /// when there is none. Says why when it can't. Whether it connects shows
  /// in the list; it is saved once it has.
  RadioRefusal? add(RadioTarget target) {
    if (_ref.read(updatingFirmwareProvider)) return RadioRefusal.firmware;
    final state = _ref.read(connectionProvider);
    final inUse = _targetInUse(state);
    if (holds(target) || (inUse != null && sameTarget(inUse, target))) {
      return RadioRefusal.already;
    }
    if (target is UsbTarget && _usbTaken) return RadioRefusal.usb;
    if (_places.length >= maxRadios - 1 && inUse != null) {
      return RadioRefusal.full;
    }
    if (inUse == null) {
      unawaited(_connection.connect(target));
      return null;
    }
    final p = _Place(_nextId++, target, state: Connecting(target));
    _places.add(p);
    _publish();
    unawaited(_connect(p));
    return null;
  }

  /// Stops trying the radio [id] and disconnects it, until [resume].
  Future<void> pause(int id) async {
    final p = _place(id);
    if (p == null) return;
    _log('paused ${p.name ?? p.target.label}');
    p.generation++;
    p.auto = false;
    p.state = const Disconnected();
    final closing = _teardown(p);
    _publish();
    await _save();
    await closing;
  }

  /// Connects the radio [id] now, without waiting for its turn.
  void resume(int id) {
    final p = _place(id);
    if (p == null || p.state is Connected || p.state is Connecting) return;
    p.generation++;
    p.auto = true;
    final half = _teardown(p);
    p.state = _trying(p, 0);
    _publish();
    unawaited(_save());
    unawaited(half.whenComplete(() => _connect(p)));
  }

  /// Takes the radio [id] off the list. Its messages stay on this phone.
  Future<void> remove(int id) async {
    final p = _place(id);
    if (p == null) return;
    _log('removed ${p.name ?? p.target.label}');
    p.generation++;
    _places.remove(p);
    final closing = _teardown(p);
    _publish();
    await _save();
    await closing;
  }

  /// Takes the radio in use off the list, after putting another one in use.
  Future<RadioRefusal?> removeInUse() async {
    final key = _inUse(_ref.read(connectionProvider))?.radioKey;
    final next =
        _places.where((p) => p.state is Connected).firstOrNull ??
        _places.where((p) => p.key != null).firstOrNull;
    if (key == null || next == null) return RadioRefusal.notReady;
    final refused = await use(next.id);
    if (refused != null) return refused;
    if (_places.where((p) => p.key == key).firstOrNull case final old?) {
      await remove(old.id);
    }
    return null;
  }

  // Connecting

  RadioConnectionState _trying(_Place p, int attempt, {String? error}) =>
      switch (p.saved) {
        final s? => Reconnecting(
          target: p.target,
          radioKey: s.radioKey,
          radioName: s.radioName,
          attempt: attempt,
          error: error,
        ),
        null => Connecting(p.target),
      };

  void _schedule(
    _Place p, {
    required int attempt,
    Duration? wait,
    String? error,
  }) {
    final delays = _ref.read(otherRadioDelaysProvider);
    p.state = _trying(p, attempt, error: error);
    p.retry?.cancel();
    p.retry = Timer(
      wait ?? delays[attempt.clamp(0, delays.length - 1)],
      () => unawaited(_connect(p)),
    );
  }

  bool _wanted(_Place p, int generation) =>
      !_closed && p.generation == generation && _places.contains(p);

  Future<void> _connect(_Place p) async {
    if (_closed || !_places.contains(p)) return;
    p.retry?.cancel();
    final generation = ++p.generation;
    try {
      await _open(p, generation);
    } on Object catch (e) {
      if (!_wanted(p, generation)) return;
      _log('${p.name ?? p.target.label}: $e');
      await _teardown(p);
      if (!_wanted(p, generation)) return;
      if (e is _SameRadio) {
        // Not tried again: it is connected as the one it is already.
        p.auto = false;
        p.state = const Disconnected(error: _sameRadio);
      } else if (p.key == null) {
        // The first time, the person decides whether to try again.
        p.state = Disconnected(error: describeRadioError(e));
      } else {
        _schedule(
          p,
          attempt: switch (p.state) {
            Reconnecting(:final attempt) => attempt + 1,
            _ => 0,
          },
          error: describeRadioError(e),
        );
      }
      _publish();
    }
  }

  Future<void> _open(_Place p, int generation) async {
    final attempts = _ref.read(radioAttemptsProvider);
    final own = p.attempt = attempts.begin(p.target);
    bool wanted() => !own.givenUp && _wanted(p, generation);
    Future<RadioLink>? late;
    try {
      final link = await attempts.open(
        own,
        () {
          final opened = _ref.read(radioConnectorProvider).open(p.target);
          return opened.timeout(
            const Duration(minutes: 1),
            onTimeout: () {
              late = opened;
              throw const LinkClosedException('no answer within a minute');
            },
          );
        },
        first: false,
        wanted: wanted,
      );
      if (link == null) return await own.end();
      own.link = link;
      if (!wanted()) return await own.end();
      await _start(p, own, generation);
    } on Object {
      if (p.attempt == own) p.attempt = null;
      if (late case final late?) {
        // It may still open. Until then the radio counts as taken.
        unawaited(
          late
              .then<void>((link) => own.link = link)
              .catchError((_) {})
              .whenComplete(own.end),
        );
      } else {
        try {
          await own.end();
        } on Object catch (e) {
          _log('closing after a failed try: $e');
        }
      }
      rethrow;
    }
  }

  Future<void> _start(_Place p, RadioAttempt own, int generation) async {
    bool wanted() => !own.givenUp && _wanted(p, generation);
    final link = own.link!;
    unawaited(link.done.then((_) => _onDropped(p, link)));
    // Messages stay on the radio until it's known to be one for this list.
    final session = own.session = RadioSession(link, autoSyncMessages: false);
    final sync = own.sync = MeshSync(
      session,
      _store,
      judge: _ref.read(messageFiltersProvider).judge,
      readRetry: () => readTries(_store),
      isOwnPing: _ref.read(heardTwiceProvider).isPing,
      otherRoute: (contact) =>
          nextBestRoute(_ref.read(databaseProvider), contact),
    );
    final radio = await sync.start(
      accept: (key) async {
        if (!wanted()) throw const _NotWanted();
        final elsewhere =
            _inUse(_ref.read(connectionProvider))?.radioKey == key ||
            _places.any((o) => o != p && o.key == key);
        if (elsewhere) throw const _SameRadio();
        if (p.key case final known?
            when isOtherUsbRadio(p.target, {known, p.newKey}, key)) {
          throw const UsbUnavailable(UsbProblem.other);
        }
        session.autoSyncMessages = true;
      },
    );
    final keep = await targetToKeep(
      _ref.read(radioConnectorProvider),
      p.target,
    );
    if (!wanted()) return own.end();
    p.target = keep;
    p.key = radio.key;
    p.newKey = null;
    p.name = radio.self.name;
    p.state = Connected(radio: radio, sync: sync, target: p.target);
    _log('connected to ${p.name}');
    _attach(p);
    _publish();
    _ref.read(collectedProvider).add(sync);
    unawaited(_readOwn(sync));
    if (_nothingInUse) _takeOverSoon();
    await _save();
  }

  /// Marks a chat read whose only news is what this person's other radios
  /// sent while [sync]'s was away.
  Future<void> _readOwn(MeshSync sync) async {
    try {
      final own = <String, int>{};
      final twice = _ref.read(heardTwiceProvider);
      for (final m in sync.collected.messages) {
        if (!await twice.isOwn(m)) continue;
        own.update(m.thread, (n) => n + 1, ifAbsent: () => 1);
      }
      final radioKey = sync.radio?.key;
      if (own.isEmpty || radioKey == null || _closed) return;
      final unread = await _store.watchUnreadCounts(radioKey).first;
      for (final MapEntry(key: thread, value: count) in own.entries) {
        if (unread[thread] == count) await _store.markRead(radioKey, thread);
      }
    } on Object catch (e) {
      _log('own posts: $e');
    }
  }

  void _listen(_Place p, MeshSync sync) =>
      p.incoming ??= sync.incoming.listen((m) => _heard(sync, m));

  /// Follows what a connected radio brings in, and sends what waits for it.
  void _attach(_Place p) {
    if ((p.sync, p.session) case (final sync?, final session?)) {
      _listen(p, sync);
      p.awayChanges ??= session.awayChanges.listen((_) {
        _updateOutbox(p);
        _publish();
      });
      _updateOutbox(p);
      if (p.allClear == null) unawaited(_sayAllClear(p, sync));
    }
  }

  /// Has [p] say the "I'm safe" that waits for it, and looks again later
  /// while it can't.
  Future<void> _sayAllClear(_Place p, MeshSync sync) async {
    p.allClear?.cancel();
    p.allClear = null;
    try {
      final waits = await _ref
          .read(safetyProvider.notifier)
          .sayWaitingAllClear(sync);
      if (!waits || _closed || p.sync != sync || !_places.contains(p)) return;
      p.allClear?.cancel();
      p.allClear = Timer(
        _ref.read(allClearAgainProvider),
        () => unawaited(_sayAllClear(p, sync)),
      );
    } on Object catch (e) {
      _log('all clear: $e');
    }
  }

  void _updateOutbox(_Place p) {
    final sync = p.sync, key = p.key;
    final may =
        p.state is Connected &&
        sync != null &&
        key != null &&
        sync.session.away == null &&
        !_ref.read(coverModeProvider);
    if (!may) {
      p.stopOutbox?.call();
      p.stopOutbox = null;
    } else {
      p.stopOutbox ??= startOutbox(_ref, sync, key);
    }
  }

  void _heard(MeshSync sync, Message message) {
    if (_closed) return;
    _ref.read(_otherIncomingProvider).add(message);
    unawaited(_tell(sync, message));
  }

  Future<void> _tell(MeshSync sync, Message message) async {
    try {
      await _ref.read(otherRadioAlertsProvider)(
        message,
        myName: sync.radio?.self.name ?? '',
      );
      if (_closed) return;
      // Your own post, heard by your other radio, isn't unread. It only
      // counts as read when nothing before it waits to be.
      if (!await _ref.read(heardTwiceProvider).isOwn(message)) return;
      final unread = await _store.watchUnreadCounts(message.radioKey).first;
      if (unread[message.thread] == 1) {
        await _store.markRead(message.radioKey, message.thread);
      }
    } on Object catch (e) {
      _log('message: $e');
    }
  }

  Future<void> _onDropped(_Place p, RadioLink link) async {
    // Handed over, closed, or replaced by a newer one.
    if (_closed || p.link != link || p.state is! Connected) return;
    _log('${p.name} disconnected');
    final generation = ++p.generation;
    p.state = _trying(p, 0);
    _publish();
    try {
      await _teardown(p);
    } on Object catch (e) {
      _log('closing the old link failed: $e');
    }
    if (!_wanted(p, generation)) return;
    _schedule(p, attempt: 0);
    _publish();
  }

  Future<void> _teardown(_Place p) async {
    p.retry?.cancel();
    p.allClear?.cancel();
    p.allClear = null;
    p.stopOutbox?.call();
    p.stopOutbox = null;
    final attempt = p.attempt;
    p.attempt = null;
    final incoming = p.incoming, away = p.awayChanges;
    p.incoming = null;
    p.awayChanges = null;
    unawaited(away?.cancel());
    await attempt?.giveUp();
    await incoming?.cancel();
  }

  // Putting another one in use

  /// Why the radio in use can't change now, or null when it can. With
  /// [takeOver] none is in use, so there is nothing of it to break.
  RadioRefusal? switchRefusal({bool takeOver = false}) {
    if (_ref.read(updatingFirmwareProvider)) return RadioRefusal.firmware;
    final state = _ref.read(connectionProvider);
    if (_ref.read(networkScanProvider).running ||
        (state is Connected && state.sync.session.away != null)) {
      return RadioRefusal.scan;
    }
    // Also a drive that isn't kept, which its own state doesn't tell.
    final driving = _ref.read(wardriveProvider) != null;
    if (driving ||
        _ref.read(wardriveProvider.notifier).going ||
        _ref.read(coverageCaptureProvider) != null) {
      return RadioRefusal.wardrive;
    }
    if (takeOver) return null;
    // With the radio in use out of reach, another one is what an SOS needs.
    if (state is Connected) {
      if (_ref.read(shownSafetyProvider).sosActive) {
        return RadioRefusal.sos;
      }
      if (_ref.read(callingForHelpProvider).underWay) {
        return RadioRefusal.notReady;
      }
    }
    if (_ref.read(remoteBusyProvider) ||
        (_ref.exists(fleetBulkProvider) && _ref.read(fleetBulkProvider).busy)) {
      return RadioRefusal.busy;
    }
    return state is Connecting ? RadioRefusal.notReady : null;
  }

  /// Puts the radio [id] in use. The one that was goes on beside it. Says
  /// why when it can't.
  Future<RadioRefusal?> use(int id) async {
    final p = _place(id);
    return p == null ? RadioRefusal.notReady : _switchTo(p);
  }

  /// Whether the radio with [radioKey] is one of those beside the one in use.
  Future<bool> knows(String radioKey) async {
    await loaded;
    return _places.any((p) => p.key == radioKey);
  }

  /// [use] for the radio with [radioKey], which may be in use already.
  Future<RadioRefusal?> useKey(String radioKey) async {
    await loaded;
    if (_closed) return RadioRefusal.notReady;
    if (_inUse(_ref.read(connectionProvider))?.radioKey == radioKey) {
      return null;
    }
    final p = _places.where((p) => p.key == radioKey).firstOrNull;
    return p == null ? RadioRefusal.notReady : _switchTo(p);
  }

  Future<RadioRefusal?> _switchTo(_Place p, {bool takeOver = false}) async {
    RadioRefusal? no() =>
        _closed ||
            !_places.contains(p) ||
            p.key == null ||
            // The person has asked for another one meanwhile.
            takeOver && !_nothingInUse
        ? RadioRefusal.notReady
        : switchRefusal(takeOver: takeOver);
    if (_switching) return RadioRefusal.notReady;
    if (no() case final refused?) return refused;
    _switching = true;
    StreamSubscription<Message>? early;
    try {
      final from = _inUse(_ref.read(connectionProvider));
      await _save(alsoInUse: from);
      final safety = await _ref.read(safetyProvider.future);
      final moved = await safetyTargetFor(
        _store,
        target: safety.list.main,
        from: from?.radioKey ?? _lastInUse?.radioKey,
        to: p.key!,
        people: safety.sosActive ? safety.tripContacts : const [],
      );
      if (_closed) return RadioRefusal.notReady;
      // Heard twice for a moment rather than not at all.
      final before = _ref.read(connectionProvider);
      final beforeSync = before is Connected ? before.sync : null;
      if (beforeSync != null) {
        early = beforeSync.incoming.listen((m) => _heard(beforeSync, m));
      }
      await _turn();
      final changed =
          _ref.read(safetyProvider).value?.list.main != safety.list.main ||
          _inUse(_ref.read(connectionProvider))?.radioKey != from?.radioKey;
      if (changed ? RadioRefusal.notReady : no() case final refused?) {
        await early?.cancel();
        return refused;
      }
      final now = _ref.read(connectionProvider);
      if (now is! Connected || now.sync != beforeSync) {
        await early?.cancel();
        early = null;
      }

      p.generation++;
      p.retry?.cancel();
      p.stopOutbox?.call();
      p.stopOutbox = null;
      final connected = p.state is Connected;
      if (!connected) unawaited(_teardown(p));
      final hand = HeldRadio(
        target: p.target,
        radioKey: p.key!,
        radioName: p.name!,
        newKey: p.newKey,
        attempt: p.attempt,
      );
      final hearing = p.incoming;
      unawaited(p.awayChanges?.cancel());
      p.allClear?.cancel();
      p
        ..attempt = null
        ..incoming = null
        ..awayChanges = null;
      final at = _places.indexOf(p);
      _places.removeAt(at);
      _ref.read(radioSwitchesProvider.notifier).count();
      applySafetyTarget(_ref, moved, to: hand.radioKey);
      final given = _connection.trade(hand);
      if (given != null) {
        _places.insert(at, _placeFor(given, early));
        early = null;
      } else {
        await early?.cancel();
      }
      _publish();
      // The followers of the radio in use move over now, not at the next
      // frame, so nothing that comes in between is missed.
      if (_ref.exists(outboxSenderProvider)) _ref.read(outboxSenderProvider);
      for (final other in _places) {
        if (other.state is Connected) _attach(other);
      }
      await _turn();
      await hearing?.cancel();
      if (_closed) return null;
      try {
        // Both or neither, or the app could open with the chat of the one
        // radio and the other one in use.
        await _ref.read(databaseProvider).transaction(() async {
          await keepSafetyTarget(_ref, moved);
          await _connection.rememberInUse();
        });
      } on Object catch (e) {
        _log('could not save the radio in use: $e');
      }
      await _save();
      if (!_closed) {
        unawaited(_ref.read(safetyProvider.notifier).goOnWithSos());
      }
      return null;
    } finally {
      _switching = false;
    }
  }

  /// Lets everything already on its way be delivered.
  static Future<void> _turn() async {
    for (var i = 0; i < 3; i++) {
      await Future<void>.microtask(() {});
    }
  }

  _Place _placeFor(HeldRadio given, StreamSubscription<Message>? incoming) {
    final p = _Place(
      _nextId++,
      given.target,
      key: given.radioKey,
      name: given.radioName,
      state: const Disconnected(),
    )..newKey = given.newKey;
    final sync = given.attempt?.sync, radio = sync?.radio;
    if (given.attempt?.link case final link?
        when sync != null && radio != null) {
      p
        ..attempt = given.attempt
        ..incoming = incoming
        ..state = Connected(radio: radio, sync: sync, target: given.target);
      unawaited(link.done.then((_) => _onDropped(p, link)));
    } else {
      unawaited(incoming?.cancel());
      _schedule(p, attempt: 0);
    }
    return p;
  }

  bool get _nothingInUse => switch (_ref.read(connectionProvider)) {
    Disconnected() || ViewingSaved() => true,
    _ => false,
  };

  void _onInUse(RadioConnectionState state) {
    if (_inUse(state) case final inUse?) {
      _lastInUse = inUse;
      _takeOver?.cancel();
    } else if (state is Disconnected) {
      _takeOverSoon(failed: state.error != null);
    } else if (state is Connecting) {
      _takeOver?.cancel();
    }
  }

  void _takeOverSoon({bool failed = false}) {
    if (!_places.any((p) => p.state is Connected)) return;
    final waits = _ref.read(takeOverDelaysProvider);
    final choosing =
        _ref.read(choosingRadioProvider) &&
        !(_ref.read(safetyProvider).value?.sosActive ?? false);
    _takeOver?.cancel();
    _takeOver = Timer(
      choosing
          ? waits.choosing
          : failed
          ? waits.failed
          : waits.usual,
      _takeTheirPlace,
    );
  }

  /// Puts a connected radio in use when none is.
  Future<void> _takeTheirPlace() async {
    if (_closed || !_nothingInUse) return;
    // Nobody but the person may show there is another radio. It is looked
    // at again when the cover comes off.
    if (_ref.read(coverModeProvider)) return;
    final next = _places.where((p) => p.state is Connected).firstOrNull;
    if (next == null) return;
    final old = _lastInUse;
    // One the person took off this phone's list doesn't come back.
    final keep =
        old != null &&
        _keyOf(await _store.setting(ConnectionController.lastRadioSetting)) ==
            old.radioKey;
    if (_closed || !_nothingInUse) return;
    if (await _switchTo(next, takeOver: true) != null) {
      // Something still needs the radio that was. Look again.
      if (_closed) return;
      _takeOver = Timer(const Duration(seconds: 5), _takeTheirPlace);
      return;
    }
    if (!keep || _closed || _isHere(old.radioKey)) return;
    if (_places.length >= maxRadios - 1) return;
    // It was disconnected by hand, so it stays that way until asked for.
    _places.add(
      _Place(
          _nextId++,
          old.target,
          key: old.radioKey,
          name: old.radioName,
          state: const Disconnected(),
        )
        ..newKey = old.newKey
        ..auto = false,
    );
    _publish();
    await _save();
  }

  // What the connection asks

  @override
  bool holds(RadioTarget target) =>
      _places.any((p) => sameTarget(p.target, target));

  @override
  Future<bool> bringForward(RadioTarget target) async {
    final p = _places.where((p) => sameTarget(p.target, target)).firstOrNull;
    if (p == null) return false;
    // One that never connected is simply connected to, by its owner.
    if (p.key == null) {
      await remove(p.id);
      return false;
    }
    return await _switchTo(p, takeOver: _nothingInUse) == null;
  }

  @override
  Future<void> letGoOf(String radioKey) async {
    final p = _places.where((p) => p.key == radioKey).firstOrNull;
    if (p != null) await remove(p.id);
  }
}
