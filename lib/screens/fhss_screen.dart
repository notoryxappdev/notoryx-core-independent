import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/fhss.dart';
import '../app/radio_check.dart';
import '../l10n/l10n.dart';

/// Frequency hopping for the connected radio, on firmware built with it.
/// The radio does the hopping; this screen only sends it text commands
/// through its command line and shows what it answers.
class FhssScreen extends ConsumerWidget {
  const FhssScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(connectionProvider);
    if (state is! Connected) {
      return Scaffold(
        appBar: AppBar(title: Text(context.l10n.fhssTitle)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(context.l10n.connectToTheRadioFirst),
          ),
        ),
      );
    }
    // A new connection starts the screen again with that radio's answers.
    return FhssSettingsView(
      key: ObjectKey(state.sync),
      run: (command) async {
        // Asked for now: the page may be gone when the radio answers.
        final container = ProviderScope.containerOf(context, listen: false);
        final reply = await state.sync.runRadioCommand(command);
        if (!command.startsWith('get ')) {
          container.invalidate(radioHoppingProvider);
        }
        return reply;
      },
    );
  }
}

/// The hopping settings themselves. [run] sends one command to the radio's
/// command line and returns its reply, so tests can stand in for the radio.
class FhssSettingsView extends StatefulWidget {
  const FhssSettingsView({super.key, required this.run});

  final Future<String> Function(String command) run;

  @override
  State<FhssSettingsView> createState() => _FhssSettingsViewState();
}

class _FhssSettingsViewState extends State<FhssSettingsView> {
  static const _pollEvery = Duration(seconds: 2);
  static const _pollFor = Duration(seconds: 60);

  final _count = TextEditingController();
  final _low = TextEditingController();
  final _high = TextEditingController();
  final _bandwidth = TextEditingController();
  final _orderSeed = TextEditingController();
  final _spacingSeed = TextEditingController();
  int _sf = FhssPlan.firmwareDefault.sf;
  int _cr = FhssPlan.firmwareDefault.cr;
  FhssMode _mode = FhssMode.auto;

  FhssStatus? _status;

  /// Whether the firmware keeps to the US rules, or null when it has no
  /// switch for them.
  bool? _rules;
  bool _loading = true;

  /// Whether a change is being sent.
  bool _busy = false;

  /// What went wrong with the last change, in the radio's words if it
  /// gave any.
  String? _failure;

