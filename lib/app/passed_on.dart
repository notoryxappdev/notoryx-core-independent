/// Whether repeaters passed on a channel post of your own, by the copies
/// your radio heard come back.
library;

import '../data/data.dart';
import '../radio/protocol/colour_photo.dart' show anyPhotoIdIn;
import 'advert_reach.dart' show relaysIn;
import 'message_paths.dart';

enum PassedOnState {
  /// It has just gone out, and copies may still come.
  listening,
  heard,

  /// The radio listened long enough and heard no copy.
  nobody,

  /// It was limited to an area, where copies can't be counted.
  area,

  /// The radio wasn't there to listen, or the post is too old.
  unknown,
}

/// A repeater the radio heard pass a post on, and its best signal in dB.
typedef PassedOnBy = ({String hash, double snr});

typedef PassedOn = ({
  PassedOnState state,

  /// How many copies came back.
  int times,

  /// Who the radio heard them from, the best signal first.
  List<PassedOnBy> by,

  /// Whether there can be more repeaters than [by] holds: two can share a
  /// short ID, and only so many ways are kept.
  bool atLeast,
});

/// How long copies may still come before what the recorder noted is there.
final _stillListening =
    passedOnListenTime + messagePathSaveDelay + const Duration(seconds: 2);

/// Until when [message] counts as just sent.
DateTime listeningUntil(Message message) =>
    DateTime.fromMillisecondsSinceEpoch(message.sentAt * 1000)
        .add(_stillListening);

/// What is known of [message] being passed on, or null when that makes no
/// sense for it: it isn't your own channel post, is a photo, or hasn't gone
/// out. [connected] says whether its radio is the one listening now.
PassedOn? passedOn(
  Message message,
  MessageCopies? copies, {
  required DateTime now,
  required bool connected,
}) {
  if (!message.outgoing ||
      message.kind != MessageKind.channel ||
      anyPhotoIdIn(message.body) != null) {
    return null;
  }
  if (copies != null && copies.relayed > 0) {
    final ways = [
      for (final p in copies.ways)
        if (p.hops.isNotEmpty) p,
    ];
    final by = [
      for (final r in relaysIn([
        for (final p in ways) (hops: p.hops, snr: p.snr),
      ]))
        if (r.snr case final snr?) (hash: r.hash, snr: snr),
    ];
    final kept = ways.fold(0, (sum, p) => sum + p.count);
    return (
      state: PassedOnState.heard,
      times: copies.relayed,
      by: by,
      atLeast: kept < copies.relayed || by.any((r) => r.hash.length <= 2),
    );
  }
  if (message.status != MessageStatus.sent) return null;
  final sent = DateTime.fromMillisecondsSinceEpoch(message.sentAt * 1000);
  final state = switch (copies?.after) {
    AfterSending.area => PassedOnState.area,
    AfterSending.listened => PassedOnState.nobody,
    null
        when connected &&
            now.isBefore(listeningUntil(message)) &&
            !now.isBefore(sent.subtract(const Duration(seconds: 5))) =>
      PassedOnState.listening,
    null => PassedOnState.unknown,
  };
  return (state: state, times: 0, by: const [], atLeast: false);
}
