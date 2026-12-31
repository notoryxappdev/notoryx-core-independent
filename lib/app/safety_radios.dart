/// Calls for help with several radios: sending one on all of them, and who
/// it goes to when another radio is put in use.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'heard_twice.dart';
import 'post_signing.dart';
import 'radios.dart';
import 'safety.dart';

/// Setting that is '1' when calls for help go out on every radio.
const sosOnAllSetting = 'mradio_sos_all';

/// Setting that holds the main safety chat of each radio, as JSON by the
/// radio's key.
const safetyTargetsSetting = 'mradio_safety_targets';

/// How many radios to remember the main safety chat of.
const _maxTargets = 20;

/// Whether an SOS, a missed check-in and the all clear go out on every
/// connected radio. Off until the person turns it on.
final sosOnAllProvider = AsyncNotifierProvider<SosOnAll, bool>(SosOnAll.new);

class SosOnAll extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async =>
      await ref.read(storeProvider).setting(sosOnAllSetting) == '1';

  Future<void> set(bool on) async {
    final store = ref.read(storeProvider);
    await (on
        ? store.saveSetting(sosOnAllSetting, '1')
        : store.removeSetting(sosOnAllSetting));
    state = AsyncData(on);
  }
}

/// Whether a call for help could go out on another radio now.
final othersCanCallProvider = Provider<bool>(
  (ref) =>
      ref.watch(otherRadiosProvider).any((r) => r.connected) &&
      (ref.watch(sosOnAllProvider).value ?? false),
);

/// Sends [text] to [recipients], chats of the radio in use, on the other
/// connected radios that have the same people and channels. Does nothing
/// unless the person turned that on. Says how many messages went out, and
/// never throws: the radio in use matters more.
Future<int> callOnOthers(Ref ref, String text, List<String> recipients) async {
  final others = [
    for (final r in ref.read(otherRadiosProvider))
      if ((r.sync, r.radioKey) case (final sync?, final key?))
        (sync: sync, key: key),
  ];
  if (others.isEmpty) return 0;
  final log = ref.read(connectionLogProvider);
  final store = ref.read(storeProvider);
  final from = ref.read(radioKeyProvider);
  try {
    if (from == null || !await ref.read(sosOnAllProvider.future)) return 0;
    final signed = (await ref.read(postSigningProvider.future)).safety;
    Future<int> callOn(({MeshSync sync, String key}) radio) async {
      var sent = 0;
      for (final thread in recipients) {
        try {
          final there = await sameChatOn(
            store,
            from: from,
            thread: thread,
            to: radio.key,
          );
          if (there == null) continue;
          final id = there.substring(2);
          // Better on another network than not at all, as for the one in use.
          await RadioSession.whileAway(
            () => there.startsWith('c:')
                ? radio.sync.sendChannel(
                    int.parse(id),
                    text,
                    signed: signed,
                    compress: false,
                  )
                : radio.sync.sendDirect(
                    PublicKey.fromHex(id),
                    text,
                    compress: false,
                  ),
          );
          sent++;
        } on Object catch (e) {
          log.add('call on another radio: $e');
        }
      }
      return sent;
    }

    final sent = await Future.wait(others.map(callOn));
    return sent.fold<int>(0, (sum, n) => sum + n);
  } on Object catch (e) {
    log.add('call on other radios: $e');
    return 0;
  }
}

/// What becomes of the main safety chat when another radio is put in use.
/// [same] is whether it is the same people as before, so nobody needs
/// telling.
typedef MovedTarget = ({
  Map<String, String> remembered,
  String? target,
  bool same,
});

Map<String, String> _decodeTargets(String? raw) {
  if (raw == null) return {};
  try {
    return (jsonDecode(raw) as Map).cast<String, String>().map(MapEntry.new);
  } on Object {
    return {};
  }
}

/// Works out who calls for help go to once [to] is in use in place of
/// [from]: the same person or channel when that radio has it, else who it
/// was for that radio before, else nobody until the person chooses.
Future<MovedTarget> safetyTargetFor(
  MeshStore store, {
  required String? target,
  required String? from,
  required String to,
}) async {
  final remembered = _decodeTargets(await store.setting(safetyTargetsSetting));
  if (from == null || from == to) {
    return (remembered: remembered, target: target, same: true);
  }
  final before = remembered[to];
  remembered.remove(from);
  if (target != null) remembered[from] = target;
  while (remembered.length > _maxTargets) {
    remembered.remove(remembered.keys.first);
  }
  final same = target == null
      ? null
      : await sameChatOn(store, from: from, thread: target, to: to);
  if (same != null) return (remembered: remembered, target: same, same: true);
  final still = before != null && await _exists(store, to, before);
  return (
    remembered: remembered,
    target: still ? before : null,
    same: target == null && !still,
  );
}

Future<bool> _exists(MeshStore store, String radioKey, String thread) async {
  final id = thread.substring(2);
  return thread.startsWith('d:')
      ? await store.contact(radioKey, id) != null
      : (await store.channels(radioKey)).any((c) => '${c.slot}' == id);
}

/// Puts [moved] in place, and has the person told when the calls go to
/// someone else now.
Future<void> applySafetyTarget(
  Ref ref,
  MovedTarget moved, {
  required String to,
}) async {
  final store = ref.read(storeProvider);
  try {
    if (moved.remembered.isNotEmpty) {
      await store.saveSetting(
        safetyTargetsSetting,
        jsonEncode(moved.remembered),
      );
    }
    final safety = await ref.read(safetyProvider.future);
    if (safety.target != moved.target) {
      await ref.read(safetyProvider.notifier).setTarget(moved.target);
    }
    if (!moved.same) ref.read(safetyMovedProvider.notifier).tell(to);
  } on Object catch (e) {
    ref.read(connectionLogProvider).add('safety chat: $e');
  }
}

/// The radio whose main safety chat the person should look at, because
/// putting it in use changed who calls for help go to. Null when there is
/// nothing to look at.
final safetyMovedProvider = NotifierProvider<SafetyMoved, String?>(
  SafetyMoved.new,
);

class SafetyMoved extends Notifier<String?> {
  @override
  String? build() => null;

  void tell(String radioKey) => state = radioKey;

  /// The person has seen it.
  void seen() => state = null;
}
