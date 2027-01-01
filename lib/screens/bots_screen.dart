import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/automated_text.dart';
import '../app/bot_commands.dart';
import '../app/bot_log.dart';
import '../app/bots.dart';
import '../app/region_tag.dart' show channelMark;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../app/connection.dart';
import '../radio/radio.dart' show NodeType;
import '../widgets/utf8_limit.dart';

/// Turns automatic replies on and off, and edits their rules, the commands
/// that get an answer and their limits.
class BotsScreen extends ConsumerWidget {
  const BotsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final settings = ref.watch(botsProvider).value ?? const BotSettings();
    final notifier = ref.read(botsProvider.notifier);
    final log = ref.watch(botLogProvider).value ?? const [];
    final top = <Widget>[
      SwitchListTile(
        title: Text(l10n.sendAutomaticReplies),
        subtitle: Text(l10n.onlyWhileTheAppIsRunning),
        value: settings.enabled,
        onChanged: notifier.setEnabled,
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Text(l10n.everyReplyUsesAirtimeOtherPeople(botHourlyLimit)),
      ),
      SwitchListTile(
        title: Text(l10n.botCommandsTitle),
        subtitle: Text(l10n.gautBotCommandsSub),
        value: settings.commands,
        onChanged: notifier.setCommands,
      ),
      if (settings.commands) _Commands(settings: settings),
      _Limits(settings: settings),
      const Divider(),
      if (settings.rules.isEmpty)
        ListTile(
          title: Text(l10n.noRulesYet),
          subtitle: Text(l10n.addOneWithTheButton),
        ),
      for (final (i, rule) in settings.rules.indexed)
        _RuleTile(
          key: ValueKey('bot-rule-${rule.id}'),
          rule: rule,
          isFirst: i == 0,
          isLast: i == settings.rules.length - 1,
        ),
      const Divider(),
      _Heading(l10n.gautBotRecent),
      if (log.isEmpty)
        ListTile(title: Text(l10n.gautBotRecentNone))
      else
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextButton(
              onPressed: () =>
                  ref.read(storeProvider).removeSetting(botLogSetting),
              child: Text(l10n.clearLog),
            ),
          ),
        ),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.autoReplies)),
      floatingActionButton: FloatingActionButton(
        tooltip: l10n.addARule,
        onPressed: () => settings.rules.length >= maxBotRules
            ? ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(l10n.ruleFull(maxBotRules))),
              )
            : unawaited(_editRule(context, ref)),
        child: const Icon(Icons.add),
      ),
      body: ListView.builder(
        padding: const EdgeInsets.only(bottom: 88),
        itemCount: top.length + log.length,
        itemBuilder: (_, i) =>
            i < top.length ? top[i] : _LogTile(log[i - top.length]),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}

/// What a command answers with, in a sentence.
String _about(BotCommand c, AppLocalizations l10n) => switch (c) {
  BotCommand.ping => l10n.gautCmdPing,
  BotCommand.trace => l10n.gautCmdTrace,
  BotCommand.signal => l10n.gautCmdSignal,
  BotCommand.battery => l10n.gautCmdBattery,
  BotCommand.nodes => l10n.gautCmdNodes,
  BotCommand.weather => l10n.gautCmdWeather,
  BotCommand.sun => l10n.gautCmdSun,
  BotCommand.moon => l10n.gautCmdMoon,
  BotCommand.dice => l10n.gautCmdDice,
  BotCommand.about => l10n.gautCmdAbout,
  BotCommand.checkin => l10n.gautCmdCheckIn,
  BotCommand.where => l10n.gautCmdWhere,
  BotCommand.distance => l10n.gautCmdDistance,
  BotCommand.help => l10n.gautCmdHelp,
};

/// Which commands get an answer, from whom, where, and in what words.
class _Commands extends ConsumerWidget {
  const _Commands({required this.settings});

