import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../widgets/share_button.dart';
import '../widgets/measure_controller.dart';
import '../app/distance_text.dart';
import '../app/area_messages.dart';
import '../app/chat_send.dart';
import '../app/connection.dart';
import '../app/places.dart';
import '../app/places_io.dart';
import '../app/position.dart';
import '../app/shared_items.dart';
import '../app/track_log.dart' show trackFileSaverProvider;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'coordinates_view.dart';
import 'map_tab.dart' show mapTilesProvider;
import 'position_map_screen.dart';

/// How each file kind is named in menus. These are the standards' own
/// names, the same in every language.
String placesFormatName(PlacesFormat format) => switch (format) {
  PlacesFormat.gpx => 'GPX',
  PlacesFormat.kml => 'KML',
  PlacesFormat.geoJson => 'GeoJSON',
};

String _problemText(AppLocalizations l10n, PlacesReadProblem problem) =>
    switch (problem) {
      PlacesReadProblem.tooBig => l10n.placesImportTooBig,
      PlacesReadProblem.unknownFormat => l10n.placesImportUnknown,
      PlacesReadProblem.broken => l10n.placesImportBroken,
      PlacesReadProblem.nothingFound => l10n.placesImportNothing,
    };

/// Asks where to save [waypoints] and [routes] as a [format] file called
/// after [name], or opens the share sheet with it for [share], and says how
/// it went.
Future<void> exportPlaces(
  BuildContext context,
  WidgetRef ref,
  PlacesFormat format, {
  required String name,
  List<Waypoint> waypoints = const [],
  List<PlaceRoute> routes = const [],
  ShareFrom? share,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  try {
    final saved = await handOver(
      share,
      ref.read(trackFileSaverProvider),
      placesFileName(name, format),
      Uint8List.fromList(
        utf8.encode(writePlaces(format, waypoints: waypoints, routes: routes)),
      ),
    );
    if (saved == null) return;
    messenger.showSnackBar(
      SnackBar(content: Text(saved ? l10n.placesFileSaved : l10n.notSaved)),
    );
  } on Object catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.exportFailed(e))));
  }
}

/// Asks which file kind to export as. Null when the person backs out.
Future<PlacesFormat?> pickPlacesFormat(
  BuildContext context, {
  bool sharing = false,
}) => showDialog<PlacesFormat>(
  context: context,
  builder: (dialog) => SimpleDialog(
    title: Text(sharing ? context.l10n.gshrShare : context.l10n.placesExport),
    children: [
      for (final format in PlacesFormat.values)
        SimpleDialogOption(
          key: ValueKey('places-format-${format.name}'),
          onPressed: () => Navigator.of(dialog).pop(format),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(placesFormatName(format)),
          ),
        ),
    ],
  ),
);

/// Opens the form for a new waypoint at [at], named [name] to start with.
/// This is how a place shared in a chat is kept.
Future<void> saveSharedPlace(
  BuildContext context,
  LatLng at, {
  required String name,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => WaypointEditScreen(at: at, name: name),
  ),
);

/// Keeps [points], a recorded track called [name], as a route, and says
/// how it went.
Future<void> saveTrackAsRoute(
  BuildContext context,
  WidgetRef ref, {
  required String name,
  required List<PlacePoint> points,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  final editor = ref.read(placesEditorProvider);
  final full = (await editor.all()).routes.length >= maxRoutes;
  final added =
      !full && await editor.addRoute(PlaceRoute(name: name, points: points));
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        added
            ? l10n.placesRouteSaved
            : full
            ? l10n.placesFull
            : l10n.placesAlreadySaved,
      ),
    ),
  );
}

/// Everything about [waypoint] and what can be done with it. [index] is
/// where it is in the saved list, so a deleted one can go back there.
Future<void> showWaypoint(BuildContext context, Waypoint waypoint, int index) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _WaypointSheet(waypoint: waypoint, index: index),
    );

/// The saved waypoints and routes: add, import, export, and what can be
/// done with each one.
class PlacesScreen extends ConsumerWidget {
  const PlacesScreen({super.key});

