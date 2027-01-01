/// Sending to a conversation named by its thread id, and forwarding.
library;

import 'dart:convert';

// Flutter re-exports package:characters.
import 'package:flutter/widgets.dart' show StringCharacters;

import '../data/data.dart';
import '../radio/radio.dart';
import 'channel_regions.dart';
import 'connection.dart';
import 'post_signing.dart';
import 'short_letters.dart';

/// Sends what was [written] to [thread] (`c:slot` or `d:key`). A channel post uses your
/// region setting, as a typed post does. With [waitIfGone] it waits in the
/// chat if the radio disconnects first, instead of failing; either way this
/// throws. [replyTo] is the message it answers, if one was picked. See
/// [MeshSync.sendDirect] for [automatic] and [usefulFor].
Future<void> sendToThread(
  Connected connection,
  MeshStore store,
  String thread,
  String written, {
  bool waitIfGone = false,
  int? replyTo,
  bool automatic = false,
  Duration? usefulFor,
}) async {
  final text = await asSentIn(store, connection.radio.key, thread, written);
  final target = thread.substring(2);
  if (thread.startsWith('c:')) {
    final region = await sendRegionForThread(
      store,
      connection.radio.key,
      thread,
    );
    await connection.sync.sendChannel(
      int.parse(target),
      text,
      region: region,
      waitIfGone: waitIfGone,
      replyTo: replyTo,
    );
  } else {
    await connection.sync.sendDirect(
      PublicKey.fromHex(target),
      text,
      waitIfGone: waitIfGone,
      replyTo: replyTo,
      automatic: automatic,
      usefulFor: usefulFor,
    );
  }
}

/// Whether what was [written] fits in one message to [thread] from the radio [radioKey],
/// called [radioName], connected or not.
Future<bool> fitsOneMessage(
  MeshStore store,
  String thread,
  String written, {
  required String radioKey,
  required String radioName,
}) async {
  final text = await asSentIn(store, radioKey, thread, written);
  if (!thread.startsWith('c:')) {
    return utf8.encode(text).length <= maxDirectTextBytes;
  }
  final squeezed =
      await store.setting(smazSetting(radioKey, thread)) == 'on' &&
      await store.setting(signAllSetting) != '1';
  return utf8.encode(squeezed ? smazWrap(text) : text).length <=
      MeshSync.channelTextRoom(radioName);
}

/// What [build] makes of as much of [text] as one message to [thread] has
/// room for, or null when it's too long even without. Cut between whole
/// characters, so an emoji is never broken.
Future<String?> shortenedToFit(
  MeshStore store,
  String thread,
  String text,
  String Function(String text) build, {
  required String radioKey,
  required String radioName,
}) async {
  Future<bool> fits(String message) => fitsOneMessage(
    store,
    thread,
    message,
    radioKey: radioKey,
    radioName: radioName,
  );
  final whole = build(text);
  if (await fits(whole)) return whole;
  final chars = text.characters.toList();
  String cut(int length) => build('${chars.take(length).join()}…');
  var low = 0, high = chars.length;
  if (!await fits(cut(0))) return null;
  while (high - low > 1) {
    final middle = (low + high) ~/ 2;
    if (await fits(cut(middle))) {
      low = middle;
    } else {
      high = middle;
    }
  }
  return cut(low);
}

/// [body] from [sender] as a forward, cut to fit in [bytes].
String forwardText(
  String sender,
  String body, {
  int bytes = maxDirectTextBytes,
}) {
  final whole = 'Fwd $sender: $body';
  if (utf8.encode(whole).length <= bytes) return whole;
  const mark = '…';
  final room = bytes - utf8.encode(mark).length;
  final out = StringBuffer();
  var used = 0;
  // By whole characters, so an emoji is never cut in half.
  for (final rune in whole.runes) {
    final char = String.fromCharCode(rune);
    used += utf8.encode(char).length;
    if (used > room) break;
    out.write(char);
  }
  return '$out$mark';
}
