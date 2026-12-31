/// One list of regions from the repeaters in direct range: a discovery
/// ping finds them, each one that is also a contact is asked which regions
/// it passes on (no login needed), and the answers are merged.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'region_tag.dart';
import 'wardrive.dart';

/// How long repeaters are listened for after the discovery ping.
const regionFetchListen = Duration(seconds: 10);

/// The most repeaters asked in one go, nearest answers first.
const maxRegionFetchRepeaters = 16;

/// Sends the discovery ping and gives the public keys (hex) of the
/// repeaters that answered. Null with no radio connected.
typedef RegionPing = Future<List<String>> Function();

final regionPingProvider = Provider<RegionPing?>((ref) {
  final connection = ref.watch(connectionProvider);
  if (connection is! Connected) return null;
  return () async => [
    for (final hit in await pingRepeaters(
      connection.sync.session,
      listen: regionFetchListen,
    ))
      hit.publicKey,
  ];
});

/// Asks one repeater for its regions; null when it didn't answer.
typedef RegionAsk = Future<List<String>?> Function(PublicKey repeater);

final regionAskProvider = Provider<RegionAsk?>((ref) {
  final connection = ref.watch(connectionProvider);
  if (connection is! Connected) return null;
  return (repeater) async =>
      (await connection.sync.nodes.regions(repeater, inRange: true))?.names;
});

/// A region and the repeaters that reported it.
typedef FetchedRegion = ({String name, List<String> from});

/// What one repeater said: its name and its regions, or null for no answer.
typedef RepeaterAnswer = ({String repeater, List<String>? regions});

/// One sorted list without repeats from every repeater's answer. Names are
/// put in the form the person's own list uses; the ones that list can't
/// hold are counted in `skipped` instead.
({List<FetchedRegion> regions, int skipped}) mergeFetchedRegions(
  Iterable<RepeaterAnswer> answers,
) {
  final from = <String, List<String>>{};
  final skipped = <String>{};
  for (final answer in answers) {
    for (final raw in answer.regions ?? const <String>[]) {
      final name = cleanMyRegionName(raw);
      if (name.isEmpty || name == wholeMeshMark) continue;
      if (myRegionNameProblem(name) != null) {
        skipped.add(name);
        continue;
      }
      final givers = from[name] ??= [];
      if (!givers.contains(answer.repeater)) givers.add(answer.repeater);
    }
  }
  final names = from.keys.toList()..sort();
  return (
    regions: [for (final n in names) (name: n, from: from[n]!)],
    skipped: skipped.length,
  );
}

/// Where a fetch stands.
enum RegionFetchPhase { idle, listening, asking, done, failed }

/// A fetch as the screen shows it.
final class RegionFetchState {
  const RegionFetchState({
    this.phase = RegionFetchPhase.idle,
    this.repeaters = const [],
    this.answers = const [],
    this.heard = 0,
  });

  final RegionFetchPhase phase;

  /// The repeaters being asked, by name, in the order they are asked.
  final List<String> repeaters;

  /// What has come back so far, in the same order.
  final List<RepeaterAnswer> answers;

  /// How many repeaters answered the ping, contacts or not.
  final int heard;

  /// The repeater being asked now, or null.
  String? get asking =>
      phase == RegionFetchPhase.asking && answers.length < repeaters.length
      ? repeaters[answers.length]
      : null;

  /// Repeaters that were asked and stayed silent.
  List<String> get silent => [
    for (final a in answers)
      if (a.regions == null) a.repeater,
  ];

  /// Whether at least one repeater answered the question.
  bool get anyAnswered => answers.any((a) => a.regions != null);

  ({List<FetchedRegion> regions, int skipped}) get merged =>
      mergeFetchedRegions(answers);
}

final regionFetchProvider =
    NotifierProvider.autoDispose<RegionFetch, RegionFetchState>(
      RegionFetch.new,
    );

/// Runs one fetch at a time.
class RegionFetch extends Notifier<RegionFetchState> {
  @override
  RegionFetchState build() => const RegionFetchState();

  bool get _busy =>
      state.phase == RegionFetchPhase.listening ||
      state.phase == RegionFetchPhase.asking;

  /// Pings, then asks each repeater that is a contact, one after another.
  Future<void> run() async {
    if (_busy) return;
    final ping = ref.read(regionPingProvider);
    final ask = ref.read(regionAskProvider);
    final radioKey = ref.read(radioKeyProvider);
    if (ping == null || ask == null || radioKey == null) return;
    final store = ref.read(storeProvider);
    state = const RegionFetchState(phase: RegionFetchPhase.listening);
    final List<String> heard;
    try {
      heard = await ping();
    } on RadioRequestException {
      if (ref.mounted) {
        state = const RegionFetchState(phase: RegionFetchPhase.failed);
      }
      return;
    }
    if (!ref.mounted) return;
    final known = <Contact>[];
    for (final key in heard) {
      final contact = await store.contact(radioKey, key.toLowerCase());
      if (contact != null && known.length < maxRegionFetchRepeaters) {
        known.add(contact);
      }
    }
    if (!ref.mounted) return;
    state = RegionFetchState(
      phase: RegionFetchPhase.asking,
      repeaters: [for (final c in known) c.name],
      heard: heard.length,
    );
    for (final contact in known) {
      List<String>? regions;
      try {
        regions = await ask(PublicKey.fromHex(contact.publicKey));
      } on NoRouteToNode {
        regions = null;
      } on RadioRequestException {
        regions = null;
      }
      if (!ref.mounted) return;
      state = RegionFetchState(
        phase: RegionFetchPhase.asking,
        repeaters: state.repeaters,
        answers: [...state.answers, (repeater: contact.name, regions: regions)],
        heard: state.heard,
      );
    }
    state = RegionFetchState(
      phase: RegionFetchPhase.done,
      repeaters: state.repeaters,
      answers: state.answers,
      heard: state.heard,
    );
  }
}
