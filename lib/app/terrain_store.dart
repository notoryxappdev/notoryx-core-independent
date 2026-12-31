/// What the terrain tools remember on the phone: antenna heights, how far to
/// look, how much the air bends radio waves, kept antenna spots and points
/// added to the map by hand.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import 'connection.dart';
import 'cover_mode.dart';
import 'terrain_coverage.dart';
import 'terrain_profile.dart';

const terrainChoicesKey = 'terrain.choices';
const keptSpotsKey = 'terrain.kept';
const addedPointsKey = 'terrain.points';

/// Antenna heights to pick from for a coverage estimate, in metres.
const coverageHeights = [2.0, 5.0, 10.0, 20.0, 40.0];

/// How far out a coverage estimate can look, in metres.
const coverageRadii = [5000.0, 10000.0, 20000.0, 40000.0];

/// The highest antenna the line of sight sliders go to, in metres.
const losMaxHeight = 122.0;

/// How many spots can be kept for comparing.
const maxKeptSpots = 4;

/// How many points can be added by hand.
const maxAddedPoints = 50;

/// The most letters a point's name may have.
const maxPointName = 40;

/// How much the air bends radio waves back towards the ground.
enum AirBend {
  /// Not at all: waves go as straight as light.
  none(1),

  /// What's usual, and what radio planners assume.
  usual(standardEarthFactor),

  /// More than usual, as on still nights over warm, damp ground.
  strong(5 / 3);

  const AirBend(this.factor);

  /// How many times bigger than it is the earth is taken to be.
  final double factor;
}

/// The heights and the rest that were picked last.
final class TerrainChoices {
  const TerrainChoices({
    this.coverageHeight = 5,
    this.coverageRadius = 10000,
    this.air = AirBend.usual,
    this.losHeightA = 5,
    this.losHeightB = 5,
  });

  factory TerrainChoices.fromJson(String? raw) {
    Object? json;
    try {
      json = raw == null ? null : jsonDecode(raw);
    } on FormatException {
      json = null;
    }
    if (json is! Map) return const TerrainChoices();
    final stored = json;
    double pick(String key, double fallback, bool Function(double) fits) {
      final value = stored[key];
      return value is num && fits(value.toDouble())
          ? value.toDouble()
          : fallback;
    }

    bool height(double v) => v >= 0 && v <= losMaxHeight;
    return TerrainChoices(
      coverageHeight: pick('height', 5, coverageHeights.contains),
      coverageRadius: pick('radius', 10000, coverageRadii.contains),
      air: AirBend.values.asNameMap()[stored['air']] ?? AirBend.usual,
      losHeightA: pick('losA', 5, height),
      losHeightB: pick('losB', 5, height),
    );
  }

  final double coverageHeight;
  final double coverageRadius;
  final AirBend air;
  final double losHeightA;
  final double losHeightB;

  String toJson() => jsonEncode({
    'height': coverageHeight,
    'radius': coverageRadius,
    'air': air.name,
    'losA': losHeightA,
    'losB': losHeightB,
  });

  TerrainChoices copyWith({
    double? coverageHeight,
    double? coverageRadius,
    AirBend? air,
    double? losHeightA,
    double? losHeightB,
  }) => TerrainChoices(
    coverageHeight: coverageHeight ?? this.coverageHeight,
    coverageRadius: coverageRadius ?? this.coverageRadius,
    air: air ?? this.air,
    losHeightA: losHeightA ?? this.losHeightA,
    losHeightB: losHeightB ?? this.losHeightB,
  );
}

final terrainChoicesProvider =
    NotifierProvider<TerrainChoicesController, TerrainChoices>(
      TerrainChoicesController.new,
    );

/// Holds the choices, so a slider can move without waiting for the disk.
class TerrainChoicesController extends Notifier<TerrainChoices> {
  bool _touched = false;

