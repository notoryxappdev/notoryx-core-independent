/// Shows safety check-ins from other apps in the channel they came on.
///
/// A check-in can arrive twice: as a datagram and as an ordinary channel
/// text. Whichever comes first is shown, and the other one only adds what
/// is missing, so the chat holds one message for it.
library;

import '../data/database.dart';
import '../data/mesh_store.dart';
import '../radio/protocol/open_check_in.dart';
import '../radio/radio.dart';

/// How long a datagram and its text twin count as the same check-in.
const openCheckInMatchWindow = Duration(hours: 1);

/// How long after a check-in's text came its datagram may still add the
/// position to it. Short, so nobody can place someone else's old message.
const openCheckInMergeWindow = Duration(minutes: 2);

/// How far a check-in's own time may be from this phone's before the time
/// it arrived is used.
const openCheckInClockSlack = Duration(days: 1);

/// Stores check-ins from other apps as channel messages.
class OpenCheckIns {
  OpenCheckIns(this._store, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final MeshStore _store;
  final DateTime Function() _clock;

  /// Takes a check-in datagram heard on [radioKey]. Returns the message it
  /// became, or null when it was dropped: malformed, this radio's own, or
  /// already shown. One that is already shown gains the position.
  Future<Message?> heard(
    String radioKey,
    ChannelData data, {
    MessageJudge? judge,
  }) async {
    if (data.dataType != openCheckInDataType) return null;
    final checkIn = OpenCheckIn.parse(data.payload);
    if (checkIn == null) return null;
    if (radioKey.toLowerCase().startsWith(checkIn.senderPrefix)) return null;
    final shown = await _shown(
      radioKey,
      data.channel,
      checkIn.id,
      sender: checkIn.sender,
      status: checkIn.status,
    );
    if (shown != null) {
      final lat = checkIn.latitude;
      final lon = checkIn.longitude;
      final fresh =
          _clock().millisecondsSinceEpoch - shown.storedAt <=
          openCheckInMergeWindow.inMilliseconds;
      if (lat != null && lon != null && fresh) {
        final body = openCheckInWithPosition(shown.body, lat, lon);
        if (body != shown.body) await _store.setBody(shown.id, body);
      }
      return null;
    }
    final now = _clock();
    final claimed = DateTime.fromMillisecondsSinceEpoch(checkIn.sentAt * 1000);
    final sentAt = claimed.difference(now).abs() > openCheckInClockSlack
        ? now.millisecondsSinceEpoch ~/ 1000
        : checkIn.sentAt;
    return _store.saveIncoming(
      radioKey,
      ChannelMessage(
        channel: data.channel,
        pathLength: data.pathLength,
        timestamp: sentAt,
        text: '${checkIn.sender}: ${checkIn.text}',
        snr: data.snr,
      ),
      judge: judge,
    );
  }

  /// Whether the channel text [message] is the twin of a check-in that is
  /// already shown, so it must not be shown again.
  Future<bool> alreadyShown(String radioKey, ChannelMessage message) async {
    final parts = message.senderAndBody;
    final id = openCheckInTextId(parts.body);
    if (id == null) return false;
    return await _shown(
          radioKey,
          message.channel,
          id,
          sender: parts.sender,
          status: openCheckInTextStatus(parts.body),
        ) !=
        null;
  }

  /// The newest message in [channel] for check-in [id] that came within
  /// [openCheckInMatchWindow] from the same [sender] and says the same
  /// [status]. The id alone is not enough: anyone can pick a number, and
  /// a stranger's "safe" must never stand in for someone's call for help.
  Future<Message?> _shown(
    String radioKey,
    int channel,
    int id, {
    required String? sender,
    required OpenCheckInStatus? status,
  }) async {
    final who = _name(sender);
    if (who.isEmpty) return null;
    final lately = await _store.channelPosts(
      radioKey: radioKey,
      thread: Threads.channel(channel),
      since: _clock().subtract(openCheckInMatchWindow),
    );
    for (final m in lately.reversed) {
      if (openCheckInTextId(m.body) == id &&
          _name(m.senderName) == who &&
          openCheckInTextStatus(m.body) == status) {
        return m;
      }
    }
    return null;
  }

  static String _name(String? name) => (name ?? '').trim().toLowerCase();
}
