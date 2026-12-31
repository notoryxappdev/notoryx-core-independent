/// Channel settings that used to be kept by slot alone. Every radio has its
/// own channels in its slots, so each value belongs to one radio.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'bots.dart';
import 'connection.dart';

/// Gives what was kept by slot alone to the radio last in use, once each run
/// before another radio can take its place. Never throws.
final slotSettingsMovedProvider = FutureProvider<void>((ref) async {
  final log = ref.read(connectionLogProvider);
  try {
    await moveSlotSettings(ref.read(storeProvider));
  } on Object catch (e) {
    log.add('channel settings by radio: $e');
  }
});

/// See [slotSettingsMovedProvider].
Future<void> moveSlotSettings(MeshStore store) async {
  final old = (await store.watchSettingsWithPrefix('smaz.c:').first).keys;
  final bots = await store.setting(botSetting);
  final hasOldBots = botChannelsBySlot(bots).isNotEmpty;
  if (old.isEmpty && !hasOldBots) return;
  final radioKey =
      _keyOf(await store.setting(ConnectionController.lastRadioSetting)) ??
      (await store.watchRadios().first).firstOrNull?.publicKey;
  // Nothing was ever connected, so there is nobody to give them to.
  if (radioKey == null) return;
  for (final slot in old) {
    final thread = 'c:$slot';
    if (await store.setting('smaz.$thread') case final value?) {
      await store.saveSetting(smazSetting(radioKey, thread), value);
    }
    await store.removeSetting('smaz.$thread');
  }
  if (hasOldBots) {
    await store.changeSetting(
      botSetting,
      (raw) => moveBotChannels(raw, radioKey),
    );
  }
}

String? _keyOf(String? lastRadio) {
  if (lastRadio == null) return null;
  try {
    return (jsonDecode(lastRadio) as Map)['radioKey'] as String?;
  } on Object {
    return null;
  }
}