  /// Ends when the last command sent has been answered, so the next one
  /// waits its turn.
  Future<void> _lastCommand = Future<void>.value();
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    // A radio still looking for the mesh is followed until it locks.
    _refresh().then((hops) {
      if (!mounted) return;
      _startPolling();
      if (hops) unawaited(_readRules());
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _count.dispose();
    _low.dispose();
    _high.dispose();
    _bandwidth.dispose();
    _orderSeed.dispose();
    _spacingSeed.dispose();
    super.dispose();
  }

  /// Sends [command] once every earlier command has been answered.
  Future<String> _send(String command) {
    final reply = _lastCommand.then((_) => widget.run(command));
    _lastCommand = reply.then<void>((_) {}, onError: (Object _) {});
    return reply;
  }

  /// Asks the radio where it is. Returns false when it gave no usable
  /// answer.
  Future<bool> _refresh() async {
    FhssStatus? status;
    try {
      status = FhssStatus.tryParse(await _send(FhssPlan.getCommand));
    } on Exception {
      status = null;
    }
    if (!mounted) return false;
    setState(() {
      _loading = false;
      if (status != null) {
        // The form is only filled the first time, to keep what was typed.
        if (_status == null) _fill(status);
        _status = status;
      }
    });
    return status != null;
  }

  /// Asks for the switch for the US rules, which not all firmware has.
  Future<void> _readRules() async {
    bool? rules;
    try {
      rules = parseFhssRules(await _send(fhssRulesCommand));
    } on Exception {
      rules = null;
    }
    if (mounted) setState(() => _rules = rules);
  }

  Future<void> _setRules(bool on) async {
    await _change([setFhssRulesCommand(on: on)]);
    // Shown as the radio has it now, whatever it said to the change.
    if (mounted) await _readRules();
  }

  Future<void> _reload() async {
    setState(() {
      if (_status == null) _loading = true;
      _failure = null;
    });
    if (await _refresh() && mounted) await _readRules();
  }

  void _fill(FhssStatus status) {
    _showPlan(status.plan);
    if (status.active) _mode = status.mode;
  }

  void _showPlan(FhssPlan plan) {
    _count.text = '${plan.count}';
    _low.text = FhssPlan.trimThousandths(plan.lowKhz);
    _high.text = FhssPlan.trimThousandths(plan.highKhz);
    _bandwidth.text = FhssPlan.trimThousandths(plan.bwHz);
    _orderSeed.text = '${plan.orderSeed}';
    _spacingSeed.text = '${plan.spacingSeed}';
    _sf = plan.sf;
    _cr = plan.cr;
  }

  /// The plan as typed. A field that isn't a number becomes a value the
  /// plan's own check refuses, so the message names that field.
  FhssPlan get _edited {
    int whole(TextEditingController c, int bad) {
      final text = c.text.trim();
      return RegExp(r'^\d{1,10}$').hasMatch(text) ? int.parse(text) : bad;
    }

    return FhssPlan(
      count: whole(_count, 0),
      orderSeed: whole(_orderSeed, -1),
      spacingSeed: whole(_spacingSeed, -1),
      lowKhz: FhssPlan.parseThousandths(_low.text) ?? 0,
      highKhz: FhssPlan.parseThousandths(_high.text) ?? 0,
      bwHz: FhssPlan.parseThousandths(_bandwidth.text) ?? 0,
      sf: _sf,
      cr: _cr,
    );
  }

  Future<void> _apply() async {
    final plan = _edited;
    if (plan.error != null || _busy) return;
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.fhssApplyTitle),
        content: Text(l10n.fhssApplyBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('fhss-apply-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.apply),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final mode = _mode;
    final done = await _change([
      plan.setCommand,
      // A new plan always starts in automatic mode.
      if (mode != FhssMode.auto) FhssPlan.modeCommand(mode),
    ]);
    if (done) _startPolling();
  }

  Future<void> _turnOff() => _change([FhssPlan.modeCommand(FhssMode.off)]);

  /// Sends [commands] in order, stopping at the first the radio refuses,
  /// then reads the status again. Returns whether all were accepted.
  Future<bool> _change(List<String> commands) async {
    final l10n = context.l10n;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _failure = null;
    });
    String? failure;
    for (final command in commands) {
      try {
        final reply = await _send(command);
        if (!fhssReplyOk(reply)) failure = reply.trim();
      } on Exception {
        failure = l10n.fhssNoReply;
      }
      if (failure != null) break;
    }
    if (mounted) await _refresh();
    if (!mounted) return false;
    setState(() {
      _busy = false;
      _failure = failure;
    });
    return failure == null;
  }

  /// Watches the radio find the schedule after a change.
  void _startPolling() {
    _poll?.cancel();
    if (!_stillSettling) return;
    final most = _pollFor.inSeconds ~/ _pollEvery.inSeconds;
    var asked = 0;
    var asking = false;
    _poll = Timer.periodic(_pollEvery, (timer) async {
      if (++asked >= most) timer.cancel();
      if (asking) return;
      asking = true;
      await _refresh();
      asking = false;
      if (!mounted || !_stillSettling) timer.cancel();
    });
  }

