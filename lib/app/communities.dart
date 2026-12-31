/// Communities: a name and a shared random secret that private channel
/// keys are worked out from. There is no member list and no server;
/// whoever holds the secret is in. Each radio has its own list, kept on
/// this phone.
///
/// A community is passed on as a QR code whose text is this JSON. It is
/// not encrypted: anyone who sees the code can join.
///
/// ```text
/// {"v": 1, "type": "meshcore_community", "name": ..., "k": URL-safe
///  base64 of the 32-byte secret}
/// ```
///
/// A channel's 16-byte key is the first half of HMAC-SHA256 with the
/// secret as key and `channel:v1:` followed by the channel name as
/// message. The community's own main channel uses the name `__public__`;
/// a hashtag channel uses its name in lower case, trimmed, without the `#`.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';

/// The channel name the community's own main channel is derived from.
const communityMainChannel = '__public__';

/// Most communities one radio can be in.
const communitiesMax = 20;

/// Most hashtag channels remembered for one community.
const communityTagsMax = 50;

/// The longest community name, in characters.
const communityNameMax = 24;

/// One community this radio belongs to.
final class Community {
  Community({
    required this.name,
    required List<int> secret,
    this.tags = const [],
  }) : secret = Uint8List.fromList(secret);

  final String name;

  /// 32 random bytes everyone in the community shares.
  final Uint8List secret;

  /// Hashtag channels of this community added from this phone, without `#`.
  final List<String> tags;

  /// A short code to tell two communities with the same name apart: the
  /// first 8 hex characters of SHA-256 of `community:v1` and the secret.
  String get id => communityId(secret);

  /// The key of the community's own main channel.
  Uint8List get mainKey => communityChannelKey(secret, communityMainChannel);

  /// The text of the QR code that lets someone join. Not encrypted.
  String get qrText => jsonEncode({
    'v': 1,
    'type': 'meshcore_community',
    'name': name,
    'k': base64Url.encode(secret),
  });

  Community copyWith({List<String>? tags}) =>
      Community(name: name, secret: secret, tags: tags ?? this.tags);
}

/// The shown id of the community with [secret].
String communityId(List<int> secret) => sha256
    .convert([...ascii.encode('community:v1'), ...secret])
    .toString()
    .substring(0, 8);

/// A community hashtag as its key is derived from: lower case, trimmed,
/// no `#` in front.
String communityTag(String input) =>
    input.trim().toLowerCase().replaceFirst(RegExp('^#+'), '').trim();

/// The 16-byte key of [channelName] in the community with [secret].
Uint8List communityChannelKey(List<int> secret, String channelName) =>
    Uint8List.fromList(
      Hmac(
        sha256,
        secret,
      ).convert(utf8.encode('channel:v1:$channelName')).bytes.sublist(0, 16),
    );

/// A new community called [name] with a fresh random secret.
Community newCommunity(String name, [Random? random]) {
  final rng = random ?? Random.secure();
  return Community(
    name: name.trim(),
    secret: [for (var i = 0; i < 32; i++) rng.nextInt(256)],
  );
}

/// The community in a scanned or pasted code, or null when [text] isn't a
/// community code.
Community? parseCommunityCode(String text) {
  Object? decoded;
  try {
    decoded = jsonDecode(text.trim());
  } on FormatException {
    return null;
  }
  if (decoded case {
    'v': 1,
    'type': 'meshcore_community',
    'name': final String name,
    'k': final String k,
  }) {
    final Uint8List secret;
    try {
      secret = base64Url.decode(base64Url.normalize(k.trim()));
    } on FormatException {
      return null;
    }
    final tidy = name.trim();
    if (secret.length != 32 || tidy.isEmpty) return null;
    return Community(
      name: String.fromCharCodes(tidy.runes.take(communityNameMax)),
      secret: secret,
    );
  }
  return null;
}

String _setting(String radioKey) => 'communities:$radioKey';

List<Community> _decode(String? raw) {
  if (raw == null) return const [];
  Object? stored;
  try {
    stored = jsonDecode(raw);
  } on FormatException {
    return const [];
  }
  final out = <Community>[];
  if (stored is! List) return out;
  for (final entry in stored) {
    if (entry case {'name': final String name, 'k': final String k}) {
      try {
        final secret = base64Url.decode(base64Url.normalize(k));
        if (secret.length != 32) continue;
        out.add(
          Community(
            name: name,
            secret: secret,
            tags: switch (entry['tags']) {
              final List<Object?> tags => tags.whereType<String>().toList(),
              _ => const [],
            },
          ),
        );
      } on FormatException {
        continue;
      }
    }
  }
  return out;
}

String? _encode(List<Community> list) => list.isEmpty
    ? null
    : jsonEncode([
        for (final c in list)
          {
            'name': c.name,
            'k': base64Url.encode(c.secret),
            if (c.tags.isNotEmpty) 'tags': c.tags,
          },
      ]);

