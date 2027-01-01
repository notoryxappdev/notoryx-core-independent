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

/// How many messages other radios sent, and which chats of the radio in use
/// have the people and channels those went to.
typedef ReachedElsewhere = ({int count, Set<String> threads});

const ReachedElsewhere nobodyElsewhere = (count: 0, threads: {});

/// Sends [text] to [recipients], chats of the radio in use, on the other
/// connected radios that have the same people and channels. Does nothing
/// unless the person turned that on. Says what went out, and never
/// throws: the radio in use matters more.
///
/// An SOS is noted for each radio it is tried on, with [isSos], as the same
/// people have to hear when it is over. That waits for [noteAfter].
Future<ReachedElsewhere> callOnOthers(
  Ref ref,
  String text,
  List<String> recipients, {
  bool isSos = false,
  Future<void>? noteAfter,
}) async {
  final others = [
    for (final r in ref.read(otherRadiosProvider))
      if ((r.sync, r.radioKey) case (final sync?, final key?))
        (sync: sync, key: key),
  ];
  if (others.isEmpty) return nobodyElsewhere;
  final log = ref.read(connectionLogProvider);
  final store = ref.read(storeProvider);
  final from = ref.read(radioKeyProvider);
  try {
    if (from == null || !await ref.read(sosOnAllProvider.future)) {
      return nobodyElsewhere;
    }
    Future<List<String>> callOn(({MeshSync sync, String key}) radio) async {
      // By the chat there, the one here.
      final threads = <String, String>{};
      for (final thread in recipients) {
        try {
          final there = await sameChatOn(
            store,
            from: from,
            thread: thread,
            to: radio.key,
          );
          if (there != null) threads[there] = thread;
        } on Object catch (e) {
          log.add('call on another radio: $e');
        }
      }
      if (threads.isEmpty) return const [];
      if (isSos) {
        await noteAfter;
        await noteSosCarrier(ref, radio.key, threads.keys);
      }
      final missed = await sayOn(ref, radio.sync, text, threads.keys.toList());
      missed.forEach(threads.remove);
      return threads.values.toList();
    }

    final sent = (await Future.wait(others.map(callOn))).expand((t) => t);
    return (count: sent.length, threads: sent.toSet());
  } on Object catch (e) {
    log.add('call on other radios: $e');
    return nobodyElsewhere;
  }
}

/// Sends the call [text] on [sync] to its chats [threads], and returns the
/// ones it couldn't be sent to. Better on another network than not at all,
/// as for the radio in use. Never throws.
Future<List<String>> sayOn(
  Ref ref,
  MeshSync sync,
  String text,
  List<String> threads,
) async {
  final log = ref.read(connectionLogProvider);
  final missed = <String>[];
  var signed = false;
  try {
    signed = (await ref.read(postSigningProvider.future)).safety;
  } on Object catch (e) {
    log.add('signing a call: $e');
  }
  for (final thread in threads) {
    final id = thread.substring(2);
    try {
      await RadioSession.urgently(
        () => RadioSession.whileAway(
          () => thread.startsWith('c:')
              ? sync.sendChannel(
                  int.parse(id),
                  text,
                  signed: signed,
                  compress: false,
                  safety: true,
                )
              : sync.sendDirect(
                  PublicKey.fromHex(id),
                  text,
                  compress: false,
                  safety: true,
                ),
        ),
      );
    } on Object catch (e) {
      missed.add(thread);
      log.add('call on another radio: $e');
    }
  }
  return missed;
}

/// [sayOn] for several radios beside the one in use, by key. Returns what
/// couldn't be sent, by radio.
Future<Map<String, List<String>>> sayOnRadios(
  Ref ref,
  String text,
  Map<String, List<String>> radios,
) async {
  final connected = {
    for (final r in ref.read(otherRadiosProvider)) r.radioKey: r.sync,
  };
  final missed = await Future.wait([
    for (final MapEntry(key: radioKey, value: threads) in radios.entries)
      if (connected[radioKey] case final sync?)
        sayOn(ref, sync, text, threads).then((left) => (radioKey, left))
      else
        Future.value((radioKey, threads)),
  ]);
  return {
    for (final (radioKey, left) in missed)
      if (left.isNotEmpty) radioKey: left,
  };
}

