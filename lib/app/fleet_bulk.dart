/// One setting changed on many repeaters: read what each has now, show
/// what would change, then send it to them one at a time.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fleet.dart';
import 'fleet_poll.dart';
import 'fleet_radio.dart';

/// The kind of value a setting takes.
enum _Kind { whole, decimal, toggle }

/// The settings that can be changed on many repeaters at once.
enum FleetSetting {
  /// Minutes between adverts to neighbours: 0 for off, or 60 to 240.
  advertInterval('advert.interval', _Kind.whole),

  /// Hours between flooded adverts: 0 for off, or 3 to 168.
  floodAdvertInterval('flood.advert.interval', _Kind.whole),

  /// The most hops a flooded packet may have and still be passed on.
  floodMax('flood.max', _Kind.whole),
  txDelay('txdelay', _Kind.decimal),
  directTxDelay('direct.txdelay', _Kind.decimal),
  rxDelay('rxdelay', _Kind.decimal),

  /// Airtime factor: how long to stay quiet after sending.
  airtimeFactor('af', _Kind.decimal),
  repeat('repeat', _Kind.toggle),
  allowReadOnly('allow.read.only', _Kind.toggle);

  const FleetSetting(this.wire, this._kind);

  /// Its name on the repeater's command line.
  final String wire;
  final _Kind _kind;

  /// Whether the value is on or off.
  bool get isToggle => _kind == _Kind.toggle;

  /// Whether the value may have a decimal point.
  bool get isDecimal => _kind == _Kind.decimal;

  bool _allowed(num v) => switch (this) {
    advertInterval => v == 0 || (v >= 60 && v <= 240),
    floodAdvertInterval => v == 0 || (v >= 3 && v <= 168),
    floodMax => v >= 0 && v <= 64,
    txDelay || directTxDelay => v >= 0 && v <= 2,
    rxDelay || airtimeFactor => v >= 0,
    repeat || allowReadOnly => true,
  };

  /// [input] as it will be sent, or null when this setting can't take it.
  String? clean(String input) {
    final text = input.trim().toLowerCase();
    switch (_kind) {
      case _Kind.toggle:
        return text == 'on' || text == 'off' ? text : null;
      case _Kind.whole:
        if (!RegExp(r'^\d{1,4}$').hasMatch(text)) return null;
        final v = int.parse(text);
        return _allowed(v) ? '$v' : null;
      case _Kind.decimal:
        final plain = text.replaceAll(',', '.');
        if (!RegExp(r'^\d{1,4}(\.\d{1,3})?$').hasMatch(plain)) return null;
        return _allowed(double.parse(plain)) ? plain : null;
    }
  }

  /// Whether [now], as a repeater reported it, already is [wanted].
  bool same(String now, String wanted) {
    final a = now.trim().toLowerCase(), b = wanted.trim().toLowerCase();
    if (a == b) return true;
    if (isToggle) {
      bool? on(String v) => switch (v) {
        'on' || '1' || 'true' || 'yes' => true,
        'off' || '0' || 'false' || 'no' => false,
        _ => null,
      };
      final x = on(a);
      return x != null && x == on(b);
    }
    final x = double.tryParse(a), y = double.tryParse(b);
    return x != null && y != null && (x - y).abs() < 0.0005;
  }

  /// The command that reads this setting.
  String get getCommand => 'get $wire';

  /// The command that sets it to [value].
  String setCommand(String value) => 'set $wire $value';
}

/// The value in a repeater's answer to a `get`, or null when [reply] isn't
/// such an answer. They start with `>` or `->`.
String? parseGetReply(String reply) {
  final m = RegExp(r'^\s*-?>\s*(.*)$', dotAll: true).firstMatch(reply);
  final value = m?[1]?.trim();
  return value == null || value.isEmpty ? null : value;
}

/// What a repeater's answer to a `set` means. A change went through when
/// the answer starts with OK, or tells the new admin password.
({bool ok, bool reboot}) parseSetReply(String reply) {
  final text = reply.trim().toLowerCase();
  final ok =
      RegExp(r'^[\[(]?\s*ok\b').hasMatch(text) ||
      text.startsWith('password now:');
  return (ok: ok, reboot: ok && text.contains('reboot'));
}

