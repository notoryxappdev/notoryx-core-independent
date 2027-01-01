import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/units.dart';
import '../app/connection.dart';
import '../app/live_sensor.dart';
import '../app/telemetry.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';

/// Asks for a node's readings again and again by itself: every so many
/// seconds, a set number of times. The wait starts when the request before
/// it is done, and everything stops when the page is left.
class AutoRefreshCard extends ConsumerStatefulWidget {
  const AutoRefreshCard({
    required this.radioKey,
    required this.nodeKey,
    required this.onAsk,
    super.key,
  });

  /// Null while no radio is known; the choices are then not remembered.
  final String? radioKey;
  final String nodeKey;

  /// Sends one request and finishes when it is answered or given up on.
  final Future<void> Function() onAsk;

  @override
  ConsumerState<AutoRefreshCard> createState() => _AutoRefreshCardState();
}

class _AutoRefreshCardState extends ConsumerState<AutoRefreshCard>
    with AutomaticKeepAliveClientMixin {
  AutoRefreshSettings _settings = autoRefreshDefault;
  bool _running = false;
  int _done = 0;
  int? _finished;
  Timer? _timer;
  Completer<void>? _wait;

  /// Goes up with every start and stop, so a run notices that it is over
  /// even when the next one has begun.
  int _run = 0;

  /// The request that is out now, if any.
  Future<void>? _out;

  /// Scrolling down to the charts must not end it.
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final radioKey = widget.radioKey;
    if (radioKey == null) return;
    final saved = await loadAutoRefresh(
      ref.read(storeProvider),
      radioKey,
      widget.nodeKey,
    );
    if (mounted && !_running) setState(() => _settings = saved);
  }

  @override
  void dispose() {
    _halt();
    super.dispose();
  }

  void _halt() {
    _running = false;
    _run++;
    _timer?.cancel();
    _timer = null;
    final wait = _wait;
    _wait = null;
    if (wait != null && !wait.isCompleted) wait.complete();
  }

  void _set(AutoRefreshSettings next) {
    setState(() => _settings = next);
    final radioKey = widget.radioKey;
    if (radioKey == null) return;
    unawaited(
      saveAutoRefresh(ref.read(storeProvider), radioKey, widget.nodeKey, next),
    );
  }

  /// Sends one request. One that can't be finished, such as when the radio
  /// goes away meanwhile, counts as unanswered.
  Future<void> _askOnce() async {
    final log = ref.read(connectionLogProvider);
    try {
      await widget.onAsk();
    } on Object catch (e) {
      log.add('auto refresh: $e');
    }
  }

  Future<void> _start() async {
    if (_running) return;
    final run = ++_run;
    final total = _settings.times;
    final pause = ref.read(autoRefreshSecondProvider) * _settings.seconds;
    setState(() {
      _running = true;
      _done = 0;
      _finished = null;
    });
    // One from before a stop may still be waiting for its answer.
    await _out;
    if (!mounted || run != _run) return;
    for (var i = 0; i < total; i++) {
      await (_out = _askOnce());
      if (!mounted || run != _run) return;
      setState(() => _done = i + 1);
      if (i + 1 == total) break;
      final wait = _wait = Completer<void>();
      _timer = Timer(pause, () {
        if (!wait.isCompleted) wait.complete();
      });
      await wait.future;
      if (!mounted || run != _run) return;
    }
    _halt();
    setState(() => _finished = total);
  }

  void _stop() {
    _halt();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Card(
      key: const Key('auto-refresh'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.liveAutoTitle,
                style: theme.textTheme.titleMedium,
              ),
            ),
            Text(l10n.liveAutoNote, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Text(l10n.liveAutoEvery(_settings.seconds)),
            Slider(
              key: const Key('auto-refresh-seconds'),
              min: 10,
              max: 300,
              divisions: 29,
              value: _settings.seconds.toDouble(),
              label: l10n.liveAutoEvery(_settings.seconds),
              semanticFormatterCallback: (v) => l10n.liveAutoEvery(v.round()),
              onChanged: _running
                  ? null
                  : (v) => _set((seconds: v.round(), times: _settings.times)),
            ),
            Text(l10n.liveAutoTimes(_settings.times)),
            Slider(
              key: const Key('auto-refresh-times'),
              min: 1,
              max: 10,
              divisions: 9,
              value: _settings.times.toDouble(),
              label: l10n.liveAutoTimes(_settings.times),
              semanticFormatterCallback: (v) => l10n.liveAutoTimes(v.round()),
              onChanged: _running
                  ? null
                  : (v) => _set((seconds: _settings.seconds, times: v.round())),
            ),
            if (_running)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  l10n.liveAutoProgress(_done, _settings.times),
                  key: const Key('auto-refresh-progress'),
                ),
              )
            else if (_finished case final total?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(l10n.liveAutoDone(total)),
              ),
            if (_running)
              OutlinedButton.icon(
                key: const Key('auto-refresh-stop'),
                icon: const Icon(Icons.stop),
                label: Text(l10n.liveAutoStop),
                onPressed: _stop,
              )
            else
              OutlinedButton.icon(
                key: const Key('auto-refresh-start'),
                icon: const Icon(Icons.autorenew),
                label: Text(l10n.liveAutoStart),
                onPressed: _start,
              ),
          ],
        ),
      ),
    );
  }
}

