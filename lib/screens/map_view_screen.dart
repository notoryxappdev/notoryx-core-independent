import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'map_filter_sheet.dart';

/// What stands beside the markers on the map, and how dark it is, as a page
/// of its own for the settings.
class MapViewScreen extends StatelessWidget {
  const MapViewScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.gmapViewTitle)),
    body: ListView(children: const [MapViewTiles(heading: false)]),
  );
}