/// Why a repeater couldn't be read or changed.
enum FleetBulkProblem {
  notInContacts,
  loginRefused,
  notAdmin,
  noAnswer,

  /// It answered, but not with what was expected.
  refused,
  other,
}

/// Where one repeater is in a run.
enum FleetBulkOutcome {
  /// It already had the value, so nothing was sent.
  alreadySet,

  /// Changed, and reading it back showed the new value.
  confirmed,

  /// It said OK, but reading it back didn't show the new value.
  unconfirmed,
  failed,

  /// Its old value was put back.
  undone,
  undoFailed,
}

/// One repeater in a change.
final class FleetBulkRow {
  const FleetBulkRow({
    required this.key,
    required this.name,
    this.wasRead = false,
    this.oldValue,
    this.readProblem,
    this.outcome,
    this.problem,
    this.reply,
    this.late = false,
    this.reboot = false,
  });

  final String key;
  final String name;

  /// Whether reading its value was tried.
  final bool wasRead;

  /// What it had before, when that could be read.
  final String? oldValue;
  final FleetBulkProblem? readProblem;
  final FleetBulkOutcome? outcome;

  /// Why sending failed.
  final FleetBulkProblem? problem;

  /// What it answered to the change.
  final String? reply;

  /// The answer came after it was given up on.
  final bool late;

  /// It has to be restarted before the change counts.
  final bool reboot;

  /// Whether its old value can be put back.
  bool get canUndo =>
      oldValue != null &&
      (outcome == FleetBulkOutcome.confirmed ||
          outcome == FleetBulkOutcome.unconfirmed ||
          outcome == FleetBulkOutcome.undoFailed);

  FleetBulkRow _read({String? value, FleetBulkProblem? problem}) =>
      FleetBulkRow(
        key: key,
        name: name,
        wasRead: true,
        oldValue: value,
        readProblem: problem,
      );

  FleetBulkRow _sent(
    FleetBulkOutcome outcome, {
    FleetBulkProblem? problem,
    String? reply,
    bool late = false,
    bool reboot = false,
  }) => FleetBulkRow(
    key: key,
    name: name,
    wasRead: wasRead,
    oldValue: oldValue,
    readProblem: readProblem,
    outcome: outcome,
    problem: problem,
    reply: reply,
    late: late,
    reboot: reboot,
  );
}

/// Reads and changes one setting on a list of repeaters, in order, one at
/// a time with a pause between those that need the radio.
final class FleetBulkRunner {
  FleetBulkRunner({
    required this._radio,
    required this._password,
    required this._pacer,
    required this._gap,
    this.onChange,
  }) {
    _lateReplies = _radio.late.listen(_late);
  }

  final FleetRadio _radio;

  /// The saved admin password for a key; empty when there is none.
  final Future<String> Function(String key) _password;
  final FleetPacer _pacer;
  final Duration _gap;

  /// Called whenever [rows], [running] or [current] change.
  void Function()? onChange;
  late final StreamSubscription<FleetLateReply> _lateReplies;

  List<FleetBulkRow> _rows = const [];
  FleetSetting? _setting;
  String? _value;
  bool _running = false;
  String? _current;

  /// The repeaters of this change, in the order they're handled.
  List<FleetBulkRow> get rows => _rows;
  bool get running => _running;

  /// The key of the repeater being read or changed now.
  String? get current => _current;

  /// Whether stop was asked for and the run hasn't ended yet.
  bool get stopping => _running && _pacer.stopped;

  void _put(FleetBulkRow row) {
    _rows = [for (final r in _rows) r.key == row.key ? row : r];
    onChange?.call();
  }

  Future<void> _run(
    List<FleetBulkRow> targets,
    Future<FleetBulkRow?> Function(FleetBulkRow row) work,
  ) async {
    if (_running) return;
    _running = true;
    _pacer.reset();
    onChange?.call();
    var usedRadio = false;
    try {
      for (final target in targets) {
        if (_pacer.stopped) break;
        final row = _rows.where((r) => r.key == target.key).firstOrNull;
        if (row == null) continue;
        if (usedRadio && _needsRadio(row)) {
          await _pacer.wait(_gap);
          if (_pacer.stopped) break;
        }
        usedRadio = usedRadio || _needsRadio(row);
        _current = row.key;
        onChange?.call();
        final next = await work(row);
        _current = null;
        if (next != null) _put(next);
      }
    } finally {
      _running = false;
      _current = null;
      onChange?.call();
    }
  }

