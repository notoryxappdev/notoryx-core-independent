import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../widgets/share_button.dart';
import '../app/connection.dart';
import '../app/coverage_capture.dart';
import '../app/coverage_report.dart' show coverageFileSaverProvider;
import '../l10n/l10n.dart';
import 'coverage_map.dart';

/// A node's name, or something to tell it by.
String captureNodeName(AppLocalizations l10n, String name, String key) =>
    name.isNotEmpty
    ? name
    : '${l10n.captureNoName} '
          '(${key.substring(0, key.length < 8 ? key.length : 8).toUpperCase()})';

/// How well [o] was heard and over how many hops, in one line.
String captureSignalText(AppLocalizations l10n, CaptureObservation o) =>
    l10n.captureSignal(
      o.snr.toStringAsFixed(1),
      o.rssi,
      o.pathLength < 0 ? l10n.capturePathUnknown : l10n.routeHops(o.pathLength),
    );

/// One observation in a list.
class CaptureObservationTile extends StatelessWidget {
  const CaptureObservationTile({required this.observation, super.key});

  final CaptureObservation observation;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final o = observation;
    return ListTile(
      title: Text(captureNodeName(l10n, o.nodeName, o.nodeKey)),
      subtitle: Text(
        '${captureSignalText(l10n, o)}\n${coverageTime(context, o.at)}',
      ),
    );
  }
}

/// Where a capture was made, and where the nodes it heard say they are.
class CaptureMap extends StatelessWidget {
  const CaptureMap({required this.observations, super.key});

  final List<CaptureObservation> observations;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // One dot for each place, with the newest thing known about it.
    final here = <LatLng, CaptureObservation>{};
    final nodes = <String, CaptureObservation>{};
    for (final o in observations) {
      if (o.recorder case final at?) here[at] = o;
      if (o.node != null) nodes[o.nodeKey] = o;
    }
    CoveragePoint point(CaptureObservation o, LatLng at, Color color) => (
      at: at,
      color: color,
      title: captureNodeName(l10n, o.nodeName, o.nodeKey),
      detail: '${captureSignalText(l10n, o)}\n${coverageTime(context, o.at)}',
    );
    final points = [
      for (final MapEntry(:key, :value) in here.entries)
        point(value, key, captureHere),
      for (final o in nodes.values) point(o, o.node!, captureThere),
    ];
    if (points.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CoveragePointMap(points: points),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            l10n.captureMapLegend,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

/// A saved capture: its map, everything heard, export and delete.
class CaptureDetailScreen extends ConsumerWidget {
  const CaptureDetailScreen({required this.session, super.key});

  final CaptureSession session;

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    String extension,
    String Function(List<CaptureObservation> all) file, {
    ShareFrom? share,
  }) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    String said;
    try {
      final all = await ref.read(captureDataProvider(session.id).future);
      final saved = await handOver(
        share,
        ref.read(coverageFileSaverProvider),
        captureFileName(session, extension),
        utf8.encode(file(all)),
      );
      if (saved == null) return;
      said = saved ? l10n.placesFileSaved : l10n.notSaved;
    } on Object catch (e) {
      said = l10n.exportFailed(e);
    }
    messenger.showSnackBar(SnackBar(content: Text(said)));
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final navigator = Navigator.of(context);
    final store = ref.read(storeProvider);
    final sure = await askCoverage(
      context,
      title: context.l10n.captureDelete,
      body: context.l10n.thisCanTBeUndone,
      yes: context.l10n.delete,
    );
    if (!sure) return;
    await deleteCapture(store, session.id);
    if (navigator.mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final all =
        ref.watch(captureDataProvider(session.id)).value ??
        const <CaptureObservation>[];
    final ended = session.endedAt;
    return Scaffold(
      appBar: AppBar(
        title: Text(coverageTime(context, session.startedAt)),
        actions: [
          IconButton(
            key: const ValueKey('capture-delete'),
            tooltip: l10n.delete,
            icon: const Icon(Icons.delete_outline),
            onPressed: () => unawaited(_delete(context, ref)),
          ),
        ],
      ),
      // Lists can be thousands long, so only what shows is built.
      body: ListView.builder(
        itemCount: all.length + 1,
        itemBuilder: (context, i) {
          if (i > 0) {
            return CaptureObservationTile(observation: all[all.length - i]);
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                title: Text(l10n.captureCounts(session.count, session.nodes)),
                subtitle: Text(
                  [
                    if (ended != null)
                      coverageLength(ended.difference(session.startedAt)),
                    if (session.interrupted) l10n.captureInterrupted,
                  ].join('\n'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('capture-json'),
                      icon: const Icon(Icons.save_alt),
                      label: Text(l10n.captureSaveJson),
                      onPressed: () => unawaited(
                        _save(
                          context,
                          ref,
                          'json',
                          (all) => captureJson(session, all),
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('capture-csv'),
                      icon: const Icon(Icons.save_alt),
                      label: Text(l10n.captureSaveCsv),
                      onPressed: () =>
                          unawaited(_save(context, ref, 'csv', captureCsv)),
                    ),
                    ShareButton(
                      key: const ValueKey('capture-share'),
                      onShare: (from) =>
                          _save(context, ref, 'csv', captureCsv, share: from),
                    ),
                  ],
                ),
              ),
              if (all.isEmpty)
                ListTile(title: Text(l10n.captureNothingYet))
              else
                CaptureMap(observations: all),
            ],
          );
        },
      ),
    );
  }
}
