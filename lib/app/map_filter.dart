/// Which nodes the map draws, as the person chose. Nothing here hides the
/// person's own radio or phone, or anyone who called for help.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../radio/radio.dart' show NodeType;
import 'connection.dart';
import 'cover_mode.dart';
import 'stale_nodes.dart';

/// Setting key; the filter as JSON.
const mapFilterKey = 'map.filter';

/// How lately a node must have been heard.
enum MapHeard {
  any,
  hour(Duration(hours: 1)),
  sixHours(Duration(hours: 6)),

  /// Since midnight.
  today,
  day(Duration(hours: 24)),
  week(Duration(days: 7)),
  month(Duration(days: 30)),
  quarter(Duration(days: 91)),
  halfYear(Duration(days: 182)),

  /// Only nodes that haven't been heard for the person's own limit.
  stale;

  const MapHeard([this.within]);

  final Duration? within;
}

/// The longest start of a key that can be filtered on.
const maxKeyStart = 64;

/// The start of a key as typed, in small letters without spaces, or null
/// when it has anything but hex digits in it.
String? cleanKeyStart(String text) {
  final clean = text.replaceAll(RegExp(r'\s'), '').toLowerCase();
  return RegExp('^[0-9a-f]{0,$maxKeyStart}\$').hasMatch(clean) ? clean : null;
}

/// What the person chose. All of it has to fit for a node to be drawn.
final class MapFilter {
  const MapFilter({
    this.people = true,
    this.repeaters = true,
    this.others = true,
    this.unadded = true,
    this.heard = MapHeard.any,
    this.keyStart = '',
    this.readings = false,
    this.markSharedIds = false,
  });

  final bool people;
  final bool repeaters;

  /// Rooms and sensors.
  final bool others;

  /// Nodes that were heard but aren't contacts.
  final bool unadded;
  final MapHeard heard;

  /// Small hex letters; empty for every key.
  final String keyStart;

  /// Only nodes whose battery or sensors were read.
  final bool readings;

  /// Whether repeaters and rooms with the same short ID get a mark. It
  /// hides nothing.
  final bool markSharedIds;

  /// Whether anything could be hidden.
  bool get hides =>
      !people ||
      !repeaters ||
      !others ||
      !unadded ||
      heard != MapHeard.any ||
      readings ||
      keyStart.isNotEmpty;

  MapFilter copyWith({
    bool? people,
    bool? repeaters,
    bool? others,
    bool? unadded,
    MapHeard? heard,
    String? keyStart,
    bool? readings,
    bool? markSharedIds,
  }) => MapFilter(
    people: people ?? this.people,
    repeaters: repeaters ?? this.repeaters,
    others: others ?? this.others,
    unadded: unadded ?? this.unadded,
    heard: heard ?? this.heard,
    keyStart: keyStart ?? this.keyStart,
    readings: readings ?? this.readings,
    markSharedIds: markSharedIds ?? this.markSharedIds,
  );

  /// Everyone again, with the marks as they are.
  MapFilter get showingAll => MapFilter(markSharedIds: markSharedIds);

  /// Whether a node is drawn. [lastAdvert] is when it last advertised, in
  /// Unix seconds by its own clock.
  bool lets({
    required String publicKey,
    required NodeType type,
    required int lastAdvert,
    required bool isContact,
    required DateTime now,
    required Duration? staleAfter,
    bool hasReadings = false,
  }) {
    if (readings && !hasReadings) return false;
    final kind = switch (type) {
      NodeType.repeater => repeaters,
      NodeType.room || NodeType.sensor => others,
      _ => people,
    };
    if (!kind || (!isContact && !unadded)) return false;
    if (!publicKey.toLowerCase().startsWith(keyStart)) return false;
    final at = advertTime(lastAdvert);
    return switch (heard) {
      MapHeard.any => true,
      MapHeard.stale => isStale(at, now, staleAfter),
      MapHeard.today => switch (plausibleHeard(at, now)) {
        final t? => !t.isBefore(DateTime(now.year, now.month, now.day)),
        null => false,
      },
      _ => switch (plausibleHeard(at, now)) {
        final t? => now.difference(t) <= heard.within!,
        null => false,
      },
    };
  }

  String encode() => jsonEncode({
    if (!people) 'people': false,
    if (!repeaters) 'repeaters': false,
    if (!others) 'others': false,
    if (!unadded) 'unadded': false,
    if (heard != MapHeard.any) 'heard': heard.name,
    if (keyStart.isNotEmpty) 'key': keyStart,
    if (readings) 'readings': true,
    if (markSharedIds) 'ids': true,
  });

  /// The saved choice, with the usual one for whatever can't be read.
  static MapFilter decode(String? raw) {
    if (raw == null) return const MapFilter();
    Object? j;
    try {
      j = jsonDecode(raw);
    } on FormatException {
      return const MapFilter();
    }
    if (j is! Map) return const MapFilter();
    final key = j['key'];
    return MapFilter(
      people: j['people'] != false,
      repeaters: j['repeaters'] != false,
      others: j['others'] != false,
      unadded: j['unadded'] != false,
      heard: MapHeard.values.asNameMap()[j['heard']] ?? MapHeard.any,
      keyStart: key is String ? cleanKeyStart(key) ?? '' : '',
      readings: j['readings'] == true,
      markSharedIds: j['ids'] == true,
    );
  }
}

/// The filter while the cover is up: as new each time, and never saved.
final _coveredFilterProvider = NotifierProvider<_CoveredFilter, MapFilter>(
  _CoveredFilter.new,
);

class _CoveredFilter extends Notifier<MapFilter> {
  @override
  MapFilter build() {
    ref.watch(coverModeProvider);
    return const MapFilter();
  }

  void change(MapFilter Function(MapFilter now) change) =>
      state = change(state);
}

/// The filter, the same for every radio. Under the cover it is as new.
final mapFilterProvider = StreamProvider<MapFilter>(
  (ref) => ref.watch(coverModeProvider)
      ? Stream.value(ref.watch(_coveredFilterProvider))
      : ref
            .watch(storeProvider)
            .watchSettingsWithPrefix(mapFilterKey)
            .map((m) => MapFilter.decode(m[''])),
);

/// Changes the filter.
Future<void> changeMapFilter(
  WidgetRef ref,
  MapFilter Function(MapFilter now) change,
) async {
  if (ref.read(coverModeProvider)) {
    ref.read(_coveredFilterProvider.notifier).change(change);
    return;
  }
  await ref.read(storeProvider).changeSetting(mapFilterKey, (raw) {
    final next = change(MapFilter.decode(raw)).encode();
    return next == '{}' ? null : next;
  });
}
