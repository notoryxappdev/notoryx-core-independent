/// What the one notification of each chat has told about.
library;

import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'busy_channels.dart' show RadioChat;

/// How many messages a chat's notification shows, the newest included.
const chatNoticeLines = 5;

final chatNoticesProvider = Provider<ChatNotices>((ref) => ChatNotices());

/// Remembers, per chat, the last messages its notification told about. Kept
/// in memory only: after a start a chat begins anew with its next message.
class ChatNotices {
  final _told = <(RadioChat, bool), List<int>>{};

  /// Adds the messages [ids] and gives the newest [chatNoticeLines] of the
  /// chat, oldest first. Posts that mention the person are kept
  /// apart, as they have a notification of their own.
  List<int> add(RadioChat chat, Iterable<int> ids, {required bool mention}) {
    final told = {...?_told[(chat, mention)], ...ids}.toList()..sort();
    return _told[(chat, mention)] = told.sublist(
      max(0, told.length - chatNoticeLines),
    );
  }

  /// Begins [chat] anew, as when the person answered from its notification.
  void forget(RadioChat chat) => _told
    ..remove((chat, false))
    ..remove((chat, true));
}
