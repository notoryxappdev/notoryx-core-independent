import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/area_messages.dart' show areaOfferedProvider;
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/demo_mode.dart';
import '../app/grid.dart';
import '../app/line_of_sight.dart' show losCheckProvider;
import '../app/place_post.dart';
import '../app/terrain_store.dart';
import '../l10n/l10n.dart';
import '../presets/area_presets_provider.dart' show radioPositionProvider;
import '../radio/radio.dart';
import 'coordinates_view.dart';
import 'corridor_preview_screen.dart';
import 'line_of_sight_screen.dart';
import 'places_screen.dart' show saveSharedPlace;
import 'send_place.dart';
import 'zone_alerts_screen.dart' show addZoneAt;

enum _Do { share, save, copy, radio, line, corridor, alert }

/// Shows what can be done with the place [at] on the map, and does what the
/// person picks. [context] and [ref] are the map's, which stays open.
Future<void> showMapPlace(
  BuildContext context,
  WidgetRef ref,
  LatLng at,
) async {
  // The map can be dragged past the line where the longitude starts over.
  final place = LatLng(
    at.latitude.clamp(-90.0, 90.0),
    (at.longitude + 540) % 360 - 180,
  );
  if (!realPlace(place)) return;
  final picked = await showModalBottomSheet<_Do>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _PlaceSheet(at: place),
  );
  if (picked == null || !context.mounted) return;
  switch (picked) {
    case _Do.share:
      final name = await showDialog<String>(
        context: context,
        builder: (_) => const _NameDialog(),
      );
      if (name == null || !context.mounted) return;
      await sendPlace(context, ref, at: place, name: name);
    case _Do.save:
      await saveSharedPlace(context, place, name: '');
    case _Do.copy:
      await showCoordinatesSheet(context, place);
    case _Do.radio:
      await setRadioPosition(context, ref, place);
    case _Do.line:
      await _lineOfSight(context, ref, place);
    case _Do.corridor:
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CorridorPreviewScreen(to: place),
        ),
      );
    case _Do.alert:
      await addZoneAt(context, ref, at: place, name: '');
  }
}

class _PlaceSheet extends ConsumerWidget {
  const _PlaceSheet({required this.at});

  final LatLng at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final covered = ref.watch(coverModeProvider);
    final demo = ref.watch(demoModeProvider);
    final radio = ref.watch(radioPositionProvider);
    Widget tile(_Do what, IconData icon, String title) => ListTile(
      key: Key('map-place-${what.name}'),
      leading: Icon(icon),
      title: Text(title),
      onTap: () => Navigator.pop(context, what),
    );
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      l10n.gmapPlaceTitle,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  PositionLine(at, selectable: true),
                ],
              ),
            ),
            if (!covered) ...[
              tile(_Do.share, Icons.send_outlined, l10n.placesSendToChat),
              tile(
                _Do.save,
                Icons.add_location_alt_outlined,
                l10n.placesSaveAsWaypoint,
              ),
            ],
            tile(_Do.copy, Icons.copy, l10n.copyCoordinates),
            if (!covered)
              tile(_Do.radio, Icons.router_outlined, l10n.gmapSetRadio),
            if (radio != null) tile(_Do.line, Icons.terrain, l10n.gmapLine),
            if (ref.watch(areaOfferedProvider))
              tile(_Do.corridor, Icons.linear_scale, l10n.corridorTitle),
            if (!covered && !demo) tile(_Do.alert, Icons.radar, l10n.gmapAlert),
          ],
        ),
      ),
    );
  }
}

/// Asks what a place is called; it may stay empty.
class _NameDialog extends StatefulWidget {
  const _NameDialog();

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _name.text.trim());

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.placesSendToChat),
      content: TextField(
        key: const Key('map-place-name'),
        controller: _name,
        autofocus: true,
        maxLength: maxSharedPlaceName,
        decoration: InputDecoration(
          labelText: l10n.name,
          helperText: l10n.gmapNameHint,
          helperMaxLines: 3,
        ),
        onSubmitted: (_) => _done(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('map-place-next'),
          onPressed: _done,
          child: Text(l10n.gmapShareNext),
        ),
      ],
    );
  }
}

Future<void> _lineOfSight(
  BuildContext context,
  WidgetRef ref,
  LatLng at,
) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  final points = ref.read(addedPointsProvider.notifier);
  final check = ref.read(losCheckProvider.notifier);
  await ref.read(addedPointsProvider.future);
  final id = await points.add(at, l10n.losPointName);
  if (id == null) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.losPointsFull)));
    return;
  }
  // The screen shows how the check goes, so nothing here waits for it.
  unawaited(check.choose('radio', first: true));
  unawaited(check.choose('added:$id', first: false));
  if (!navigator.mounted) return;
  unawaited(
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const LineOfSightScreen()),
    ),
  );
}

/// Sets the position the radio gives others to [at], after showing the old
/// one, the new one and who would see it.
Future<void> setRadioPosition(
  BuildContext context,
  WidgetRef ref,
  LatLng at,
) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) =>
      messenger.showSnackBar(SnackBar(content: Text(text)));
  final connection = ref.read(connectionProvider.notifier);
  final state = ref.read(connectionProvider);
  if (state is! Connected) return say(l10n.connectToTheRadioFirst);
  if (ref.read(awayFromHomeNetworkProvider) != null) {
    return say(l10n.netNotDuringScan);
  }
  final key = state.radio.key;
  bool gps;
  try {
    final set = (await state.sync.customSettings())['gps'];
    gps = set != null && set != '0';
  } on RadioRequestException {
    // Older radios can't say, and have no GPS that could be on.
    gps = false;
  }
  if (!context.mounted) return;
  final format =
      ref.read(coordinateFormatProvider).value ?? CoordinateFormat.decimal;
  final self = state.radio.self;
  final old = self.latitude == null || self.longitude == null
      ? l10n.notSet
      : writePosition(LatLng(self.latitude!, self.longitude!), format);
  final sure = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.gmapSetRadio),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.gmapSetRadioAsk(old, writePosition(at, format))),
            const SizedBox(height: 12),
            Text(
              // Anything but 0 can put it in adverts.
              self.advertLocationPolicy != 0
                  ? l10n.gmapSetRadioSharing
                  : l10n.gmapSetRadioNotSharing,
            ),
            if (gps) ...[
              const SizedBox(height: 12),
              Text(l10n.gmapSetRadioGps),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('map-set-radio'),
          onPressed: () => Navigator.pop(dialog, true),
          child: Text(l10n.save),
        ),
      ],
    ),
  );
  if (sure != true || !context.mounted) return;
  final now = ref.read(connectionProvider);
  // Another radio may have taken its place while the question was open.
  if (now is! Connected || now.radio.key != key) {
    return say(l10n.connectToTheRadioFirst);
  }
  try {
    await connection.changeRadio([
      SetAdvertPosition(latitude: at.latitude, longitude: at.longitude),
    ]);
    say(l10n.gmapSetRadioDone);
  } on RadioAway {
    say(l10n.netNotDuringScan);
  } on RadioRejected {
    say(l10n.theRadioRefusedThatSetting);
  } on RadioRequestException {
    say(l10n.theRadioDidNotAnswer);
  } on StateError {
    say(l10n.connectToTheRadioFirst);
  }
}
