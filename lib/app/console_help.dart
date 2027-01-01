/// What helps at a command line: the commands worth knowing, the ones typed
/// before, and which command a late answer belongs to.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'cover_mode.dart';
import 'repeater_command_line.dart' show maxReplyWait, splitTag;
import 'repeater_settings.dart' show RepeaterSetting, SettingKind;
import 'secret_commands.dart';

/// Whose command line it is.
enum ConsoleKind {
  /// A repeater or room server, over the mesh.
  repeater,

  /// The radio connected to this phone.
  radio,

  /// Someone else's radio, over the mesh.
  contact,
}

/// The most commands kept for each [ConsoleKind].
const maxConsoleHistory = 50;

/// Harmless commands for one tap. They only read something, or say that
/// the node is there.
List<String> quickCommands(ConsoleKind kind) => [
  'ver',
  'clock',
  if (kind == ConsoleKind.repeater) 'neighbors',
  'get name',
  'get radio',
  'get tx',
  'advert',
  if (kind == ConsoleKind.repeater) 'clock sync',
];

/// The commands typed at each kind of command line, oldest first. They are
/// gone when the app closes, and one with a password or key is never kept.
final consoleHistoryProvider =
    NotifierProvider.family<ConsoleHistory, List<String>, ConsoleKind>(
      (_) => ConsoleHistory(),
    );

class ConsoleHistory extends Notifier<List<String>> {
  var _kept = const <String>[];

  @override
  List<String> build() => ref.watch(coverModeProvider) ? const [] : _kept;

  void add(String command) {
    final text = command.trim();
    if (text.isEmpty || hasSecret(text)) return;
    final all = [..._kept.where((c) => c != text), text];
    _kept = all.length > maxConsoleHistory
        ? all.sublist(all.length - maxConsoleHistory)
        : all;
    if (!ref.read(coverModeProvider)) state = _kept;
  }
}

/// What a command in the list is about.
enum CommandGroup {
  everyday,
  radio,
  settings,
  neighbours,
  access,
  regions,
  logs,
  care,
}

/// What a command does, for those that don't read or change one setting.
enum CommandUse {
  version,
  clock,
  clockSync,
  advert,
  advertNear,
  publicKey,
  testRadio,
  frequency,
  privateKey,
  neighbours,
  forgetNeighbour,
  permission,
  accessList,
  regions,
  regionAdd,
  regionAllow,
  regionDeny,
  regionSave,
  countersClear,
  counters,
  logStart,
  logStop,
  logShow,
  logErase,
  reboot,
  update,
  erase,
}

/// One command in the list. Either [use] says what it does, or it reads or
/// changes [setting].
typedef KnownCommand = ({
  /// What goes into the box when it is tapped.
  String command,

  /// What has to be typed after it, as an example, or nothing.
  String example,
  CommandGroup group,
  CommandUse? use,
  RepeaterSetting? setting,

  /// Whether a repeater does this only for someone at its cable.
  bool cableOnly,

  /// Whether it takes effect at the next start.
  bool needsRestart,
});

KnownCommand _known(
  String command,
  CommandGroup group,
  CommandUse use, {
  String example = '',
  bool cableOnly = false,
  bool needsRestart = false,
}) => (
  command: command,
  example: example,
  group: group,
  use: use,
  setting: null,
  cableOnly: cableOnly,
  needsRestart: needsRestart,
);

CommandGroup _groupOf(RepeaterSetting setting) => switch (setting) {
  RepeaterSetting.radio ||
  RepeaterSetting.txPower ||
  RepeaterSetting.rxGain => CommandGroup.radio,
  RepeaterSetting.adminPassword ||
  RepeaterSetting.guestPassword ||
  RepeaterSetting.readOnlyPassword ||
  RepeaterSetting.allowReadOnly => CommandGroup.access,
  _ => CommandGroup.settings,
};

