/// Messages written while no radio is connected. They wait in their chat
/// and go out by themselves, oldest first, once the radio they were written
/// for is back.
///
/// One that has waited too long, or whose chat isn't on the radio any more,
/// is held instead: an old "on my way" shouldn't go out by itself. It stays
/// in the chat for the person to send or delete.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'calls_for_help.dart';
import 'channel_regions.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'post_signing.dart';
import 'safety.dart';

/// How long a message may wait and still go out by itself.
const outboxMaxAge = Duration(hours: 24);

/// The pause between waiting messages, so a backlog doesn't crowd the mesh.
final outboxGapProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 3),
);

/// What's waiting for a radio, oldest first.
final waitingMessagesProvider = StreamProvider.family<List<Message>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const [],
    () => ref.watch(storeProvider).watchWaiting(radioKey),
  ),
);

/// What was held back for the person to decide about, oldest first.
final heldMessagesProvider = StreamProvider.family<List<Message>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const [],
    () => ref.watch(storeProvider).watchHeld(radioKey),
  ),
);

/// Whether [message] has waited too long to go out by itself at [now].
bool waitedTooLong(Message message, DateTime now) =>
    now.difference(DateTime.fromMillisecondsSinceEpoch(message.storedAt)) >
    outboxMaxAge;

bool _isDirect(Message m) => m.kind == MessageKind.direct;

/// Whether [message]'s chat is still on its radio.
Future<bool> chatStillThere(MeshStore store, Message message) async {
  final target = message.thread.substring(2);
  if (message.kind == MessageKind.direct) {
    return await store.contact(message.radioKey, target) != null;
  }
  return (await store.channels(message.radioKey))
      .any((c) => '${c.slot}' == target);
}

/// Sends stored message [id] with your region and signing settings, as a
/// typed post goes out.
///
/// With [gap] it is one of those that go out by themselves, see
/// [MeshSync.sendStored].
Future<void> sendStoredMessage(
  MeshSync sync,
  MeshStore store,
  int id, {
  Duration? gap,
}) async => sync.sendStored(
  id,
  gap: gap,
  region: await sendRegionForThread(
    store,
    sync.radio?.key,
    (await store.message(id))?.thread ?? '',
  ),
  signed: await store.setting(signAllSetting) == '1',
);

/// Sends what's waiting whenever its radio is connected.
final outboxSenderProvider = Provider<void>((ref) {
  // Changing a radio setting keeps the same sync, so it doesn't start over.
  final sync = ref.watch(
    connectionProvider.select((s) => s is Connected ? s.sync : null),
  );
  final radioKey = sync?.radio?.key;
  final away = ref.watch(awayFromHomeNetworkProvider.select((a) => a != null));
  if (sync == null || radioKey == null || away) return;
  // Under the cover nothing goes out by itself. It waits until that is off.
  if (ref.watch(coverModeProvider)) return;
  ref.onDispose(startOutbox(ref, sync, radioKey));
});

/// Sends what's waiting for [radioKey] through [sync], and what comes to
/// wait after. Call what it returns to stop.
void Function() startOutbox(Ref ref, MeshSync sync, String radioKey) {
  final store = ref.read(storeProvider);
  final gap = ref.read(outboxGapProvider);
  final clock = ref.read(safetyClockProvider);
  final log = ref.read(connectionLogProvider);
  var running = false;
  var closed = false;

  Future<void> run() async {
    var sent = false;
    while (!closed) {
      // What already waits for its turn is looked after.
      final queued = sync.queued;
      final waiting = [
        for (final m in await store.waitingMessages(radioKey))
          if (!queued.contains(m.id) && !sync.queued.contains(m.id)) m,
      ];
      // A call for help goes before all others, without a pause.
      final urgent = waiting.where((m) => isSafetyText(m.body)).firstOrNull;
      var next = urgent ?? waiting.firstOrNull;
      if (next == null) return;
      if (sent && gap > Duration.zero && next.kind == MessageKind.channel) {
        // Direct messages needn't wait out the pause before a post: they get
        // their places now, ahead of any that is written meanwhile.
        next = urgent ?? waiting.where(_isDirect).firstOrNull ?? next;
      }
      if (waitedTooLong(next, clock()) || !await chatStillThere(store, next)) {
        await store.hold(next.id);
        continue;
      }
      // Direct messages keep the pause themselves while they take turns, so
      // that someone who doesn't answer holds up nobody else.
      final direct = _isDirect(next);
      if (sent && !direct && urgent == null) {
        await Future<void>.delayed(gap);
        if (closed) return;
      }
      sent = true;
      try {
        await sendStoredMessage(sync, store, next.id, gap: direct ? gap : null);
      } on RadioDisconnected {
        closed = true; // it waits for the next time the radio is back
      } on RadioRequestException catch (e) {
        log.add('waiting message: $e'); // shown as failed in its chat
      } on Object catch (e) {
        log.add('waiting message: $e');
        await store.hold(next.id);
      }
    }
  }

  // Also catches one written in the moment the radio came back.
  final sub = store.watchWaiting(radioKey).listen((waiting) async {
    if (running || closed || waiting.isEmpty) return;
    running = true;
    try {
      await run();
    } on Object catch (e) {
      log.add('waiting messages: $e');
    } finally {
      running = false;
    }
  });
  return () {
    closed = true;
    sync.letGoOfStored();
    unawaited(sub.cancel());
  };
}
