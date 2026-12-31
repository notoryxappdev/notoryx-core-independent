/// Settings for region-scoped channel posts.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../data/mesh_store.dart';
import '../radio/protocol/region_scope.dart';

/// The region your channel posts are sent in. Unset means no region.
const regionSendSetting = 'region_send';

/// Other regions to recognise on posts you receive, comma separated.
const regionKnownSetting = 'region_known';

/// The person's own list of regions, shared by every radio: a JSON list of
/// names.
const myRegionsSetting = 'rgn_my_regions';

/// Start of the settings that hold one channel's region.
const channelRegionPrefix = 'rgn_channel:';

/// The setting that holds the region of channel [slot] on one radio.
String channelRegionSetting(String radioKey, int slot) =>
    '$channelRegionPrefix$radioKey:$slot';

/// Stored for a channel that goes to the whole mesh even though a general
/// region is set in the radio's settings.
const wholeMeshMark = '*';

/// A short fingerprint of a channel's [secret], to notice when a slot holds
/// another channel. The secret can't be read back from it.
String channelMark(List<int> secret) =>
    sha256.convert(secret).toString().substring(0, 16);

/// What is stored for one channel: its region, or [wholeMeshMark], and the
/// [channelMark] of the channel it was picked for. Entries from before the
/// mark was kept have none.
typedef StoredChannelRegion = ({String region, String? mark});

/// Reads a stored channel region.
StoredChannelRegion decodeChannelRegion(String raw) {
  // Region names never hold a #.
  final cut = raw.indexOf('#');
  return cut < 0
      ? (region: raw, mark: null)
      : (region: raw.substring(0, cut), mark: raw.substring(cut + 1));
}

/// [region] for the channel with [mark], as stored.
String encodeChannelRegion(String region, String? mark) =>
    mark == null ? region : '$region#$mark';

/// Stored on a received post whose region is not one this phone knows.
const unknownRegionMark = '?';

/// The most regions kept in the person's own list.
const maxMyRegions = 100;

/// The longest name in the person's own list.
const maxMyRegionNameLength = 30;

final _myRegionName = RegExp(r'^[a-z0-9-]+$');

/// What is wrong with a region name, or nothing.
enum RegionNameProblem { empty, tooLong, badCharacters }

/// Checks a name for the person's own list: lowercase letters, digits and
/// hyphens, 30 characters at most. [name] is checked as typed apart from
/// spaces around it, capital letters and a leading #.
RegionNameProblem? myRegionNameProblem(String name, {int? maxLength}) {
  final clean = cleanMyRegionName(name);
  if (clean.isEmpty) return RegionNameProblem.empty;
  if (clean.length > (maxLength ?? maxMyRegionNameLength)) {
    return RegionNameProblem.tooLong;
  }
  return _myRegionName.hasMatch(clean) ? null : RegionNameProblem.badCharacters;
}

/// [name] in lower case without spaces around it or a leading #.
String cleanMyRegionName(String name) {
  var n = name.trim().toLowerCase();
  while (n.startsWith('#')) {
    n = n.substring(1).trim();
  }
  return n;
}

/// Reads the stored list: valid names only, sorted, without repeats.
List<String> decodeMyRegions(String? raw) {
  if (raw == null) return const [];
  Object? stored;
  try {
    stored = jsonDecode(raw);
  } on FormatException {
    return const [];
  }
  final names = <String>{
    if (stored is List)
      for (final entry in stored)
        if (entry is String && myRegionNameProblem(entry) == null)
          cleanMyRegionName(entry),
  }.toList()..sort();
  return names.length > maxMyRegions ? names.sublist(0, maxMyRegions) : names;
}

/// [names] as stored.
String encodeMyRegions(Iterable<String> names) => jsonEncode(names.toList());

/// Every region name this phone can recognise on a received post: the
/// person's list, each channel's region, and the older general settings.
Future<List<String>> recognisedRegions(MeshStore store) async {
  final channels = await store
      .watchSettingsWithPrefix(channelRegionPrefix)
      .first;
  return {
    ...regionNames(
      '${await store.setting(regionSendSetting) ?? ''},'
      '${await store.setting(regionKnownSetting) ?? ''}',
    ),
    ...decodeMyRegions(await store.setting(myRegionsSetting)),
    for (final v in channels.values.map((v) => decodeChannelRegion(v).region))
      if (v != wholeMeshMark) ?cleanRegionName(v),
  }.toList();
}
