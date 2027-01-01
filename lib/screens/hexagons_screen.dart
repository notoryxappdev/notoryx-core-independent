import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/distance_text.dart';
import '../app/range_rings.dart' show DistanceUnit;
import '../app/cover_mode.dart';
import '../app/coverage_sharing.dart';
import '../l10n/l10n.dart';
import 'coverage_gaps_screen.dart';
import 'coverage_map.dart';
import 'coverage_report_screen.dart';
import 'coverage_screen.dart';
import 'coverage_share_screen.dart';
import '../app/demo_mode.dart';
import '../app/signal_scale.dart';
import 'demo_gate.dart';

/// The colour for a hexagon's best SNR.
Color hexagonColor(double? snr) => snr == null
    ? coverageUnknown
    : switch (SignalGrade.of(snr)) {
        SignalGrade.good => coverageGood,
        SignalGrade.fair => coverageFair,
        SignalGrade.poor => coverageBad,
      };

/// Records coverage hexagons outside a wardrive and shows those of the last
/// week on a map.
class HexagonsScreen extends ConsumerWidget {
  const HexagonsScreen({this.onGaps, super.key});

  /// Shows the gaps. Opens their own screen when null.
  final VoidCallback? onGaps;

  Future<void> _switch(BuildContext context, WidgetRef ref, bool on) async {
    final sharing = ref.read(coverageSharingProvider.notifier);
    if (!on) return sharing.stopRecording();
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final settings = ref.read(coverageSharingProvider).settings;
    var share = false;
    // Agreeing to share wardrives isn't agreeing to share this too.
    if (settings.shares && !ref.read(coverModeProvider)) {
      final answer = await showDialog<bool>(
        context: context,
        builder: (_) => _ShareQuestion(
          maps: [
            if (settings.enabled) Uri.parse(coverageMapUrl).host,
            for (final t in settings.targets)
              if (t.enabled) t.name,
          ].join(', '),
        ),
      );
      if (answer == null) return;
      share = answer;
    }
    final result = await sharing.startRecording(share: share);
    final problem = switch (result) {
      CoverageStart.started => null,
      CoverageStart.noRadio => l10n.connectARadioToUseThis,
      CoverageStart.noLocation => l10n.covNoLocation,
    };
    if (problem != null) {
      messenger.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  static String _status(
    AppLocalizations l10n,
    CoverageShareState s,
    DistanceUnit unit,
  ) {
    if (!s.recording) {
      return s.fixStatus == CoverageFixStatus.off
          ? l10n.covRecordOff
          : l10n.covStatusDrive;
    }
    final accuracy = shownAccuracy(s.accuracy ?? 0, unit);
    return switch (s.fixStatus) {
      CoverageFixStatus.off ||
      CoverageFixStatus.waiting => l10n.covStatusWaiting,
      CoverageFixStatus.noRadio => l10n.covStatusNoRadio,
      CoverageFixStatus.rough => l10n.covStatusRough(accuracy),
      CoverageFixStatus.recording => l10n.covStatusRecording(accuracy),
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final l10n = context.l10n;
    final state = ref.watch(coverageSharingProvider);
    final hexagons = ref.watch(coverageHexagonsProvider);
    final unit = ref.watch(distanceUnitProvider);
    void push(Widget page) => unawaited(
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
    );
    return Scaffold(
      appBar: AppBar(title: Text(l10n.covHexTitle)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.covHexIntro(shownDistance(hexagonWidth, unit))),
          ),
          SwitchListTile(
            key: const ValueKey('hexagons-record'),
            title: Text(l10n.covRecordSwitch),
            subtitle: Semantics(
              liveRegion: true,
              child: Text(_status(l10n, state, unit)),
            ),
            value: state.recording,
            onChanged: state.loaded
                ? (on) => unawaited(_switch(context, ref, on))
                : null,
          ),
          ListTile(
            title: Text(
              l10n.covCounts(
                hexagons.length,
                hexagons.fold<int>(0, (n, h) => n + h.samples),
              ),
            ),
            subtitle: Text(l10n.covPrivacyNote),
          ),
          if (hexagons.isEmpty)
            ListTile(title: Text(l10n.covNothingYet))
          else ...[
            _HexagonMap(hexagons: hexagons),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                l10n.covLegend,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
          ListTile(
            leading: const Icon(Icons.signal_cellular_off),
            title: Text(l10n.gapTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: onGaps ?? () => push(const CoverageGapsScreen()),
          ),
          ListTile(
            leading: const Icon(Icons.map_outlined),
            title: Text(l10n.covPingMap),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => push(const CoverageScreen()),
          ),
          const CoverageShareTile(),
          ListTile(
            key: const ValueKey('hexagons-report'),
            leading: const Icon(Icons.verified_outlined),
            title: Text(l10n.covReportTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => push(const CoverageReportScreen()),
          ),
        ],
      ),
    );
  }
}

/// Asks whether what is recorded now also goes to the maps shared with.
/// True to share, false to keep it here, null to not record.
class _ShareQuestion extends StatelessWidget {
  const _ShareQuestion({required this.maps});

  final String maps;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    void answer(bool? share) => Navigator.of(context).pop(share);
    return AlertDialog(
      title: Text(l10n.covShareAskTitle),
      content: Text(l10n.covShareAskBody(maps)),
      actions: [
        TextButton(onPressed: () => answer(null), child: Text(l10n.cancel)),
        TextButton(
          onPressed: () => answer(true),
          child: Text(l10n.covShareAskShare),
        ),
        FilledButton(
          onPressed: () => answer(false),
          child: Text(l10n.covShareAskKeep),
        ),
      ],
    );
  }
}

class _HexagonMap extends ConsumerWidget {
  const _HexagonMap({required this.hexagons});

  final List<CoverageHexagon> hexagons;

  void _tapped(BuildContext context, WidgetRef ref, LatLng at) {
    final cell = ref.read(coverageCellOfProvider)(at.latitude, at.longitude);
    final h = hexagons.where((h) => h.cell == cell).firstOrNull;
    if (h == null) return;
    final l10n = context.l10n;
    showCoverageFacts(context, l10n.covHexPackets(h.count), [
      l10n.covHexBest(
        h.bestSnr?.toStringAsFixed(1) ?? l10n.unknownValue,
        h.bestRssi ?? l10n.unknownValue,
      ),
      l10n.covHexRepeaters(h.repeaters),
    ]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shapeOf = ref.watch(coverageCellShapeProvider);
    final shapes = [
      for (final h in hexagons)
        if (shapeOf(h.cell) case final shape?) (h: h, shape: shape),
    ];
    if (shapes.isEmpty) return const SizedBox.shrink();
    // Where the phone is now, while recording.
    final here = ref.watch(
      coverageSharingProvider.select(
        (s) => s.fixStatus == CoverageFixStatus.recording ? s.position : null,
      ),
    );
    return CoverageMap(
      fit: [for (final s in shapes) ...s.shape.corners],
      onTap: (at) => _tapped(context, ref, at),
      children: [
        PolygonLayer(
          polygons: [
            for (final (:h, :shape) in shapes)
              Polygon(
                points: shape.corners,
                color: hexagonColor(h.bestSnr).withValues(alpha: 0.35),
                borderColor: hexagonColor(h.bestSnr),
                borderStrokeWidth: 1,
              ),
          ],
        ),
        if (here != null)
          CircleLayer(
            circles: [
              CircleMarker(
                point: here,
                radius: 7,
                color: captureHere,
                borderColor: Colors.white,
                borderStrokeWidth: 2,
              ),
            ],
          ),
      ],
    );
  }
}