/// A radio's communities, in the order they were joined.
final communitiesProvider = StreamProvider.family<List<Community>, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(_setting(radioKey))
      .map((settings) => _decode(settings[''])),
);

/// Why a community couldn't be saved.
enum CommunityProblem implements Exception { alreadyMember, tooMany, noName }

/// How adding a community's channel to the radio went.
enum CommunityChannelResult {
  added,

  /// The radio had it already.
  already,

  /// Every slot on the radio is in use.
  noRoom,

  /// No radio is connected.
  noRadio,

  /// The radio refused or didn't answer.
  failed,
}

final communityEditorProvider = Provider.family<CommunityEditor, String>(
  (ref, radioKey) => CommunityEditor(ref.watch(storeProvider), radioKey),
);

/// Changes a radio's communities and their channels.
class CommunityEditor {
  CommunityEditor(this._store, this._radioKey);

  final MeshStore _store;
  final String _radioKey;

  Future<void> _change(List<Community> Function(List<Community> now) change) =>
      _store.changeSetting(
        _setting(_radioKey),
        (raw) => _encode(change(_decode(raw))),
      );

  /// The radio's communities as they are now.
  Future<List<Community>> all() async =>
      _decode(await _store.setting(_setting(_radioKey)));

  /// Saves [community]. Throws a [CommunityProblem] when it has no name,
  /// the radio is in it already, or the list is full.
  Future<void> save(Community community) => _change((now) {
    if (community.name.trim().isEmpty) throw CommunityProblem.noName;
    if (now.any((c) => _same(c.secret, community.secret))) {
      throw CommunityProblem.alreadyMember;
    }
    if (now.length >= communitiesMax) throw CommunityProblem.tooMany;
    return [...now, community];
  });

  /// Whether the radio is in the community with [secret].
  Future<bool> has(List<int> secret) async =>
      (await all()).any((c) => _same(c.secret, secret));

  /// Puts the community's main channel on the radio, named after it.
  Future<CommunityChannelResult> addMainChannel(
    Community community,
    MeshSync? sync,
  ) => _add(sync, community.name, community.mainKey);

  /// Puts hashtag channel [input] of [community] on the radio and
  /// remembers it. An empty name fails.
  Future<CommunityChannelResult> addTagChannel(
    Community community,
    String input,
    MeshSync? sync,
  ) async {
    final tag = communityTag(input);
    if (tag.isEmpty) return CommunityChannelResult.failed;
    final result = await _add(
      sync,
      '#$tag',
      communityChannelKey(community.secret, tag),
    );
    if (result == CommunityChannelResult.added ||
        result == CommunityChannelResult.already) {
      await _change(
        (now) => [
          for (final c in now)
            _same(c.secret, community.secret) && !c.tags.contains(tag)
                ? c.copyWith(
                    tags: [...c.tags, tag].take(communityTagsMax).toList(),
                  )
                : c,
        ],
      );
    }
    return result;
  }

  Future<CommunityChannelResult> _add(
    MeshSync? sync,
    String name,
    Uint8List key,
  ) async {
    if (sync == null || sync.radio?.key != _radioKey) {
      return CommunityChannelResult.noRadio;
    }
    final had = (await _store.channels(_radioKey))
        .any((c) => _same(c.secret, key));
    if (had) return CommunityChannelResult.already;
    try {
      await sync.addChannel(name, key);
      return CommunityChannelResult.added;
    } on ChannelsFull {
      return CommunityChannelResult.noRoom;
    } on Object {
      return CommunityChannelResult.failed;
    }
  }

  /// The slots on the radio that hold [community]'s channels: its main
  /// channel, the hashtags added here, and any `#name` channel whose key
  /// is this community's for that name.
  Future<List<Channel>> channelsOf(Community community) async {
    final keys = [
      community.mainKey,
      for (final tag in community.tags)
        communityChannelKey(community.secret, tag),
    ];
    return [
      for (final c in await _store.channels(_radioKey))
        if (keys.any((k) => _same(k, c.secret)) ||
            (c.name.startsWith('#') &&
                _same(
                  c.secret,
                  communityChannelKey(community.secret, communityTag(c.name)),
                )))
          c,
    ];
  }

  /// Leaves [community]: takes its channels off the radio when [sync] is
  /// that radio, then forgets it. Returns how many channels were removed,
  /// or null when the radio wasn't there or refused, in which case the
  /// community is kept so its channels can still be found.
  Future<int?> leave(Community community, MeshSync? sync) async {
    final theirs = await channelsOf(community);
    if (theirs.isNotEmpty) {
      if (sync == null || sync.radio?.key != _radioKey) return null;
      try {
        for (final c in theirs) {
          await sync.leaveChannel(c.slot);
        }
      } on Object {
        return null;
      }
    }
    await _change(
      (now) => [
        for (final c in now)
          if (!_same(c.secret, community.secret)) c,
      ],
    );
    return theirs.length;
  }
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