  final BotSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider) ?? '';
    final channels = ref.watch(channelsProvider(radioKey)).value ?? const [];
    final notifier = ref.read(botsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(l10n.gautBotWhat),
        for (final c in BotCommand.values)
          CheckboxListTile(
            key: ValueKey('bot-command-${c.name}'),
            title: Text('!${c.name}'),
            subtitle: Text(_about(c, l10n)),
            value: settings.answered.contains(c),
            onChanged: (on) => notifier.setAnswered(c, on ?? false),
          ),
        if (settings.answered.contains(BotCommand.about))
          _TextTile(
            command: BotCommand.about,
            text: settings.about,
            empty: l10n.gautBotNoText,
            onSave: (t) => notifier.change((s) => s.copyWith(about: t)),
          ),
        if (settings.answered.contains(BotCommand.checkin))
          _TextTile(
            command: BotCommand.checkin,
            text: settings.checkIn,
            empty: (settings.ownLanguage ? l10n : englishTexts).gautBotCheckIn,
            onSave: (t) => notifier.change((s) => s.copyWith(checkIn: t)),
          ),
        ListTile(
          key: const ValueKey('bot-people'),
          leading: const Icon(Icons.group_outlined),
          title: Text(l10n.gautBotWho),
          subtitle: Text(
            settings.people.isEmpty
                ? l10n.replayEveryone
                : l10n.gautBotWhoSome(settings.people.length),
          ),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => const _PeopleDialog(),
          ),
        ),
        SwitchListTile(
          title: Text(l10n.gautBotLanguage),
          subtitle: Text(l10n.gautBotLanguageHelp),
          value: settings.ownLanguage,
          onChanged: (on) =>
              notifier.change((s) => s.copyWith(ownLanguage: on)),
        ),
        _Heading(l10n.botCommandChannels),
        for (final c in channels)
          if (c.name.isNotEmpty)
            CheckboxListTile(
              title: Text(c.name),
              value: settings.answersIn(
                radioKey,
                c.slot,
                channelMark(c.secret),
              ),
              onChanged: (on) => notifier.setCommandChannel(
                radioKey,
                c.slot,
                on ?? false,
                mark: channelMark(c.secret),
              ),
            ),
      ],
    );
  }
}

/// A text the person writes for one command.
class _TextTile extends StatelessWidget {
  const _TextTile({
    required this.command,
    required this.text,
    required this.empty,
    required this.onSave,
  });

  final BotCommand command;
  final String text;

  /// What is shown when there is no text.
  final String empty;
  final ValueChanged<String> onSave;

  @override
  Widget build(BuildContext context) => ListTile(
    key: ValueKey('bot-text-${command.name}'),
    leading: const Icon(Icons.edit_outlined),
    title: Text(context.l10n.gautBotTextFor('!${command.name}')),
    subtitle: Text(text.isEmpty ? empty : text),
    onTap: () async {
      final written = await showDialog<String>(
        context: context,
        builder: (_) => _TextDialog(command: command, text: text),
      );
      if (written != null) onSave(written);
    },
  );
}

class _TextDialog extends StatefulWidget {
  const _TextDialog({required this.command, required this.text});

  final BotCommand command;
  final String text;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.gautBotTextFor('!${widget.command.name}')),
    content: TextField(
      controller: _text,
      autofocus: true,
      maxLines: null,
      inputFormatters: [Utf8LimitFormatter(maxBotTextBytes)],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.l10n.cancel),
      ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(_text.text.trim()),
        child: Text(context.l10n.save),
      ),
    ],
  );
}

/// The people in the contacts, and those picked before who aren't there.
List<BotPerson> _peopleToPick(WidgetRef ref, Iterable<BotPerson> picked) {
  final contacts =
      ref.watch(contactsProvider(ref.watch(radioKeyProvider) ?? '')).value ??
      const <Contact>[];
  final known = {
    for (final p in picked) p.key: p,
    for (final c in contacts)
      if (c.type == NodeType.chat.value)
        c.publicKey: (key: c.publicKey, name: c.name),
  };
  return [...known.values]
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// Picks who may use the commands.
class _PeopleDialog extends ConsumerWidget {
  const _PeopleDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final picked = ref.watch(botsProvider).value?.people ?? const [];
    final people = _peopleToPick(ref, picked);
    final keys = {for (final p in picked) p.key};
    final full = picked.length >= maxBotPeople;
    return AlertDialog(
      title: Text(l10n.gautBotWho),
      contentPadding: const EdgeInsets.symmetric(vertical: 16),
      content: SizedBox(
        width: 400,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: people.length + 1,
          itemBuilder: (_, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(l10n.gautBotWhoHelp),
              );
            }
            final p = people[i - 1];
            final on = keys.contains(p.key);
            return CheckboxListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text(p.name),
              value: on,
              onChanged: full && !on
                  ? null
                  : (v) => ref
                        .read(botsProvider.notifier)
                        .setPerson(p, v ?? false),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close),
        ),
      ],
    );
  }
}