  @override
  TerrainChoices build() {
    unawaited(_load());
    return const TerrainChoices();
  }

  Future<void> _load() async {
    final raw = await ref.read(storeProvider).setting(terrainChoicesKey);
    if (ref.mounted && !_touched) state = TerrainChoices.fromJson(raw);
  }

  /// Uses [choices] now. With [save] off they aren't written yet, for the
  /// steps in between while a slider moves.
  void use(TerrainChoices choices, {bool save = true}) {
    _touched = true;
    state = choices;
    if (save) {
      unawaited(
        ref
            .read(storeProvider)
            .saveSetting(terrainChoicesKey, choices.toJson()),
      );
    }
  }
}

/// A short list kept as JSON under one setting.
///
/// Under the cover it looks empty. What's added then lasts only until the
/// cover goes, and what's stored stays as it was.
abstract class SavedList<T> extends StreamNotifier<List<T>> {
  String get settingKey;

  /// One entry from its stored form, or null when it isn't a good one.
  T? decode(Map<Object?, Object?> json);

  Map<String, Object?> encode(T entry);

  List<T> _read(String? raw) {
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw);
      return [
        if (list is List)
          for (final entry in list)
            if (entry is Map) ?decode(entry),
      ];
    } on FormatException {
      return const [];
    }
  }

  @override
  Stream<List<T>> build() => ref.watch(coverModeProvider)
      ? Stream.value(const [])
      : ref
            .watch(storeProvider)
            .watchSettingsWithPrefix(settingKey)
            .map((settings) => _read(settings['']));

  /// Changes the list from what it holds now.
  Future<void> change(List<T> Function(List<T> now) change) async {
    if (ref.read(coverModeProvider)) {
      state = AsyncData(change(state.value ?? const []));
      return;
    }
    await ref.read(storeProvider).changeSetting(settingKey, (raw) {
      final next = change(_read(raw));
      return next.isEmpty
          ? null
          : jsonEncode([for (final e in next) encode(e)]);
    });
  }
}

LatLng? _place(Map<Object?, Object?> json) => switch (json) {
  {'lat': final num lat, 'lon': final num lon}
      when lat.abs() <= 90 && lon.abs() <= 180 =>
    LatLng(lat.toDouble(), lon.toDouble()),
  _ => null,
};

/// An antenna spot kept for comparing, with the ground around it, so it can
/// be worked out again without the internet.
final class KeptSpot {
  const KeptSpot({
    required this.letter,
    required this.at,
    required this.height,
    required this.radius,
    required this.ground,
  });

  /// A to D, which it keeps for as long as it's kept.
  final String letter;
  final LatLng at;

  /// The antenna's height above the ground, in metres.
  final double height;
  final double radius;

  /// Heights in the order of [coveragePoints].
  final List<double?> ground;
}

/// How keeping a spot went.
enum KeepOutcome { kept, already, full }

final keptSpotsProvider = StreamNotifierProvider<KeptSpots, List<KeptSpot>>(
  KeptSpots.new,
);

class KeptSpots extends SavedList<KeptSpot> {
  static const _letters = ['A', 'B', 'C', 'D'];

  @override
  String get settingKey => keptSpotsKey;

  @override
  KeptSpot? decode(Map<Object?, Object?> json) {
    final at = _place(json);
    if (at == null) return null;
    if (json
        case {
          'letter': final String letter,
          'height': final num height,
          'radius': final num radius,
          'ground': final List<Object?> ground,
        }
        when _letters.contains(letter) &&
            height >= 0 &&
            radius > 0 &&
            ground.length == coverageDirections * coverageSteps + 1) {
      return KeptSpot(
        letter: letter,
        at: at,
        height: height.toDouble(),
        radius: radius.toDouble(),
        ground: [for (final g in ground) g is num ? g.toDouble() : null],
      );
    }
    return null;
  }

