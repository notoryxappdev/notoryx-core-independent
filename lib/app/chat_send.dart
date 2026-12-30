/// Sending to a conversation named by its thread id, and forwarding.
library;

import 'dart:convert';

import '../data/data.dart';
import '../radio/protocol/region_scope.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'post_signing.dart';
import 'region_tag.dart';

/// Sends [text] to [thread] (`c:slot` or `d:key`). A channel post uses your
/// region setting, as a typed post does. With [waitIfGone] it waits in the
/// chat if the radio disconnects first, instead of failing; either way this
/// throws.
Future<void> sendToThread(
  Connected connection,
  MeshStore store,
  String thread,
  String text, {
  bool waitIfGone = false,
}) async {
  final target = thread.substring(2);
  if (thread.startsWith('c:')) {
    final region = await store.setting(regionSendSetting);
    await connection.sync.sendChannel(
      int.parse(target),
      text,
      region: cleanRegionName(region),
      waitIfGone: waitIfGone,
    );
  } else {
    await connection.sync.sendDirect(
      PublicKey.fromHex(target),
      text,
      waitIfGone: waitIfGone,
    );
  }
}

/// Whether [text] fits in one message to [thread] from a radio called
/// [radioName], connected or not.
Future<bool> fitsOneMessage(
  MeshStore store,
  String thread,
  String text, {
  required String radioName,
}) async {
  if (!thread.startsWith('c:')) {
    return utf8.encode(text).length <= maxDirectTextBytes;
  }
  final squeezed =
      await store.setting(smazSetting(thread)) == 'on' &&
      await store.setting(signAllSetting) != '1';
  return utf8.encode(squeezed ? smazWrap(text) : text).length <=
      MeshSync.channelTextRoom(radioName);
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
