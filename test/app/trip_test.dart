import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/trip.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';

final en = lookupAppLocalizations(const Locale('en'));

const radioKey = 'aa11';
final sam = 'a1' * 32;
final ridge = 'b2' * 32;

Contact contact(
  String key,
  String name, {
  int lastAdvert = 0,
  int path = 0xFF,
}) => Contact(
  radioKey: radioKey,
  publicKey: key,
  name: name,
  type: 1,
  flags: 0,
  outPathLength: path,
  outPath: Uint8List(0),
  lastAdvert: lastAdvert,
  lastModified: 1,
);

class _Saved extends ConnectionController {
  @override
  RadioConnectionState build() =>
      const ViewingSaved(radioKey: radioKey, radioName: 'Test radio');
}

class _NoTimer extends Safety {
  @override
  Future<void> startTimer(Duration every) async =>
      throw const SafetyException('no timer');
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('plan', () {
    test('survives being stored, started time included', () {
      final started = DateTime(2026, 12, 30, 8, 15);
      final plan = TripPlan(
        name: 'North ridge',
        startedAt: started,
        every: const Duration(hours: 2),
      );
      final again = TripPlan.decode(plan.encode());
      expect(again.name, 'North ridge');
      expect(again.startedAt, started);
      expect(again.every, const Duration(hours: 2));
      expect(again.started, isTrue);
    });

    test('unreadable or missing gives an empty plan', () {
      for (final raw in [null, 'not json', '[]', '{"name": 7}']) {
        final plan = TripPlan.decode(raw);
        expect(plan.name, '');
        expect(plan.started, isFalse);
        expect(plan.every, isNull);
      }
    });

    test('copyWith can clear the start and the interval', () {
      final plan = TripPlan(
        name: 'A',
        startedAt: DateTime(2026),
        every: const Duration(hours: 1),
      );
      expect(plan.copyWith(startedAt: null).started, isFalse);
      expect(plan.copyWith(every: null).every, isNull);
      expect(plan.copyWith(name: 'B').startedAt, DateTime(2026));
    });

    test('a name is trimmed and cut to 48 characters', () {
      expect(cleanTripName('  North   ridge \n'), 'North ridge');
      expect(cleanTripName('x' * 60).length, maxTripNameLength);
      expect(cleanTripName('é' * 50).runes.length, maxTripNameLength);
      expect(cleanTripName('   '), '');
    });
  });