  /// Whether the radio is hopping but hasn't found the schedule yet.
  bool get _stillSettling {
    final status = _status;
    return status != null && status.active && !status.lock.onSchedule;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.fhssTitle),
        actions: [
          IconButton(
            key: const ValueKey('fhss-refresh'),
            tooltip: l10n.refresh,
            onPressed: _loading || _busy ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: _busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: SafeArea(
        child: switch ((_loading, _status)) {
          (true, _) => const Center(child: CircularProgressIndicator()),
          (false, null) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(l10n.fhssUnsupported, textAlign: TextAlign.center),
            ),
          ),
          (false, final status?) => _form(context, status),
        },
      ),
    );
  }

  Widget _form(BuildContext context, FhssStatus status) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final plan = _edited;
    final error = plan.error;
    final advisories = error == null ? plan.advisories : const <FhssAdvisory>[];
    const numeric = TextInputType.numberWithOptions(decimal: true);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          children: [
            _Section(l10n.status),
            _Info(
              l10n.fhssSchedule,
              _lockText(l10n, status.lock),
              key: const ValueKey('fhss-lock'),
            ),
            ListTile(
              dense: true,
              title: Text(l10n.fhssSavedPlan),
              subtitle: Text(status.plan.text),
            ),
            if (status.active) ...[
              if (status.slot case final slot?) _Info(l10n.fhssSlot, '$slot'),
              if (status.frequencyHz case final hz?)
                _Info(
                  l10n.fhssFrequency,
                  l10n.fhssMhzValue((hz / 1000000).toStringAsFixed(3)),
                ),
            ],

            _Section(l10n.fhssPlan),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    key: const ValueKey('fhss-preset-us50'),
                    onPressed: () => setState(() => _showPlan(FhssPlan.us50)),
                    child: Text(l10n.fhssPresetUs50),
                  ),
                  OutlinedButton(
                    key: const ValueKey('fhss-preset-default'),
                    onPressed: () =>
                        setState(() => _showPlan(FhssPlan.firmwareDefault)),
                    child: Text(l10n.fhssPresetDefault),
                  ),
                ],
              ),
            ),
            _field(
              'fhss-count',
              _count,
              l10n.fhssChannelCount,
              TextInputType.number,
            ),
            _field('fhss-low', _low, l10n.fhssLowMhz, numeric),
            _field('fhss-high', _high, l10n.fhssHighMhz, numeric),
            _field(
              'fhss-bandwidth',
              _bandwidth,
              l10n.fhssBandwidthKhz,
              numeric,
            ),
            _picker<int>('fhss-sf', l10n.spreadingFactor, _sf, {
              for (var i = 5; i <= 12; i++) i: 'SF$i',
              // A value the radio reports from outside the list.
              if (_sf < 5 || _sf > 12) _sf: 'SF$_sf',
            }, (v) => setState(() => _sf = v)),
            _picker<int>('fhss-cr', l10n.codingRate, _cr, {
              for (var i = 5; i <= 8; i++) i: '4/$i',
              if (_cr < 5 || _cr > 8) _cr: '4/$_cr',
            }, (v) => setState(() => _cr = v)),
            _picker<FhssMode>('fhss-mode', l10n.fhssMode, _mode, {
              FhssMode.auto: l10n.fhssModeAuto,
              FhssMode.follow: l10n.fhssModeFollow,
              FhssMode.leader: l10n.fhssLeader,
            }, (v) => setState(() => _mode = v)),
            ExpansionTile(
              key: const ValueKey('fhss-advanced'),
              title: Text(l10n.fhssAdvanced),
              children: [
                _field(
                  'fhss-order-seed',
                  _orderSeed,
                  l10n.fhssOrderSeed,
                  TextInputType.number,
                ),
                _field(
                  'fhss-spacing-seed',
                  _spacingSeed,
                  l10n.fhssSpacingSeed,
                  TextInputType.number,
                ),
                const SizedBox(height: 8),
              ],
            ),

            if (error == null) ...[
              _Info(
                l10n.fhssChannelSpacing,
                l10n.fhssKhzValue(FhssPlan.trimThousandths(plan.spacingHz)),
              ),
              _Info(
                l10n.fhssCycleTime,
                l10n.fhssSecondsValue(
                  FhssPlan.trimThousandths(plan.cycle.inMilliseconds),
                ),
              ),
              _Info(
                l10n.fhssMaxPacket,
                l10n.fhssBytesValue(plan.maxBytesInSlot),
              ),
            ] else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(
                  _errorText(l10n, error),
                  key: const ValueKey('fhss-plan-error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            if (_rules case final on?)
              SwitchListTile(
                key: const ValueKey('fhss-rules'),
                title: Text(l10n.gautFhssRules),
                subtitle: Text(l10n.gautFhssRulesHelp),
                value: on,
                onChanged: _busy ? null : _setRules,
              ),
            if (advisories.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.fhssAdvisoryIntro,
                      style: theme.textTheme.bodySmall,
                    ),
                    for (final advisory in advisories)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 20,
                              color: theme.colorScheme.tertiary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(_advisoryText(l10n, advisory, plan)),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            if (_failure case final failure?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(
                  failure,
                  key: const ValueKey('fhss-failure'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton(
                    key: const ValueKey('fhss-apply'),
                    onPressed: error != null || _busy ? null : _apply,
                    child: Text(l10n.apply),
                  ),
                  if (status.active)
                    OutlinedButton(
                      key: const ValueKey('fhss-turn-off'),
                      onPressed: _busy ? null : _turnOff,
                      child: Text(l10n.fhssTurnOff),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(
    String key,
    TextEditingController controller,
    String label,
    TextInputType keyboard,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: TextField(
      key: ValueKey(key),
      controller: controller,
      keyboardType: keyboard,
      autocorrect: false,
      decoration: InputDecoration(labelText: label),
      onChanged: (_) => setState(() {}),
    ),
  );

  Widget _picker<T>(
    String key,
    String label,
    T value,
    Map<T, String> options,
    ValueChanged<T> onChanged,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        DropdownButton<T>(
          key: ValueKey(key),
          value: value,
          items: [
            for (final e in options.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ],
    ),
  );
}

String _lockText(AppLocalizations l10n, FhssLock lock) => switch (lock) {
  FhssLock.off => l10n.off,
  FhssLock.search => l10n.fhssLockSearch,
  FhssLock.tentative => l10n.fhssLockTentative,
  FhssLock.locked => l10n.fhssLockLocked,
  FhssLock.originating => l10n.fhssLockOriginating,
  FhssLock.leader => l10n.fhssLeader,
};

String _errorText(AppLocalizations l10n, FhssPlanError error) =>
    switch (error) {
      FhssPlanError.channelCount => l10n.fhssErrChannelCount,
      FhssPlanError.seed => l10n.fhssErrSeed,
      FhssPlanError.range => l10n.fhssErrRange,
      FhssPlanError.bandwidth => l10n.fhssErrBandwidth,
      FhssPlanError.channelsDoNotFit => l10n.fhssErrChannelsDoNotFit,
      FhssPlanError.spreadingFactor => l10n.fhssErrSpreadingFactor,
      FhssPlanError.codingRate => l10n.fhssErrCodingRate,
      FhssPlanError.spacingSeedNeedsRoom => l10n.fhssErrSpacingSeedNeedsRoom,
    };

String _advisoryText(
  AppLocalizations l10n,
  FhssAdvisory advisory,
  FhssPlan plan,
) => switch (advisory) {
  FhssAdvisory.outsideUsBand => l10n.fhssAdvOutsideUsBand,
  FhssAdvisory.tooFewChannels => l10n.fhssAdvTooFewChannels(
    plan.minimumUsChannels,
  ),
  FhssAdvisory.bandwidthTooWide => l10n.fhssAdvBandwidthTooWide,
  FhssAdvisory.longPackets =>
    plan.maxBytesInSlot == 0
        ? l10n.fhssAdvAllPacketsLong
        : l10n.fhssAdvLongPackets(plan.maxBytesInSlot),
  FhssAdvisory.tightSpacing => l10n.fhssAdvTightSpacing,
};

class _Section extends StatelessWidget {
  const _Section(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Semantics(
      header: true,
      child: Text(title, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}

class _Info extends StatelessWidget {
  const _Info(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    title: Text(label),
    trailing: Text(value, style: Theme.of(context).textTheme.bodyMedium),
  );
}