/// A clock time like 14:05, with the day in front when it isn't today.
String liveClock(BuildContext context, DateTime at, DateTime now) {
  final time = TimeOfDay.fromDateTime(at).format(context);
  final sameDay =
      at.year == now.year && at.month == now.month && at.day == now.day;
  if (sameDay) return time;
  final date = MaterialLocalizations.of(context).formatShortMonthDay(at);
  return '$date $time';
}

String _stepText(LiveThreshold t, Units units) =>
    formatStep(t.kind, t.step, units);

/// The readings a sensor is known to have, each with its newest value, from
/// its last few replies ([samples], oldest first). A live update only
/// carries what moved, so the newest reply alone can miss some.
List<LppReading> liveChoices(List<TelemetrySample> samples) {
  final found = <LppReading>[];
  for (final sample in samples.reversed.take(20)) {
    for (final r in decodeLpp(sample.data)) {
      if (!found.any((f) => f.channel == r.channel && f.kind == r.kind)) {
        found.add(r);
      }
    }
  }
  return found..sort((a, b) {
    final byChannel = a.channel.compareTo(b.channel);
    return byChannel != 0 ? byChannel : a.kind.value.compareTo(b.kind.value);
  });
}

/// Live updates from a sensor: pick the readings to watch and how far each
/// must move, start, and see what arrives.
class LiveSensorCard extends ConsumerStatefulWidget {
  const LiveSensorCard({
    required this.nodeKey,
    required this.name,
    required this.readings,
    super.key,
  });

  /// The sensor's public key, hex.
  final String nodeKey;
  final String name;

  /// What the sensor is known to measure (see [liveChoices]); what can be
  /// ticked.
  final List<LppReading> readings;

  @override
  ConsumerState<LiveSensorCard> createState() => _LiveSensorCardState();
}

typedef _ReadingId = ({int channel, LppKind kind});

