/// The state behind the repeater settings form: what has been read, what
/// was changed, and saving the changes one command at a time.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'repeater_command_line.dart';
import 'repeater_settings.dart';
import 'safety.dart';
import 'saved_password_sync.dart';

/// Called after a repeater accepted a new admin password, with the
/// repeater's public key (hex) and the new password, so the saved ones
/// follow.
final onAdminPasswordChangedProvider =
    Provider<Future<void> Function(String serverHex, String password)>(
      (ref) =>
          (server, password) => followAdminPassword(ref, server, password),
    );

/// Whether a console line gives a password away: a password command the app
/// sent (they carry a tag), or the repeater spelling out the new
/// admin password.
bool revealsPassword(String body, {required bool outgoing}) {
  final (:tag, :text) = splitTag(body);
  if (!outgoing) return text.trim().toLowerCase().startsWith('password now:');
  return tag != null &&
      (text.startsWith('password ') ||
          text.startsWith('set guest.password ') ||
          text.startsWith('set ro.password '));
}

/// Takes the lines that give a password away out of the console history.
/// With `watchLate` it goes on doing so for as long as a late answer may
/// still come, since that can spell the password out.
typedef ForgetPasswordLines = Future<void> Function({required bool watchLate});

/// Gets [ForgetPasswordLines] ready for the repeater with this public key
/// (hex). Asked for before a password is sent, it still works when the page
/// is closed or the radio is gone by the time it is needed.
final forgetPasswordLinesProvider =
    Provider<ForgetPasswordLines Function(String serverHex)>((ref) {
      final watches = <void Function()>{};
      ref.onDispose(() {
        for (final stop in [...watches]) {
          stop();
        }
      });
      return (serverHex) {
        final radioKey = ref.read(radioKeyProvider);
        final store = ref.read(storeProvider);
        return ({required watchLate}) async {
          if (radioKey == null) return;
          final thread = Threads.direct(serverHex);
          Future<void> clean(List<Message> lines) async {
            final ids = [
              for (final m in lines)
                if (revealsPassword(m.body, outgoing: m.outgoing)) m.id,
            ];
            if (ids.isNotEmpty) await store.deleteMessages(ids);
          }

          await clean(
            await store.threadSnapshot(radioKey, thread, console: true),
          );
          if (!watchLate || !ref.mounted) return;
          final sub = store
              .watchThread(radioKey, thread, console: true, newest: 30)
              .listen((lines) => unawaited(clean(lines)));
          late final void Function() stop;
          final timer = Timer(lateReplyWindow, () => stop());
          stop = () {
            timer.cancel();
            unawaited(sub.cancel());
            watches.remove(stop);
          };
          watches.add(stop);
        };
      };
    });

/// The pause between two commands of a save, to keep the airtime clear.
final repeaterSaveGapProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 200),
);

/// Where a setting stands with the repeater.
enum ReadStatus { unread, reading, read, noReply, notSent, refused }

/// Why a change wasn't saved.
enum SaveFailureKind { refused, noReply, notSent, differs }

/// One change that wasn't saved. [detail] is the repeater's answer, or the
/// value it still reports.
typedef SaveFailure = ({
  RepeaterSetting setting,
  SaveFailureKind kind,
  String detail,
});

/// One setting on the form.
final class SettingField {
  const SettingField({
    this.value,
    this.status = ReadStatus.unread,
    this.reply,
    this.late = false,
    this.draft,
    this.failure,
    this.unconfirmed = false,
  });

  /// What the repeater last reported, or null when it was never read.
  final String? value;
  final ReadStatus status;

  /// The repeater's answer when it wasn't a value.
  final String? reply;

  /// Whether [value] arrived after its reading was given up on.
  final bool late;

  /// What the person entered, or null when they left it alone.
  final String? draft;

  /// Why the last save of this setting failed, if it did.
  final SaveFailure? failure;

  /// Whether [value] was saved but could not be read back.
  final bool unconfirmed;

  SettingField _with({
    String? Function()? value,
    ReadStatus? status,
    String? Function()? reply,
    bool? late,
    String? Function()? draft,
    SaveFailure? Function()? failure,
    bool? unconfirmed,
  }) => SettingField(
    value: value == null ? this.value : value(),
    status: status ?? this.status,
    reply: reply == null ? this.reply : reply(),
    late: late ?? this.late,
    draft: draft == null ? this.draft : draft(),
    failure: failure == null ? this.failure : failure(),
    unconfirmed: unconfirmed ?? this.unconfirmed,
  );
}