  group('log', () {
    final t = DateTime(2026, 12, 30, 9);
    final entries = [
      TripLogEntry(
        at: t,
        kind: TripLogKind.deadZone,
        text: 'Gully, nothing gets out',
        position: const LatLng(46.5, -121.25),
      ),
      TripLogEntry(
        at: t,
        kind: TripLogKind.received,
        text: 'At the hut',
        who: 'Sam',
      ),
      TripLogEntry(at: t, kind: TripLogKind.sent, text: "Check-in: I'm OK."),
      TripLogEntry(at: t, kind: TripLogKind.radioOff),
      TripLogEntry(at: t, kind: TripLogKind.missed),
      TripLogEntry(at: t, kind: TripLogKind.note, text: 'Water at the spring'),
      TripLogEntry(at: t, kind: TripLogKind.started, text: 'North ridge'),
    ];

    test('survives being stored', () {
      final again = decodeTripLog(encodeTripLog(entries));
      expect(again.length, entries.length);
      expect(again.first.kind, TripLogKind.deadZone);
      expect(again.first.position, const LatLng(46.5, -121.25));
      expect(again.first.at, t);
      expect(again[1].who, 'Sam');
      expect(again[1].text, 'At the hut');
      expect(again[3].text, '');
      expect(again[3].position, isNull);
    });

    test('skips what it cannot read', () {
      expect(decodeTripLog(null), isEmpty);
      expect(decodeTripLog('nope'), isEmpty);
      expect(decodeTripLog('{"a": 1}'), isEmpty);
      final mixed = decodeTripLog(
        jsonEncode([
          {'t': 5, 'k': 'note', 'x': 'kept'},
          {'t': 5, 'k': 'from the future'},
          {'k': 'note'},
          7,
        ]),
      );
      expect(mixed.single.text, 'kept');
    });

    test('new lines go on top and the oldest fall off after 1,000', () {
      var log = <TripLogEntry>[];
      for (var i = 0; i < maxTripLogEntries + 5; i++) {
        log = withTripLogEntry(
          log,
          TripLogEntry(at: t, kind: TripLogKind.note, text: 'n$i'),
        );
      }
      expect(log.length, maxTripLogEntries);
      expect(log.first.text, 'n${maxTripLogEntries + 4}');
      expect(log.last.text, 'n5');
    });

    test('filters by kind', () {
      List<TripLogKind> kinds(TripLogFilter f) => [
        for (final e in findTripLog(entries, '', f, en)) e.kind,
      ];
      expect(kinds(TripLogFilter.all).length, entries.length);
      expect(kinds(TripLogFilter.sent), [TripLogKind.sent]);
      expect(kinds(TripLogFilter.received), [TripLogKind.received]);
      expect(kinds(TripLogFilter.note), [TripLogKind.note]);
      expect(kinds(TripLogFilter.deadZone), [TripLogKind.deadZone]);
      expect(kinds(TripLogFilter.radio), [TripLogKind.radioOff]);
      expect(kinds(TripLogFilter.missed), [TripLogKind.missed]);
      expect(kinds(TripLogFilter.trip), [TripLogKind.started]);
    });

    test('searches text, sender and kind, whatever the capitals', () {
      List<String> found(String q, [TripLogFilter f = TripLogFilter.all]) => [
        for (final e in findTripLog(entries, q, f, en)) e.kind.name,
      ];
      expect(found('SPRING'), ['note']);
      expect(found('sam'), ['received']);
      expect(found('missed'), ['missed']);
      expect(found('hut sam'), ['received']);
      expect(found('sam', TripLogFilter.note), isEmpty);
      expect(found('zzz'), isEmpty);
    });

    test('dead zones with a position are the ones for the map', () {
      final zones = deadZonesIn([
        ...entries,
        TripLogEntry(at: t, kind: TripLogKind.deadZone, text: 'no position'),
        TripLogEntry(
          at: t,
          kind: TripLogKind.note,
          text: 'a note with a position',
          position: const LatLng(1, 2),
        ),
      ]);
      expect(zones.length, 1);
      expect(zones.single.position, const LatLng(46.5, -121.25));
      expect(zones.single.text, 'Gully, nothing gets out');
      expect(zones.single.at, t);
    });

    test('exports the plan, the roster and the lines with a schema', () {
      final json = jsonDecode(
        tripExportJson(
          plan: TripPlan(
            name: 'North ridge',
            startedAt: DateTime.utc(2026, 12, 30, 8),
            every: const Duration(hours: 1),
          ),
          safety: SafetyState(
            tripContacts: [sam, ridge],
            quietLimit: const Duration(hours: 4),
          ),
          names: {sam: 'Sam'},
          entries: entries,
          now: DateTime.utc(2026, 12, 30, 12),
        ),
      ) as Map<String, Object?>;
      expect(json['schema'], tripExportSchema);
      expect(json['exportedAt'], '2026-12-30T12:00:00.000Z');
      final plan = json['plan']! as Map<String, Object?>;
      expect(plan['name'], 'North ridge');
      expect(plan['startedAt'], '2026-12-30T08:00:00.000Z');
      expect(plan['checkInEveryMinutes'], 60);
      expect(plan['quietLimitMinutes'], 240);
      expect(plan['roster'], [
        {'publicKey': sam, 'name': 'Sam'},
        {'publicKey': ridge, 'name': null},
      ]);
      final lines = (json['entries']! as List).cast<Map<String, Object?>>();
      expect(lines.length, entries.length);
      expect(lines.first['type'], 'dead_zone');
      expect(lines.first['latitude'], 46.5);
      expect(lines.first['longitude'], -121.25);
      expect(lines[1]['who'], 'Sam');
      expect(lines[2].containsKey('latitude'), isFalse);
    });
  });