/// The person's own limits beside the app's.
class _Limits extends ConsumerWidget {
  const _Limits({required this.settings});

  final BotSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final notifier = ref.read(botsProvider.notifier);
    String wait(Duration d) =>
        d == Duration.zero ? l10n.gautBotUsual : l10n.rsetMinutes(d.inMinutes);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Text(l10n.gautBotLimitsHelp),
        ),
        _ChoiceTile<int>(
          key: const ValueKey('bot-per-hour'),
          title: l10n.gautBotPerHour,
          value: settings.perHour,
          choices: botHourChoices,
          label: (n) => '$n',
          onChanged: (n) => notifier.change((s) => s.copyWith(perHour: n)),
        ),
        _ChoiceTile<Duration>(
          key: const ValueKey('bot-direct-wait'),
          title: l10n.gautBotDirectWait,
          value: settings.directWait,
          choices: botWaitChoices,
          label: wait,
          onChanged: (d) => notifier.change((s) => s.copyWith(directWait: d)),
        ),
        _ChoiceTile<Duration>(
          key: const ValueKey('bot-channel-wait'),
          title: l10n.gautBotChannelWait,
          value: settings.channelWait,
          choices: botWaitChoices,
          label: wait,
          onChanged: (d) => notifier.change((s) => s.copyWith(channelWait: d)),
        ),
      ],
    );
  }
}

class _ChoiceTile<T> extends StatelessWidget {
  const _ChoiceTile({
    super.key,
    required this.title,
    required this.value,
    required this.choices,
    required this.label,
    required this.onChanged,
  });

  final String title;
  final T value;
  final List<T> choices;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: ListTile(
      title: Text(title),
      trailing: DropdownButton<T>(
        value: value,
        items: [
          for (final c in [if (!choices.contains(value)) value, ...choices])
            DropdownMenuItem(value: c, child: Text(label(c))),
        ],
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    ),
  );
}

enum _RuleAction { edit, up, down, delete }

/// One rule with its switch, and a menu to change it or its place.
class _RuleTile extends ConsumerWidget {
  const _RuleTile({
    super.key,
    required this.rule,
    required this.isFirst,
    required this.isLast,
  });