  bool _skips(FleetBulkRow row) {
    final old = row.oldValue, setting = _setting, value = _value;
    return _sending &&
        old != null &&
        setting != null &&
        value != null &&
        setting.same(old, value);
  }

  bool _sending = false;
  bool _needsRadio(FleetBulkRow row) => !_skips(row);

  /// Logs in as admin, or says why not.
  Future<FleetBulkProblem?> _logIn(String key) async {
    if (!await _radio.knows(key)) return FleetBulkProblem.notInContacts;
    return switch (await _radio.login(key, await _password(key))) {
      FleetLogin.admin => null,
      FleetLogin.guest => FleetBulkProblem.notAdmin,
      FleetLogin.refused => FleetBulkProblem.loginRefused,
      FleetLogin.noAnswer => FleetBulkProblem.noAnswer,
    };
  }

  /// Reads what each of [repeaters] has for [setting] now. Starts a new
  /// change: earlier results are dropped.
  Future<void> read(FleetSetting setting, List<FleetRepeater> repeaters) async {
    if (_running) return;
    _setting = setting;
    _value = null;
    _sending = false;
    _rows = [
      for (final r in repeaters) FleetBulkRow(key: r.key, name: r.label),
    ];
    await _run(_rows, (row) async {
      try {
        final problem = await _logIn(row.key);
        if (problem != null) return row._read(problem: problem);
        final reply = await _radio.command(row.key, setting.getCommand);
        if (reply == null) return row._read(problem: FleetBulkProblem.noAnswer);
        final value = parseGetReply(reply);
        return value == null
            ? row._read(problem: FleetBulkProblem.refused)
            : row._read(value: value);
      } on Object {
        return row._read(problem: FleetBulkProblem.other);
      }
    });
  }

  Future<FleetBulkRow> _set(FleetBulkRow row, String value) async {
    final setting = _setting!;
    try {
      final problem = await _logIn(row.key);
      if (problem != null) {
        return row._sent(FleetBulkOutcome.failed, problem: problem);
      }
      final reply = await _radio.command(row.key, setting.setCommand(value));
      if (reply == null) {
        return row._sent(
          FleetBulkOutcome.failed,
          problem: FleetBulkProblem.noAnswer,
        );
      }
      final result = parseSetReply(reply);
      if (!result.ok) {
        return row._sent(
          FleetBulkOutcome.failed,
          problem: FleetBulkProblem.refused,
          reply: reply,
        );
      }
      // Ask again, to see the change took.
      final back = await _radio.command(row.key, setting.getCommand);
      final now = back == null ? null : parseGetReply(back);
      return row._sent(
        now != null && setting.same(now, value)
            ? FleetBulkOutcome.confirmed
            : FleetBulkOutcome.unconfirmed,
        reply: reply,
        reboot: result.reboot,
      );
    } on Object {
      return row._sent(
        FleetBulkOutcome.failed,
        problem: FleetBulkProblem.other,
      );
    }
  }

  /// Sets the setting that was read to [value] on every repeater, in
  /// order. Those that have it already are skipped; those that couldn't be
  /// read are sent it all the same. A failure doesn't end the run.
  Future<void> send(String value) async {
    if (_running || _setting == null) return;
    _value = value;
    _sending = true;
    await _run(_rows, (row) async {
      if (_skips(row)) return row._sent(FleetBulkOutcome.alreadySet);
      return _set(row, value);
    });
  }

  /// Sends the change again to the repeaters where it failed.
  Future<void> retryFailed() async {
    final value = _value;
    if (_running || value == null) return;
    _sending = false;
    await _run([
      for (final r in _rows)
        if (r.outcome == FleetBulkOutcome.failed) r,
    ], (row) => _set(row, value));
  }