/// How a save ended.
final class SaveSummary {
  const SaveSummary({
    required this.saved,
    required this.unconfirmed,
    required this.rebootNeeded,
    required this.failures,
  });

  /// Changes the repeater accepted.
  final int saved;

  /// Of those, the ones that could not be read back to check.
  final List<RepeaterSetting> unconfirmed;

  /// Whether the repeater said it must reboot for a change to apply.
  final bool rebootNeeded;
  final List<SaveFailure> failures;
}

/// Everything the form shows.
final class RepeaterSettingsState {
  const RepeaterSettingsState({
    this.fields = const {},
    this.adminAgain = '',
    this.readingAll,
    this.readAllGaveUp = false,
    this.saving,
  });

  final Map<RepeaterSetting, SettingField> fields;

  /// The admin password typed the second time.
  final String adminAgain;

  /// While reading everything: how many are done, out of how many.
  final ({int done, int total})? readingAll;

  /// Whether the last read of everything stopped because nothing answered.
  final bool readAllGaveUp;

  /// While saving: how many are done, out of how many.
  final ({int done, int total})? saving;

  SettingField field(RepeaterSetting setting) =>
      fields[setting] ?? const SettingField();

  bool get busy => readingAll != null || saving != null;

  /// Whether [setting] was changed from what the repeater reported.
  bool isChanged(RepeaterSetting setting) {
    final f = field(setting);
    final draft = f.draft;
    if (draft == null) return false;
    if (setting.kind == SettingKind.secret) return draft.isNotEmpty;
    final value = f.value;
    if (value == null) return draft.trim().isNotEmpty;
    return !setting.sameValue(draft, value);
  }

  /// The settings to send on save, the radio last because it may take the
  /// repeater out of reach.
  List<RepeaterSetting> get changed => [
    for (final s in RepeaterSetting.values)
      if (s != RepeaterSetting.radio && isChanged(s)) s,
    if (isChanged(RepeaterSetting.radio)) RepeaterSetting.radio,
  ];

  /// What is wrong with a changed [setting], or null.
  SettingProblem? problem(RepeaterSetting setting) {
    if (!isChanged(setting)) return null;
    final f = field(setting);
    return setting.validate(f.draft!, read: f.value);
  }

  /// Whether the two admin passwords differ.
  bool get adminMismatch =>
      isChanged(RepeaterSetting.adminPassword) &&
      field(RepeaterSetting.adminPassword).draft != adminAgain;

  /// Whether every change can be sent.
  bool get valid => !adminMismatch && changed.every((s) => problem(s) == null);

  RepeaterSettingsState _with({
    Map<RepeaterSetting, SettingField>? fields,
    String? adminAgain,
    ({int done, int total})? Function()? readingAll,
    bool? readAllGaveUp,
    ({int done, int total})? Function()? saving,
  }) => RepeaterSettingsState(
    fields: fields ?? this.fields,
    adminAgain: adminAgain ?? this.adminAgain,
    readingAll: readingAll == null ? this.readingAll : readingAll(),
    readAllGaveUp: readAllGaveUp ?? this.readAllGaveUp,
    saving: saving == null ? this.saving : saving(),
  );
}

/// The settings form of the repeater with this public key (hex).
final repeaterSettingsProvider = NotifierProvider.autoDispose
    .family<RepeaterSettingsForm, RepeaterSettingsState, String>(
      RepeaterSettingsForm.new,
    );

class RepeaterSettingsForm extends Notifier<RepeaterSettingsState> {
  RepeaterSettingsForm(this.serverHex);

  final String serverHex;
  bool _stop = false;

  /// One command at a time: each waits for the one before.
  Future<void> _turn = Future.value();

  RepeaterCommandLine? get _line =>
      ref.read(repeaterCommandLineProvider(serverHex));

  @override
  RepeaterSettingsState build() {
    final line = ref.watch(repeaterCommandLineProvider(serverHex));
    final sub = line?.late.listen(_lateAnswer);
    ref.onDispose(() => sub?.cancel());
    return stateOrNull ?? const RepeaterSettingsState();
  }

  Future<T> _inTurn<T>(Future<T> Function() work) {
    final done = Completer<void>();
    final before = _turn;
    _turn = done.future;
    return () async {
      await before;
      try {
        return await work();
      } finally {
        done.complete();
      }
    }();
  }

