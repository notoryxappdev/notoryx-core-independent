/// One channel post heard by two of this person's radios. It is stored for
/// both, since each has its own chats, but it is news only once.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'radios.dart';

/// Whether two channels have the same key, whatever they are called.
bool sameSecret(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// The chat on the radio [to] that is the same as [thread] on the radio
/// [from]: the same person, or a channel with the same key. Null when that
/// radio doesn't have it.
Future<String?> sameChatOn(
  MeshStore store, {
  required String from,
  required String thread,
  required String to,
}) async {
  final id = thread.substring(2);
  if (thread.startsWith('d:')) {
    return await store.contact(to, id) == null ? null : thread;
  }
  final channel = (await store.channels(from))
      .where((c) => '${c.slot}' == id)
      .firstOrNull;
  if (channel == null) return null;
  final same = (await store.channels(to))
      .where((c) => sameSecret(c.secret, channel.secret))
      .firstOrNull;
  return same == null ? null : Threads.channel(same.slot);
}

final heardTwiceProvider = Provider<HeardTwice>(HeardTwice.new);

/// Remembers which posts were told about, by which radio.
class HeardTwice {
  HeardTwice(this._ref);

  final Ref _ref;

  /// How many posts to remember.
  static const _limit = 500;

  /// The wardrive pings sent this run: channel key, time and words. They
  /// are in no chat, so nothing else knows them.
  final _pings = <String>{};

  static String _pingKey(List<int> secret, int sentAt, String text) =>
      '${secret.join(',')}|$sentAt|$text';

  /// Remembers a ping that goes out now, before the other radios can hear it.
  void notePing(List<int> secret, int sentAt, String text) {
    _pings.add(_pingKey(secret, sentAt, text));
    if (_pings.length > _limit) _pings.remove(_pings.first);
  }

  /// Whether [post], heard by the radio [radioKey], is one of those pings.
  Future<bool> isPing(String radioKey, ChannelMessage post) async {
    if (_pings.isEmpty) return false;
    final secret = (await _store.channels(radioKey))
        .where((c) => c.slot == post.channel)
        .firstOrNull
        ?.secret;
    if (secret == null) return false;
    return _bodies(post.senderAndBody.body)
        .any((body) => _pings.contains(_pingKey(secret, post.timestamp, body)));
  }

  /// What a post heard as [body] may have said when it was sent. The name
  /// and the words come as one text, so a name with ": " in it leaves the
  /// rest of itself in front of the words.
  static Iterable<String> _bodies(String body) sync* {
    yield body;
    for (
      var at = body.indexOf(': ');
      at >= 0;
      at = body.indexOf(': ', at + 1)
    ) {
      yield body.substring(at + 2);
    }
  }

  /// The radio that told of each post, and whether it really did.
  final _told = <String, ({String radioKey, Future<bool> done})>{};

  MeshStore get _store => _ref.read(storeProvider);

  /// With one radio nothing is heard twice, and nothing here is looked up.
  bool get _one => _ref.read(otherRadiosProvider).isEmpty;

  Future<String?> _keyOf(Message m) async {
    if (m.kind != MessageKind.channel) return null;
    final slot = m.thread.substring(2);
    final channel = (await _store.channels(m.radioKey))
        .where((c) => '${c.slot}' == slot)
        .firstOrNull;
    if (channel == null) return null;
    return [
      channel.secret.join(','),
      m.sentAt,
      m.senderName ?? '',
      m.body,
    ].join('|');
  }

  /// Whether another radio of this person sent [message]: it is on that
  /// radio, in the same channel, with the same words and time. Not by its
  /// name, which can have changed since it connected.
  Future<bool> isOwn(Message message) async {
    if (_one || message.kind != MessageKind.channel || message.outgoing) {
      return false;
    }
    for (final other in {
      ?_ref.read(radioKeyProvider),
      for (final r in _ref.read(otherRadiosProvider)) ?r.radioKey,
    }) {
      if (other == message.radioKey) continue;
      final thread = await sameChatOn(
        _store,
        from: message.radioKey,
        thread: message.thread,
        to: other,
      );
      if (thread == null) continue;
      final recent = await _store.watchThread(other, thread, newest: 100).first;
      final bodies = _bodies(message.body).toSet();
      if (recent.any(
        (m) =>
            m.outgoing && m.sentAt == message.sentAt && bodies.contains(m.body),
      )) {
        return true;
      }
    }
    return false;
  }

  /// [message] was read as it came, so its other copy isn't news.
  Future<void> noteRead(Message message) async {
    if (_one) return;
    final key = await _keyOf(message);
    if (key != null) _claim(key, message.radioKey, Future.value(true));
  }

  /// Runs [tell] unless another radio told of the same post. When that one
  /// tried and couldn't, this one does.
  Future<void> once(Message message, Future<void> Function() tell) async {
    final key = _one ? null : await _keyOf(message);
    if (key == null) return tell();
    while (true) {
      final claimed = _told[key];
      if (claimed == null || claimed.radioKey == message.radioKey) break;
      if (await claimed.done) return;
      if (identical(_told[key], claimed)) _told.remove(key);
    }
    final done = Completer<bool>();
    _claim(key, message.radioKey, done.future);
    try {
      await tell();
      done.complete(true);
    } on Object {
      done.complete(false);
      rethrow;
    }
  }

  void _claim(String key, String radioKey, Future<bool> done) {
    _told[key] = (radioKey: radioKey, done: done);
    if (_told.length > _limit) _told.remove(_told.keys.first);
  }
}