/// Every command in the list for [kind].
List<KnownCommand> knownCommands(ConsoleKind kind) => [
  _known('ver', CommandGroup.everyday, CommandUse.version),
  _known('clock', CommandGroup.everyday, CommandUse.clock),
  _known('clock sync', CommandGroup.everyday, CommandUse.clockSync),
  _known('advert', CommandGroup.everyday, CommandUse.advert),
  _known('advert.zerohop', CommandGroup.everyday, CommandUse.advertNear),
  _known('get public.key', CommandGroup.everyday, CommandUse.publicKey),
  for (final setting in RepeaterSetting.values) ...[
    if (setting.kind != SettingKind.secret)
      (
        command: 'get ${setting.key}',
        example: '',
        group: _groupOf(setting),
        use: null,
        setting: setting,
        cableOnly: false,
        needsRestart: false,
      ),
    (
      command:
          setting.kind == SettingKind.secret &&
              setting == RepeaterSetting.adminPassword
          ? 'password '
          : 'set ${setting.key} ',
      example: setting == RepeaterSetting.radio ? '910.525,62.5,7,5' : '',
      group: _groupOf(setting),
      use: null,
      setting: setting,
      cableOnly: false,
      needsRestart: setting == RepeaterSetting.radio,
    ),
  ],
  _known(
    'tempradio ',
    CommandGroup.radio,
    CommandUse.testRadio,
    example: '910.525,62.5,7,5,10',
  ),
  _known(
    'set freq ',
    CommandGroup.radio,
    CommandUse.frequency,
    example: '910.525',
    cableOnly: true,
    needsRestart: true,
  ),
  if (kind == ConsoleKind.repeater) ...[
    _known('neighbors', CommandGroup.neighbours, CommandUse.neighbours),
    _known(
      'neighbor.remove ',
      CommandGroup.neighbours,
      CommandUse.forgetNeighbour,
      example: '4f2a91c0',
    ),
    _known(
      'setperm ',
      CommandGroup.access,
      CommandUse.permission,
      example: '4f2a91c0 1',
    ),
    _known(
      'get acl',
      CommandGroup.access,
      CommandUse.accessList,
      cableOnly: true,
    ),
    _known('region', CommandGroup.regions, CommandUse.regions),
    _known(
      'region put ',
      CommandGroup.regions,
      CommandUse.regionAdd,
      example: 'hills',
    ),
    _known(
      'region allowf ',
      CommandGroup.regions,
      CommandUse.regionAllow,
      example: 'hills',
    ),
    _known(
      'region denyf ',
      CommandGroup.regions,
      CommandUse.regionDeny,
      example: 'hills',
    ),
    _known('region save', CommandGroup.regions, CommandUse.regionSave),
    _known('clear stats', CommandGroup.logs, CommandUse.countersClear),
    for (final part in const ['core', 'radio', 'packets'])
      _known(
        'stats-$part',
        CommandGroup.logs,
        CommandUse.counters,
        cableOnly: true,
      ),
    _known('log start', CommandGroup.logs, CommandUse.logStart),
    _known('log stop', CommandGroup.logs, CommandUse.logStop),
    _known('log', CommandGroup.logs, CommandUse.logShow, cableOnly: true),
    _known('log erase', CommandGroup.logs, CommandUse.logErase),
    _known('start ota', CommandGroup.care, CommandUse.update),
  ],
  _known('reboot', CommandGroup.care, CommandUse.reboot),
  _known(
    'set prv.key ',
    CommandGroup.care,
    CommandUse.privateKey,
    needsRestart: true,
  ),
  _known('erase', CommandGroup.care, CommandUse.erase, cableOnly: true),
];

/// One line of a console as it is shown.
typedef ConsoleLine = ({
  String text,
  bool outgoing,

  /// The command this most likely answers, when that isn't the line right
  /// before it.
  String? answers,

  /// Whether it came after the wait for it was over.
  bool late,
});

/// The lines of a console, oldest first, with each answer that came out of
/// turn or late put to its command. Passwords and keys are left out.
List<ConsoleLine> consoleLines(List<Message> lines) {
  final open = <Message>[];
  final out = <ConsoleLine>[];
  final secrets = SecretAnswers();
  Message? before;
  for (final m in lines) {
    final (:tag, :text) = splitTag(m.body);
    if (m.outgoing) {
      open.add(m);
      secrets.sent(m.body, storedAt: m.storedAt, sentAt: m.sentAt);
      out.add((
        text: withoutSecret(text),
        outgoing: true,
        answers: null,
        late: false,
      ));
    } else {
      Duration since(Message command) =>
          Duration(milliseconds: m.storedAt - command.storedAt);
      // Firmware that doesn't send the tag back answers in turn, so it is
      // the first one still open that hasn't been given up on.
      final command = tag != null
          ? open.where((c) => splitTag(c.body).tag == tag).lastOrNull
          : open.where((c) => since(c) <= maxReplyWait).firstOrNull ??
                open.lastOrNull;
      open.remove(command);
      final late = command != null && since(command) > maxReplyWait;
      out.add((
        text: splitTag(secrets.received(m.body, storedAt: m.storedAt)).text,
        outgoing: false,
        answers: command != null && (late || before?.id != command.id)
            ? withoutSecret(splitTag(command.body).text)
            : null,
        late: late,
      ));
    }
    before = m;
  }
  return out;
}