  void _set(RepeaterSetting setting, SettingField Function(SettingField) f) {
    if (!ref.mounted) return;
    state = state._with(
      fields: {...state.fields, setting: f(state.field(setting))},
    );
  }

  /// Keeps what the person entered for [setting]; null puts it back.
  void edit(RepeaterSetting setting, String? draft) =>
      _set(setting, (f) => f._with(draft: () => draft, failure: () => null));

  /// Keeps the admin password as typed the second time.
  void editAdminAgain(String text) => state = state._with(adminAgain: text);

  /// Drops every change.
  void discard() => state = state._with(
    adminAgain: '',
    fields: {
      for (final e in state.fields.entries)
        e.key: e.value._with(draft: () => null, failure: () => null),
    },
  );

  /// Asks the repeater for [setting]. True when it answered at all.
  Future<bool> read(RepeaterSetting setting) => _inTurn(() => _read(setting));

  Future<bool> _read(RepeaterSetting setting) async {
    final command = setting.readCommand;
    final line = _line;
    if (command == null || line == null) return false;
    _set(setting, (f) => f._with(status: ReadStatus.reading));
    final reply = await line.ask(command);
    switch (reply) {
      case CommandAnswered(:final text):
        _apply(setting, text, late: false);
        return true;
      case CommandNoReply():
        _set(setting, (f) => f._with(status: ReadStatus.noReply));
      case CommandNotSent():
        _set(setting, (f) => f._with(status: ReadStatus.notSent));
    }
    return false;
  }

  void _apply(RepeaterSetting setting, String text, {required bool late}) {
    switch (setting.parseGet(text)) {
      case GotValue(:final value):
        _set(
          setting,
          (f) => f._with(
            value: () => value,
            status: ReadStatus.read,
            reply: () => null,
            late: late,
            unconfirmed: false,
          ),
        );
      case GetFailed(:final reply):
        _set(
          setting,
          (f) => f._with(status: ReadStatus.refused, reply: () => reply),
        );
    }
  }

  void _lateAnswer(LateAnswer answer) {
    for (final setting in RepeaterSetting.values) {
      if (setting.readCommand != answer.command) continue;
      // Only fill a gap: a newer reading or a save in between wins.
      final status = state.field(setting).status;
      if (status == ReadStatus.noReply) {
        _apply(setting, answer.text, late: true);
      }
    }
  }

  /// Reads every setting in turn, [advanced] ones too if asked. Stops when
  /// told to, or when two in a row get no answer.
  Future<void> readAll({bool advanced = true}) async {
    if (state.busy || _line == null) return;
    final all = [
      for (final s in RepeaterSetting.values)
        if (s.readable && (advanced || !s.advanced)) s,
    ];
    _stop = false;
    state = state._with(
      readingAll: () => (done: 0, total: all.length),
      readAllGaveUp: false,
    );
    var silent = 0;
    var gaveUp = false;
    for (final (i, setting) in all.indexed) {
      if (_stop || !ref.mounted) break;
      final answered = await _inTurn(() => _read(setting));
      if (!ref.mounted) return;
      state = state._with(readingAll: () => (done: i + 1, total: all.length));
      silent = answered ? 0 : silent + 1;
      if (silent >= 2) {
        gaveUp = true;
        break;
      }
    }
    if (!ref.mounted) return;
    state = state._with(readingAll: () => null, readAllGaveUp: gaveUp);
  }

  /// Ends [readAll] after the setting being read now.
  void stopReading() => _stop = true;

