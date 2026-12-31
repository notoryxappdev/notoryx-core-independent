/// Tools for repeater owners: which short IDs are taken, and building the
/// commands that set up a repeater's regions.
library;

import '../radio/protocol/region_scope.dart';

/// A node using a short ID.
typedef IdUser = ({String name, String publicKey});

/// Who uses each 1-byte ID (the first byte of a key), by value.
Map<int, List<IdUser>> repeaterIdUsage(Iterable<IdUser> nodes) {
  final used = <int, List<IdUser>>{};
  for (final node in nodes) {
    if (node.publicKey.length < 2) continue;
    final id = int.tryParse(node.publicKey.substring(0, 2), radix: 16);
    if (id == null) continue;
    (used[id] ??= []).add(node);
  }
  return used;
}

/// The IDs nobody heard is using. 00 and FF are left out, since firmware
/// and tools treat them specially.
List<int> freeRepeaterIds(Map<int, List<IdUser>> used) => [
  for (var id = 1; id < 0xFF; id++)
    if (!used.containsKey(id)) id,
];

/// "AB" for an ID.
String idLabel(int id) => id.toRadixString(16).padLeft(2, '0').toUpperCase();

const usRegions = [
  'al', 'ak', 'az', 'ar', 'ca', 'co', 'ct', 'de', 'dc', 'fl', 'ga', 'hi', //
  'id', 'il', 'in', 'ia', 'ks', 'ky', 'la', 'me', 'md', 'ma', 'mi', 'mn', //
  'ms', 'mo', 'mt', 'ne', 'nv', 'nh', 'nj', 'nm', 'ny', 'nc', 'nd', 'oh', //
  'ok', 'or', 'pa', 'ri', 'sc', 'sd', 'tn', 'tx', 'ut', 'vt', 'va', 'wa', //
  'wv', 'wi', 'wy',
];

const canadaRegions = [
  'ab', 'bc', 'mb', 'nb', 'nl', 'ns', 'nt', 'nu', 'on', 'pe', 'qc', 'sk', //
  'yt',
];

/// The longest region name a repeater holds.
const maxRepeaterRegionNameLength = 29;

/// The most regions a repeater holds.
const maxRepeaterRegions = 32;

/// Lets posts that carry no region through, or stops them.
const noRegionName = '*';

/// Stops the repeater passing on posts that carry no region.
const denyNoRegionCommand = 'region denyf $noRegionName';

/// Writes the region list to the repeater's storage.
const regionSaveCommand = 'region save';

/// What stops a region setup from being sent.
enum RegionSetupProblem { nameTooLong, tooMany }

/// Checks the names a setup would put on a repeater: at most 29
/// characters each and 32 regions in all. Gives the problem and the name
/// it is about, or null when all is well.
({RegionSetupProblem problem, String? name})? regionSetupProblem(
  Iterable<String> names,
) {
  final all = {for (final n in names) ?cleanRegionName(n)};
  for (final n in all) {
    if (n.length > maxRepeaterRegionNameLength) {
      return (problem: RegionSetupProblem.nameTooLong, name: n);
    }
  }
  if (all.length > maxRepeaterRegions) {
    return (problem: RegionSetupProblem.tooMany, name: null);
  }
  return null;
}

/// The commands that set up a repeater's regions, in the order they are
/// sent. [chain] is a line of regions inside one another, broadest first;
/// [parent], when given, is broader still. [regions] all go inside the
/// narrowest of those, or at the top with no chain and no parent.
///
/// With [allowFlood] each region is told to pass floods on. [home] and
/// [defaultRegion] are only sent for a region in this setup.
/// [denyNoRegion] stops posts that carry no region. The list is saved last.
/// Nothing is removed. No names give no commands.
List<String> regionSetupCommands({
  required Iterable<String> regions,
  String? parent,
  String? home,
  Iterable<String> chain = const [],
  bool allowFlood = false,
  String? defaultRegion,
  bool denyNoRegion = false,
}) {
  final line = <String>[
    ?cleanRegionName(parent),
    for (final c in chain)
      if (cleanRegionName(c) case final name?) name,
  ];
  final nested = <String>[];
  for (final name in line) {
    if (!nested.contains(name)) nested.add(name);
  }
  final under = nested.lastOrNull;
  final names = {for (final r in regions) ?cleanRegionName(r)}
    ..removeAll(nested);
  // A parent alone is no setup; a chain typed out is.
  if (names.isEmpty && nested.length < 2 && cleanRegionName(parent) != null) {
    return const [];
  }
  if (names.isEmpty && nested.isEmpty) return const [];
  final all = [...nested, ...names];
  final homeName = cleanRegionName(home);
  final defaultName = cleanRegionName(defaultRegion);
  return [
    for (final (i, n) in nested.indexed)
      i == 0 ? 'region put $n' : 'region put $n ${nested[i - 1]}',
    for (final n in names)
      under == null ? 'region put $n' : 'region put $n $under',
    if (allowFlood)
      for (final n in all) 'region allowf $n',
    if (homeName != null && all.contains(homeName)) 'region home $homeName',
    if (defaultName != null && all.contains(defaultName))
      'region default $defaultName',
    if (denyNoRegion) denyNoRegionCommand,
    regionSaveCommand,
  ];
}
