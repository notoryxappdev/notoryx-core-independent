import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/distance_text.dart';
import '../app/range_rings.dart' show DistanceUnit, metresBetween;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'node_page.dart';

export '../app/time_ago.dart';

/// What the app knows about one node, whether it's a contact or only heard
/// nearby. Built from either kind of row.
typedef NodeSummary = ({
  String publicKey,
  String name,
  NodeType type,
  double? latitude,
  double? longitude,
  int lastAdvert,
  bool isContact,
  bool favourite,
  int? outPathLength,
});

NodeSummary nodeFromContact(Contact c) => (
  publicKey: c.publicKey,
  name: c.name,
  type: NodeType.fromByte(c.type),
  latitude: c.latitude,
  longitude: c.longitude,
  lastAdvert: c.lastAdvert,
  isContact: true,
  favourite: c.flags & 1 == 1,
  outPathLength: c.outPathLength,
);

NodeSummary nodeFromDiscovered(DiscoveredData d) => (
  publicKey: d.publicKey,
  name: d.name,
  type: NodeType.fromByte(d.type),
  latitude: d.latitude,
  longitude: d.longitude,
  lastAdvert: d.lastAdvert,
  isContact: false,
  favourite: false,
  outPathLength: null,
);

/// The node's kind in [l10n]'s language, or English without it.
String nodeKind(NodeType type, [AppLocalizations? l10n]) => switch (type) {
  NodeType.repeater => l10n?.kindRepeater ?? 'Repeater',
  NodeType.room => l10n?.kindRoomServer ?? 'Room server',
  NodeType.sensor => l10n?.kindSensor ?? 'Sensor',
  _ => l10n?.kindPerson ?? 'Person',
};

IconData nodeIcon(NodeType type) => switch (type) {
  NodeType.repeater => Icons.cell_tower,
  NodeType.room => Icons.forum_outlined,
  NodeType.sensor => Icons.sensors,
  _ => Icons.person_outline,
};

/// "direct", "2 hops", or "no route yet" from an encoded path length.
String routeText(int? outPathLength, [AppLocalizations? l10n]) {
  if (outPathLength == null || outPathLength == pathUnknown) {
    return l10n?.noRouteYetFlood ?? 'No route yet (messages flood)';
  }
  final hops = outPathLength & 0x3F;
  if (l10n != null) return l10n.routeHops(hops);
  return hops == 0
      ? 'Direct'
      : hops == 1
      ? '1 hop'
      : '$hops hops';
}

/// How far apart two points are: "1.2 km", "850 m", "0.7 mi".
String distanceText(LatLng a, LatLng b, DistanceUnit unit) =>
    shownDistance(metresBetween(a, b), unit);

/// Opens the page with a node's details and what you can do with it.
/// [fromTheirChat] leaves out the button that opens their chat.
Future<void> showNodeDetails(
  BuildContext context,
  WidgetRef ref,
  NodeSummary node, {
  LatLng? from,
  bool fromTheirChat = false,
  String? note,
  String? guessed,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => NodePage(
      node: node,
      from: from,
      fromTheirChat: fromTheirChat,
      note: note,
      guessed: guessed,
    ),
  ),
);