  group('readiness', () {
    List<TripCheck> check({
      List<String>? roster,
      List<TripRosterContact>? contacts,
      bool connected = true,
      int? battery = 80,
      bool notifications = true,
      bool position = true,
      bool map = true,
      bool background = true,
    }) => tripReadiness(
      roster: roster ?? [sam],
      contacts: contacts ?? [(key: sam, name: 'Sam', hasPath: true)],
      connected: connected,
      batteryPercent: battery,
      notificationsAllowed: notifications,
      hasPosition: position,
      hasOfflineMap: map,
      mayRunInBackground: background,
    );

    test('nothing wrong means ready', () => expect(check(), isEmpty));

    test('no offline map and a battery saver only warn', () {
      final found = check(map: false, background: false);
      expect(found.map((c) => c.kind), [
        TripCheckKind.backgroundLimited,
        TripCheckKind.noOfflineMap,
      ]);
      expect(found.any((c) => c.blocker), isFalse);
    });

    test('nobody to reach blocks the trip', () {
      final found = check(roster: [], contacts: []);
      expect(found.single.kind, TripCheckKind.nobodyToReach);
      expect(found.single.blocker, isTrue);
    });

    test('a roster nobody of which is on the radio blocks too', () {
      final found = check(roster: [sam], contacts: []);
      expect(found.first.kind, TripCheckKind.nobodyToReach);
      expect(found.first.blocker, isTrue);
      expect(
        found[1],
        TripCheck(TripCheckKind.contactGone, names: ['a1a1a1a1']),
      );
    });

    test('everything else only warns', () {
      final found = check(
        roster: [sam, ridge, 'c3' * 32],
        contacts: [
          (key: sam, name: 'Sam', hasPath: false),
          (key: ridge, name: 'Ridge Relay', hasPath: true),
        ],
        battery: 12,
        notifications: false,
        position: false,
      );
      expect(found, [
        const TripCheck(TripCheckKind.batteryLow, percent: 12),
        const TripCheck(TripCheckKind.contactGone, names: ['c3c3c3c3']),
        const TripCheck(TripCheckKind.noPath, names: ['Sam']),
        const TripCheck(TripCheckKind.notificationsOff),
        const TripCheck(TripCheckKind.noPosition),
      ]);
      expect(found.any((c) => c.blocker), isFalse);
    });

    test('the battery: unknown, low, and just enough', () {
      expect(check(battery: null).single.kind, TripCheckKind.batteryUnknown);
      expect(check(battery: 29).single.kind, TripCheckKind.batteryLow);
      expect(check(battery: 30), isEmpty);
    });

    test('without a radio the battery is not asked about', () {
      final found = check(connected: false, battery: null);
      expect(found.single.kind, TripCheckKind.radioOff);
      expect(found.single.blocker, isFalse);
    });
  });

  group('roster', () {
    final now = DateTime(2026, 12, 30, 12);

    test('takes the latest of message, advert and what was heard', () {
      final people = tripRoster(
        roster: [sam, ridge],
        contacts: [
          contact(
            sam,
            'Sam',
            lastAdvert:
                now.subtract(const Duration(hours: 3)).millisecondsSinceEpoch ~/
                1000,
          ),
          contact(ridge, 'Ridge Relay'),
        ],
        heard: {sam: now.subtract(const Duration(minutes: 50))},
        lastMessage: {sam: now.subtract(const Duration(minutes: 12))},
        now: now,
      );
      expect(people[0].name, 'Sam');
      expect(people[0].minutesQuiet(now), 12);
      expect(people[0].overdue, isFalse);
      expect(people[1].lastHeard, isNull);
      expect(people[1].minutesQuiet(now), isNull);
    });

    test('a clock far in the future is not believed', () {
      final wrong = now.add(const Duration(days: 400));
      expect(
        latestHeard([wrong, now.subtract(const Duration(hours: 1))], now),
        now.subtract(const Duration(hours: 1)),
      );
      expect(latestHeard([wrong, null], now), isNull);
    });

    test('overdue after the quiet limit, counted from the trip start', () {
      List<bool> overdue({DateTime? since, Duration? limit}) => [
        for (final p in tripRoster(
          roster: [sam, ridge],
          contacts: [contact(sam, 'Sam'), contact(ridge, 'Ridge Relay')],
          heard: const {},
          lastMessage: {sam: now.subtract(const Duration(hours: 5))},
          now: now,
          quietLimit: limit,
          since: since,
        ))
          p.overdue,
      ];
      // No limit: nobody is overdue.
      expect(overdue(), [false, false]);
      // Not started: only someone heard at some time can be overdue.
      expect(overdue(limit: const Duration(hours: 4)), [true, false]);
      // Started an hour ago: the quiet time counts from then.
      expect(
        overdue(
          limit: const Duration(hours: 4),
          since: now.subtract(const Duration(hours: 1)),
        ),
        [false, false],
      );
      // Started six hours ago: both have been quiet too long.
      expect(
        overdue(
          limit: const Duration(hours: 4),
          since: now.subtract(const Duration(hours: 6)),
        ),
        [true, true],
      );
    });

    test('someone gone from the radio keeps their place', () {
      final person = tripRoster(
        roster: [sam],
        contacts: const [],
        heard: const {},
        lastMessage: const {},
        now: now,
      ).single;
      expect(person.onRadio, isFalse);
      expect(person.name, 'a1a1a1a1');
    });
  });