class _LiveSensorCardState extends ConsumerState<LiveSensorCard>
    with AutomaticKeepAliveClientMixin {
  final _ticked = <_ReadingId>{};
  final _steps = <_ReadingId, double>{};
  int _hours = 1;

  /// What is ticked stays while the page scrolls.
  @override
  bool get wantKeepAlive => true;

  double _step(_ReadingId id) => _steps[id] ?? defaultLiveStep(id.kind);

  List<LiveThreshold> get _chosen => [
    for (final r in widget.readings)
      if (_ticked.contains((channel: r.channel, kind: r.kind)))
        LiveThreshold(
          r.channel,
          r.kind,
          _step((channel: r.channel, kind: r.kind)),
        ),
  ];

  Future<void> _editStep(_ReadingId id, String label) async {
    final step = await showDialog<double>(
      context: context,
      builder: (_) => _StepDialog(
        title: label,
        kind: id.kind,
        units: ref.read(unitsProvider),
        current: _step(id),
      ),
    );
    if (step != null && mounted) setState(() => _steps[id] = step);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final state = ref.watch(liveSensorProvider(widget.nodeKey));
    final live = ref.read(liveSensorProvider(widget.nodeKey).notifier);
    final watchable = [
      for (final r in widget.readings)
        if (liveWatchable(r.kind)) r,
    ];
    final chosen = _chosen;
    final used = liveThresholdBytes(chosen);

    return Card(
      key: const Key('live-sensor'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(l10n.liveTitle, style: theme.textTheme.titleMedium),
            ),
            Text(l10n.liveIntro, style: small),
            const SizedBox(height: 8),
            if (state.problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 18,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(switch (problem) {
                        LiveProblem.notConnected => l10n.connectToTheRadioFirst,
                        LiveProblem.couldNotSend =>
                          l10n.radioCouldNotSendRequest,
                        LiveProblem.noAnswer => l10n.liveProblemNoAnswer,
                        LiveProblem.refused => l10n.liveProblemRefused,
                      }, key: const Key('live-problem')),
                    ),
                  ],
                ),
              ),
            if (state.ended) Text(l10n.liveEnded),
            if (state.stopUnconfirmed)
              Text(
                l10n.liveStopUnconfirmed,
                key: const Key('live-unconfirmed'),
              ),
            if (state.active)
              _LiveRunning(
                state: state,
                onStop: live.stop,
                onExtend: live.extend,
              )
            else if (watchable.isEmpty)
              Text(l10n.liveLoadFirst)
            else ...[
              for (final r in watchable)
                _TickRow(
                  reading: r,
                  ticked: _ticked.contains((channel: r.channel, kind: r.kind)),
                  step: LiveThreshold(
                    r.channel,
                    r.kind,
                    _step((channel: r.channel, kind: r.kind)),
                  ),
                  // A tick that would not fit is refused, with the reason
                  // shown below.
                  canTick: used + 2 + r.kind.width <= liveThresholdBudget,
                  onTick: (on) => setState(() {
                    final id = (channel: r.channel, kind: r.kind);
                    on ? _ticked.add(id) : _ticked.remove(id);
                  }),
                  onEdit: () => _editStep((
                    channel: r.channel,
                    kind: r.kind,
                  ), readingLabel(r, l10n)),
                ),
              const SizedBox(height: 4),
              Text(
                l10n.liveBytes(used, liveThresholdBudget),
                key: const Key('live-bytes'),
                style: small,
              ),
              if (watchable.any(
                (r) =>
                    !_ticked.contains((channel: r.channel, kind: r.kind)) &&
                    used + 2 + r.kind.width > liveThresholdBudget,
              ))
                Text(l10n.liveFull, key: const Key('live-full'), style: small),
              const SizedBox(height: 12),
              Text(l10n.liveLastsFor),
              const SizedBox(height: 6),
              SegmentedButton<int>(
                key: const Key('live-hours'),
                showSelectedIcon: false,
                segments: [
                  for (final h in liveHourChoices)
                    ButtonSegment(value: h, label: Text(l10n.liveHours(h))),
                ],
                selected: {_hours},
                onSelectionChanged: (s) => setState(() => _hours = s.first),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const Key('live-start'),
                icon: state.starting
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.podcasts),
                label: Text(
                  state.starting ? l10n.liveStarting : l10n.liveStart,
                ),
                onPressed: state.starting || chosen.isEmpty
                    ? null
                    : () => live.start(
                        thresholds: chosen,
                        hours: _hours,
                        name: widget.name,
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TickRow extends ConsumerWidget {
  const _TickRow({
    required this.reading,
    required this.ticked,
    required this.step,
    required this.canTick,
    required this.onTick,
    required this.onEdit,
  });

  final LppReading reading;
  final bool ticked;
  final LiveThreshold step;
  final bool canTick;
  final ValueChanged<bool> onTick;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final label = readingLabel(reading, l10n);
    final units = ref.watch(unitsProvider);
    return Row(
      children: [
        Expanded(
          child: CheckboxListTile(
            key: Key('live-tick-${reading.channel}-${reading.kind.name}'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text('$label · ${readingText(reading, units)}'),
            subtitle: Text(l10n.liveStep(_stepText(step, units))),
            value: ticked,
            onChanged: ticked || canTick ? (on) => onTick(on ?? false) : null,
          ),
        ),
        IconButton(
          key: Key('live-step-${reading.channel}-${reading.kind.name}'),
          tooltip: l10n.liveEditStep(label),
          icon: const Icon(Icons.tune),
          onPressed: onEdit,
        ),
      ],
    );
  }
}

class _LiveRunning extends ConsumerWidget {
  const _LiveRunning({
    required this.state,
    required this.onStop,
    required this.onExtend,
  });

  final LiveSensorState state;
  final VoidCallback onStop;
  final VoidCallback onExtend;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final now = DateTime.now();
    final units = ref.watch(unitsProvider);
    final watched = [
      for (final t in state.watched)
        '${seriesLabel((channel: t.channel, kind: t.kind, index: 0), axis: false, l10n: l10n)}'
            ' (${_stepText(t, units)})',
    ].join(', ');
    return Column(
      key: const Key('live-running'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.liveWatching(watched)),
        Text(l10n.liveUntil(liveClock(context, state.until!, now))),
        if (state.region.isNotEmpty) Text(l10n.liveRegion(state.region)),
        Text(l10n.liveCount(state.count), key: const Key('live-count')),
        Text(switch (state.lastUpdateAt) {
          final at? => l10n.liveLastUpdate(liveClock(context, at, now)),
          null => l10n.liveNoUpdateYet,
        }),
        if (state.latest.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(l10n.liveLatest, style: theme.textTheme.titleSmall),
          for (final r in state.latest)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      readingLabel(r, l10n),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      readingText(r, units),
                      textAlign: TextAlign.end,
                    ),
                  ),
                ],
              ),
            ),
        ],
        if (state.endsSoon)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                const Icon(Icons.timer_outlined, size: 18),
                const SizedBox(width: 6),
                Expanded(child: Text(l10n.liveEndsSoon)),
                TextButton(
                  key: const Key('live-extend'),
                  onPressed: state.starting ? null : onExtend,
                  child: Text(l10n.liveExtend),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('live-stop'),
          icon: const Icon(Icons.stop),
          label: Text(l10n.liveStop),
          onPressed: onStop,
        ),
      ],
    );
  }
}

