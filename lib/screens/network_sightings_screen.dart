import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../widgets/share_button.dart';
import '../app/connection.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../app/saved_networks.dart';
import '../app/time_ago.dart';
import '../app/wardrive_files.dart' show wardriveFileSaverProvider;
import '../l10n/l10n.dart';
import '../widgets/choice_tile.dart';
import '../widgets/notice.dart';
import 'map_tab.dart' show mapTilesProvider;
import 'wardrive_screen.dart' show askFirst;

/// How many sightings the list shows. All of them are on the map and in
/// exports.
const listedSightings = 50;

/// When and where scans heard networks.
class NetworkSightingsScreen extends ConsumerWidget {
  const NetworkSightingsScreen({super.key});

  Future<void> _export(
    BuildContext context,
    WidgetRef ref,
    List<NetworkSighting> sightings, [
    ShareFrom? share,
  ]) async {
    final l10n = context.l10n;
    final extension = await pickChoice<String>(
      context,
      title: share == null ? l10n.netExport : l10n.gshrShare,
      value: null,
      choices: const {'csv': 'CSV', 'gpx': 'GPX'},
    );
    if (extension == null || !context.mounted) return;
    String said;
    try {
      final text = extension == 'csv'
          ? sightingsCsv(sightings)
          : sightingsGpx(sightings);
      final saved = await handOver(
        share,
        ref.read(wardriveFileSaverProvider),
        'network-sightings.$extension',
        Uint8List.fromList(utf8.encode(text)),
      );
      if (saved == null) return;
      said = saved ? l10n.placesFileSaved : l10n.notSaved;
    } on Object catch (e) {
      said = l10n.exportFailed(e);
    }
    if (context.mounted) showNotice(context, said);
  }

  Future<void> _clear(BuildContext context, WidgetRef ref) async {
    final yes = await askFirst(
      context,
      title: context.l10n.netClearTitle,
      body: context.l10n.netClearBody,
      yes: context.l10n.clear,
    );
    if (yes) await clearSightings(ref.read(storeProvider));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final sightings = ref.watch(sightingsProvider).value ?? const [];
    final listed = sightings.take(listedSightings).toList();
    final now = ref.read(safetyClockProvider)();
    final places = [
      for (final s in sightings)
        if (s.latitude != null && s.longitude != null)
          LatLng(s.latitude!, s.longitude!),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.netSightings),
        actions: [
          if (sightings.isNotEmpty) ...[
            IconButton(
              tooltip: l10n.netExport,
              icon: const Icon(Icons.save_alt),
              onPressed: () => _export(context, ref, sightings),
            ),
            ShareIconButton(
              onShare: (from) => _export(context, ref, sightings, from),
            ),
            IconButton(
              tooltip: l10n.netClear,
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _clear(context, ref),
            ),
          ],
        ],
      ),
      body: ListView.builder(
        itemCount: listed.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) return _SightingsTop(places: places, all: sightings);
          final s = listed[i - 1];
          return ListTile(
            title: Text(s.name),
            subtitle: Text(
              [
                '${timeAgo(s.at.millisecondsSinceEpoch ~/ 1000, now, l10n)} · '
                    '${l10n.netPackets(s.packets)}',
                settingsSummary(s.settings),
                [
                  if (s.bestSnr case final snr?)
                    'SNR ${snr.toStringAsFixed(1)} dB',
                  if (s.bestRssi case final rssi?) 'RSSI $rssi dBm',
                  if (s.latitude == null) l10n.netNoPlace,
                ].join(' · '),
                if (s.nodes.isNotEmpty) s.nodes.join(', '),
              ].where((line) => line.isNotEmpty).join('\n'),
            ),
          );
        },
      ),
    );
  }
}

/// The map of [places], and what to say when there is nothing to show.
class _SightingsTop extends ConsumerWidget {
  const _SightingsTop({required this.places, required this.all});

  final List<LatLng> places;
  final List<NetworkSighting> all;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (places.isNotEmpty)
          SizedBox(
            height: 260,
            child: FlutterMap(
              key: ValueKey(places.length),
              options: MapOptions(
                initialCenter: places.first,
                initialZoom: 12,
                initialCameraFit: places.toSet().length > 1
                    ? CameraFit.coordinates(
                        coordinates: places,
                        padding: const EdgeInsets.all(32),
                        maxZoom: 15,
                      )
                    : null,
              ),
              children: [
                ?ref.watch(mapTilesProvider),
                CircleLayer(
                  circles: [
                    for (final p in places)
                      CircleMarker(
                        point: p,
                        radius: 7,
                        color: Theme.of(context).colorScheme.primary,
                        borderColor: Colors.white,
                        borderStrokeWidth: 1.5,
                      ),
                  ],
                ),
                const RichAttributionWidget(
                  attributions: [
                    TextSourceAttribution('OpenStreetMap contributors'),
                  ],
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            all.isEmpty
                ? l10n.netSightingsEmpty
                : all.length > listedSightings
                ? l10n.netNewestOf(listedSightings, all.length)
                : l10n.netSightingsIntro,
          ),
        ),
      ],
    );
  }
}
