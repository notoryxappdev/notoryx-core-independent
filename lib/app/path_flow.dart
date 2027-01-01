/// What went through each repeater on the paths heard: how much it passed
/// on, and where that came from and went next.
library;

import '../data/data.dart';
import 'path_graph.dart';

/// One repeater by its short ID, which others can share, and how many
/// packets it passed on.
typedef BusyRepeater = ({String hash, int passed});

/// The repeaters on [paths], the busiest first. One that is on a path twice
/// counts once.
List<BusyRepeater> busiest(List<HeardPathRow> paths) {
  final passed = <String, int>{};
  for (final p in paths) {
    for (final hash in pathHops(p.hops).toSet()) {
      passed[hash] = (passed[hash] ?? 0) + p.count;
    }
  }
  return [
    for (final MapEntry(key: hash, value: count) in passed.entries)
      (hash: hash, passed: count),
  ]..sort((a, b) {
    final more = b.passed.compareTo(a.passed);
    return more != 0 ? more : a.hash.compareTo(b.hash);
  });
}

/// What is known about the packets one repeater passed on.
typedef PathFlow = ({
  int passed,

  /// All the packets on the paths, to compare with.
  int heard,

  /// The repeaters right before it, most first. [networkSelf] stands for
  /// the sender: it was the first to pass those on.
  List<BusyRepeater> before,

  /// The repeaters right after it. [networkSelf] stands for this radio.
  List<BusyRepeater> after,

  /// The paths it is on, most heard first.
  List<HeardPathRow> paths,
});

/// The flow through the repeater [hash] on [paths].
PathFlow flowThrough(String hash, List<HeardPathRow> paths) {
  final before = <String, int>{};
  final after = <String, int>{};
  final through = <HeardPathRow>[];
  var passed = 0;
  var heard = 0;
  for (final p in paths) {
    final hops = pathHops(p.hops);
    if (hops.isEmpty) continue;
    heard += p.count;
    final at = hops.indexOf(hash);
    if (at < 0) continue;
    passed += p.count;
    through.add(p);
    final from = at == 0 ? networkSelf : hops[at - 1];
    final to = at == hops.length - 1 ? networkSelf : hops[at + 1];
    before[from] = (before[from] ?? 0) + p.count;
    after[to] = (after[to] ?? 0) + p.count;
  }
  List<BusyRepeater> ranked(Map<String, int> counts) => [
    for (final MapEntry(:key, :value) in counts.entries)
      (hash: key, passed: value),
  ]..sort((a, b) => b.passed.compareTo(a.passed));
  return (
    passed: passed,
    heard: heard,
    before: ranked(before),
    after: ranked(after),
    paths: through..sort((a, b) => b.count.compareTo(a.count)),
  );
}
