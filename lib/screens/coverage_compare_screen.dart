import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/coverage_capture.dart';
import '../app/range_rings.dart' show distanceUnitFor, ringLabel;
import '../l10n/l10n.dart';
import 'coverage_capture_details.dart';
import 'coverage_map.dart';
import 'dead_zones_layer.dart';

/// Puts two saved captures side by side: which nodes each heard, how well,
/// and where they were made.
class CoverageCompareScreen extends ConsumerStatefulWidget {
  const CoverageCompareScreen({super.key});

  @override
  ConsumerState<CoverageCompareScreen> createState() =>
      _CoverageCompareScreenState();
}

class _CoverageCompareScreenState extends ConsumerState<CoverageCompareScreen> {
  String? _a;
  String? _b;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final running = ref.watch(coverageCaptureProvider)?.id;
    final sessions = [
      for (final s
          in ref.watch(captureHistoryProvider).value ??
              const <CaptureSession>[])
        if (s.id != running) s,
    ];
    CaptureSession? find(String? id) =>
        sessions.where((s) => s.id == id).firstOrNull;
    final a = find(_a), b = find(_b);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.captureCompare)),
      body: ListView(
        children: [
          _Picker(
            key: const ValueKey('compare-a'),
            label: l10n.captureFirst,
            sessions: sessions,
            value: a,
            taken: b,
            onPick: (s) => setState(() => _a = s.id),
          ),
          _Picker(
            key: const ValueKey('compare-b'),
            label: l10n.captureSecond,
            sessions: sessions,
            value: b,
            taken: a,
            onPick: (s) => setState(() => _b = s.id),
          ),
          if (a == null || b == null || a.id == b.id)
            ListTile(title: Text(l10n.captureCompareSame))
          else
            _Comparison(key: ValueKey('${a.id}:${b.id}'), a: a, b: b),
        ],
      ),
    );
  }
}

/// Chooses one capture. The one chosen in the other list can't be picked.
class _Picker extends StatelessWidget {
  const _Picker({
    required this.label,
    required this.sessions,
    required this.value,
    required this.taken,
    required this.onPick,
    super.key,
  });

  final String label;
  final List<CaptureSession> sessions;
  final CaptureSession? value;
  final CaptureSession? taken;
  final ValueChanged<CaptureSession> onPick;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          isDense: true,
          // Two lines of text at large sizes.
          itemHeight: null,
          value: value?.id,
          items: [
            for (final s in sessions)
              DropdownMenuItem(
                value: s.id,
                enabled: s.id != taken?.id,
                child: Text(
                  '${coverageTime(context, s.startedAt)} (${s.count})',
                  style: s.id == taken?.id
                      ? TextStyle(color: Theme.of(context).disabledColor)
                      : null,
                ),
              ),
          ],
          onChanged: (id) {
            final s = sessions.where((s) => s.id == id).firstOrNull;
            if (s != null && s.id != taken?.id) onPick(s);
          },
        ),
      ),
    ),
  );
}

class _Comparison extends ConsumerWidget {
  const _Comparison({required this.a, required this.b, super.key});

  final CaptureSession a;
  final CaptureSession b;

  static String _length(CaptureSession s) =>
      coverageLength((s.endedAt ?? s.startedAt).difference(s.startedAt));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final inA = ref.watch(captureDataProvider(a.id)).value;
    final inB = ref.watch(captureDataProvider(b.id)).value;
    if (inA == null || inB == null) {
      return const Padding(
        padding: EdgeInsets.all(32),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final result = compareCaptures(inA, inB);
    final unit = distanceUnitFor(
      WidgetsBinding.instance.platformDispatcher.locale,
    );
    List<CoveragePoint> points(
      List<CaptureObservation> all,
      Color color,
      String which,
    ) => [
      for (final o in {for (final o in all) ?o.recorder: o}.entries)
        (
          at: o.key,
          color: color,
          title: captureNodeName(l10n, o.value.nodeName, o.value.nodeKey),
          detail:
              '$which\n${captureSignalText(l10n, o.value)}\n'
              '${coverageTime(context, o.value.at)}',
        ),
    ];
    final onMap = [
      ...points(inA, scheme.primary, l10n.captureFirst),
      ...points(inB, scheme.error, l10n.captureSecond),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(l10n.captureCompareNodes(result.nodesA, result.nodesB)),
          subtitle: Text(
            [
              l10n.captureCompareLength(_length(a), _length(b)),
              if (result.apart case final metres?)
                l10n.captureCompareApart(ringLabel(metres, unit)),
            ].join('\n'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(l10n.captureCompareNote),
        ),
        const SizedBox(height: 16),
        if (onMap.isNotEmpty) ...[
          CoveragePointMap(points: onMap, layers: const [DeadZonesLayer()]),
          _Key(color: scheme.primary, text: l10n.captureFirst),
          _Key(color: scheme.error, text: l10n.captureSecond),
        ],
        _Group(
          title: l10n.captureBoth(result.both.length),
          children: [
            for (final n in result.both)
              ListTile(
                title: Text(captureNodeName(l10n, n.name, n.key)),
                subtitle: Text(
                  l10n.capturePairSnr(
                    n.a.toStringAsFixed(1),
                    n.b.toStringAsFixed(1),
                  ),
                ),
              ),
          ],
        ),
        _Group(
          title: l10n.captureOnlyFirst(result.onlyA.length),
          children: [
            for (final n in result.onlyA)
              ListTile(title: Text(captureNodeName(l10n, n.name, n.key))),
          ],
        ),
        _Group(
          title: l10n.captureOnlySecond(result.onlyB.length),
          children: [
            for (final n in result.onlyB)
              ListTile(title: Text(captureNodeName(l10n, n.name, n.key))),
          ],
        ),
      ],
    );
  }
}

/// What a colour on the map stands for.
class _Key extends StatelessWidget {
  const _Key({required this.color, required this.text});

  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Row(
      spacing: 8,
      children: [
        ExcludeSemantics(child: Icon(Icons.circle, size: 14, color: color)),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

/// A count that opens into the nodes behind it.
class _Group extends StatelessWidget {
  const _Group({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => children.isEmpty
      ? ListTile(title: Text(title))
      : ExpansionTile(title: Text(title), children: children);
}