  Future<void> _keep(
    BuildContext context,
    WidgetRef ref,
    PlacesReadResult result,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final String said;
    switch (result) {
      case PlacesReadFailed(:final problem):
        said = _problemText(l10n, problem);
      case PlacesRead():
        final added = await importPlaces(
          ref.read(placesEditorProvider),
          result,
          waypointName: l10n.placesUnnamedWaypoint,
          routeName: l10n.placesUnnamedRoute,
        );
        said = l10n.placesImportDone(
          added.waypoints + added.routes,
          added.skipped,
        );
    }
    messenger.showSnackBar(SnackBar(content: Text(said)));
  }

  Future<void> _importFile(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final Uint8List? bytes;
    try {
      bytes = await ref.read(placesFilePickerProvider)();
    } on Object {
      messenger.showSnackBar(SnackBar(content: Text(l10n.placesImportBroken)));
      return;
    }
    if (bytes == null || !context.mounted) return;
    final read = await readPlacesBytesAway(bytes);
    if (!context.mounted) return;
    await _keep(context, ref, read);
  }

  Future<void> _importText(BuildContext context, WidgetRef ref) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => const _PasteDialog(),
    );
    if (text == null || text.trim().isEmpty || !context.mounted) return;
    final read = await readPlacesAway(text);
    if (!context.mounted) return;
    await _keep(context, ref, read);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final places = ref.watch(placesProvider).value ?? const Places();
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.placesTitle),
          actions: [
            PopupMenuButton<String>(
              key: const ValueKey('places-import'),
              tooltip: l10n.placesImport,
              icon: const Icon(Icons.file_download_outlined),
              onSelected: (choice) => choice == 'file'
                  ? _importFile(context, ref)
                  : _importText(context, ref),
              itemBuilder: (_) => [
                PopupMenuItem(
                  key: const ValueKey('places-import-file'),
                  value: 'file',
                  child: Text(l10n.placesImportFile),
                ),
                PopupMenuItem(
                  key: const ValueKey('places-import-paste'),
                  value: 'paste',
                  child: Text(l10n.placesImportPaste),
                ),
              ],
            ),
            PopupMenuButton<PlacesFormat>(
              key: const ValueKey('places-export-all'),
              tooltip: l10n.placesExportAll,
              enabled: !places.isEmpty,
              icon: const Icon(Icons.save_alt),
              onSelected: (format) => exportPlaces(
                context,
                ref,
                format,
                name: 'waypoints-and-routes',
                waypoints: places.waypoints,
                routes: places.routes,
              ),
              itemBuilder: (_) => [
                for (final format in PlacesFormat.values)
                  PopupMenuItem(
                    key: ValueKey('places-export-all-${format.name}'),
                    value: format,
                    child: Text(placesFormatName(format)),
                  ),
              ],
            ),
            ShareIconButton(
              key: const ValueKey('places-share-all'),
              what: l10n.gshrShareAll,
              onShare: places.isEmpty
                  ? null
                  : (from) async {
                      final format = await pickPlacesFormat(
                        context,
                        sharing: true,
                      );
                      if (format == null || !context.mounted) return;
                      await exportPlaces(
                        context,
                        ref,
                        format,
                        name: 'waypoints-and-routes',
                        waypoints: places.waypoints,
                        routes: places.routes,
                        share: from,
                      );
                    },
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: l10n.placesWaypoints),
              Tab(text: l10n.placesRoutes),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          key: const ValueKey('places-add'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const WaypointEditScreen()),
          ),
          icon: const Icon(Icons.add_location_alt_outlined),
          label: Text(l10n.placesAddWaypoint),
        ),
        body: TabBarView(
          children: [
            _WaypointList(waypoints: places.waypoints),
            _RouteList(routes: places.routes),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}

class _WaypointList extends ConsumerWidget {
  const _WaypointList({required this.waypoints});

  final List<Waypoint> waypoints;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (waypoints.isEmpty) return _Empty(context.l10n.placesNoWaypoints);
    return ListView.builder(
      // Room for the button that floats over the end of the list.
      padding: const EdgeInsets.only(bottom: 96),
      itemCount: waypoints.length,
      itemBuilder: (context, i) {
        final w = waypoints[i];
        return ListTile(
          key: ValueKey('waypoint-${w.id}'),
          leading: const Icon(Icons.place_outlined),
          title: Text(w.name),
          subtitle: Text(
            [
              positionTextFor(ref, w.at),
              if (w.note.isNotEmpty) w.note,
            ].join('\n'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => showWaypoint(context, w, i),
        );
      },
    );
  }
}

class _RouteList extends ConsumerWidget {
  const _RouteList({required this.routes});

  final List<PlaceRoute> routes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (routes.isEmpty) return _Empty(context.l10n.placesNoRoutes);
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 96),
      itemCount: routes.length,
      itemBuilder: (context, i) {
        final r = routes[i];
        return ListTile(
          key: ValueKey('route-${r.id}'),
          leading: const Icon(Icons.route_outlined),
          title: Text(r.name),
          subtitle: Text(
            context.l10n.placesRouteSummary(
              r.points.length,
              shownLength(r.metres, ref.watch(distanceUnitProvider)),
            ),
          ),
          onTap: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            builder: (_) => _RouteSheet(route: r, index: i),
          ),
        );
      },
    );
  }
}

