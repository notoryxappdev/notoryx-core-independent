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
Future<void> sendStoredMessage(MeshSync sync, MeshStore store, int id) async =>
    sync.sendStored(
      id,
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
      final next = (await store.waitingMessages(radioKey)).firstOrNull;
      if (next == null) return;
      if (waitedTooLong(next, clock()) || !await chatStillThere(store, next)) {
        await store.hold(next.id);
        continue;
      }
      if (sent) await Future<void>.delayed(gap);
      if (closed) return;
      sent = true;
      try {
        await sendStoredMessage(sync, store, next.id);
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
    unawaited(sub.cancel());
  };
}
