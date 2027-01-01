import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/repeater_command_line.dart';
import '../app/repeater_settings.dart';
import '../app/repeater_settings_form.dart';
import '../app/risky_commands.dart';
import '../l10n/l10n.dart';
import '../widgets/light_tap.dart';

/// A repeater's settings as a form, for its admin. Nothing is shown until
/// it has been read from the repeater, and only what changed is sent.
class RepeaterSettingsScreen extends ConsumerStatefulWidget {
  const RepeaterSettingsScreen({
    required this.publicKey,
    required this.name,
    super.key,
  });

  /// The repeater's public key, in hex.
  final String publicKey;
  final String name;

  @override
  ConsumerState<RepeaterSettingsScreen> createState() =>
      _RepeaterSettingsScreenState();
}

class _RepeaterSettingsScreenState
    extends ConsumerState<RepeaterSettingsScreen> {
  bool _advanced = false;

  String get _hex => widget.publicKey;
  RepeaterSettingsForm get _form =>
      ref.read(repeaterSettingsProvider(_hex).notifier);

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _run(Future<CommandReply> Function() ask) async {
    final l10n = context.l10n;
    final reply = await ask();
    if (!mounted) return;
    _say(switch (reply) {
      CommandAnswered(:final text) => l10n.rsetAnswered(text),
      CommandNoReply() => l10n.rsetNoReply,
      CommandNotSent() => l10n.theRadioCouldNotSendIt,
    });
  }

  Future<void> _reboot() async {
    final l10n = context.l10n;
    if (isDestructiveCommand(rebootCommand)) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.cliDestructiveTitle),
          content: Text(
            l10n.cliDestructiveBody(riskyCommandName(rebootCommand)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.cliRunIt),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    final sent = await _form.reboot();
    if (!mounted) return;
    _say(sent ? l10n.rsetRebootSent : l10n.theRadioCouldNotSendIt);
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final state = ref.read(repeaterSettingsProvider(_hex));
    if (state.isChanged(RepeaterSetting.radio)) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.rsetRadioConfirmTitle),
          content: Text(l10n.rsetRadioWarning),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.save),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    final summary = await _form.save();
    if (summary == null || !mounted) return;
    final reboot = await showDialog<bool>(
      context: context,
      builder: (_) => _SummaryDialog(summary: summary),
    );
    if (reboot == true && mounted) await _reboot();
  }

  Future<void> _leave() async {
    final l10n = context.l10n;
    if (ref.read(repeaterSettingsProvider(_hex)).saving != null) {
      _say(l10n.rsetStillSaving);
      return;
    }
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.rsetLeaveTitle),
        content: Text(l10n.rsetLeaveBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.rsetKeepEditing),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.rsetLeave),
          ),
        ],
      ),
    );
    if (leave != true || !mounted) return;
    _form.discard();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(repeaterSettingsProvider(_hex));
    final connected = ref.watch(repeaterCommandLineProvider(_hex)) != null;
    final changed = state.changed;
    final rows = <Widget>[
      _ReadAllCard(
        hex: _hex,
        connected: connected,
        onReadAll: () => _form.readAll(advanced: _advanced),
      ),
      _Heading(l10n.rsetSectionBasics),
      _TextSetting(_hex, RepeaterSetting.name),
      _TextSetting(_hex, RepeaterSetting.adminPassword),
      _AdminAgain(_hex),
      _TextSetting(_hex, RepeaterSetting.guestPassword),
      _TextSetting(_hex, RepeaterSetting.readOnlyPassword),
      _Heading(l10n.rsetRadio),
      _RadioSetting(_hex),
      _TextSetting(_hex, RepeaterSetting.txPower),
      _ToggleSetting(_hex, RepeaterSetting.rxGain),
      _Heading(l10n.rsetSectionPosition),
      _TextSetting(_hex, RepeaterSetting.latitude),
      _TextSetting(_hex, RepeaterSetting.longitude),
      _Heading(l10n.rsetSectionForwarding),
      _ToggleSetting(_hex, RepeaterSetting.repeat),
      _ToggleSetting(_hex, RepeaterSetting.allowReadOnly),
      _ToggleSetting(_hex, RepeaterSetting.multiAcks),
      _ChoiceSetting(_hex, RepeaterSetting.loopDetect),
      _TextSetting(_hex, RepeaterSetting.dutyCycle),
      _TextSetting(_hex, RepeaterSetting.floodMax),
      _Heading(l10n.rsetSectionAdverts),
      _ChoiceSetting(_hex, RepeaterSetting.advertInterval),
      _TextSetting(_hex, RepeaterSetting.floodAdvertInterval),
      _TextSetting(_hex, RepeaterSetting.ownerInfo),
      SwitchListTile(
        key: const Key('rset-advanced'),
        title: Text(l10n.rsetShowAdvanced),
        value: _advanced,
        onChanged: (on) => setState(() => _advanced = on),
      ),
      if (_advanced) ...[
        _TextSetting(_hex, RepeaterSetting.airtimeFactor),
        _ChoiceSetting(_hex, RepeaterSetting.pathHashMode),
        _TextSetting(_hex, RepeaterSetting.txDelay),
        _TextSetting(_hex, RepeaterSetting.directTxDelay),
        _TextSetting(_hex, RepeaterSetting.rxDelay),
        _TextSetting(_hex, RepeaterSetting.interferenceThreshold),
        _TextSetting(_hex, RepeaterSetting.agcResetInterval),
      ],
      _Heading(l10n.rsetActions),
      _Action(
        icon: Icons.campaign_outlined,
        label: l10n.rsetFloodAdvert,
        onTap: connected
            ? () => _run(() => _form.run(floodAdvertCommand))
            : null,
      ),
      _Action(
        icon: Icons.wifi_tethering,
        label: l10n.rsetZeroHopAdvert,
        onTap: connected
            ? () => _run(() => _form.run(zeroHopAdvertCommand))
            : null,
      ),
      _Action(
        icon: Icons.schedule,
        label: l10n.rsetSyncClock,
        onTap: connected ? () => _run(_form.syncClock) : null,
      ),
      _Action(
        icon: Icons.restart_alt,
        label: l10n.reboot,
        onTap: connected ? _reboot : null,
      ),
      const SizedBox(height: 24),
    ];
    final wrong = [
      for (final s in changed)
        if (state.problem(s) != null ||
            (s == RepeaterSetting.adminPassword && state.adminMismatch))
          settingTitle(l10n, s),
    ];
    return PopScope(
      canPop: changed.isEmpty && state.saving == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.rsetTitle),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(24),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(widget.name),
            ),
          ),
        ),
        body: ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          itemCount: rows.length,
          itemBuilder: (_, i) => rows[i],
        ),
        bottomNavigationBar: changed.isEmpty && state.saving == null
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (wrong.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            l10n.rsetFixFirst(wrong.join(', ')),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      FilledButton(
                        key: const Key('rset-save'),
                        onPressed: !connected || state.busy || wrong.isNotEmpty
                            ? null
                            : _save,
                        child: Text(switch (state.saving) {
                          (:final done, :final total) => l10n.rsetSaving(
                            done,
                            total,
                          ),
                          null => l10n.rsetSaveChanges(changed.length),
                        }),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

/// The name of [setting] in the app's language.
String settingTitle(AppLocalizations l10n, RepeaterSetting setting) =>
    switch (setting) {
      RepeaterSetting.name => l10n.name,
      RepeaterSetting.adminPassword => l10n.rsetAdminPassword,
      RepeaterSetting.guestPassword => l10n.rsetGuestPassword,
      RepeaterSetting.readOnlyPassword => l10n.rsetReadOnlyPassword,
      RepeaterSetting.radio => l10n.rsetRadio,
      RepeaterSetting.txPower => l10n.rsetTxPower,
      RepeaterSetting.rxGain => l10n.rsetRxGain,
      RepeaterSetting.latitude => l10n.latitude,
      RepeaterSetting.longitude => l10n.longitude,
      RepeaterSetting.repeat => l10n.rsetRepeat,
      RepeaterSetting.allowReadOnly => l10n.rsetAllowReadOnly,
      RepeaterSetting.multiAcks => l10n.rsetMultiAcks,
      RepeaterSetting.loopDetect => l10n.rsetLoopDetect,
      RepeaterSetting.dutyCycle => l10n.rsetDutyCycle,
      RepeaterSetting.airtimeFactor => l10n.rsetAirtimeFactor,
      RepeaterSetting.advertInterval => l10n.rsetAdvertInterval,
      RepeaterSetting.floodAdvertInterval => l10n.rsetFloodAdvertInterval,
      RepeaterSetting.floodMax => l10n.rsetFloodMax,
      RepeaterSetting.ownerInfo => l10n.rsetOwnerInfo,
      RepeaterSetting.pathHashMode => l10n.rsetPathHashMode,
      RepeaterSetting.txDelay => l10n.rsetTxDelay,
      RepeaterSetting.directTxDelay => l10n.rsetDirectTxDelay,
      RepeaterSetting.rxDelay => l10n.rsetRxDelay,
      RepeaterSetting.interferenceThreshold => l10n.rsetIntThresh,
      RepeaterSetting.agcResetInterval => l10n.rsetAgcReset,
    };

/// [problem] in words.
String problemText(AppLocalizations l10n, SettingProblem problem) =>
    switch (problem.kind) {
      SettingProblemKind.empty => l10n.rsetErrEmpty,
      SettingProblemKind.notNumber => l10n.rsetErrNumber,
      SettingProblemKind.notWhole => l10n.rsetErrWhole,
      SettingProblemKind.tooLong => l10n.rsetErrTooLong,
      SettingProblemKind.tooLow => l10n.rsetErrTooLow('${problem.min}'),
      SettingProblemKind.outOfRange => () {
        final range = problem.orOff
            ? l10n.rsetErrRangeOrOff('${problem.min}', '${problem.max}')
            : l10n.rsetErrRange('${problem.min}', '${problem.max}');
        return switch (problem.part) {
          RadioPart.freq => '${l10n.rsetFrequency}: $range',
          RadioPart.sf => '${l10n.rsetSpreading}: $range',
          RadioPart.cr => '${l10n.rsetCodingRate}: $range',
          null => range,
        };
      }(),
      SettingProblemKind.notMultiple => l10n.rsetErrStep(problem.step ?? 1),
      SettingProblemKind.badBandwidth => l10n.rsetErrBandwidth,
      SettingProblemKind.radioIncomplete => l10n.rsetErrRadioAll,
    };

/// What the repeater said about one failed change.
String failureText(AppLocalizations l10n, SaveFailure failure) {
  final title = settingTitle(l10n, failure.setting);
  return switch (failure.kind) {
    SaveFailureKind.refused => l10n.rsetFailReply(title, failure.detail),
    SaveFailureKind.noReply => l10n.rsetFailTimeout(title),
    SaveFailureKind.notSent => l10n.rsetFailNotSent(title),
    SaveFailureKind.differs => l10n.rsetFailDiffers(title, failure.detail),
  };
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 4),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(label),
    enabled: onTap != null,
    onTap: onTap,
  );
}