/// Setting that holds which radios sent the SOS going on now, and to which
/// of their chats, as JSON by the radio's key.
const sosCarriersSetting = 'mradio_sos_radios';

Map<String, List<String>> _decodeCarriers(String? raw) {
  if (raw == null) return {};
  try {
    return {
      for (final MapEntry(:key, :value) in (jsonDecode(raw) as Map).entries)
        '$key': (value as List<Object?>).whereType<String>().toList(),
    };
  } on Object {
    return {};
  }
}

/// Which radios sent the SOS going on now, and to which of their chats.
Future<Map<String, List<String>>> sosCarriers(Ref ref) async {
  try {
    return _decodeCarriers(
      await ref.read(storeProvider).setting(sosCarriersSetting),
    );
  } on Object catch (e) {
    ref.read(connectionLogProvider).add('SOS radios: $e');
    return {};
  }
}

/// Remembers that the radio [radioKey] sends the SOS to its chats [threads].
/// Never throws, as the SOS itself matters more.
Future<void> noteSosCarrier(
  Ref ref,
  String radioKey,
  Iterable<String> threads,
) async {
  if (threads.isEmpty || !ref.mounted) return;
  final log = ref.read(connectionLogProvider);
  try {
    await ref.read(storeProvider).changeSetting(sosCarriersSetting, (raw) {
      final all = _decodeCarriers(raw);
      if (all.length >= _maxTargets && !all.containsKey(radioKey)) return raw;
      final known = all[radioKey] ?? const <String>[];
      all[radioKey] = {...known, ...threads}.take(_maxTargets).toList();
      return jsonEncode(all);
    });
  } on Object catch (e) {
    log.add('SOS radios: $e');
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
/// was for that radio before, else nobody until the person chooses. When
/// some of [people] aren't on that radio, it isn't the same either.
Future<MovedTarget> safetyTargetFor(
  MeshStore store, {
  required String? target,
  required String? from,
  required String to,
  List<String> people = const [],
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
  var all = true;
  for (final key in people) {
    all = all && await store.contact(to, key) != null;
  }
  if (same != null) return (remembered: remembered, target: same, same: all);
  final still = before != null && await _exists(store, to, before);
  return (
    remembered: remembered,
    target: still ? before : null,
    same: target == null && !still && all,
  );
}

Future<bool> _exists(MeshStore store, String radioKey, String thread) async {
  final id = thread.substring(2);
  return thread.startsWith('d:')
      ? await store.contact(radioKey, id) != null
      : (await store.channels(radioKey)).any((c) => '${c.slot}' == id);
}

/// Puts [moved] in place in the same moment as the radio [to] is put in use,
/// so nothing is ever sent to the chat of one radio on the other. Has the
/// person told when the calls go to someone else now.
void applySafetyTarget(Ref ref, MovedTarget moved, {required String to}) {
  if (ref.read(safetyProvider).value?.target != moved.target) {
    ref.read(safetyProvider.notifier).moveTarget(moved.target);
  }
  if (!moved.same) ref.read(safetyMovedProvider.notifier).tell(to);
}

/// Stores what [applySafetyTarget] put in place.
Future<void> keepSafetyTarget(Ref ref, MovedTarget moved) async {
  if (moved.remembered.isNotEmpty) {
    await ref
        .read(storeProvider)
        .saveSetting(safetyTargetsSetting, jsonEncode(moved.remembered));
  }
  await ref.read(safetyProvider.notifier).keepTarget();
}

/// Whether the radio in use has any of the people and channels that calls
/// for help go to. Yes while that isn't known yet.
final callsReachSomeoneProvider = Provider<bool>((ref) {
  final radioKey = ref.watch(radioKeyProvider);
  final safety = ref.watch(safetyProvider).value;
  if (radioKey == null || safety == null) return true;
  final channels = ref.watch(channelsProvider(radioKey)).value;
  final contacts = ref.watch(contactsProvider(radioKey)).value;
  if (channels == null || contacts == null) return true;
  return safety.recipients.any(
    (thread) => thread.startsWith('c:')
        ? channels.any((c) => Threads.channel(c.slot) == thread)
        : contacts.any((c) => Threads.direct(c.publicKey) == thread),
  );
});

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
