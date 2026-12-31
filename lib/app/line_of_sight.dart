/// Line of sight between any two points on the map: which points there are,
/// which two are picked, the ground between them and how clear it is.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../presets/area_presets_provider.dart' show radioPositionProvider;
import '../radio/radio.dart' show NodeType;
import 'compass.dart' show bearingDegrees;
import 'connection.dart';
import 'cover_mode.dart';
import 'elevation.dart';
import 'places.dart';
import 'range_rings.dart' show metresBetween, pointAt;
import 'terrain_profile.dart';
import 'terrain_store.dart';
import 'text_folding.dart';

/// Room of this many metres or less over the ground counts as marginal.
const losMarginalMetres = 5.0;

/// Points closer than this, in metres, are the same place.
const losShortest = 10.0;

/// The longest path that's checked, in metres. Farther apart, the points
/// along it would be too few to mean anything.
const losLongest = 300000.0;

/// Something to check line of sight from or to.
typedef LosPoint = ({
  /// `radio`, `added:` and a number, `place:` and its id, or a
  /// contact's key.
  String id,
  String name,
  LatLng at,
  LosKind kind,
});

enum LosKind { radio, added, place, person, repeater }

/// Everything with a position: your radio, the points added by hand, saved
/// places and the contacts.
final losPointsProvider = Provider<List<LosPoint>>((ref) {
  final radio = ref.watch(radioPositionProvider);
  final state = ref.watch(connectionProvider);
  final key = ref.watch(radioKeyProvider);
  final added = ref.watch(addedPointsProvider).value ?? const [];
  final places = ref.watch(placesProvider).value ?? const Places();
  final contacts = key == null
      ? const <Contact>[]
      : ref.watch(contactsProvider(key)).value ?? const [];
  return [
    if (radio != null)
      (
        id: 'radio',
        name: state is Connected ? state.radio.self.name : '',
        at: LatLng(radio.lat, radio.lon),
        kind: LosKind.radio,
      ),
    for (final p in added)
      (id: 'added:${p.id}', name: p.name, at: p.at, kind: LosKind.added),
    for (final w in places.waypoints)
      (
        id: 'place:${w.id}',
        name: w.name,
        at: LatLng(w.latitude, w.longitude),
        kind: LosKind.place,
      ),
    ...[
      for (final c in contacts)
        if (c.latitude != null && c.longitude != null)
          (
            id: c.publicKey,
            name: c.name,
            at: LatLng(c.latitude!, c.longitude!),
            kind: NodeType.fromByte(c.type) == NodeType.repeater
                ? LosKind.repeater
                : LosKind.person,
          ),
    ]..sort((a, b) => foldText(a.name).compareTo(foldText(b.name))),
  ];
});

/// The ground that was fetched between two points.
typedef LosGround = ({LosPoint a, LosPoint b, List<double?> ground});

final class LosCheck {
  const LosCheck({
    this.a,
    this.b,
    this.chosen = false,
    this.ground,
    this.busy = false,
    this.problem,
  });

  /// Ids of the two ends.
  final String? a;
  final String? b;

  /// Whether the person has picked anything yet. Until then the first two
  /// points there are stand in.
  final bool chosen;
  final LosGround? ground;
  final bool busy;
  final ElevationProblem? problem;
}

/// The two ends of a path, null where none is picked.
typedef LosEnds = ({LosPoint? a, LosPoint? b});

LosEnds _endsOf(LosCheck check, List<LosPoint> points) {
  if (!check.chosen) {
    return (a: points.firstOrNull, b: points.elementAtOrNull(1));
  }
  LosPoint? find(String? id) => points.where((p) => p.id == id).firstOrNull;
  return (a: find(check.a), b: find(check.b));
}

/// The two ends as they are now; null where none is picked, or where the
/// one that was has gone.
final losEndsProvider = Provider<LosEnds>(
  (ref) => _endsOf(ref.watch(losCheckProvider), ref.watch(losPointsProvider)),
);

/// The ground that was fetched, as long as it is still for the two ends there
/// are now. Null once an end was changed or removed, or has moved.
final losGroundProvider = Provider<LosGround?>((ref) {
  final ground = ref.watch(losCheckProvider).ground;
  if (ground == null) return null;
  final (:a, :b) = ref.watch(losEndsProvider);
  bool same(LosPoint was, LosPoint? now) =>
      now != null &&
      was.id == now.id &&
      metresBetween(was.at, now.at) < losShortest;
  return same(ground.a, a) && same(ground.b, b) ? ground : null;
});

/// Whether two ends can be checked, and why not.
enum LosDistance { fine, tooClose, tooFar }

