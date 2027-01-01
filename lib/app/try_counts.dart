/// How often a direct message is tried before it counts as not delivered.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';

const _prefix = 'tries_';
const _route = 'route';
const _flood = 'flood';

/// The counts to choose from, for each of the two.
const tryChoices = [1, 2, 3, 4];

/// How many tries go along the known route, and how many as a flood after
/// that. A message with no route only has the floods.
typedef TryCounts = ({int route, int flood});

const usualTries = (route: 4, flood: 4);

int _count(String? saved, int usual) => switch (int.tryParse(saved ?? '')) {
  final n? when tryChoices.contains(n) => n,
  _ => usual,
};

TryCounts _from(Map<String, String> saved) => (
  route: _count(saved[_route], usualTries.route),
  flood: _count(saved[_flood], usualTries.flood),
);

final tryCountsProvider = StreamProvider<TryCounts>(
  (ref) => ref.watch(storeProvider).watchSettingsWithPrefix(_prefix).map(_from),
);

/// The counts as they are now, for sending.
Future<RetryPolicy> readTries(MeshStore store) async {
  final counts = _from({
    for (final name in const [_route, _flood])
      name: ?await store.setting('$_prefix$name'),
  });
  return RetryPolicy(directAttempts: counts.route, floodAttempts: counts.flood);
}

/// Saves [counts]. It takes effect with the next message.
Future<void> setTryCounts(MeshStore store, TryCounts counts) async {
  Future<void> save(String name, int count, int usual) => count == usual
      ? store.removeSetting('$_prefix$name')
      : store.saveSetting('$_prefix$name', '$count');
  await save(_route, counts.route, usualTries.route);
  await save(_flood, counts.flood, usualTries.flood);
}

/// The least time until a message that nobody confirms counts as failed,
/// after [tries] tries with the pauses between them. The radio may ask for
/// more, over long routes.
Duration leastWait(int tries) {
  const usual = RetryPolicy();
  var wait = (usual.minWait + usual.extraWait) * tries;
  for (var i = 1; i < tries; i++) {
    wait += RetryPolicy.pauseAfter(i);
  }
  return wait;
}
