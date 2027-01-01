/// What the one notification of each chat has told about.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'busy_channels.dart' show RadioChat;

/// How many messages a chat's notification shows, the newest included.
const chatNoticeLines = 5;

final chatNoticesProvider = Provider<ChatNotices>((ref) => ChatNotices());

/// Remembers, per chat, the last messages its notification told about. Kept
/// in memory only: after a start a chat begins anew with its next message.
class ChatNotices {
  final _told = <(RadioChat, bool), List<int>>{};

  /// Adds the messages [ids], oldest first, and gives the last
  /// [chatNoticeLines] of the chat. Posts that mention the person are kept
  /// apart, as they have a notification of their own.
  List<int> add(RadioChat chat, Iterable<int> ids, {required bool mention}) {
    final told = (_told[(chat, mention)] ??= [])..addAll(ids);
    if (told.length > chatNoticeLines) {
      told.removeRange(0, told.length - chatNoticeLines);
    }
    return [...told];
  }

  /// Begins [chat] anew, as when the person answered from its notification.
  void forget(RadioChat chat) => _told
    ..remove((chat, false))
    ..remove((chat, true));
}
