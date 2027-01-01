import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/places.dart';
import 'package:notoryx_core/app/distance_text.dart';
import 'package:notoryx_core/app/range_rings.dart' show DistanceUnit;
import 'package:notoryx_core/app/zone_alerts.dart';
import 'package:notoryx_core/data/data.dart';

// About 111 m per 0.001 degree of latitude.
const lat0 = 45.0, lon0 = -110.0;
Watched at(double dLat, double dLon, {String key = 'a'}) =>
    (key: key, name: 'Ann', lat: lat0 + dLat, lon: lon0 + dLon);
const Zone camp = (
  id: 'camp',
  name: 'Camp',
  lat: lat0,
  lon: lon0,
  radius: 200,
  on: ZoneAlertOn.both,
);

Contact contact(String key, {bool favourite = false, double? lat}) => Contact(
  radioKey: 'r',
  publicKey: key,
  type: 1,
  flags: favourite ? 1 : 0,
  outPathLength: -1,
  outPath: Uint8List(0),
  name: 'C$key',
  lastAdvert: 0,
  latitude: lat,
  longitude: lat == null ? null : lon0,
  lastModified: 0,
);

void main() {
  test('distances', () {
    expect(metresBetween(lat0, lon0, lat0 + .001, lon0), closeTo(111.2, .5));
    final trail = [(lat: lat0, lon: lon0), (lat: lat0, lon: lon0 + .01)];
    expect(metresFromTrail(lat0 + .001, lon0 + .005, trail), closeTo(111, 1));
    expect(metresFromTrail(lat0, lon0, const []), isNull);
    expect(shownLimit(120, DistanceUnit.metric), '120 m');
    expect(shownLimit(1500, DistanceUnit.metric), '1.5 km');
  });

  test('zones: silent first sighting, one alert per crossing, no wobble', () {
    final w = ZoneWatcher();
    expect(w.observe([at(0, 0)], zones: [camp]), isEmpty);
    final left = w.observe([at(.003, 0)], zones: [camp]);
    expect(left.single.kind, ZoneAlertKind.left);
    expect(w.observe([at(.0035, 0)], zones: [camp]), isEmpty);
    expect(
      w.observe([at(0, 0)], zones: [camp]).single.kind,
      ZoneAlertKind.entered,
    );
    // ~210 m: outside 200 m but inside the slack.
    expect(w.observe([at(.00189, 0)], zones: [camp]), isEmpty);
  });

  test('trail: alerts once, re-arms after coming back', () {
    final w = ZoneWatcher();
    final trail = [(lat: lat0, lon: lon0), (lat: lat0, lon: lon0 + .02)];
    List<ZoneAlert> look(double d) =>
        w.observe([at(d, .01)], zones: const [], trail: trail);
    expect(look(0), isEmpty);
    expect(look(.0015).single.kind, ZoneAlertKind.offTrail);
    expect(look(.002), isEmpty);
    expect(look(.0003), isEmpty);
    expect(look(.0015), hasLength(1));
    final fresh = ZoneWatcher();
    expect(
      fresh.observe([at(.01, .01)], zones: const [], trail: trail),
      isEmpty,
    );
    expect(
      fresh.observe([at(.011, .01)], zones: const [], trail: trail),
      isEmpty,
    );
  });

  test('settings survive encoding and junk is ignored', () {
    final s = ZoneSettings.decode(
      const ZoneSettings(
        enabled: true,
        favouritesOnly: false,
        includeRadio: false,
        zones: [camp],
        trackId: 7,
        offTrailMetres: 250,
      ).encode(),
    );
    expect(s.enabled, isTrue);
    expect(s.favouritesOnly, isFalse);
    expect(s.includeRadio, isFalse);
    expect(s.zones.single.name, 'Camp');
    expect(s.trackId, 7);
    expect(s.offTrailMetres, 250);
    expect(ZoneSettings.decode('nope').enabled, isFalse);
    expect(ZoneSettings.decode(null).favouritesOnly, isTrue);
  });

  test('a saved route is kept apart from a track, and old settings read', () {
    final route = ZoneSettings.decode(
      const ZoneSettings(routeId: 'r1').encode(),
    );
    expect(route.routeId, 'r1');
    expect(route.trackId, isNull);
    expect(route.hasTrail, isTrue);
    final old = ZoneSettings.decode('{"track":7}');
    expect((old.trackId, old.routeId, old.routeGone), (7, null, false));
    expect(
      const ZoneSettings(trackId: 7).trailMark,
      isNot(const ZoneSettings(routeId: '7').trailMark),
    );
  });

  test('watching a route stops when it is deleted, and says so', () async {
    final db = MeshDatabase.inMemory();
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    final editor = container.read(placesEditorProvider);
    await editor.addRoute(
      PlaceRoute(
        name: 'Ridge walk',
        points: [PlacePoint(46.5, 8.25), PlacePoint(46.6, 8.25)],
      ),
    );
    final route = (await editor.all()).routes.single;
    container.listen(zoneSettingsProvider, (_, _) {});
    await container.read(zoneSettingsProvider.future);
    await container.read(zoneSettingsProvider.notifier).setRoute(route);
    var s = container.read(zoneSettingsProvider).value!;
    expect((s.routeId, s.trail.length), (route.id, 2));

    // Read again after a restart, it follows the same route.
    container.invalidate(zoneSettingsProvider);
    s = await container.read(zoneSettingsProvider.future);
    expect(s.trail.first, (lat: 46.5, lon: 8.25));

    await editor.removeRoute(route.id);
    await pumpEventQueue(times: 200);
    s = container.read(zoneSettingsProvider).value!;
    expect((s.trailMark, s.hasTrail, s.routeGone), (null, false, true));
    expect(s.trail, isEmpty);
    final saved = await MeshStore(db).setting(ZoneSettings.key);
    expect(ZoneSettings.decode(saved).routeGone, isTrue);

    // An undo brings it back, also after a restart in between.
    container.invalidate(zoneSettingsProvider);
    s = await container.read(zoneSettingsProvider.future);
    expect(s.routeGone, isTrue);
    await editor.restoreRoute(route, 0);
    await pumpEventQueue(times: 200);
    s = container.read(zoneSettingsProvider).value!;
    expect((s.trailMark, s.routeGone), ('route:${route.id}', false));
    expect(s.trail, hasLength(2));
    final back = ZoneSettings.decode(
      await MeshStore(db).setting(ZoneSettings.key),
    );
    expect(back.routeGone, isFalse);
  });

  test('who is watched', () {
    final people = watchedPeople(
      const ZoneSettings(),
      [
        contact('1', favourite: true, lat: lat0),
        contact('2', lat: lat0),
        contact('3', favourite: true),
      ],
      radio: (name: 'Me', lat: lat0, lon: lon0),
    );
    expect(people.map((p) => p.name), ['Me', 'C1']);
    expect(
      watchedPeople(
        const ZoneSettings(favouritesOnly: false, includeRadio: false),
        [contact('1', favourite: true, lat: lat0), contact('2', lat: lat0)],
      ).map((p) => p.name),
      ['C1', 'C2'],
    );
  });

  test('alert text in English and Spanish', () {
    const ZoneAlert a = (
      kind: ZoneAlertKind.left,
      key: 'k',
      name: 'Sam',
      zone: camp,
      metres: null,
    );
    expect(
      zoneAlertText(alertStrings(const Locale('en')), a).body,
      'Sam has left Camp.',
    );
    expect(
      zoneAlertText(alertStrings(const Locale('es')), a).body,
      'Sam ha salido de Camp.',
    );
    expect(alertStrings(const Locale('ar')).zoneOnBoth, 'Both');
  });
}
