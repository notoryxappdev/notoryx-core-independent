import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/console_help.dart';
import '../app/repeater_settings.dart' show RepeaterSetting;
import '../app/risky_commands.dart';
import '../l10n/l10n.dart';
import 'repeater_settings_screen.dart' show settingTitle;

/// Where a command is typed: one tap buttons for harmless ones, the earlier
/// ones with up and down, and a list of what there is. Nothing here sends by
/// itself: that is up to [onSend], which asks first where it must.
class ConsoleInput extends ConsumerStatefulWidget {
  const ConsoleInput({
    required this.kind,
    required this.controller,
    required this.onSend,
    this.enabled = true,
    this.busy = false,
    this.hint,
    super.key,
  });

  final ConsoleKind kind;
  final TextEditingController controller;

  /// Sends what is in [controller].
  final VoidCallback onSend;
  final bool enabled;

  /// Whether one is being sent right now.
  final bool busy;
  final String? hint;

  @override
  ConsumerState<ConsoleInput> createState() => _ConsoleInputState();
}

class _ConsoleInputState extends ConsumerState<ConsoleInput> {
  /// How many steps back in the history the box is, 0 for what was typed.
  int _back = 0;

  /// What was being typed before looking back.
  String _draft = '';

  void _fill(String text) {
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _step(int by) {
    final history = ref.read(consoleHistoryProvider(widget.kind));
    // Typing over an old command, or sending it, starts at the newest again.
    if (_back > history.length ||
        (_back > 0 &&
            widget.controller.text != history[history.length - _back])) {
      _back = 0;
    }
    final to = (_back + by).clamp(0, history.length);
    if (to == _back) return;
    if (_back == 0) _draft = widget.controller.text;
    _back = to;
    _fill(to == 0 ? _draft : history[history.length - to]);
  }

  void _run(String command) {
    _fill(command);
    widget.onSend();
  }

  Future<void> _list() async {
    final command = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => CommandListSheet(kind: widget.kind),
    );
    if (command != null && mounted) _fill(command);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final history = ref.watch(consoleHistoryProvider(widget.kind));
    final ready = widget.enabled && !widget.busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final command in quickCommands(widget.kind))
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: ActionChip(
                    label: Text(command),
                    onPressed: ready ? () => _run(command) : null,
                  ),
                ),
            ],
          ),
        ),
        Row(
          children: [
            Expanded(
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                      _step(1),
                  const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                      _step(-1),
                },
                child: TextField(
                  key: const ValueKey('console-command'),
                  controller: widget.controller,
                  enabled: widget.enabled,
                  // Not disabled, so the keyboard stays.
                  readOnly: widget.busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: const TextStyle(fontFamily: 'monospace'),
                  decoration: InputDecoration(
                    hintText: widget.hint ?? l10n.command,
                  ),
                  onSubmitted: (_) => widget.onSend(),
                ),
              ),
            ),
            IconButton(
              tooltip: widget.kind == ConsoleKind.radio
                  ? l10n.runCommand
                  : l10n.sendCommand,
              onPressed: ready ? widget.onSend : null,
              icon: const Icon(Icons.send),
            ),
          ],
        ),
        Row(
          children: [
            IconButton(
              tooltip: l10n.grepCmdPrevious,
              onPressed: ready && history.isNotEmpty ? () => _step(1) : null,
              icon: const Icon(Icons.keyboard_arrow_up),
            ),
            IconButton(
              tooltip: l10n.grepCmdNext,
              onPressed: ready && history.isNotEmpty ? () => _step(-1) : null,
              icon: const Icon(Icons.keyboard_arrow_down),
            ),
            const Spacer(),
            Flexible(
              flex: 8,
              child: TextButton.icon(
                key: const ValueKey('console-list'),
                onPressed: ready ? _list : null,
                icon: const Icon(Icons.list),
                label: Text(l10n.grepCmdList),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// One line of a console, with the command a late answer belongs to.
class ConsoleLineText extends StatelessWidget {
  const ConsoleLineText(this.line, {this.size, super.key});

  final ConsoleLine line;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final text = SelectableText(
      '${line.outgoing ? '> ' : ''}${line.text}',
      style: TextStyle(
        fontFamily: 'monospace',
        fontSize: size,
        color: line.outgoing ? theme.colorScheme.primary : null,
      ),
    );
    final command = line.answers;
    if (command == null) return text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          line.late ? l10n.grepCmdLate(command) : l10n.grepCmdAnswers(command),
          style: theme.textTheme.labelSmall,
        ),
        text,
      ],
    );
  }
}

/// The commands there are, in groups, with a search. Tapping one closes the
/// sheet with the command, to be finished and sent by hand.
class CommandListSheet extends StatefulWidget {
  const CommandListSheet({required this.kind, super.key});

  final ConsoleKind kind;

  @override
  State<CommandListSheet> createState() => _CommandListSheetState();
}