class _ReadAllCard extends ConsumerWidget {
  const _ReadAllCard({
    required this.hex,
    required this.connected,
    required this.onReadAll,
  });

  final String hex;
  final bool connected;
  final VoidCallback onReadAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final state = ref.watch(repeaterSettingsProvider(hex));
    final reading = state.readingAll;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(connected ? l10n.rsetIntro : l10n.connectToTheRadioFirst),
            const SizedBox(height: 8),
            if (reading != null) ...[
              LinearProgressIndicator(
                value: reading.total == 0 ? null : reading.done / reading.total,
              ),
              const SizedBox(height: 8),
              Text(l10n.rsetReadingProgress(reading.done, reading.total)),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: ref
                      .read(repeaterSettingsProvider(hex).notifier)
                      .stopReading,
                  child: Text(l10n.stop),
                ),
              ),
            ] else ...[
              if (state.readAllGaveUp)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(l10n.rsetReadGaveUp),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonalIcon(
                  key: const Key('rset-read-all'),
                  onPressed: connected && !state.busy ? onReadAll : null,
                  icon: const Icon(Icons.download_outlined),
                  label: Text(l10n.rsetReadAll),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The frame every setting sits in: its name, a way to read it again,
/// the control, and a line on where it stands.
class _SettingFrame extends ConsumerWidget {
  const _SettingFrame({
    required this.hex,
    required this.setting,
    required this.child,
    this.help,
  });

  final String hex;
  final RepeaterSetting setting;
  final Widget child;
  final String? help;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final state = ref.watch(repeaterSettingsProvider(hex));
    final field = state.field(setting);
    final connected = ref.watch(repeaterCommandLineProvider(hex)) != null;
    final title = settingTitle(l10n, setting);
    final changed = state.isChanged(setting);
    final (String? status, bool bad) = switch (field) {
      SettingField(status: ReadStatus.reading) => (l10n.rsetReading, false),
      SettingField(:final failure?) => (failureText(l10n, failure), true),
      _ when changed => (l10n.rsetChanged, false),
      _ when !setting.readable => (l10n.rsetPasswordHelp, false),
      SettingField(status: ReadStatus.unread) => (l10n.rsetNotReadYet, false),
      SettingField(status: ReadStatus.noReply) => (l10n.rsetNoReply, true),
      SettingField(status: ReadStatus.notSent) => (
        l10n.theRadioCouldNotSendIt,
        true,
      ),
      SettingField(status: ReadStatus.refused, :final reply) => (
        l10n.rsetAnswered(reply ?? ''),
        true,
      ),
      SettingField(unconfirmed: true) => (l10n.rsetNotChecked, false),
      SettingField(late: true) => (l10n.rsetLate, false),
      _ => (null, false),
    };
    return Padding(
      key: Key('rset-${setting.name}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
              if (setting.readable)
                IconButton(
                  key: Key('rset-read-${setting.name}'),
                  tooltip: l10n.rsetReadOne(title),
                  onPressed:
                      connected &&
                          field.status != ReadStatus.reading &&
                          state.saving == null
                      ? () => ref
                            .read(repeaterSettingsProvider(hex).notifier)
                            .read(setting)
                      : null,
                  icon: field.status == ReadStatus.reading
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
            ],
          ),
          child,
          if (help case final help?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(help, style: theme.textTheme.bodySmall),
            ),
          if (status != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                status,
                key: Key('rset-status-${setting.name}'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: bad ? theme.colorScheme.error : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String? _helpFor(AppLocalizations l10n, RepeaterSetting setting) =>
    switch (setting) {
      RepeaterSetting.floodAdvertInterval ||
      RepeaterSetting.interferenceThreshold ||
      RepeaterSetting.agcResetInterval => l10n.rsetZeroIsOff,
      RepeaterSetting.pathHashMode => l10n.rsetPathHashHelp,
      RepeaterSetting.loopDetect =>
        '${l10n.rsetLoopOffHelp}\n${l10n.rsetLoopMinimalHelp}\n'
            '${l10n.rsetLoopModerateHelp}\n${l10n.rsetLoopStrictHelp}',
      _ => null,
    };

/// A setting typed as text or a number.
class _TextSetting extends ConsumerStatefulWidget {
  _TextSetting(this.hex, this.setting) : super(key: ValueKey(setting));

  final String hex;
  final RepeaterSetting setting;

  @override
  ConsumerState<_TextSetting> createState() => _TextSettingState();
}

class _TextSettingState extends ConsumerState<_TextSetting> {
  late final TextEditingController _text;

  @override
  void initState() {
    super.initState();
    final field = ref
        .read(repeaterSettingsProvider(widget.hex))
        .field(widget.setting);
    _text = TextEditingController(text: field.draft ?? field.value ?? '');
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final setting = widget.setting;
    final provider = repeaterSettingsProvider(widget.hex);
    // A fresh reading, a save or a discard replaces what the box shows.
    ref.listen(provider.select((s) => s.field(setting)), (_, next) {
      final shown = next.value ?? '';
      if (next.draft == null && _text.text != shown) _text.text = shown;
    });
    final state = ref.watch(provider);
    final problem = state.problem(setting);
    final secret = setting.kind == SettingKind.secret;
    final lines = setting.kind == SettingKind.lines;
    final number =
        setting.kind == SettingKind.whole ||
        setting.kind == SettingKind.decimal;
    return _SettingFrame(
      hex: widget.hex,
      setting: setting,
      help: _helpFor(l10n, setting),
      child: Semantics(
        label: settingTitle(l10n, setting),
        child: TextField(
          key: Key('rset-field-${setting.name}'),
          controller: _text,
          enabled: state.saving == null,
          obscureText: secret,
          autocorrect: false,
          enableSuggestions: !secret,
          minLines: lines ? 2 : 1,
          maxLines: lines ? 4 : 1,
          keyboardType: number
              ? const TextInputType.numberWithOptions(
                  signed: true,
                  decimal: true,
                )
              : lines
              ? TextInputType.multiline
              : TextInputType.text,
          onChanged: (text) => ref.read(provider.notifier).edit(setting, text),
          decoration: InputDecoration(
            isDense: true,
            border: const OutlineInputBorder(),
            errorText: problem == null ? null : problemText(l10n, problem),
            errorMaxLines: 3,
          ),
        ),
      ),
    );
  }
}

/// The admin password typed a second time, shown once the first is.
class _AdminAgain extends ConsumerStatefulWidget {
  const _AdminAgain(this.hex) : super(key: const ValueKey('rset-admin-again'));

  final String hex;

  @override
  ConsumerState<_AdminAgain> createState() => _AdminAgainState();
}

class _AdminAgainState extends ConsumerState<_AdminAgain> {
  late final TextEditingController _text;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(
      text: ref.read(repeaterSettingsProvider(widget.hex)).adminAgain,
    );
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = repeaterSettingsProvider(widget.hex);
    ref.listen(provider.select((s) => s.adminAgain), (_, next) {
      if (_text.text != next) _text.text = next;
    });
    final state = ref.watch(provider);
    if (!state.isChanged(RepeaterSetting.adminPassword)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
        key: const Key('rset-field-adminAgain'),
        controller: _text,
        enabled: state.saving == null,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: ref.read(provider.notifier).editAdminAgain,
        decoration: InputDecoration(
          isDense: true,
          border: const OutlineInputBorder(),
          labelText: l10n.rsetAdminPasswordAgain,
          errorText: state.adminMismatch ? l10n.rsetErrMismatch : null,
          errorMaxLines: 3,
        ),
      ),
    );
  }
}

/// An on or off setting. Neither is picked until it has been read.
class _ToggleSetting extends ConsumerWidget {
  _ToggleSetting(this.hex, this.setting) : super(key: ValueKey(setting));

  final String hex;
  final RepeaterSetting setting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final provider = repeaterSettingsProvider(hex);
    final state = ref.watch(provider);
    final field = state.field(setting);
    final now = field.draft ?? field.value;
    return _SettingFrame(
      hex: hex,
      setting: setting,
      child: Wrap(
        key: Key('rset-field-${setting.name}'),
        spacing: 8,
        children: [
          for (final (value, label) in [('on', l10n.rsetOn), ('off', l10n.off)])
            ChoiceChip(
              key: Key('rset-field-${setting.name}-$value'),
              label: Text(label),
              selected: now == value,
              onSelected: ticked(
                state.saving != null
                    ? null
                    : (picked) => ref
                          .read(provider.notifier)
                          .edit(setting, picked ? value : null),
              ),
            ),
        ],
      ),
    );
  }
}

/// A setting picked from a short list.
class _ChoiceSetting extends ConsumerWidget {
  _ChoiceSetting(this.hex, this.setting) : super(key: ValueKey(setting));

  final String hex;
  final RepeaterSetting setting;

  String _label(AppLocalizations l10n, String option) => switch (setting) {
    RepeaterSetting.loopDetect => switch (option) {
      'off' => l10n.off,
      'minimal' => l10n.rsetLoopMinimal,
      'moderate' => l10n.rsetLoopModerate,
      'strict' => l10n.rsetLoopStrict,
      _ => option,
    },
    RepeaterSetting.pathHashMode => switch (option) {
      '0' => l10n.pathFilterWidth1,
      '1' => l10n.pathFilterWidth2,
      '2' => l10n.pathFilterWidth3,
      _ => option,
    },
    RepeaterSetting.advertInterval =>
      option == '0' ? l10n.off : l10n.rsetMinutes(option),
    _ => option,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final provider = repeaterSettingsProvider(hex);
    final state = ref.watch(provider);
    final field = state.field(setting);
    final options = setting.options(field.value);
    final now = field.draft ?? field.value;
    final picked = now == null
        ? null
        : options.where((o) => setting.sameValue(o, now)).firstOrNull;
    return _SettingFrame(
      hex: hex,
      setting: setting,
      help: _helpFor(l10n, setting),
      child: DropdownButtonFormField<String>(
        key: Key('rset-field-${setting.name}-${picked ?? ''}'),
        initialValue: picked,
        isExpanded: true,
        hint: Text(l10n.rsetNotReadYet),
        decoration: const InputDecoration(
          isDense: true,
          border: OutlineInputBorder(),
        ),
        items: [
          for (final o in options)
            DropdownMenuItem(value: o, child: Text(_label(l10n, o))),
        ],
        onChanged: state.saving != null
            ? null
            : (o) => ref.read(provider.notifier).edit(setting, o),
      ),
    );
  }
}

/// Frequency, bandwidth, spreading factor and coding rate, saved together.
class _RadioSetting extends ConsumerStatefulWidget {
  const _RadioSetting(this.hex)
    : super(key: const ValueKey(RepeaterSetting.radio));

  final String hex;

  @override
  ConsumerState<_RadioSetting> createState() => _RadioSettingState();
}

class _RadioSettingState extends ConsumerState<_RadioSetting> {
  final _freq = TextEditingController();
  String? _bw;
  String? _sf;
  String? _cr;

  @override
  void initState() {
    super.initState();
    final field = ref
        .read(repeaterSettingsProvider(widget.hex))
        .field(RepeaterSetting.radio);
    _show(field.draft ?? field.value);
  }

  @override
  void dispose() {
    _freq.dispose();
    super.dispose();
  }

  void _show(String? radio) {
    final parts = (radio ?? ',,,').split(',');
    String? part(int i) =>
        i < parts.length && parts[i].trim().isNotEmpty ? parts[i].trim() : null;
    final freq = part(0) ?? '';
    if (_freq.text != freq) _freq.text = freq;
    _bw = part(1);
    _sf = part(2);
    _cr = part(3);
  }

  void _edit() {
    final all = [_freq.text.trim(), _bw ?? '', _sf ?? '', _cr ?? ''];
    ref
        .read(repeaterSettingsProvider(widget.hex).notifier)
        .edit(
          RepeaterSetting.radio,
          all.every((p) => p.isEmpty) ? null : all.join(','),
        );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    const setting = RepeaterSetting.radio;
    final provider = repeaterSettingsProvider(widget.hex);
    ref.listen(provider.select((s) => s.field(setting)), (_, next) {
      if (next.draft == null) setState(() => _show(next.value));
    });
    final state = ref.watch(provider);
    final field = state.field(setting);
    final problem = state.problem(setting);
    final read = radioParts(field.value);
    final bandwidths = [
      for (final b in radioBandwidths) trimNumber(b),
      if (read != null && !radioBandwidths.contains(read.bandwidth))
        trimNumber(read.bandwidth),
    ];
    final frequency = double.tryParse(_freq.text.trim()) ?? read?.frequency;
    final enabled = state.saving == null;
    InputDecoration box(String label) => InputDecoration(
      isDense: true,
      border: const OutlineInputBorder(),
      labelText: label,
    );
    return _SettingFrame(
      hex: widget.hex,
      setting: setting,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('rset-field-radio-freq'),
            controller: _freq,
            enabled: enabled,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => _edit(),
            decoration: box(l10n.rsetFrequency),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: Key('rset-field-radio-bw-${_bw ?? ''}'),
            initialValue: bandwidths.contains(_bw) ? _bw : null,
            isExpanded: true,
            hint: Text(l10n.rsetNotReadYet),
            decoration: box(l10n.rsetBandwidth),
            items: [
              for (final b in bandwidths)
                DropdownMenuItem(value: b, child: Text(b)),
            ],
            onChanged: enabled
                ? (b) {
                    setState(() => _bw = b);
                    _edit();
                  }
                : null,
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: Key('rset-field-radio-sf-${_sf ?? ''}'),
            initialValue: _sf,
            isExpanded: true,
            hint: Text(l10n.rsetNotReadYet),
            decoration: box(l10n.rsetSpreading),
            items: [
              for (var sf = 5; sf <= 12; sf++)
                DropdownMenuItem(value: '$sf', child: Text('$sf')),
              if (_sf case final odd?
                  when (int.tryParse(odd) ?? 0) < 5 ||
                      (int.tryParse(odd) ?? 0) > 12)
                DropdownMenuItem(value: odd, child: Text(odd)),
            ],
            onChanged: enabled
                ? (sf) {
                    setState(() => _sf = sf);
                    _edit();
                  }
                : null,
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: Key('rset-field-radio-cr-${_cr ?? ''}'),
            initialValue: _cr,
            isExpanded: true,
            hint: Text(l10n.rsetNotReadYet),
            decoration: box(l10n.rsetCodingRate),
            items: [
              for (var cr = 5; cr <= 8; cr++)
                DropdownMenuItem(value: '$cr', child: Text('4/$cr')),
              if (_cr case final odd?
                  when (int.tryParse(odd) ?? 0) < 5 ||
                      (int.tryParse(odd) ?? 0) > 8)
                DropdownMenuItem(value: odd, child: Text(odd)),
            ],
            onChanged: enabled
                ? (cr) {
                    setState(() => _cr = cr);
                    _edit();
                  }
                : null,
          ),
          if (problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                problemText(l10n, problem),
                key: const Key('rset-radio-problem'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          if (frequency != null && inSharedBand(frequency))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l10n.rsetRadioBandNotice,
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (state.isChanged(setting))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l10n.rsetRadioWarning,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SummaryDialog extends StatelessWidget {
  const _SummaryDialog({required this.summary});

  final SaveSummary summary;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = summary;
    final headline = s.failures.isNotEmpty
        ? l10n.rsetSomeFailed
        : s.rebootNeeded
        ? l10n.rsetRebootNeeded
        : s.unconfirmed.isNotEmpty
        ? l10n.rsetUnconfirmed(s.unconfirmed.length)
        : l10n.rsetAllConfirmed;
    return AlertDialog(
      key: const Key('rset-summary'),
      title: Text(headline),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final f in s.failures)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(failureText(l10n, f)),
              ),
            if (s.failures.isNotEmpty && s.rebootNeeded)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(l10n.rsetRebootNeeded),
              ),
            if (s.failures.isNotEmpty && s.unconfirmed.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(l10n.rsetUnconfirmed(s.unconfirmed.length)),
              ),
            if (s.failures.isEmpty &&
                s.rebootNeeded &&
                s.unconfirmed.isNotEmpty)
              Text(l10n.rsetUnconfirmed(s.unconfirmed.length)),
            if (s.unconfirmed.isNotEmpty)
              Text(
                s.unconfirmed.map((u) => settingTitle(l10n, u)).join(', '),
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
      ),
      actions: [
        if (s.rebootNeeded)
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.rsetRebootNow),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.close),
        ),
      ],
    );
  }
}
