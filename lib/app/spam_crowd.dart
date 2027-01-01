/// Two more signs of spam in a channel: the same sentence from several
/// names, and one character many times in a row.
library;

// Flutter re-exports package:characters.
import 'package:flutter/widgets.dart' show StringCharacters;

import '../data/data.dart';
import '../radio/protocol/colour_photo.dart';
import 'blocking.dart';
import 'bots.dart' show isSafetyTraffic;
import 'gifs.dart';
import 'reactions.dart';
import 'shared_items.dart';
import 'spam_filter.dart';
import 'text_folding.dart';

/// How many names have to send the same text. The posts of the ones before
/// that stay visible.
const crowdNames = 3;

/// How long a text has to be, so that greetings from many people never
/// count.
const crowdLetters = 10;
const crowdWords = 6;

/// How often one character has to come in a row.
const longRun = 20;

/// How many texts are remembered at once.
const _textsKept = 2000;

final _mentionTag = RegExp(r'@\[[^\]]*\]');
final _spaceOrDigit = RegExp(r'^[\s\p{N}]', unicode: true);

/// Whether [body] is something people send alike for good reasons: safety
/// traffic, a reply, a reaction, a position, a link, a GIF or a photo.
bool _sentAlike(String body) =>
    neverHidden(body) ||
    isSafetyTraffic(body) ||
    _mentionTag.matchAsPrefix(body.trimLeft()) != null ||
    parseReaction(body) != null ||
    _notWords(body);

bool _notWords(String body) =>
    gifIdIn(body) != null ||
    anyPhotoIdIn(body) != null ||
    sharedPosition(body) != null ||
    body.contains('meshcore://');

/// Notices when several names post the same sentence in one channel. Give it
/// every post in the order they arrived.
class CrowdFinder {
  CrowdFinder({this.myName});

  final String? myName;

  /// Who posted each text and when, by chat and folded text.
  final _seen = <String, List<({String sender, int storedAt, int sentAt})>>{};

  /// Whether [m] is from one name too many.
  bool isCrowd(Message m) {
    final sender = m.senderName;
    if (m.outgoing || m.kind != MessageKind.channel || sender == null) {
      return false;
    }
    return isCrowdPost(
      thread: m.thread,
      sender: sender,
      body: m.body,
      storedAt: m.storedAt,
      sentAt: m.sentAt,
    );
  }

  /// The same for a channel post that isn't a stored message. [storedAt] is
  /// in milliseconds, [sentAt] in seconds.
  bool isCrowdPost({
    required String thread,
    required String sender,
    required String body,
    required int storedAt,
    required int sentAt,
  }) {
    if (_sentAlike(body) || mentions(body, myName)) return false;
    final words = foldedWords(body.replaceAll(_mentionTag, ' '));
    if (words.length < crowdWords) return false;
    final text = words.join(' ');
    if (text.length < crowdLetters) return false;
    final key = '$thread|$text';
    // Put back at the end, so the ones not seen for longest go first.
    final before = _seen.remove(key) ?? [];
    _seen[key] = before;
    if (_seen.length > _textsKept) _seen.remove(_seen.keys.first);
    before.removeWhere(
      (o) => storedAt - o.storedAt > spamWindow.inMilliseconds,
    );
    final name = foldText(sender);
    final names = {
      name,
      for (final o in before)
        if ((sentAt - o.sentAt).abs() <= spamWindow.inSeconds) o.sender,
    };
    before.add((sender: name, storedAt: storedAt, sentAt: sentAt));
    return names.length >= crowdNames;
  }
}

/// Whether [body] has one character [longRun] times in a row, whole
/// characters compared, so that no emoji is split. Spaces and digits don't
/// count.
bool hasLongRun(String body) {
  if (body.length < longRun || _notWords(body) || isSafetyTraffic(body)) {
    return false;
  }
  String? last;
  var run = 0;
  for (final char in body.toLowerCase().characters) {
    run = char == last ? run + 1 : 1;
    last = char;
    if (run >= longRun && !_spaceOrDigit.hasMatch(char)) return true;
  }
  return false;
}