class _CommandListSheetState extends State<CommandListSheet> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final overMesh = widget.kind != ConsoleKind.radio;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListenableBuilder(
        listenable: _search,
        builder: (context, _) {
          final words = _search.text.trim().toLowerCase();
          final shown = [
            for (final c in knownCommands(widget.kind))
              if (c.command.toLowerCase().contains(words) ||
                  commandText(l10n, c).toLowerCase().contains(words))
                c,
          ];
          final rows = <Object>[
            for (final group in CommandGroup.values)
              if (shown.any((c) => c.group == group)) ...[
                group,
                ...shown.where((c) => c.group == group),
              ],
          ];
          return ListView.builder(
            controller: scroll,
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              bottom: 16 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            itemCount: rows.length + 2,
            itemBuilder: (context, i) {
              if (i == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.grepCmdList, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Text(l10n.grepCmdListHint),
                    TextField(
                      key: const ValueKey('command-search'),
                      controller: _search,
                      autocorrect: false,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: l10n.search,
                      ),
                    ),
                  ],
                );
              }
              if (i == rows.length + 1) {
                return rows.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Text(l10n.grepCmdNone),
                      )
                    : const SizedBox.shrink();
              }
              return switch (rows[i - 1]) {
                final CommandGroup group => Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Semantics(
                    header: true,
                    child: Text(
                      _groupText(l10n, group),
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
                final KnownCommand c => _CommandTile(
                  command: c,
                  overMesh: overMesh,
                ),
                _ => const SizedBox.shrink(),
              };
            },
          );
        },
      ),
    );
  }
}

class _CommandTile extends StatelessWidget {
  const _CommandTile({required this.command, required this.overMesh});

  final KnownCommand command;
  final bool overMesh;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final risky = isDestructiveCommand(command.command);
    final notes = [
      if (command.cableOnly && overMesh) l10n.grepCmdCable,
      if (command.needsRestart) l10n.grepCmdRestart,
    ];
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        '${command.command}${command.example}',
        style: const TextStyle(fontFamily: 'monospace'),
      ),
      subtitle: Text([commandText(l10n, command), ...notes].join('\n')),
      trailing: risky
          ? Icon(
              Icons.warning_amber_rounded,
              color: Theme.of(context).colorScheme.error,
              semanticLabel: l10n.grepCmdGroupCare,
            )
          : null,
      onTap: () => Navigator.of(context).pop(command.command),
    );
  }
}

String _groupText(AppLocalizations l10n, CommandGroup group) => switch (group) {
  CommandGroup.everyday => l10n.grepCmdGroupEveryday,
  CommandGroup.radio => l10n.rsetRadio,
  CommandGroup.settings => l10n.grepCmdGroupSettings,
  CommandGroup.neighbours => l10n.neighbors,
  CommandGroup.access => l10n.accessControl,
  CommandGroup.regions => l10n.grepCmdGroupRegions,
  CommandGroup.logs => l10n.grepCmdGroupLogs,
  CommandGroup.care => l10n.grepCmdGroupCare,
};

/// What [command] does, in the app's language.
String commandText(AppLocalizations l10n, KnownCommand command) {
  if (command.setting case final RepeaterSetting setting) {
    final name = settingTitle(l10n, setting);
    return command.command.startsWith('get ')
        ? l10n.grepCmdRead(name)
        : l10n.grepCmdChange(name);
  }
  return switch (command.use!) {
    CommandUse.version => l10n.grepCmdVersion,
    CommandUse.clock => l10n.grepCmdClock,
    CommandUse.clockSync => l10n.grepCmdClockSync,
    CommandUse.advert => l10n.grepCmdAdvert,
    CommandUse.advertNear => l10n.grepCmdAdvertNear,
    CommandUse.publicKey => l10n.grepCmdPublicKey,
    CommandUse.testRadio => l10n.grepCmdTestRadio,
    CommandUse.frequency => l10n.grepCmdChange(l10n.rsetFrequency),
    CommandUse.privateKey => l10n.grepCmdPrivateKey,
    CommandUse.neighbours => l10n.grepCmdNeighbours,
    CommandUse.forgetNeighbour => l10n.grepCmdForgetNeighbour,
    CommandUse.permission => l10n.grepCmdPermission,
    CommandUse.accessList => l10n.grepCmdAccessList,
    CommandUse.regions => l10n.grepCmdRegions,
    CommandUse.regionAdd => l10n.grepCmdRegionAdd,
    CommandUse.regionAllow => l10n.grepCmdRegionAllow,
    CommandUse.regionDeny => l10n.grepCmdRegionDeny,
    CommandUse.regionSave => l10n.grepCmdRegionSave,
    CommandUse.countersClear => l10n.grepCmdCountersClear,
    CommandUse.counters => l10n.grepCmdCounters,
    CommandUse.logStart => l10n.grepCmdLogStart,
    CommandUse.logStop => l10n.grepCmdLogStop,
    CommandUse.logShow => l10n.grepCmdLogShow,
    CommandUse.logErase => l10n.grepCmdLogErase,
    CommandUse.reboot => l10n.grepCmdReboot,
    CommandUse.update => l10n.grepCmdUpdate,
    CommandUse.erase => l10n.grepCmdErase,
  };
}