/// One waypoint's details and everything that can be done with it.
class _WaypointSheet extends ConsumerWidget {
  const _WaypointSheet({required this.waypoint, required this.index});

  final Waypoint waypoint;
  final int index;

  void _copy(BuildContext context) {
    final navigator = Navigator.of(context)..pop();
    showCoordinatesSheet(navigator.context, waypoint.at);
  }

  Future<void> _send(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final l10n = context.l10n;
    final store = ref.read(storeProvider);
    final radioKey = ref.read(radioKeyProvider);
    if (radioKey == null) return;
    final channels = await store.channels(radioKey);
    final contacts = await store.contacts(radioKey);
    if (!context.mounted) return;
    final picked = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ChatPicker(channels: channels, contacts: contacts),
    );
    if (picked == null || !context.mounted) return;
    final state = ref.read(connectionProvider);
    navigator.pop();
    final (thread, title) = picked;
    if (ref.read(chatLimitedProvider(thread))) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.areaCantLimit)));
      return;
    }
    // The place goes as the same 📍 text a shared position does, so every
    // app reads it, with the name after it.
    final text = '${positionText(waypoint.at)} ${waypoint.name}';
    String said;
    try {
      if (state is Connected) {
        await sendToThread(state, store, thread, text, waitIfGone: true);
        said = l10n.placesSentTo(title);
      } else {
        await store.saveWaiting(radioKey, thread: thread, body: text);
        said = l10n.goesOutWhenBack;
      }
    } on RadioAway {
      said = l10n.netWaitsForHome;
    } on RadioDisconnected {
      said = l10n.goesOutWhenBack;
    } on RadioRequestException {
      said = l10n.theRadioCouldNotSendIt;
    }
    messenger.showSnackBar(SnackBar(content: Text(said)));
  }

  Future<void> _export(
    BuildContext context,
    WidgetRef ref, [
    ShareFrom? share,
  ]) async {
    final format = await pickPlacesFormat(context, sharing: share != null);
    if (format == null || !context.mounted) return;
    await exportPlaces(
      context,
      ref,
      format,
      name: waypoint.name,
      waypoints: [waypoint],
      share: share,
    );
    if (context.mounted) Navigator.of(context).pop();
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final editor = ref.read(placesEditorProvider);
    Navigator.of(context).pop();
    await editor.removeWaypoint(waypoint.id);
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.placesWaypointDeleted),
        action: SnackBarAction(
          label: l10n.undo,
          onPressed: () => editor.restoreWaypoint(waypoint, index),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final hasRadio = ref.watch(radioKeyProvider) != null;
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
                      waypoint.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 4),
                  PositionLine(waypoint.at),
                  if (waypoint.elevation case final metres?)
                    Text(
                      '${l10n.placesElevation}: '
                      '${shownAccuracy(metres, ref.watch(distanceUnitProvider))}',
                    ),
                  if (waypoint.note.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(waypoint.note),
                    ),
                ],
              ),
            ),
            ListTile(
              key: const ValueKey('waypoint-copy'),
              leading: const Icon(Icons.copy),
              title: Text(l10n.copyCoordinates),
              onTap: () => _copy(context),
            ),
            ListTile(
              key: const ValueKey('waypoint-map'),
              leading: const Icon(Icons.map_outlined),
              title: Text(l10n.showOnMap),
              onTap: () => Navigator.of(context).pushReplacement(
                MaterialPageRoute<void>(
                  builder: (_) => PositionMapScreen(
                    position: waypoint.at,
                    label: waypoint.name,
                  ),
                ),
              ),
            ),
            ListTile(
              key: const ValueKey('waypoint-send'),
              leading: const Icon(Icons.send_outlined),
              title: Text(l10n.placesSendToChat),
              subtitle: hasRadio ? null : Text(l10n.placesNoRadio),
              enabled: hasRadio,
              onTap: () => _send(context, ref),
            ),
            ListTile(
              key: const ValueKey('waypoint-export'),
              leading: const Icon(Icons.save_alt),
              title: Text(l10n.placesExport),
              onTap: () => _export(context, ref),
            ),
            ShareTile(
              key: const ValueKey('waypoint-share'),
              onShare: (from) => _export(context, ref, from),
            ),
            ListTile(
              key: const ValueKey('waypoint-edit'),
              leading: const Icon(Icons.edit_outlined),
              title: Text(l10n.placesEdit),
              onTap: () => Navigator.of(context).pushReplacement(
                MaterialPageRoute<void>(
                  builder: (_) => WaypointEditScreen(editing: waypoint),
                ),
              ),
            ),
            ListTile(
              key: const ValueKey('waypoint-delete'),
              leading: const Icon(Icons.delete_outline),
              title: Text(l10n.delete),
              onTap: () => _delete(context, ref),
            ),
          ],
        ),
      ),
    );
  }
}