/// How far a reading must move before the sensor sends it.
class _StepDialog extends StatefulWidget {
  const _StepDialog({
    required this.title,
    required this.kind,
    required this.units,
    required this.current,
  });

  final String title;
  final LppKind kind;
  final Units units;
  final double current;

  @override
  State<_StepDialog> createState() => _StepDialogState();
}

class _StepDialogState extends State<_StepDialog> {
  late final _text = TextEditingController(text: _shown);

  String get _shown =>
      fieldNumber(shownStep(widget.kind, widget.current, widget.units));

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final value = double.tryParse(_text.text.trim().replaceAll(',', '.'));
    final unit = shownUnit(widget.kind, widget.units);
    final ok = value != null && value.isFinite && value > 0;
    return AlertDialog(
      title: Text(l10n.liveStepTitle(widget.title)),
      content: TextField(
        key: const Key('live-step-field'),
        controller: _text,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: l10n.liveStepLabel,
          suffixText: unit.isEmpty ? null : unit,
          errorText: ok ? null : l10n.liveStepError,
        ),
        onChanged: (_) => setState(() {}),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('live-step-save'),
          onPressed: ok
              ? () => Navigator.pop(
                  context,
                  // Untouched, it stays exactly as it was.
                  _text.text == _shown
                      ? widget.current
                      : storedStep(widget.kind, value, widget.units),
                )
              : null,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
