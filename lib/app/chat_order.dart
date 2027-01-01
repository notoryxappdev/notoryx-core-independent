/// The order of the Chats list, which the person picks for each radio.
///
/// Chats are kept by [InboxEntry.id]: a channel by its key and a person by
/// theirs, so a channel that moves to another slot keeps its place.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'inbox.dart';

String _sortSetting(String radioKey) => 'chat_sort:$radioKey';
String _orderSetting(String radioKey) => 'chat_order:$radioKey';

/// How many chats keep their place.
const chatOrderKept = 500;

final chatSortProvider = StreamProvider.family<ChatSort, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(_sortSetting(radioKey))
      .map((s) => ChatSort.values.asNameMap()[s['']] ?? ChatSort.newest)
      .distinct(),
);

List<String> _decode(String? raw) {
  if (raw == null) return const [];
  try {
    return switch (jsonDecode(raw)) {
      final List<Object?> all => all.whereType<String>().toList(),
      _ => const [],
    };
  } on FormatException {
    return const [];
  }
}

/// The person's own order: the ids of chats, the first on top.
final chatOrderProvider = StreamProvider.family<List<String>, String>(
  (ref, radioKey) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(_orderSetting(radioKey))
      .map((s) => s[''])
      .distinct()
      .map(_decode),
);

/// Sorts the list by [sort] from now on. The person's own order starts as
/// the chats are [now].
Future<void> setChatSort(
  MeshStore store,
  String radioKey,
  ChatSort sort, {
  required List<String> now,
}) async {
  if (sort == ChatSort.own) {
    await store.changeSetting(
      _orderSetting(radioKey),
      (raw) =>
          _decode(raw).isEmpty ? jsonEncode(orderWith(now, const [])) : raw,
    );
  }
  await store.saveSetting(_sortSetting(radioKey), sort.name);
}

/// Keeps [shown] as the person's own order.
Future<void> saveChatOrder(
  MeshStore store,
  String radioKey,
  List<String> shown,
) => store.changeSetting(
  _orderSetting(radioKey),
  (raw) => jsonEncode(orderWith(shown, _decode(raw))),
);

/// [shown], with the chats of [before] that are gone still behind the one
/// they followed. A channel that is joined again is back in its place.
List<String> orderWith(List<String> shown, List<String> before) {
  final order = {...shown}.toList();
  final here = order.toSet();
  String? last;
  for (final id in before) {
    if (here.add(id)) {
      order.insert(last == null ? 0 : order.indexOf(last) + 1, id);
    }
    last = id;
  }
  return order.take(chatOrderKept).toList();
}
