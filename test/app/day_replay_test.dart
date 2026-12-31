import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/day_replay.dart';
import 'package:notoryx_core/app/node_journal.dart';
import 'package:notoryx_core/data/data.dart';

import '../support/radio_frames.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  DateTime at(int day, int hour, [int minute = 0]) =>
      DateTime(2026, 12, day, hour, minute);
  ReplayFix fix(int day, int hour, int minute, double lat) =>
      (at: at(day, hour, minute), where: LatLng(lat, 8));

  final sam = ReplayPerson(
    id: 't:Sam',
    name: 'Sam',
    team: true,
    fixes: [
      fix(29, 23, 50, 1),
      fix(30, 9, 0, 2),
      fix(30, 10, 0, 3),
      fix(30, 12, 0, 4),
    ],
  );
  final relay = ReplayPerson(
    id: 'n:aa',
    name: 'Ridge Relay',
    team: false,
    fixes: [fix(30, 8, 30, 10), fix(30, 11, 0, 11)],
  );
  final people = [sam, relay];
  final day = DateTime(2026, 12, 30);

  test('lists today and every day with data, newest first', () {
    expect(replayDays(people, at(31, 7)), [
      DateTime(2026, 12, 31),
      DateTime(2026, 12, 30),
      DateTime(2026, 12, 29),
    ]);
    expect(replayDays(const [], at(31, 7)), [DateTime(2026, 12, 31)]);
    expect(replayDays(people, at(30, 23, 59)), hasLength(2));
  });

  test('the span of a day runs from its first position to its last', () {
    expect(replaySpan(people, day), (start: at(30, 8, 30), end: at(30, 12)));
    expect(replaySpan(people, DateTime(2026, 12, 29)), (
      start: at(29, 23, 50),
      end: at(29, 23, 50),
    ));
    expect(replaySpan(people, DateTime(2026, 12, 28)), isNull);
  });

  test('gives each person’s trail up to the chosen time', () {
    List<String> shown(DateTime time, {Set<String> hidden = const {}}) => [
      for (final v in replayAt(people, day, time, hidden: hidden))
        '${v.person.name} ${v.trail.length} ${v.trail.last.where.latitude}',
    ];
    expect(shown(at(30, 8)), isEmpty);
    expect(shown(at(30, 8, 30)), ['Ridge Relay 1 10.0']);
    expect(shown(at(30, 9, 59)), ['Sam 1 2.0', 'Ridge Relay 1 10.0']);
    // A position at exactly the chosen time counts.
    expect(shown(at(30, 10)), ['Sam 2 3.0', 'Ridge Relay 1 10.0']);
    expect(shown(at(30, 23)), ['Sam 3 4.0', 'Ridge Relay 2 11.0']);
    // Yesterday’s positions never leak into today.
    expect(replayAt(people, day, at(30, 23)).first.trail.first.at, at(30, 9));
    expect(shown(at(30, 23), hidden: {'t:Sam'}), ['Ridge Relay 2 11.0']);
    expect(
      [for (final p in replayPeopleOn(people, DateTime(2026, 12, 29))) p.name],
      ['Sam'],
    );
  });

  test(
    'reads the team from posts and everyone else from the journal',
    () async {
      final db = MeshDatabase.inMemory();
      addTearDown(db.close);
      var now = at(30, 9);
      final store = MeshStore(db, clock: () => now);
      final radio = 'aa' * 32;
      Future<void> heard(String text, int hour) async {
        now = at(30, hour);
        await store.saveIncoming(
          radio,
          channelPost(text, now.millisecondsSinceEpoch ~/ 1000, slot: 2),
        );
      }

      await db
          .into(db.radios)
          .insert(
            RadiosCompanion.insert(
              publicKey: radio,
              name: 'Mine',
              lastConnectedAt: 0,
            ),
          );
      await heard('Sam: m:46.00000,8.00000|Sam|t', 9);
      await heard('Sam: m:46.10000,8.00000|Sam|t', 10);
      await heard('Sam: hello', 10);
      await recordSighting(
        db,
        radio,
        nodeKey: 'bb' * 32,
        at: at(30, 8),
        name: 'Ridge Relay',
        latitude: 47,
        longitude: 9,
      );
      await recordSighting(
        db,
        radio,
        nodeKey: 'bb' * 32,
        at: at(30, 11),
        name: 'Ridge Relay',
        latitude: 47.1,
        longitude: 9,
      );
      // Heard, but with no position: nothing to replay.
      await recordSighting(db, radio, nodeKey: 'cc' * 32, at: at(30, 8));
      // Sam's radio also advertises; Sam isn't shown twice.
      await recordSighting(
        db,
        radio,
        nodeKey: 'dd' * 32,
        at: at(30, 8),
        name: 'Sam',
        latitude: 46,
        longitude: 8,
      );
      // Too old to keep.
      await recordSighting(
        db,
        radio,
        nodeKey: 'ee' * 32,
        at: at(30, 8).subtract(const Duration(days: 40)),
        name: 'Old',
        latitude: 1,
        longitude: 1,
      );
      now = at(30, 20);
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          replayClockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(c.dispose);

      final team = await c.read(
        replayPeopleProvider((radioKey: radio, everyone: false)).future,
      );
      expect(team.single.name, 'Sam');
      expect(team.single.team, isTrue);
      expect(team.single.fixes, hasLength(2));
      expect(team.single.fixes.last.at, at(30, 10));

      final everyone = await c.read(
        replayPeopleProvider((radioKey: radio, everyone: true)).future,
      );
      expect([for (final p in everyone) p.name], ['Sam', 'Ridge Relay']);
      expect(everyone.last.team, isFalse);
      expect(everyone.last.fixes.last, (
        at: at(30, 11),
        where: const LatLng(47.1, 9),
      ));
    },
  );

  test('the speeds are the agreed ones', () {
    expect(replaySpeeds, [1, 5, 15, 60]);
    expect(replaySpeedDefault, 5);
  });
}