  final BotRule rule;
  final bool isFirst;
  final bool isLast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final notifier = ref.read(botsProvider.notifier);
    return ListTile(
      leading: Icon(
        rule.isAway ? Icons.bedtime_outlined : Icons.smart_toy_outlined,
      ),
      title: Text(
        rule.isAway ? l10n.awayMessage : l10n.whenItSays(rule.trigger),
      ),
      subtitle: Text(
        [
          rule.reply,
          [
            rule.onChannels ? l10n.directAndChannels : l10n.directOnly,
            ?rule.from?.name,
          ].join(' · '),
          if (rule.whole) l10n.gautBotWhole,
        ].join('\n'),
      ),
      onTap: () => _editRule(context, ref, rule),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(
            value: rule.on,
            onChanged: (on) => notifier.switchRule(rule.id, on: on),
          ),
          PopupMenuButton<_RuleAction>(
            onSelected: (a) => switch (a) {
              _RuleAction.edit => _editRule(context, ref, rule),
              _RuleAction.up => notifier.moveRule(rule.id, -1),
              _RuleAction.down => notifier.moveRule(rule.id, 1),
              _RuleAction.delete => notifier.removeRule(rule.id),
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _RuleAction.edit,
                child: Text(l10n.gautBotEditRule),
              ),
              if (!isFirst)
                PopupMenuItem(
                  value: _RuleAction.up,
                  child: Text(l10n.cviewMoveUp),
                ),
              if (!isLast)
                PopupMenuItem(
                  value: _RuleAction.down,
                  child: Text(l10n.cviewMoveDown),
                ),
              PopupMenuItem(
                value: _RuleAction.delete,
                child: Text(l10n.deleteRule),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// How an answer went, in words.
String _outcome(BotOutcome o, AppLocalizations l10n) => switch (o) {
  BotOutcome.sent => l10n.gautBotSent,
  BotOutcome.tooSoon => l10n.gautBotTooSoon,
  BotOutcome.limit => l10n.ruleHeldLimit,
  BotOutcome.notAllowed => l10n.gautBotNotAllowed,
  BotOutcome.sos => l10n.ruleHeldSos,
  BotOutcome.busy => l10n.ruleHeldBusy,
  BotOutcome.area => l10n.ruleHeldArea,
  BotOutcome.failed => l10n.gautBotFailed,
};

class _LogTile extends StatelessWidget {
  const _LogTile(this.entry);

  final BotLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final words = MaterialLocalizations.of(context);
    final at = entry.at;
    return ListTile(
      leading: Icon(
        entry.outcome == BotOutcome.sent
            ? Icons.check
            : Icons.pause_circle_outline,
      ),
      title: Text(
        '${entry.who} · ${entry.what.isEmpty ? l10n.awayMessage : entry.what}',
      ),
      subtitle: Text(
        '${_outcome(entry.outcome, l10n)}\n'
        '${words.formatShortDate(at)} '
        '${words.formatTimeOfDay(TimeOfDay.fromDateTime(at))}',
      ),
    );
  }
}

typedef _WrittenRule = ({
  String trigger,
  String reply,
  bool onChannels,
  bool whole,
  BotPerson? from,
});

/// Asks for a new rule, or changes [rule], and saves it.
Future<void> _editRule(
  BuildContext context,
  WidgetRef ref, [
  BotRule? rule,
]) async {
  final notifier = ref.read(botsProvider.notifier);
  final written = await showDialog<_WrittenRule>(
    context: context,
    builder: (_) => _RuleDialog(rule: rule),
  );
  if (written == null) return;
  await notifier.saveRule(
    id: rule?.id,
    trigger: written.trigger,
    reply: written.reply,
    onChannels: written.onChannels,
    whole: written.whole,
    from: written.from,
  );
}

class _RuleDialog extends ConsumerStatefulWidget {
  const _RuleDialog({this.rule});

  final BotRule? rule;

  @override
  ConsumerState<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends ConsumerState<_RuleDialog> {
  late final _trigger = TextEditingController(text: widget.rule?.trigger);
  late final _reply = TextEditingController(text: widget.rule?.reply);
  late bool _channels = widget.rule?.onChannels ?? false;
  late bool _whole = widget.rule?.whole ?? false;
  late BotPerson? _from = widget.rule?.from;

  @override
  void dispose() {
    _trigger.dispose();
    _reply.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final reply = _reply.text.trim();
    final away = _trigger.text.trim().isEmpty;
    // It goes out with the mark for automatic messages in front.
    final fits =
        utf8.encode(taggedAutomatic(reply)).length <= maxDirectTextBytes;
    final people = _peopleToPick(ref, [?_from]);
    return AlertDialog(
      title: Text(widget.rule == null ? l10n.newRule : l10n.gautBotEditRule),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _trigger,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: l10n.whenAMessageSays,
                hintText: l10n.ping,
                helperText: l10n.emptyMakesAnAwayMessageFor,
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.gautBotWhole),
              value: _whole && !away,
              onChanged: away
                  ? null
                  : (v) => setState(() => _whole = v ?? false),
            ),
            DropdownButtonFormField<String>(
              key: const ValueKey('bot-rule-from'),
              isExpanded: true,
              initialValue: _from?.key ?? '',
              decoration: InputDecoration(labelText: l10n.gautBotFrom),
              items: [
                DropdownMenuItem(value: '', child: Text(l10n.replayEveryone)),
                for (final p in people)
                  DropdownMenuItem(value: p.key, child: Text(p.name)),
              ],
              onChanged: (key) => setState(
                () => _from = people.where((p) => p.key == key).firstOrNull,
              ),
            ),
            TextField(
              controller: _reply,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: l10n.replyWith,
                hintText: 'pong {name}, it is {time}',
                errorText: fits ? null : l10n.tooLongForOneMessage,
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.alsoOnChannels),
              value: _channels && !away,
              onChanged: away
                  ? null
                  : (v) => setState(() => _channels = v ?? false),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: reply.isEmpty || !fits
              ? null
              : () => Navigator.of(context).pop((
                  trigger: _trigger.text,
                  reply: reply,
                  onChannels: _channels,
                  whole: _whole,
                  from: _from,
                )),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
