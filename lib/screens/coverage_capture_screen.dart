import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/coverage_capture.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../l10n/l10n.dart';
import 'coverage_capture_details.dart';
import 'coverage_compare_screen.dart';
import 'coverage_map.dart';

/// How many of the latest observations a running capture lists.
const _latestShown = 30;

/// Runs a coverage capture and lists the saved ones.
class CoverageCaptureScreen extends ConsumerStatefulWidget {
  const CoverageCaptureScreen({super.key});

  @override
  ConsumerState<CoverageCaptureScreen> createState() =>
      _CoverageCaptureScreenState();
}

class _CoverageCaptureScreenState extends ConsumerState<CoverageCaptureScreen> {
  CoverageCapture get _capture => ref.read(coverageCaptureProvider.notifier);

  void _tell(CaptureNotice? notice) {
    if (notice == null || !mounted) return;
    final l10n = context.l10n;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(switch (notice) {
          CaptureNotice.noRadio => l10n.connectARadioToUseThis,
          CaptureNotice.full => l10n.captureFull,
          CaptureNotice.oldestRemoved => l10n.captureOldestRemoved(
            captureSessionsMax,
          ),
        }),
      ),
    );
  }

  Future<void> _start() async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    try {
      _tell(await _capture.start());
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.covFailed('$e'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final run = ref.watch(coverageCaptureProvider);
    final connected = ref.watch(connectionProvider) is Connected;
    final live = ref.watch(captureLiveProvider);
    final history = [
      for (final s
          in ref.watch(captureHistoryProvider).value ??
              const <CaptureSession>[])
        if (s.id != run?.id) s,
    ];
    ref.listen(coverageCaptureProvider, (before, now) {
      // It ended by itself: say why.
      if (before != null && now == null) {
        _tell(_capture.notice);
        _capture.notice = null;
      }
    });
    final title = Theme.of(context).textTheme.titleMedium;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.captureTitle)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.captureIntro),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: run == null
                ? FilledButton.icon(
                    key: const ValueKey('capture-start'),
                    icon: const Icon(Icons.fiber_manual_record),
                    label: Text(l10n.captureStart),
                    onPressed: connected ? () => unawaited(_start()) : null,
                  )
                : FilledButton.icon(
                    key: const ValueKey('capture-stop'),
                    icon: const Icon(Icons.stop),
                    label: Text(l10n.captureStop),
                    onPressed: () => unawaited(_capture.stop()),
                  ),
          ),
          if (!connected && run == null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(l10n.connectARadioToUseThis),
            ),
          if (run != null) ...[
            ListTile(
              title: Text(
                l10n.captureCounts(
                  live.length,
                  {for (final o in live) o.nodeKey}.length,
                ),
              ),
              subtitle: _Elapsed(since: run.startedAt),
            ),
            if (live.isEmpty)
              ListTile(title: Text(l10n.captureNothingYet))
            else ...[
              CaptureMap(observations: live),
              ListTile(title: Text(l10n.latest, style: title)),
              for (final o in live.reversed.take(_latestShown))
                CaptureObservationTile(observation: o),
            ],
          ],
          const Divider(),
          ListTile(
            title: Text(l10n.captureHistory, style: title),
            subtitle: Text(l10n.captureHistoryNote(captureSessionsMax)),
          ),
          if (history.isEmpty) ListTile(title: Text(l10n.captureHistoryEmpty)),
          for (final s in history)
            ListTile(
              key: ValueKey('capture-${s.id}'),
              leading: const Icon(Icons.radar),
              title: Text(coverageTime(context, s.startedAt)),
              subtitle: Text(
                [
                  l10n.captureCounts(s.count, s.nodes),
                  if (s.interrupted) l10n.captureInterrupted,
                ].join('\n'),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => CaptureDetailScreen(session: s),
                ),
              ),
            ),
          ListTile(
            key: const ValueKey('capture-compare'),
            leading: const Icon(Icons.compare_arrows),
            title: Text(l10n.captureCompare),
            subtitle: history.length < 2
                ? Text(l10n.captureCompareNeedTwo)
                : null,
            trailing: const Icon(Icons.chevron_right),
            enabled: history.length >= 2,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const CoverageCompareScreen(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks before leaving a page while a capture runs. It can go on without the
/// page, so the person chooses.
class CaptureLeaveGuard extends ConsumerWidget {
  const CaptureLeaveGuard({required this.child, super.key});

  final Widget child;

  Future<void> _ask(BuildContext context, WidgetRef ref) async {
    final navigator = Navigator.of(context);
    final keep = await showDialog<bool>(
      context: context,
      builder: (context) {
        final l10n = context.l10n;
        void answer(bool? keep) => Navigator.of(context).pop(keep);
        return AlertDialog(
          title: Text(l10n.captureLeaveTitle),
          content: Text(l10n.captureLeaveBody),
          actions: [
            TextButton(
              onPressed: () => answer(null),
              child: Text(l10n.captureLeaveStay),
            ),
            TextButton(
              onPressed: () => answer(false),
              child: Text(l10n.captureLeaveStop),
            ),
            FilledButton(
              onPressed: () => answer(true),
              child: Text(l10n.captureLeaveKeep),
            ),
          ],
        );
      },
    );
    if (keep == null) return;
    if (!keep) await ref.read(coverageCaptureProvider.notifier).stop();
    if (navigator.mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => PopScope(
    canPop: ref.watch(coverageCaptureProvider.select((run) => run == null)),
    onPopInvokedWithResult: (left, _) {
      if (!left) unawaited(_ask(context, ref));
    },
    child: child,
  );
}

/// How long a capture has run, counting on.
class _Elapsed extends ConsumerStatefulWidget {
  const _Elapsed({required this.since});

  final DateTime since;

  @override
  ConsumerState<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends ConsumerState<_Elapsed> {
  late final Timer _tick = Timer.periodic(
    const Duration(seconds: 1),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    context.l10n.captureElapsed(
      coverageLength(
        ref.read(safetyClockProvider)().toUtc().difference(widget.since),
      ),
    ),
  );
}