  @override
  Map<String, Object?> encode(KeptSpot spot) => {
    'letter': spot.letter,
    'lat': spot.at.latitude,
    'lon': spot.at.longitude,
    'height': spot.height,
    'radius': spot.radius,
    // A tenth of a metre is finer than the heights are.
    'ground': [
      for (final g in spot.ground) g == null ? null : (g * 10).round() / 10,
    ],
  };

  /// Keeps a spot under the first free letter. The same place can be kept
  /// again at another height or radius, but not twice the same.
  Future<KeepOutcome> keep({
    required LatLng at,
    required double height,
    required double radius,
    required List<double?> ground,
  }) async {
    var outcome = KeepOutcome.kept;
    await change((spots) {
      if (spots.any(
        (s) => s.at == at && s.height == height && s.radius == radius,
      )) {
        outcome = KeepOutcome.already;
        return spots;
      }
      if (spots.length >= maxKeptSpots) {
        outcome = KeepOutcome.full;
        return spots;
      }
      final taken = {for (final s in spots) s.letter};
      return [
        ...spots,
        KeptSpot(
          letter: _letters.firstWhere((l) => !taken.contains(l)),
          at: at,
          height: height,
          radius: radius,
          ground: ground,
        ),
      ];
    });
    return outcome;
  }

  Future<void> remove(String letter) => change(
    (spots) => [
      for (final s in spots)
        if (s.letter != letter) s,
    ],
  );
}

/// A point put on the map by hand, for line of sight checks.
typedef AddedPoint = ({String id, String name, LatLng at});

final addedPointsProvider =
    StreamNotifierProvider<AddedPoints, List<AddedPoint>>(AddedPoints.new);

/// The highest point id seen since the app started. No id is given twice, so
/// that a new point is never taken for one that was removed.
class _PointIds {
  int highest = 0;
}

final _pointIdsProvider = Provider<_PointIds>((ref) => _PointIds());

class AddedPoints extends SavedList<AddedPoint> {
  void _note(List<AddedPoint> points) {
    final ids = ref.read(_pointIdsProvider);
    for (final p in points) {
      ids.highest = math.max(ids.highest, int.tryParse(p.id) ?? 0);
    }
  }

  @override
  String get settingKey => addedPointsKey;

  @override
  AddedPoint? decode(Map<Object?, Object?> json) {
    final at = _place(json);
    return switch (json) {
      {'id': final String id, 'name': final String name} when at != null => (
        id: id,
        name: name,
        at: at,
      ),
      _ => null,
    };
  }

  @override
  Map<String, Object?> encode(AddedPoint point) => {
    'id': point.id,
    'name': point.name,
    'lat': point.at.latitude,
    'lon': point.at.longitude,
  };

  /// Adds a point at [at], called whatever [nameFor] makes of the first
  /// number whose name isn't in use. Returns its id, or null when there's no
  /// room.
  Future<String?> add(LatLng at, String Function(int number) nameFor) async {
    String? id;
    await change((points) {
      if (points.length >= maxAddedPoints) return points;
      final names = {for (final p in points) p.name};
      var number = 1;
      while (names.contains(nameFor(number))) {
        number++;
      }
      _note(points);
      final given = id = '${++ref.read(_pointIdsProvider).highest}';
      return [...points, (id: given, name: nameFor(number), at: at)];
    });
    return id;
  }

  /// Renames a point. An empty [name] leaves it as it is.
  Future<void> rename(String id, String name) async {
    final tidy = String.fromCharCodes(name.trim().runes.take(maxPointName));
    if (tidy.isEmpty) return;
    await change(
      (points) => [
        for (final p in points) p.id == id ? (id: id, name: tidy, at: p.at) : p,
      ],
    );
  }

  Future<void> remove(String id) => change((points) {
    _note(points);
    return [
      for (final p in points)
        if (p.id != id) p,
    ];
  });

  Future<void> clear() => change((points) {
    _note(points);
    return const [];
  });
}