/// Picks the channel or person a place is sent to.
class _ChatPicker extends StatelessWidget {
  const _ChatPicker({required this.channels, required this.contacts});

  final List<Channel> channels;
  final List<Contact> contacts;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ListView(
      shrinkWrap: true,
      children: [
        ListTile(title: Text(context.l10n.placesSendToChat)),
        for (final c in channels)
          if (c.name.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.tag),
              title: Text(c.name),
              onTap: () =>
                  Navigator.pop(context, (Threads.channel(c.slot), c.name)),
            ),
        for (final c in contacts)
          if (c.type == NodeType.chat.value)
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(c.name),
              onTap: () =>
                  Navigator.pop(context, (Threads.direct(c.publicKey), c.name)),
            ),
      ],
    ),
  );
}

/// One route and everything that can be done with it.
class _RouteSheet extends ConsumerWidget {
  const _RouteSheet({required this.route, required this.index});

  final PlaceRoute route;
  final int index;

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final editor = ref.read(placesEditorProvider);
    final navigator = Navigator.of(context);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(name: route.name),
    );
    if (name == null) return;
    await editor.renameRoute(route.id, name);
    navigator.pop();
  }

  Future<void> _export(
    BuildContext context,
    WidgetRef ref, [
    ShareFrom? share,
  ]) async {
    final format = await pickPlacesFormat(context, sharing: share != null);
    if (format == null || !context.mounted) return;
    await exportPlaces(
      context,
      ref,
      format,
      name: route.name,
      routes: [route],
      share: share,
    );
    if (context.mounted) Navigator.of(context).pop();
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final editor = ref.read(placesEditorProvider);
    Navigator.of(context).pop();
    await editor.removeRoute(route.id);
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.placesRouteDeleted),
        action: SnackBarAction(
          label: l10n.undo,
          onPressed: () => editor.restoreRoute(route, index),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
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
                      route.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.placesRouteSummary(
                      route.points.length,
                      shownLength(
                        route.metres,
                        ref.watch(distanceUnitProvider),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ListTile(
              key: const ValueKey('route-map'),
              leading: const Icon(Icons.map_outlined),
              title: Text(l10n.showOnMap),
              onTap: () => Navigator.of(context).pushReplacement(
                MaterialPageRoute<void>(
                  builder: (_) => RouteMapScreen(route: route),
                ),
              ),
            ),
            ListTile(
              key: const ValueKey('route-rename'),
              leading: const Icon(Icons.edit_outlined),
              title: Text(l10n.renameAction),
              onTap: () => _rename(context, ref),
            ),
            ListTile(
              key: const ValueKey('route-export'),
              leading: const Icon(Icons.save_alt),
              title: Text(l10n.placesExport),
              onTap: () => _export(context, ref),
            ),
            ShareTile(
              key: const ValueKey('route-share'),
              onShare: (from) => _export(context, ref, from),
            ),
            ListTile(
              key: const ValueKey('route-delete'),
              leading: const Icon(Icons.delete_outline),
              title: Text(l10n.delete),
              onTap: () => _delete(context, ref),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for a name, starting from [name]. Gives null when backed out of.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.name});

  final String name;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.renameAction),
    content: TextField(
      key: const ValueKey('places-name-field'),
      controller: _name,
      autofocus: true,
      maxLength: maxPlaceName,
      decoration: InputDecoration(labelText: context.l10n.name),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.l10n.cancel),
      ),
      TextButton(
        onPressed: () {
          final name = _name.text.trim();
          if (name.isNotEmpty) Navigator.of(context).pop(name);
        },
        child: Text(context.l10n.save),
      ),
    ],
  );
}