  group('stored trip', () {
    late MeshDatabase db;
    late ProviderContainer container;
    var now = DateTime(2026, 12, 30, 9);

    setUp(() {
      now = DateTime(2026, 12, 30, 9);
      db = MeshDatabase.inMemory();
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          safetyClockProvider.overrideWithValue(() => now),
          connectionProvider.overrideWith(_Saved.new),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    TripController trip() => container.read(tripControllerProvider(radioKey));
    TripStore stored() => container.read(tripStoreProvider(radioKey));

    test('starting stores the time and starts the plan’s timer', () async {
      await trip().setName('  North ridge ');
      await trip().setEvery(const Duration(hours: 2));
      // Planning alone doesn't start the check-in timer.
      expect((await container.read(safetyProvider.future)).timerOn, isFalse);

      await trip().start();
      final plan = await stored().plan();
      expect(plan.name, 'North ridge');
      expect(plan.startedAt, now);
      final safety = container.read(safetyProvider).value!;
      expect(safety.every, const Duration(hours: 2));
      expect(safety.due, now.add(const Duration(hours: 2)));
      final log = await stored().log();
      expect(log.single.kind, TripLogKind.started);
      expect(log.single.text, 'North ridge');
    });

    test('a started trip is still going on after a restart', () async {
      await trip().start();
      container.dispose();
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          safetyClockProvider.overrideWithValue(() => now),
          connectionProvider.overrideWith(_Saved.new),
        ],
      );
      final plan = await stored().plan();
      expect(plan.started, isTrue);
      expect(plan.startedAt, now);
    });

    test('a trip whose timer is refused has not started', () async {
      await trip().setEvery(const Duration(hours: 2));
      container.dispose();
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          safetyClockProvider.overrideWithValue(() => now),
          connectionProvider.overrideWith(_Saved.new),
          safetyProvider.overrideWith(_NoTimer.new),
        ],
      );
      await expectLater(trip().start(), throwsA(isA<SafetyException>()));
      expect((await stored().plan()).started, isFalse);
      expect(await stored().log(), isEmpty);
    });

    test('starting twice changes nothing', () async {
      await trip().start();
      now = now.add(const Duration(hours: 1));
      await trip().start();
      expect((await stored().plan()).startedAt, DateTime(2026, 12, 30, 9));
      expect((await stored().log()).length, 1);
    });

    test('ending stops the timer and keeps the plan', () async {
      await trip().setName('North ridge');
      await trip().setEvery(const Duration(hours: 1));
      await trip().start();
      now = now.add(const Duration(minutes: 30));
      await trip().end();
      final plan = await stored().plan();
      expect(plan.started, isFalse);
      expect(plan.name, 'North ridge');
      expect(plan.every, const Duration(hours: 1));
      final safety = container.read(safetyProvider).value!;
      expect(safety.timerOn, isFalse);
      expect(safety.every, isNull);
      expect(
        [for (final e in await stored().log()) e.kind],
        [TripLogKind.ended, TripLogKind.started],
      );
    });

    test('changing the interval on a running trip moves the timer', () async {
      await trip().start();
      expect(container.read(safetyProvider).value!.timerOn, isFalse);
      await trip().setEvery(const Duration(minutes: 30));
      expect(
        container.read(safetyProvider).value!.due,
        now.add(const Duration(minutes: 30)),
      );
      await trip().setEvery(null);
      expect(container.read(safetyProvider).value!.timerOn, isFalse);
    });

    test('notes are cut to 500 characters and can mark a dead zone', () async {
      await trip().addNote('  ${'n' * 600}  ');
      await trip().addNote(
        'Gully',
        deadZone: true,
        position: const LatLng(46.5, -121.25),
      );
      final log = await stored().log();
      expect(log.first.kind, TripLogKind.deadZone);
      expect(log.first.position, const LatLng(46.5, -121.25));
      expect(log.last.kind, TripLogKind.note);
      expect(log.last.text.length, maxTripNoteLength);

      // The map's provider sees the dead zone of the radio that is showing.
      final sub = container.listen(tripDeadZonesProvider, (_, _) {});
      await container.read(tripLogProvider(radioKey).future);
      await pumpEventQueue();
      expect(sub.read().single.text, 'Gully');
      sub.close();
    });

    test('deleting the log keeps the plan', () async {
      await trip().setName('North ridge');
      await trip().addNote('One');
      await trip().clearLog();
      expect(await stored().log(), isEmpty);
      expect((await stored().plan()).name, 'North ridge');
    });

    test('each radio has its own plan and log', () async {
      await trip().setName('North ridge');
      await trip().addNote('One');
      final other = container.read(tripStoreProvider('bb22'));
      expect((await other.plan()).name, '');
      expect(await other.log(), isEmpty);
    });

    test('the export holds the stored plan and log', () async {
      await container.read(safetyProvider.future);
      await container.read(safetyProvider.notifier).addTripContact(sam);
      await trip().setName('North ridge');
      await trip().addNote('One');
      final json = jsonDecode(await trip().export()) as Map<String, Object?>;
      expect(json['schema'], 1);
      expect((json['plan']! as Map)['name'], 'North ridge');
      expect(((json['plan']! as Map)['roster'] as List).single, {
        'publicKey': sam,
        'name': null,
      });
      expect((json['entries']! as List).length, 1);
    });
  });
}