  /// Sends every change, one at a time, and reads each back where that
  /// tells something. Null when there is nothing to send or a value is
  /// wrong.
  Future<SaveSummary?> save() async {
    final line = _line;
    final changes = state.changed;
    if (line == null || state.busy || changes.isEmpty || !state.valid) {
      return null;
    }
    final gap = ref.read(repeaterSaveGapProvider);
    state = state._with(saving: () => (done: 0, total: changes.length));
    var saved = 0;
    var reboot = false;
    final unconfirmed = <RepeaterSetting>[];
    final failures = <SaveFailure>[];
    void failed(RepeaterSetting s, SaveFailureKind kind, [String detail = '']) {
      final failure = (setting: s, kind: kind, detail: detail);
      failures.add(failure);
      _set(s, (f) => f._with(failure: () => failure));
    }

    Future<CommandReply> send(RepeaterSetting setting, String draft) async {
      final command = setting.setCommand(draft);
      if (setting.kind != SettingKind.secret) return line.ask(command);
      // Passwords don't belong in the console history, whatever happens to
      // this page or the radio while the answer is awaited.
      final forget = ref.read(forgetPasswordLinesProvider)(serverHex);
      var answered = false;
      try {
        final reply = await line.ask(command);
        answered = reply is CommandAnswered;
        return reply;
      } finally {
        await forget(watchLate: !answered);
      }
    }

    Future<void> saveOne(RepeaterSetting setting) async {
      final draft = state.field(setting).draft;
      if (draft == null) return;
      final shown = setting.kind == SettingKind.secret
          ? null
          : setting.parseGet('> ${_wireValue(setting, draft)}');
      final kept = shown is GotValue ? shown.value : null;
      await _inTurn(() async {
        final reply = await send(setting, draft);
        if (!ref.mounted) return;
        switch (reply) {
          case CommandNotSent():
            failed(setting, SaveFailureKind.notSent);
          case CommandNoReply():
            failed(setting, SaveFailureKind.noReply);
          case CommandAnswered(:final text):
            final result = parseSetReply(text);
            if (result == SetResult.refused) {
              failed(setting, SaveFailureKind.refused, text);
              return;
            }
            if (setting == RepeaterSetting.adminPassword) {
              await ref.read(onAdminPasswordChangedProvider)(serverHex, draft);
            }
            var check = false;
            if (result == SetResult.savedRebootNeeded) {
              reboot = true;
            } else if (setting.readBack) {
              await Future<void>.delayed(gap);
              final back = await line.ask(setting.readCommand!);
              final got = back is CommandAnswered
                  ? setting.parseGet(back.text)
                  : null;
              if (got is GotValue) {
                if (!setting.confirms(got.value, kept ?? draft)) {
                  _set(
                    setting,
                    (f) => f._with(
                      value: () => got.value,
                      status: ReadStatus.read,
                      late: false,
                    ),
                  );
                  failed(setting, SaveFailureKind.differs, got.value);
                  return;
                }
              } else {
                check = true;
                unconfirmed.add(setting);
              }
            }
            saved++;
            _set(
              setting,
              (f) => SettingField(
                value: kept ?? f.value,
                status: kept == null ? f.status : ReadStatus.read,
                unconfirmed: check,
              ),
            );
        }
      });
    }

    try {
      for (final (i, setting) in changes.indexed) {
        if (i > 0) await Future<void>.delayed(gap);
        if (!ref.mounted) return null;
        await saveOne(setting);
        if (!ref.mounted) return null;
        state = state._with(saving: () => (done: i + 1, total: changes.length));
      }
    } finally {
      // Whatever went wrong, the page must not stay stuck on saving.
      if (ref.mounted) {
        state = state._with(
          saving: () => null,
          adminAgain: state.isChanged(RepeaterSetting.adminPassword)
              ? state.adminAgain
              : '',
        );
      }
    }
    return SaveSummary(
      saved: saved,
      unconfirmed: unconfirmed,
      rebootNeeded: reboot,
      failures: failures,
    );
  }

  static String _wireValue(RepeaterSetting setting, String draft) =>
      setting.setCommand(draft).substring('set ${setting.key} '.length);

  /// Sends a command that changes no setting, such as an advert, and
  /// returns the answer.
  Future<CommandReply> run(String command) {
    final line = _line;
    if (line == null) return Future.value(const CommandNotSent());
    return _inTurn(() => line.ask(command));
  }

  /// Sets the repeater's clock from this phone's.
  Future<CommandReply> syncClock() {
    final now = ref.read(safetyClockProvider)();
    return run(clockCommand(now));
  }

  /// Tells the repeater to reboot. It can't answer, so this only says
  /// whether the command went out.
  Future<bool> reboot() {
    final line = _line;
    if (line == null) return Future.value(false);
    return _inTurn(() => line.sendOnly(rebootCommand));
  }
}

/// Sends an advert across the whole mesh.
const floodAdvertCommand = 'advert';

/// Sends an advert that only direct neighbours hear.
const zeroHopAdvertCommand = 'advert.zerohop';

/// Restarts the repeater.
const rebootCommand = 'reboot';

/// The command that sets the repeater's clock to [now].
String clockCommand(DateTime now) =>
    'time ${now.millisecondsSinceEpoch ~/ 1000}';