/// Takes pasted GPX, KML or GeoJSON text. Gives null when backed out of.
class _PasteDialog extends StatefulWidget {
  const _PasteDialog();

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.placesImportPaste),
    content: SizedBox(
      width: 480,
      child: TextField(
        key: const ValueKey('places-paste-field'),
        controller: _text,
        autofocus: true,
        minLines: 4,
        maxLines: 10,
        decoration: InputDecoration(
          hintText: context.l10n.placesImportPasteHint,
          border: const OutlineInputBorder(),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.l10n.cancel),
      ),
      TextButton(
        key: const ValueKey('places-paste-import'),
        onPressed: () => Navigator.of(context).pop(_text.text),
        child: Text(context.l10n.placesImport),
      ),
    ],
  );
}

/// The form for a new waypoint, or for changing one.
class WaypointEditScreen extends ConsumerStatefulWidget {
  const WaypointEditScreen({this.editing, this.at, this.name, super.key});

  /// The waypoint being changed; null for a new one.
  final Waypoint? editing;

  /// Where a new waypoint starts, such as a place shared in a chat.
  final LatLng? at;

  /// What a new waypoint is called to start with.
  final String? name;

  @override
  ConsumerState<WaypointEditScreen> createState() => _WaypointEditState();
}

class _WaypointEditState extends ConsumerState<WaypointEditScreen> {
  late final _name = TextEditingController(
    text: widget.editing?.name ?? widget.name ?? '',
  );
  late final _latitude = TextEditingController(
    text: _shown(widget.editing?.latitude ?? widget.at?.latitude),
  );
  late final _longitude = TextEditingController(
    text: _shown(widget.editing?.longitude ?? widget.at?.longitude),
  );
  late final _elevation = MeasureController(widget.editing?.elevation);
  late final _note = TextEditingController(text: widget.editing?.note ?? '');
  bool _locating = false;
  String? _nameError;
  String? _placeError;

  static String _shown(double? value) => value == null ? '' : '$value';

