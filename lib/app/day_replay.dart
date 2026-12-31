/// Replaying a day: where the team, or everyone this phone heard, was at
/// any moment of a past day. It only reads what is already stored on this
/// phone and sends nothing.
library;

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import 'connection.dart';
import 'team_tracking.dart';

/// How far back a replay looks.
const replayKeeps = Duration(days: 30);

/// Minutes of the day that pass each second of playing, to pick from.
const replaySpeeds = [1, 5, 15, 60];

/// The speed a replay starts with.
const replaySpeedDefault = 5;

/// One place someone was, and when.
typedef ReplayFix = ({DateTime at, LatLng where});

/// Someone whose day can be replayed.
final class ReplayPerson {
  const ReplayPerson({
    required this.id,
    required this.name,
    required this.team,
    required this.fixes,
  });

  /// Tells this person from the others.
  final String id;
  final String name;

  /// Whether they shared their position with the team, rather than being a
  /// node whose advertised position was heard.
  final bool team;

  /// Oldest first.
  final List<ReplayFix> fixes;
}

/// Where one person had got to at the chosen moment.
typedef ReplayView = ({ReplayPerson person, List<ReplayFix> trail});

/// The start of the day [at] falls on, by this phone's clock.
DateTime dayOf(DateTime at) {
  final local = at.toLocal();
  return DateTime(local.year, local.month, local.day);
}

/// The days that can be picked, newest first: [today] and every day
/// anyone in [people] has a position on.
List<DateTime> replayDays(List<ReplayPerson> people, DateTime today) {
  final days = {dayOf(today)};
  for (final p in people) {
    for (final f in p.fixes) {
      days.add(dayOf(f.at));
    }
  }
  return days.toList()..sort((a, b) => b.compareTo(a));
}

/// The first and last moments anyone in [people] has a position on [day],
/// or null when nobody has one.
({DateTime start, DateTime end})? replaySpan(
  List<ReplayPerson> people,
  DateTime day,
) {
  DateTime? start, end;
  for (final p in people) {
    for (final f in p.fixes) {
      if (dayOf(f.at) != day) continue;
      if (start == null || f.at.isBefore(start)) start = f.at;
      if (end == null || f.at.isAfter(end)) end = f.at;
    }
  }
  return start == null ? null : (start: start, end: end!);
}

/// Where each of [people] had been on [day] up to and including [time]:
/// the trail so far, whose last point is where they were then. People with
/// nothing by then, and those in [hidden], are left out.
List<ReplayView> replayAt(
  List<ReplayPerson> people,
  DateTime day,
  DateTime time, {
  Set<String> hidden = const {},
}) => [
  for (final p in people)
    if (!hidden.contains(p.id))
      if ([
            for (final f in p.fixes)
              if (dayOf(f.at) == day && !f.at.isAfter(time)) f,
          ]
          case final trail when trail.isNotEmpty)
        (person: p, trail: trail),
];

/// The people in [people] with a position on [day].
List<ReplayPerson> replayPeopleOn(List<ReplayPerson> people, DateTime day) => [
  for (final p in people)
    if (p.fixes.any((f) => dayOf(f.at) == day)) p,
];

/// The clock a replay takes today from. Tests replace it.
final replayClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// How often a playing replay moves on. Tests replace it.
final replayTickProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 200),
);

/// Turns team members into people to replay.
List<ReplayPerson> replayTeam(List<TeamMember> members) {
  // Someone on two channels is still one person.
  final byName = <String, List<ReplayFix>>{};
  final mine = <String>{};
  for (final m in members) {
    (byName[m.name] ??= []).addAll(m.trail);
    if (m.mine) mine.add(m.name);
  }
  return [
    for (final MapEntry(key: name, value: fixes) in byName.entries)
      ReplayPerson(
        id: 't:$name',
        name: name,
        team: true,
        fixes: fixes..sort((a, b) => a.at.compareTo(b.at)),
      ),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// Everyone with stored positions for a radio in the last [replayKeeps]:
/// the team from their channel posts and, with [everyone], also the nodes
/// whose advertised positions the node journal recorded.
final replayPeopleProvider = FutureProvider.autoDispose
    .family<List<ReplayPerson>, ({String radioKey, bool everyone})>((
      ref,
      id,
    ) async {
      final db = ref.watch(databaseProvider);
      final since = ref.read(replayClockProvider)().subtract(replayKeeps);
      final posts = await watchTeamPosts(db, id.radioKey, since: since).first;
      // Every trail point counts here, not only the live view's newest.
      final team = replayTeam(
        teamMembers(
          posts,
          myName: ref.read(radioNameProvider) ?? '',
          trailPoints: null,
        ),
      );
      if (!id.everyone) return team;
      final names = {
        for (final n in await (db.select(
          db.journalNodes,
        )..where((n) => n.radioKey.equals(id.radioKey))).get())
          n.nodeKey: n.name,
      };
      final sightings =
          await (db.select(db.journalSightings)
                ..where(
                  (s) =>
                      s.radioKey.equals(id.radioKey) &
                      s.at.isBiggerOrEqualValue(since.millisecondsSinceEpoch) &
                      s.latitude.isNotNull() &
                      s.longitude.isNotNull(),
                )
                ..orderBy([(s) => OrderingTerm.asc(s.at)]))
              .get();
      final heard = <String, List<ReplayFix>>{};
      for (final s in sightings) {
        (heard[s.nodeKey] ??= []).add((
          at: DateTime.fromMillisecondsSinceEpoch(s.at),
          where: LatLng(s.latitude!, s.longitude!),
        ));
      }
      final taken = {for (final p in team) p.name};
      return [
        ...team,
        ...[
          for (final MapEntry(key: nodeKey, value: fixes) in heard.entries)
            // Someone already shown from their team posts isn't shown twice.
            if (!taken.contains(names[nodeKey]))
              ReplayPerson(
                id: 'n:$nodeKey',
                name: names[nodeKey] ?? nodeKey.substring(0, 8),
                team: false,
                fixes: fixes,
              ),
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
      ];
    });
