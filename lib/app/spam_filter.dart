/// Hiding channel posts that someone keeps repeating.
///
/// Off unless turned on. The first copies stay visible, and nothing that
/// could matter in an emergency is touched: SOS posts and messages that
/// mention you always show, so the repeating SOS can never be hidden.
/// Hidden posts stay stored, so turning the filter off brings them back.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/protocol/open_check_in.dart';
import 'blocking.dart';
import 'connection.dart';
import 'text_folding.dart';

const spamFilterSetting = 'spam_filter';

/// How far back a post counts as a repeat.
const spamWindow = Duration(minutes: 30);

/// How many copies of a post stay visible within [spamWindow], unless the
/// person chose another of [spamCopyChoices].
const spamCopiesShown = 2;
const spamCopyChoices = [1, 2, 3, 4];

/// SOS as a word of its own, also with dots or spaces between the letters or
/// said several times in a row.
final _sos = RegExp(
  r'(?<![a-z])(?:s+[^\p{L}\p{N}]{0,3}o+[^\p{L}\p{N}]{0,3})+s+(?![a-z])',
  unicode: true,
);

/// The Cyrillic letter SOS starts and ends with there. It looks like a C.
final _cyrillicS = RegExp('[сС]');

/// Whether [body] could be a call for help, which no filter may hide: an
/// SOS however it's written, or word that someone missed their check-in.
bool mentionsSos(String body) =>
    body.contains('🆘') ||
    body.startsWith('Missed check-in') ||
    _sos.hasMatch(foldText(body.replaceAll(_cyrillicS, 's')));

/// Whether [body] is safety traffic that no filter may hide: a call for
/// help, this app's own check-ins, and a check-in from another app that
/// says its sender needs help.
bool neverHidden(String body) =>
    mentionsSos(body) ||
    body.startsWith('Check-in:') ||
    openCheckInNeedsHelp(body);

/// Whether the filter is on.
final spamFilterProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(spamFilterSetting)
      .map((s) => s[''] == '1'),
);

/// Turns the filter on or off.
Future<void> setSpamFilter(MeshStore store, {required bool on}) => on
    ? store.saveSetting(spamFilterSetting, '1')
    : store.removeSetting(spamFilterSetting);

/// The ids of the posts in [oldestFirst] to hide as repeats.
Set<int> spamRepeats(
  Iterable<Message> oldestFirst, {
  String? myName,
  int copies = spamCopiesShown,
}) {
  final repeats = RepeatFinder(myName: myName, copies: copies);
  return {
    for (final m in oldestFirst)
      if (repeats.isRepeat(m)) m.id,
  };
}

/// Notices when someone keeps posting the same thing. Give it every post in
/// the order they arrived.
class RepeatFinder {
  RepeatFinder({this.myName, this.copies = spamCopiesShown});

  final String? myName;

  /// How many copies stay visible.
  final int copies;

  /// When each text was stored and sent, by chat, sender and text.
  final _seen = <String, List<({int storedAt, int sentAt})>>{};

  /// Whether enough copies of [m] came just before it. Posts with no sender
  /// name can't be told apart, so they never count.
  bool isRepeat(Message m) {
    final sender = m.senderName;
    if (m.outgoing || m.kind != MessageKind.channel || sender == null) {
      return false;
    }
    return isRepeatPost(
      thread: m.thread,
      sender: sender,
      body: m.body,
      storedAt: m.storedAt,
      sentAt: m.sentAt,
    );
  }

  /// The same for a channel post that isn't a stored message. [storedAt] is
  /// in milliseconds, [sentAt] in seconds.
  bool isRepeatPost({
    required String thread,
    required String sender,
    required String body,
    required int storedAt,
    required int sentAt,
  }) {
    if (neverHidden(body) || mentions(body, myName)) return false;
    final text = body.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final before = _seen.putIfAbsent('$thread|$sender|$text', () => [])
      ..removeWhere((o) => storedAt - o.storedAt > spamWindow.inMilliseconds);
    // A radio hands over everything it kept at once, so when they were sent
    // counts too.
    final earlier = before.where(
      (o) => (sentAt - o.sentAt).abs() <= spamWindow.inSeconds,
    );
    final repeat = earlier.length >= copies;
    before.add((storedAt: storedAt, sentAt: sentAt));
    return repeat;
  }
}