  @override
  void dispose() {
    _name.dispose();
    _latitude.dispose();
    _longitude.dispose();
    _elevation.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _useMyPosition() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    setState(() => _locating = true);
    LatLng? here;
    try {
      here = await ref
          .read(phonePositionProvider)()
          .timeout(const Duration(seconds: 15));
    } on Object {
      here = null;
    }
    if (!mounted) return;
    setState(() => _locating = false);
    if (here == null) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.locationIsOffOrNotAllowed)),
      );
      return;
    }
    final point = PlacePoint(here.latitude, here.longitude);
    _latitude.text = '${point.latitude}';
    _longitude.text = '${point.longitude}';
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final editor = ref.read(placesEditorProvider);
    final name = _name.text.trim();
    final latitude = typedCoordinate(_latitude.text);
    final longitude = typedCoordinate(_longitude.text);
    final placed =
        latitude != null &&
        longitude != null &&
        validCoordinates(latitude, longitude);
    setState(() {
      _nameError = name.isEmpty ? l10n.placesNameMissing : null;
      _placeError = placed ? null : l10n.placesBadCoordinates;
    });
    if (name.isEmpty || !placed) return;
    final waypoint = Waypoint(
      id: widget.editing?.id,
      name: name,
      latitude: latitude,
      longitude: longitude,
      elevation: _elevation.metres,
      note: _note.text,
    );
    if (widget.editing != null) {
      await editor.updateWaypoint(waypoint);
    } else {
      final full = (await editor.all()).waypoints.length >= maxWaypoints;
      if (full || !await editor.addWaypoint(waypoint)) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(full ? l10n.placesFull : l10n.placesAlreadySaved),
          ),
        );
        return;
      }
      messenger.showSnackBar(SnackBar(content: Text(l10n.placesSaved)));
    }
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    _elevation.showIn(ref.watch(distanceUnitProvider));
    const numbers = TextInputType.numberWithOptions(
      signed: true,
      decimal: true,
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.editing == null
              ? l10n.placesAddWaypoint
              : l10n.placesEditWaypoint,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            key: const ValueKey('waypoint-name'),
            controller: _name,
            maxLength: maxPlaceName,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: l10n.name,
              errorText: _nameError,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('waypoint-latitude'),
            controller: _latitude,
            keyboardType: numbers,
            decoration: InputDecoration(
              labelText: l10n.latitude,
              errorText: _placeError,
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('waypoint-longitude'),
            controller: _longitude,
            keyboardType: numbers,
            decoration: InputDecoration(labelText: l10n.longitude),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('waypoint-my-position'),
              onPressed: _locating ? null : _useMyPosition,
              icon: const Icon(Icons.near_me_outlined),
              label: Text(l10n.placesUseMyPosition),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('waypoint-elevation'),
            controller: _elevation.field,
            keyboardType: numbers,
            decoration: InputDecoration(
              labelText: '${l10n.placesElevation} (${_elevation.unitName})',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('waypoint-note'),
            controller: _note,
            maxLength: maxPlaceNote,
            minLines: 2,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: l10n.placesNote),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const ValueKey('waypoint-save'),
            onPressed: _save,
            child: Text(l10n.save),
          ),
        ],
      ),
    );
  }
}

/// One route drawn on a map.
class RouteMapScreen extends ConsumerWidget {
  const RouteMapScreen({required this.route, super.key});

  final PlaceRoute route;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final line = [for (final p in route.points) p.at];
    return Scaffold(
      appBar: AppBar(title: Text(route.name)),
      body: Column(
        children: [
          ListTile(
            title: Text(
              context.l10n.placesRouteSummary(
                route.points.length,
                shownLength(route.metres, ref.watch(distanceUnitProvider)),
              ),
            ),
          ),
          Expanded(
            child: FlutterMap(
              options: MapOptions(
                initialCenter: line.first,
                initialZoom: 14,
                initialCameraFit: CameraFit.coordinates(
                  coordinates: line,
                  padding: const EdgeInsets.all(32),
                  maxZoom: 16,
                ),
              ),
              children: [
                ?ref.watch(mapTilesProvider),
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: line,
                      strokeWidth: 4,
                      color: Theme.of(context).colorScheme.tertiary,
                      pattern: StrokePattern.dashed(segments: const [10, 8]),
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
