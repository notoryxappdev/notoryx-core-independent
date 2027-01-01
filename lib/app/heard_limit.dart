/// Keeps the list of nodes heard nearby from growing for ever. On a large
/// mesh it would slow down the list, the map and the search over the months.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';
import 'node_import.dart' show maxHeardNodes;

/// How long after the start the first look is, and the time between two.
const heardTrimAfter = Duration(minutes: 2);
const heardTrimEvery = Duration(hours: 1);

/// Now and then drops the nodes not heard for longest, for every radio whose
/// list holds more than [maxHeardNodes]. Whoever the person has something to
/// do with stays, and so does anyone who called for help.
final heardLimitProvider = Provider<void>((ref) {
  var running = false;
  Future<void> trim() async {
    if (running) return;
    running = true;
    try {
      await ref.read(storeProvider).trimDiscovered(keep: maxHeardNodes);
    } on Object catch (e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('heard nodes: $e');
    } finally {
      running = false;
    }
  }

  final first = Timer(heardTrimAfter, () => unawaited(trim()));
  final later = Timer.periodic(heardTrimEvery, (_) => unawaited(trim()));
  ref.onDispose(() {
    first.cancel();
    later.cancel();
  });
});
