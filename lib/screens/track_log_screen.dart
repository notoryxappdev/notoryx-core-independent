import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/distance_text.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/places.dart';
import '../app/track_log.dart';
import '../data/data.dart';
import 'map_tab.dart' show mapTilesProvider;
import 'places_screen.dart' show saveTrackAsRoute;
import '../l10n/l10n.dart';

final tracksProvider = StreamProvider<List<Track>>(
  (ref) =>
      uncovered(ref, const [], () => ref.watch(storeProvider).watchTracks()),
);

final trackPointsProvider = StreamProvider.family<List<TrackPoint>, int>(
  (ref, id) => uncovered(
    ref,
    const [],
    () => ref.watch(storeProvider).watchTrackPoints(id),
  ),
);

String _dateText(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms).toString().substring(0, 16);

/// Record a walk from the phone's GPS, and save it as a GPX file.
class TrackLogScreen extends ConsumerWidget {
  const TrackLogScreen({super.key});

  Future<void> _toggle(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final recorder = ref.read(trackRecorderProvider.notifier);
    if (ref.read(trackRecorderProvider) != null) {
      await recorder.stop();
      return;
    }
    try {
      await recorder.start(
        context.l10n.trackNamed(
          _dateText(DateTime.now().millisecondsSinceEpoch),
        ),
      );
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(trackRecorderProvider);
    final tracks = ref.watch(tracksProvider).value ?? const <Track>[];
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.trackLog)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.icon(
                  onPressed: () => _toggle(context, ref),
                  icon: Icon(
                    active == null ? Icons.fiber_manual_record : Icons.stop,
                  ),
                  label: Text(
                    active == null
                        ? context.l10n.startRecording
                        : context.l10n.stopRecording,
                  ),
                ),
                const SizedBox(height: 8),
                Text(context.l10n.usesYourPhoneSGPSAnd),
              ],
            ),
          ),
          if (tracks.isEmpty)
            Padding(
              padding: EdgeInsets.all(16),
              child: Text(context.l10n.noTracksYet),
            ),
          for (final t in tracks)
            ListTile(
              leading: Icon(
                t.id == active ? Icons.radio_button_on : Icons.route,
              ),
              title: Text(t.name),
              subtitle: Text(
                t.id == active
                    ? context.l10n.recordingNow
                    : _dateText(t.startedAt),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TrackDetailScreen(track: t),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One track on a map, with its length, export and delete.
class TrackDetailScreen extends ConsumerWidget {
  const TrackDetailScreen({required this.track, super.key});

  final Track track;

  Future<void> _export(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      final saved = await exportTrack(ref, track);
      messenger.showSnackBar(
        SnackBar(content: Text(saved ? l10n.gpxSaved : l10n.notSaved)),
      );
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.exportFailed(e))));
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final navigator = Navigator.of(context);
    final store = ref.read(storeProvider);
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(context.l10n.deleteThisTrack),
        content: Text(context.l10n.thisCanTBeUndone),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(context.l10n.delete),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await store.deleteTrack(track.id);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final points =
        ref.watch(trackPointsProvider(track.id)).value ?? const <TrackPoint>[];
    final line = [for (final p in points) LatLng(p.latitude, p.longitude)];
    final recording = ref.watch(trackRecorderProvider) == track.id;
    return Scaffold(
      appBar: AppBar(
        title: Text(track.name),
        actions: [
          IconButton(
            key: const ValueKey('track-save-as-route'),
            tooltip: context.l10n.placesSaveAsRoute,
            onPressed: points.length < 2
                ? null
                : () => saveTrackAsRoute(
                    context,
                    ref,
                    name: track.name,
                    points: [
                      for (final p in points)
                        PlacePoint(
                          p.latitude,
                          p.longitude,
                          elevation: p.altitude,
                        ),
                    ],
                  ),
            icon: const Icon(Icons.alt_route),
          ),
          IconButton(
            tooltip: context.l10n.saveAsGPX,
            onPressed: points.isEmpty ? null : () => _export(context, ref),
            icon: const Icon(Icons.save_alt),
          ),
          IconButton(
            tooltip: context.l10n.deleteTrack,
            onPressed: recording ? null : () => _delete(context, ref),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: Column(
        children: [
          ListTile(
            title: Text(
              shownLength(
                trackLengthMetres(points),
                ref.watch(distanceUnitProvider),
              ),
            ),
            subtitle: Text(context.l10n.points(points.length)),
          ),
          Expanded(
            child: line.isEmpty
                ? Center(child: Text(context.l10n.noPointsYet))
                : FlutterMap(
                    key: ValueKey(line.length > 1),
                    options: MapOptions(
                      initialCenter: line.first,
                      initialZoom: 14,
                      initialCameraFit: line.length > 1
                          ? CameraFit.coordinates(
                              coordinates: line,
                              padding: const EdgeInsets.all(32),
                              maxZoom: 16,
                            )
                          : null,
                    ),
                    children: [
                      ?ref.watch(mapTilesProvider),
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: line,
                            strokeWidth: 4,
                            color: Theme.of(context).colorScheme.primary,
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
        ],
      ),
    );
  }
}