LosDistance losDistance(LatLng a, LatLng b) => switch (metresBetween(a, b)) {
  < losShortest => LosDistance.tooClose,
  > losLongest => LosDistance.tooFar,
  _ => LosDistance.fine,
};

/// How many heights to ask for along a path of [metres], both ends counted.
int losSamples(double metres) => metres < 2000
    ? 21
    : metres < 10000
    ? 41
    : 81;

/// The points to get heights for from [a] to [b], evenly spaced along the
/// shortest way over the globe.
List<LatLng> losPath(LatLng a, LatLng b) {
  final metres = metresBetween(a, b);
  final last = losSamples(metres) - 1;
  final heading = bearingDegrees(a, b);
  return [
    a,
    for (var i = 1; i < last; i++) pointAt(a, metres * i / last, heading),
    b,
  ];
}

/// How a checked path does.
enum LosStatus {
  /// More than [losMarginalMetres] of room everywhere.
  clear,

  /// Nothing in the way, but close to the ground somewhere.
  marginal,

  /// The ground is in the way.
  blocked,

  /// Ground heights are missing, so it can't be said.
  unknown,
}

LosStatus losStatus(PathProfile path) {
  if (!path.lineOfSightClear) return LosStatus.blocked;
  final room = path.smallestClearance;
  if (path.missing > 0 || room == null) return LosStatus.unknown;
  return room <= losMarginalMetres ? LosStatus.marginal : LosStatus.clear;
}

/// Works out the path over [on] with these antenna heights.
PathProfile losProfile(
  LosGround on, {
  required double heightA,
  required double heightB,
  required double mhz,
  required double earthFactor,
}) => analyseProfile(
  elevations: on.ground,
  totalMetres: metresBetween(on.a.at, on.b.at),
  startHeight: heightA,
  endHeight: heightB,
  mhz: mhz,
  earthFactor: earthFactor,
);

final losCheckProvider = NotifierProvider<LosController, LosCheck>(
  LosController.new,
);

class LosController extends Notifier<LosCheck> {
  ElevationCancel? _stop;

  @override
  LosCheck build() {
    // Starts over when the cover goes up or comes down.
    ref.watch(coverModeProvider);
    ref.onDispose(_halt);
    return const LosCheck();
  }

  LosEnds get _ends => _endsOf(state, ref.read(losPointsProvider));

  void _halt() {
    _stop?.cancel();
    _stop = null;
  }

  /// A tap on a point: the first is one end, the second the other, and a
  /// third starts a new pair. The path is checked once there are two.
  Future<void> tap(String id) {
    final ends = _ends;
    if (!state.chosen || ends.a == null || ends.b != null) {
      return _use(id, null);
    }
    return ends.a!.id == id ? Future.value() : _use(ends.a!.id, id);
  }

  /// Picks one end from a list. Picking the other end's point swaps them.
  /// The points standing in until something is picked don't count as picked,
  /// so nothing is asked for before the person chose both.
  Future<void> choose(String id, {required bool first}) {
    final LosEnds ends = state.chosen ? _ends : (a: null, b: null);
    final a = ends.a?.id, b = ends.b?.id;
    if (first) return _use(id, id == b ? a : b);
    return _use(id == a ? b : a, id);
  }

  Future<void> _use(String? a, String? b) {
    _halt();
    state = LosCheck(a: a, b: b, chosen: true);
    return a != null && b != null ? check() : Future.value();
  }

  /// Stops fetching.
  void cancel() {
    _halt();
    state = LosCheck(
      a: state.a,
      b: state.b,
      chosen: state.chosen,
      ground: state.ground,
    );
  }

  /// Fetches the ground between the two ends.
  Future<void> check() async {
    final (:a, :b) = _ends;
    if (a == null || b == null) return;
    _halt();
    LosCheck next({
      LosGround? ground,
      bool busy = false,
      ElevationProblem? problem,
    }) => LosCheck(
      a: a.id,
      b: b.id,
      chosen: true,
      ground: ground,
      busy: busy,
      problem: problem,
    );
    if (losDistance(a.at, b.at) != LosDistance.fine) {
      state = next();
      return;
    }
    final stop = _stop = ElevationCancel();
    bool current() => ref.mounted && identical(_stop, stop);
    state = next(busy: true);
    try {
      final ground = await ref
          .read(elevationClientProvider)
          .heights(losPath(a.at, b.at), stop: stop);
      if (current()) state = next(ground: (a: a, b: b, ground: ground));
    } on Object catch (e) {
      if (!current()) return;
      state = next(
        problem: e is ElevationProblem ? e : ElevationProblem.badReply,
      );
    }
  }
}