  /// Puts the old value back on every repeater that was changed and whose
  /// old value is known.
  Future<void> undo() async {
    final setting = _setting;
    if (_running || setting == null) return;
    _sending = false;
    await _run(
      [
        for (final r in _rows)
          if (r.canUndo) r,
      ],
      (row) async {
        final old = row.oldValue!;
        FleetBulkRow failed(FleetBulkProblem why, [String? reply]) =>
            row._sent(FleetBulkOutcome.undoFailed, problem: why, reply: reply);
        try {
          final problem = await _logIn(row.key);
          if (problem != null) return failed(problem);
          final reply = await _radio.command(row.key, setting.setCommand(old));
          if (reply == null) return failed(FleetBulkProblem.noAnswer);
          final result = parseSetReply(reply);
          return result.ok
              ? row._sent(
                  FleetBulkOutcome.undone,
                  reply: reply,
                  reboot: result.reboot,
                )
              : failed(FleetBulkProblem.refused, reply);
        } on Object {
          return failed(FleetBulkProblem.other);
        }
      },
    );
  }

  /// An answer that came after its command was given up on: if it's to
  /// the change a repeater got no answer for, count it after all.
  void _late(FleetLateReply late) {
    final setting = _setting, value = _value;
    if (setting == null || value == null) return;
    if (late.command != setting.setCommand(value)) return;
    final row = _rows.where((r) => r.key == late.key).firstOrNull;
    if (row == null ||
        row.outcome != FleetBulkOutcome.failed ||
        row.problem != FleetBulkProblem.noAnswer) {
      return;
    }
    final result = parseSetReply(late.reply);
    _put(
      result.ok
          ? row._sent(
              FleetBulkOutcome.unconfirmed,
              reply: late.reply,
              late: true,
              reboot: result.reboot,
            )
          : row._sent(
              FleetBulkOutcome.failed,
              problem: FleetBulkProblem.refused,
              reply: late.reply,
              late: true,
            ),
    );
  }

  /// Ends the run before the next repeater.
  void stop() {
    _pacer.stop();
    onChange?.call();
  }

  /// Stops and lets go of the radio.
  void dispose() {
    onChange = null;
    _pacer.stop();
    unawaited(_lateReplies.cancel());
  }
}

/// Which step of a change the page is on.
enum FleetBulkPhase { choosing, reading, preview, sending, done }

/// The change being put together and how it's going.
final class FleetBulkState {
  const FleetBulkState({
    this.setting = FleetSetting.advertInterval,
    this.input = '',
    this.unticked = const {},
    this.phase = FleetBulkPhase.choosing,
    this.rows = const [],
    this.current,
    this.stopping = false,
    this.undone = false,
  });

  final FleetSetting setting;

  /// The value as typed or picked.
  final String input;

  /// Keys left out of the change. Everything else on the list is in.
  final Set<String> unticked;
  final FleetBulkPhase phase;
  final List<FleetBulkRow> rows;
  final String? current;
  final bool stopping;

  /// Whether Undo was run on these results.
  final bool undone;

  /// [input] as it will be sent, or null when it's missing or out of range.
  String? get value => setting.clean(input);

  bool get busy =>
      phase == FleetBulkPhase.reading || phase == FleetBulkPhase.sending;

  /// How many repeaters would be sent the change.
  int get toSend {
    final v = value;
    return rows
        .where(
          (r) =>
              !(r.oldValue != null &&
                  v != null &&
                  setting.same(r.oldValue!, v)),
        )
        .length;
  }

  int get failed =>
      rows.where((r) => r.outcome == FleetBulkOutcome.failed).length;
  int get undoable => rows.where((r) => r.canUndo).length;

  FleetBulkState _with({
    FleetSetting? setting,
    String? input,
    Set<String>? unticked,
    FleetBulkPhase? phase,
    List<FleetBulkRow>? rows,
    String? Function()? current,
    bool? stopping,
    bool? undone,
  }) => FleetBulkState(
    setting: setting ?? this.setting,
    input: input ?? this.input,
    unticked: unticked ?? this.unticked,
    phase: phase ?? this.phase,
    rows: rows ?? this.rows,
    current: current == null ? this.current : current(),
    stopping: stopping ?? this.stopping,
    undone: undone ?? this.undone,
  );
}

