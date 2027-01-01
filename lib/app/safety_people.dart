/// Who calls for help go to, as every page names them.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'quiet_call.dart';
import 'safety.dart';
import 'safety_chats.dart';

/// One of those who get calls for help. [thread] is where the radio in use
/// has them now. [gone] is a channel that it doesn't have any more, which then
/// gets nothing. Without a name it isn't known there.
typedef SafetyPerson = ({
  String chat,
  String thread,
  String? name,
  bool isMain,
  bool gone,
});

/// The chat of [chat] in the radio in use, by the channel's key.
SafetyPerson _find(
  String chat, {
  required List<Channel>? channels,
  required List<Contact> contacts,
  required String? main,
  required String? mainName,
}) {
  final isMain = chat == main;
  if (!chat.startsWith('c:')) {
    final key = chat.substring(2);
    final name = contacts.where((c) => c.publicKey == key).firstOrNull?.name;
    return (chat: chat, thread: chat, name: name, isMain: isMain, gone: false);
  }
  final channel = channelOf(channels ?? const [], chat);
  return (
    chat: chat,
    thread: channel == null ? threadOf(chat) : Threads.channel(channel.slot),
    name: channel?.name ?? (isMain && keyOf(chat) != null ? mainName : null),
    isMain: isMain,
    gone: channel == null && channels != null && keyOf(chat) != null,
  );
}

/// Everyone who gets calls for help, the main chat first. Under the cover it
/// is as the page there shows it.
final safetyPeopleProvider = Provider<List<SafetyPerson>>((ref) {
  final list = ref.watch(shownSafetyProvider).list;
  final radioKey = ref.watch(radioKeyProvider);
  return [
    for (final chat in chatsOf(list))
      _find(
        chat,
        channels: radioKey == null
            ? null
            : ref.watch(channelsProvider(radioKey)).value,
        contacts: radioKey == null
            ? const []
            : ref.watch(contactsProvider(radioKey)).value ?? const [],
        main: list.main,
        mainName: list.name,
      ),
  ];
});
