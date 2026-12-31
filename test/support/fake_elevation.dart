import 'dart:convert';
import 'dart:io';

import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/elevation.dart';

/// A reply as the elevation service writes it.
ElevationReply heightsReply(List<double?> heights) =>
    (status: 200, body: jsonEncode({'elevation': heights}));

/// A service whose ground is as high as [height] says, null for unknown.
ElevationFetch groundLike(double? Function(LatLng at) height) =>
    (points, _) async => heightsReply([for (final p in points) height(p)]);

/// Sea level everywhere.
final ElevationFetch flatGround = groundLike((_) => 0);

/// A phone without a connection.
Future<ElevationReply> noInternet(List<LatLng> points, ElevationCancel stop) =>
    throw const SocketException('No connection');

/// An app that has never seen a radio, and doesn't look for one.
class NoRadio extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}
