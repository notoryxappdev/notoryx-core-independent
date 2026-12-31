/// The region each channel sends in, and the person's own list of regions.
/// Both live on this phone only. The list is shared by every radio; the
/// choice is kept for each radio and channel slot.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/protocol/region_scope.dart';
import 'connection.dart';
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

/// Takes [name] off the list and clears it from every channel, on every
/// radio, that was sending in it.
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
    if (value == clean) await store.removeSetting('$channelRegionPrefix$key');
  }
}

/// How many channels, over all radios, send in [name].
Future<int> channelsUsingRegion(MeshStore store, String name) async {
  final clean = cleanMyRegionName(name);
  final channels = await store
      .watchSettingsWithPrefix(channelRegionPrefix)
      .first;
  return channels.values.where((v) => v == clean).length;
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

/// The region posts to channel [slot] on [radioKey] go out in, or null for
/// the whole mesh.
Future<String?> sendRegionFor(
  MeshStore store,
  String radioKey,
  int slot,
) async => effectiveRegion(
  channel: await store.setting(channelRegionSetting(radioKey, slot)),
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
  if (clean != null && clean.isNotEmpty) {
    await store.saveSetting(key, clean);
    return;
  }
  // With a general region set, the whole mesh has to be said out loud.
  final general = cleanRegionName(await store.setting(regionSendSetting));
  if (general == null) {
    await store.removeSetting(key);
  } else {
    await store.saveSetting(key, wholeMeshMark);
  }
}

/// The region a channel sends in as it stands now, or null for the whole
/// mesh.
final channelRegionProvider = StreamProvider.family<String?, ChannelRegionKey>((
  ref,
  key,
) {
  final store = ref.watch(storeProvider);
  // Either setting changing gives a new answer.
  return store
      .watchSettingsWithPrefix('rgn_channel:${key.radioKey}:${key.slot}')
      .asyncMap(
        (own) async => effectiveRegion(
          channel: own[''],
          general: await store.setting(regionSendSetting),
        ),
      );
});
