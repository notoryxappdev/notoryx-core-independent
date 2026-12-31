import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/coverage_gaps.dart';
import 'package:notoryx_core/app/coverage_report.dart';
import 'package:notoryx_core/app/coverage_sharing.dart';
import 'package:notoryx_core/app/coverage_targets.dart';
import 'package:notoryx_core/screens/map_tab.dart' show mapTilesProvider;

import 'connected_app.dart';
import 'radio_frames.dart';

/// A [CoverageVault] in memory.
class MemoryVault implements CoverageVault {
  final values = <String, String>{};

  /// Has every write fail, as on a device without secure storage.
  bool broken = false;

  @override
  Future<String?> read(String name) async => values[name];

  @override
  Future<void> write(String name, String value) async {
    if (broken) throw StateError('no secure storage');
    values[name] = value;
  }

  @override
  Future<void> delete(String name) async => values.remove(name);
}

/// Stands in for H3, which tests can't load: hexagons are squares of 0.01
/// degrees, named the way H3 names its cells.
String testCell(double lat, double lon) {
  final y = ((lat + 90) * 100).floor(), x = ((lon + 180) * 100).floor();
  return '88${y.toRadixString(16).padLeft(6, '0')}'
      '${x.toRadixString(16).padLeft(7, '0')}';
}

/// The shape of a [testCell].
({LatLng centre, List<LatLng> corners})? testShape(String cell) {
  if (cell.length != 15) return null;
  final lat = int.parse(cell.substring(2, 8), radix: 16) / 100 - 90;
  final lon = int.parse(cell.substring(8), radix: 16) / 100 - 180;
  return (
    centre: LatLng(lat + 0.005, lon + 0.005),
    corners: [
      LatLng(lat, lon),
      LatLng(lat, lon + 0.01),
      LatLng(lat + 0.01, lon + 0.01),
      LatLng(lat + 0.01, lon),
    ],
  );
}

/// Everything the coverage tools reach outside the app, faked.
class CoverageRig {
  DateTime now = DateTime.utc(2026, 12, 30, 12);
  final vault = MemoryVault();
  final fixes = StreamController<CoverageFix>.broadcast();
  final posts = <({Uri url, String body, Map<String, String> headers})>[];

  /// What a server answers, by its host. Others say 200.
  final answers = <String, ({int status, String body})>{};

  /// What GPS says when asked, or null when it doesn't answer.
  CoverageFix? probe;
  int probes = 0;
  bool allowed = true;
  bool wifi = true;
  CoverageFix? lastKnown;

  /// Heavy work that waits until it is let go, when set.
  Completer<void>? workGate;
  final saved = <({String name, String text})>[];
  String? picked;

  CoverageFix fix(double lat, double lon, {double accuracy = 8}) =>
      (latitude: lat, longitude: lon, accuracy: accuracy, time: now);

  Future<T> _work<T>(T Function() work) async {
    await workGate?.future;
    return work();
  }

  List<Override> get overrides => [
    coverageVaultProvider.overrideWithValue(vault),
    coverageFixesProvider.overrideWithValue(() => fixes.stream),
    coverageFixNowProvider.overrideWithValue(() async {
      probes++;
      return probe;
    }),
    coverageLocationAllowedProvider.overrideWithValue(() async => allowed),
    coverageCellOfProvider.overrideWithValue(testCell),
    coverageCellShapeProvider.overrideWithValue(testShape),
    coverageOnWifiProvider.overrideWithValue(() async => wifi),
    coveragePostProvider.overrideWithValue((url, body, headers) async {
      posts.add((url: url, body: body, headers: headers));
      return answers[url.host] ?? (status: 200, body: '{}');
    }),
    gapLastKnownFixProvider.overrideWithValue(() async => lastKnown),
    coverageFileSaverProvider.overrideWithValue((name, bytes) async {
      saved.add((name: name, text: utf8.decode(bytes)));
      return true;
    }),
    coverageReportPickerProvider.overrideWithValue(() async => picked),
    // On the spot: another thread can't answer in a test's own time.
    coverageWorkProvider.overrideWithValue(_work),
    mapTilesProvider.overrideWithValue(null),
  ];
}

/// The container a screen under test runs in.
ProviderContainer containerOf(WidgetTester tester, Type screen) =>
    ProviderScope.containerOf(tester.element(find.byType(screen)));

/// An advert as the radio reports hearing it.
List<int> nodeAdvert({
  required int at,
  required int key,
  String name = 'Ridge Relay',
  int type = 2,
  List<List<int>> path = const [],
  double snr = 5,
  double? lat,
  double? lon,
}) {
  final frame = heardAdvertFrame(
    at: at,
    key: List.filled(32, key),
    path: path,
    snr: snr,
  );
  // The helper ends in a chat node's flags and the name "Test Node".
  return [
    ...frame.sublist(0, frame.length - 10),
    0x80 | type | (lat == null ? 0 : 0x10),
    if (lat != null) ...[
      ...Uint8List.sublistView(
        Int32List.fromList([(lat * 1e6).round(), (lon! * 1e6).round()]),
      ),
    ],
    ...utf8.encode(name),
  ];
}

extension CoverageRadio on ConnectedApp {
  /// Does [work] of the app's own, whose futures belong to the test's clock,
  /// and lets everything catch up until it is done.
  Future<T> act<T>(Future<T> Function() work) async {
    final done = work();
    var finished = false;
    unawaited(
      done.then((_) => finished = true, onError: (_) => finished = true),
    );
    for (var i = 0; i < 40 && !finished; i++) {
      await settle(1);
    }
    expect(finished, isTrue, reason: 'it never finished');
    return done;
  }

  /// Has the radio hear [frame], and lets the app work it out.
  Future<void> hear(List<int> frame) async {
    radio.link.emit(frame);
    await settle(3);
  }
}
