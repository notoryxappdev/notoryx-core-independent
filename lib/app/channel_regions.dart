/// The region each channel sends in, and the person's own list of regions.
/// Both live on this phone only. The list is shared by every radio; the
/// choice is kept for each radio and channel slot.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/protocol/region_scope.dart';
import 'connection.dart';
import 'node_region.dart';
import 'region_tag.dart';

export 'region_tag.dart'
    show
        RegionNameProblem,
        cleanMyRegionName,
        maxMyRegionNameLength,
        maxMyRegions,
        myRegionNameProblem,
        recognisedRegions,
        unknownRegionMark;

/// The person's own regions, in alphabetical order, without repeats.
final myRegionsProvider = StreamProvider<List<String>>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(myRegionsSetting)
      .map((settings) => decodeMyRegions(settings[''])),
);

/// Why a region could not be added to the list.
enum AddRegionResult { added, alreadyThere, badName, listFull }

/// Adds [name] to the person's own list.
Future<AddRegionResult> addMyRegion(MeshStore store, String name) async {
  if (myRegionNameProblem(name) != null) return AddRegionResult.badName;
  final clean = cleanMyRegionName(name);
  var result = AddRegionResult.added;
  await store.changeSetting(myRegionsSetting, (raw) {
    final names = decodeMyRegions(raw);
    if (names.contains(clean)) {
      result = AddRegionResult.alreadyThere;
      return raw;
    }
    if (names.length >= maxMyRegions) {
      result = AddRegionResult.listFull;
      return raw;
    }
    return encodeMyRegions([...names, clean]..sort());
  });
  return result;
}

/// Adds every valid name in [names] that isn't in the list yet, and says
/// how many went in.
Future<int> addMyRegions(MeshStore store, Iterable<String> names) async {
  var added = 0;
  for (final name in names) {
    if (await addMyRegion(store, name) == AddRegionResult.added) added++;
  }
  return added;
}

/// Takes [name] off the list and clears it from every channel, repeater and
/// room, on every radio, that was using it.
Future<void> removeMyRegion(MeshStore store, String name) async {
  final clean = cleanMyRegionName(name);
  await store.changeSetting(myRegionsSetting, (raw) {
    final names = decodeMyRegions(raw)..remove(clean);
    return names.isEmpty ? null : encodeMyRegions(names);
  });
  final channels = await store
      .watchSettingsWithPrefix(channelRegionPrefix)
      .first;
  for (final MapEntry(:key, :value) in channels.entries) {
    if (decodeChannelRegion(value).region == clean) {
      await store.removeSetting('$channelRegionPrefix$key');
    }
  }
  await dropNodeRegion(store, clean);
}

/// How many channels, over all radios, send in [name].
Future<int> channelsUsingRegion(MeshStore store, String name) async {
  final clean = cleanMyRegionName(name);
  final channels = await store
      .watchSettingsWithPrefix(channelRegionPrefix)
      .first;
  return channels.values
      .where((v) => decodeChannelRegion(v).region == clean)
      .length;
}

/// The region picked for channel [slot] itself, or null when it follows
/// the general setting.
typedef ChannelRegionKey = ({String radioKey, int slot});

/// What a channel sends in: the region, or null for the whole mesh.
/// Follows the channel's own choice first, then the general region from
/// the radio's settings.
String? effectiveRegion({required String? channel, required String? general}) {
  if (channel == wholeMeshMark) return null;
  return cleanRegionName(channel) ?? cleanRegionName(general);
}

/// The mark of the channel in [slot], or null when the slot is empty.
Future<String?> _markOf(MeshStore store, String radioKey, int slot) async {
  final channel = (await store.channels(radioKey))
      .where((c) => c.slot == slot)
      .firstOrNull;
  return channel == null ? null : channelMark(channel.secret);
}

/// What was picked for the channel now in [slot]. A choice made for another
/// channel that was in the slot before is dropped; one from before the
/// channel was noted is taken to be for this one.
Future<String?> _ownChoice(MeshStore store, String radioKey, int slot) async {
  final key = channelRegionSetting(radioKey, slot);
  final raw = await store.setting(key);
  if (raw == null) return null;
  final stored = decodeChannelRegion(raw);
  final mark = await _markOf(store, radioKey, slot);
  if (mark == null) return stored.mark == null ? stored.region : null;
  if (stored.mark == mark) return stored.region;
  final next = stored.mark == null
      ? encodeChannelRegion(stored.region, mark)
      : null;
  // Only if nobody picked again meanwhile.
  await store.changeSetting(key, (now) => now == raw ? next : now);
  return next == null ? null : stored.region;
}

/// The region posts to channel [slot] on [radioKey] go out in, or null for
/// the whole mesh.
Future<String?> sendRegionFor(
  MeshStore store,
  String radioKey,
  int slot,
) async => effectiveRegion(
  channel: await _ownChoice(store, radioKey, slot),
  general: await store.setting(regionSendSetting),
);

/// The region posts to [thread] (`c:slot`) go out in, or null for the whole
/// mesh, a direct chat, or an unreadable thread.
Future<String?> sendRegionForThread(
  MeshStore store,
  String? radioKey,
  String thread,
) async {
  final slot = thread.startsWith('c:')
      ? int.tryParse(thread.substring(2))
      : null;
  if (slot == null) return null;
  if (radioKey == null) {
    return cleanRegionName(await store.setting(regionSendSetting));
  }
  return sendRegionFor(store, radioKey, slot);
}

/// Picks [region] for a channel; null goes back to the whole mesh.
Future<void> setChannelRegion(
  MeshStore store,
  String radioKey,
  int slot,
  String? region,
) async {
  final key = channelRegionSetting(radioKey, slot);
  final clean = region == null ? null : cleanMyRegionName(region);
  final mark = await _markOf(store, radioKey, slot);
  if (clean != null && clean.isNotEmpty) {
    await store.saveSetting(key, encodeChannelRegion(clean, mark));
    return;
  }
  // With a general region set, the whole mesh has to be said out loud.
  final general = cleanRegionName(await store.setting(regionSendSetting));
  if (general == null) {
    await store.removeSetting(key);
  } else {
    await store.saveSetting(key, encodeChannelRegion(wholeMeshMark, mark));
  }
}

/// The mark of the channel in one slot, as it changes.
final _channelMarkProvider = StreamProvider.family<String?, ChannelRegionKey>(
  (ref, key) =>
      ref.watch(storeProvider).watchChannels(key.radioKey).map((channels) {
        final channel = channels.where((c) => c.slot == key.slot).firstOrNull;
        return channel == null ? null : channelMark(channel.secret);
      }),
);

/// The region a channel sends in as it stands now, or null for the whole
/// mesh.
final channelRegionProvider = StreamProvider.family<String?, ChannelRegionKey>((
  ref,
  key,
) {
  final store = ref.watch(storeProvider);
  // Another channel in the slot has its own answer.
  ref.watch(_channelMarkProvider(key).select((mark) => mark.value));
  // Either setting changing gives a new answer.
  return store
      .watchSettingsWithPrefix('rgn_channel:${key.radioKey}:${key.slot}')
      .asyncMap((_) => sendRegionFor(store, key.radioKey, key.slot));
});
