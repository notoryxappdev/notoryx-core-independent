/// What a radio had kept while no phone was there. It comes in one go when
/// the radio connects, and some of it can be hours old, so it is told apart
/// from what is heard from then on.
///
/// Nothing answers it, passes it on or acts on it by itself. It is alerted
/// about in one summary, apart from calls for help, and it says when
/// somebody was last there.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/protocol/emergency_text.dart';
import '../radio/radio.dart';
import 'calls_for_help.dart';
import 'connection.dart';
import 'notifications.dart';

/// How old something may be and still be worth an alert.
const collectedMaxAge = Duration(hours: 24);

/// How far a sender's clock may be off before it says nothing.
const _clockSlack = Duration(minutes: 10);

/// What one radio had kept, in the order it heard it.
final class CollectedFrom {
  const CollectedFrom({
    required this.radioKey,
    required this.radioName,
    required this.messages,
    required this.before,
  });

  final String radioKey;
  final String radioName;
  final List<Message> messages;

  /// When this phone was last connected to that radio. Null the first time,
  /// when all of it is from before this person used the radio with the app.
  final DateTime? before;
}

/// How far the time a message carries can be believed.
enum SentWhen {
  lately,
  longAgo,

  /// It says a time that can't be right.
  unknown,
}

/// When [m] was written, as seen from [now] on this phone. The time it
/// carries comes from its sender, whose clock can be wrong. One from long
/// before this phone last emptied the radio, at [before], can't be right:
/// it would have come then.
SentWhen sentWhen(Message m, {required DateTime now, DateTime? before}) {
  final sent = DateTime.fromMillisecondsSinceEpoch(m.sentAt * 1000);
  if (sent.isAfter(now.add(_clockSlack))) return SentWhen.unknown;
  if (now.difference(sent) <= collectedMaxAge) return SentWhen.lately;
  // A room passes on old posts, with the time they were written.
  final couldBeOld =
      before == null ||
      m.textType == TextType.signedPlain.value ||
      !sent.isBefore(before.subtract(_clockSlack));
  return couldBeOld ? SentWhen.longAgo : SentWhen.unknown;
}

/// When someone wrote [m]: by its own time, which can't be after it came.
DateTime writtenAt(Message m) {
  final sent = DateTime.fromMillisecondsSinceEpoch(m.sentAt * 1000);
  final stored = DateTime.fromMillisecondsSinceEpoch(m.storedAt);
  return sent.isBefore(stored) ? sent : stored;
}

/// Whether [body] says that a call for help is over.
bool saysAllClear(String body) => _allClear.hasMatch(body);

final _allClear = RegExp(
  r"\bsos over\b|\bi['’]?m safe now\b",
  caseSensitive: false,
);

String _sender(Message m) => '${m.thread}|${m.senderName ?? ''}';

/// The calls for help in [messages] that are still worth an alert: the
/// newest of each sender in each chat, unless they said later that they are
/// safe. In doubt it stays in.
List<Message> callsIn(
  List<Message> messages, {
  required DateTime now,
  DateTime? before,
}) {
  final calls = <String, Message>{};
  for (final m in messages) {
    if (m.outgoing) continue;
    final from = _sender(m);
    // One in the emergency format is a call whatever else it says.
    final emergency = EmergencyText.parse(m.body)?.callsForHelp ?? false;
    if (!emergency && saysAllClear(m.body)) {
      final call = calls[from];
      if (call != null && m.sentAt >= call.sentAt) calls.remove(from);
      continue;
    }
    if (!isCallForHelp(m.body)) continue;
    if (sentWhen(m, now: now, before: before) == SentWhen.longAgo) continue;
    calls[from] = m;
  }
  return calls.values.toList();
}

final collectedProvider = Provider<CollectedMessages>((ref) {
  final collected = CollectedMessages(ref);
  ref.onDispose(collected._out.close);
  return collected;
});

/// Hands over what each radio had kept, once it is connected.
class CollectedMessages {
  CollectedMessages(this._ref);

  final Ref _ref;
  final _out = StreamController<CollectedFrom>.broadcast(sync: true);

  Stream<CollectedFrom> get stream => _out.stream;

  /// Tells what [sync] collected while it started. Call this once for each
  /// connection, when what follows that radio already listens to it.
  void add(MeshSync sync) {
    final radio = sync.radio;
    final (:messages, :before) = sync.collected;
    if (radio == null || messages.isEmpty || _out.isClosed) return;
    final from = CollectedFrom(
      radioKey: radio.key,
      radioName: radio.self.name,
      messages: messages,
      before: before,
    );
    _out.add(from);
    if (!_ref.exists(messageAlertsProvider)) return;
    final log = _ref.read(connectionLogProvider);
    unawaited(
      _ref
          .read(collectedAlertsProvider)(from)
          .catchError((Object e) => log.add('collected messages: $e')),
    );
  }
}