final fleetBulkProvider =
    NotifierProvider.autoDispose<FleetBulk, FleetBulkState>(FleetBulk.new);

/// Puts a change together and runs it.
class FleetBulk extends Notifier<FleetBulkState> {
  FleetBulkRunner? _runner;

  @override
  FleetBulkState build() {
    ref.onDispose(() => _runner?.dispose());
    return const FleetBulkState();
  }

  /// Anything chosen differently makes what was read out of date.
  FleetBulkState _cleared() => state._with(
    phase: FleetBulkPhase.choosing,
    rows: const [],
    current: () => null,
    undone: false,
  );

  void chooseSetting(FleetSetting setting) {
    if (state.busy || setting == state.setting) return;
    state = _cleared()._with(
      setting: setting,
      input: setting.isToggle ? 'on' : '',
    );
  }

  void setInput(String input) {
    if (state.busy || input == state.input) return;
    state = _cleared()._with(input: input);
  }

  void tick(String key, {required bool on}) {
    if (state.busy) return;
    state = _cleared()._with(
      unticked: {...state.unticked.where((k) => k != key), if (!on) key},
    );
  }

  FleetBulkRunner? _start() {
    final radio = ref.read(fleetRadioProvider);
    // One thing at a time on the air: not while the list is being polled.
    if (radio == null || ref.read(fleetPollProvider).running) return null;
    _runner?.dispose();
    final secrets = ref.read(fleetSecretsProvider);
    late final FleetBulkRunner runner;
    runner = FleetBulkRunner(
      radio: radio,
      password: (key) async => await secrets.read(key) ?? '',
      pacer: FleetPacer(ref.read(fleetTimerProvider)),
      gap: ref.read(fleetGapProvider),
      onChange: () {
        if (!ref.mounted) return;
        state = state._with(
          rows: runner.rows,
          current: () => runner.current,
          stopping: runner.stopping,
        );
      },
    );
    return _runner = runner;
  }

  /// Reads the setting from every ticked repeater in [fleet]. False when
  /// there is no radio, no valid value, or nothing ticked.
  Future<bool> read(List<FleetRepeater> fleet) async {
    final targets = [
      for (final r in fleet)
        if (!state.unticked.contains(r.key)) r,
    ];
    if (state.busy || state.value == null || targets.isEmpty) return false;
    final runner = _start();
    if (runner == null) return false;
    state = _cleared()._with(phase: FleetBulkPhase.reading);
    final busy = ref.read(fleetRadioBusyProvider.notifier)..set(busy: true);
    try {
      await runner.read(state.setting, targets);
    } finally {
      busy.set(busy: false);
    }
    if (!ref.mounted) return true;
    final complete = runner.rows.every((r) => r.wasRead);
    state = state._with(
      // A read that was stopped part way is no preview.
      phase: complete ? FleetBulkPhase.preview : FleetBulkPhase.choosing,
      rows: complete ? runner.rows : const [],
      stopping: false,
    );
    return true;
  }

  Future<void> _go(Future<void> Function(FleetBulkRunner runner) work) async {
    final runner = _runner;
    if (runner == null || state.busy) return;
    if (ref.read(fleetPollProvider).running) return;
    state = state._with(phase: FleetBulkPhase.sending);
    final busy = ref.read(fleetRadioBusyProvider.notifier)..set(busy: true);
    try {
      await work(runner);
    } finally {
      busy.set(busy: false);
    }
    if (!ref.mounted) return;
    state = state._with(phase: FleetBulkPhase.done, stopping: false);
  }

  /// Sends the change that was previewed.
  Future<void> send() async {
    final value = state.value;
    if (state.phase != FleetBulkPhase.preview || value == null) return;
    await _go((r) => r.send(value));
  }

  /// Sends it again where it failed.
  Future<void> retryFailed() async {
    if (state.phase != FleetBulkPhase.done) return;
    await _go((r) => r.retryFailed());
  }

  /// Puts the old values back.
  Future<void> undo() async {
    if (state.phase != FleetBulkPhase.done) return;
    await _go((r) => r.undo());
    if (ref.mounted) state = state._with(undone: true);
  }

  /// Ends the run before the next repeater.
  void stop() => _runner?.stop();
}
