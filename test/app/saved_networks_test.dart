import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/saved_networks.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/presets/area_preset.dart';

RadioSettings _on(double mhz) =>
    (frequencyMhz: mhz, bandwidthKhz: 62.5, spreadingFactor: 7, codingRate: 5);

NetworkSighting _seen(
  String name,
  int minute, {
  double? lat,
  double? lon,
  List<String> nodes = const [],
}) => NetworkSighting(
  name: name,
  settings: _on(912),
  at: DateTime.utc(2026, 12, 31, 10, minute),
  packets: 3,
  bestSnr: 4.5,
  bestRssi: -101,
  latitude: lat,
  longitude: lon,
  nodes: nodes,
);

void main() {
  late MeshDatabase db;
  late MeshStore store;
  setUp(() {
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
  });
  tearDown(() => db.close());

  Future<List<SavedNetwork>> saved() async =>
      decodeNetworks(await store.setting(savedNetworksSetting));

  test('the same settings are the same network', () async {
    expect(await saveNetwork(store, ' Valley ', _on(912)), NetworkSaved.added);
    expect(await saveNetwork(store, 'Lake', _on(915)), NetworkSaved.added);
    expect(await saveNetwork(store, 'Dale', _on(912)), NetworkSaved.renamed);
    expect([for (final n in await saved()) n.name], ['Dale', 'Lake']);
    await removeNetwork(store, _on(912));
    expect([for (final n in await saved()) n.name], ['Lake']);
  });

  test('settings no radio takes aren’t saved', () async {
    expect(await saveNetwork(store, '  ', _on(912)), NetworkSaved.invalid);
    for (final bad in <RadioSettings>[
      _on(0),
      _on(double.nan),
      (
        frequencyMhz: 912,
        bandwidthKhz: 62.5,
        spreadingFactor: 13,
        codingRate: 5,
      ),
      (
        frequencyMhz: 912,
        bandwidthKhz: 62.5,
        spreadingFactor: 7,
        codingRate: 9,
      ),
      (frequencyMhz: 912, bandwidthKhz: 0, spreadingFactor: 7, codingRate: 5),
    ]) {
      expect(await saveNetwork(store, 'Bad', bad), NetworkSaved.invalid);
    }
    expect(await saved(), isEmpty);
  });

  test('there is an end to the list, but renaming still works', () async {
    await store.saveSetting(
      savedNetworksSetting,
      encodeNetworks([
        for (var i = 0; i < maxSavedNetworks; i++)
          SavedNetwork(name: 'n$i', settings: _on(900 + i / 10)),
      ]),
    );
    expect(await saveNetwork(store, 'New', _on(927)), NetworkSaved.full);
    expect(await saveNetwork(store, 'New', _on(900)), NetworkSaved.renamed);
    expect(await saved(), hasLength(maxSavedNetworks));
  });

  test('sightings: the newest are kept, and clearing empties them', () async {
    await store.saveSetting(
      sightingsSetting,
      jsonEncode([
        for (var i = 0; i < maxSightings; i++)
          {'name': 'old$i', ...settingsJson(_on(912)), 'at': i, 'packets': 1},
      ]),
    );
    await addSighting(store, _seen('new', 1, lat: 35, lon: -83));
    final all = decodeSightings(await store.setting(sightingsSetting));
    expect(all, hasLength(maxSightings));
    expect((all.first.name, all.last.name), ('old1', 'new'));
    expect((all.last.latitude, all.last.bestRssi), (35, -101));
    await clearSightings(store);
    expect(decodeSightings(await store.setting(sightingsSetting)), isEmpty);
  });

  test('damaged lists are read as far as they go', () {
    expect(decodeNetworks('junk'), isEmpty);
    expect(decodeNetworks('[1,{"name":"x"}]'), isEmpty);
    expect(decodeSightings('{}'), isEmpty);
    expect(decodeSightings('[{"name":"x"},null]'), isEmpty);
  });

  test('CSV: UTC times, oldest first, nothing that runs', () {
    final rows = const LineSplitter().convert(
      sightingsCsv([
        _seen('=SUM(1)', 5, nodes: ['Ridge; Relay', 'Sam']),
        _seen('Valley, "east"', 2, lat: 35, lon: -83),
      ]),
    );
    expect(rows, hasLength(3));
    expect(
      rows[1],
      '2026-12-31T10:02:00.000Z,"Valley, ""east""",912.0,62.5,7,5,35.0,-83.0,'
      '3,4.5,-101,',
    );
    expect(rows[2], startsWith("2026-12-31T10:05:00.000Z,'=SUM(1),"));
    expect(rows[2], endsWith('"Ridge, Relay;Sam"'));
  });

  test('GPX: only those with a place, and safe names', () {
    final gpx = sightingsGpx([
      _seen('A <b> & c', 1, lat: 35, lon: -83),
      _seen('nowhere', 2),
    ]);
    expect('<wpt '.allMatches(gpx), hasLength(1));
    expect(gpx, contains('<name>A &lt;b&gt; &amp; c</name>'));
    expect(gpx, contains('<time>2026-12-31T10:01:00.000Z</time>'));
  });
}
