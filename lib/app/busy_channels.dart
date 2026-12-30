/// Keeping a busy channel from alerting on every single post.
///
/// A few posts in a short time alert as usual. After that the channel's
/// posts are counted, and one notification now and then says how many came.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';

/// Setting that is '0' when every post should alert on its own.
const busyChannelsSetting = 'notify_digest';

/// How many posts within [busyWindow] make a channel busy.
const busyAfter = 5;
const busyWindow = Duration(minutes: 10);

/// How long posts are counted before they're summed up.
const summaryAfter = Duration(minutes: 15);

/// Whether busy channels are summed up.
final busyChannelsProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(busyChannelsSetting)
      .map((s) => s[''] != '0'),
);

/// Turns summing up busy channels on or off.
Future<void> setBusyChannels(MeshStore store, {required bool on}) => on
    ? store.removeSetting(busyChannelsSetting)
    : store.saveSetting(busyChannelsSetting, '0');

/// A chat on one of the phone's radios.
typedef RadioChat = ({String radioKey, String thread});

/// Decides which posts alert on their own and which are counted, by the time
/// on [_clock].
class BusyChannels {
  BusyChannels(this._clock);

  final DateTime Function() _clock;
  final _channels = <RadioChat, _Channel>{};

  /// Whether post [id], which has just come in, alerts on its own. If not,
  /// it's counted.
  bool alertsAlone(RadioChat channel, int id) {
    final now = _clock();
    final c = _channels[channel] ??= _Channel();
    c.latest.removeWhere((at) => _past(at, busyWindow, now));
    final busy = c.latest.length >= busyAfter;
    if (busy) {
      c.latest.removeAt(0);
      c.counted.add(id);
      c.since ??= now;
    }
    c.latest.add(now);
    return !busy;
  }

  /// How long until something has to be summed up, or null when no post is
  /// waiting for that.
  Duration? get untilDue {
    final now = _clock();
    Duration? soonest;
    for (final c in _channels.values) {
      final since = c.since;
      if (since == null) continue;
      final left = _past(since, summaryAfter, now)
          ? Duration.zero
          : summaryAfter - now.difference(since);
      if (soonest == null || left < soonest) soonest = left;
    }
    return soonest;
  }

  /// Takes the posts counted in every channel that has to be summed up now.
  /// They stop waiting, whatever becomes of the summary.
  Map<RadioChat, Set<int>> takeDue() {
    final now = _clock();
    final due = <RadioChat, Set<int>>{};
    for (final MapEntry(key: channel, value: c) in _channels.entries) {
      final since = c.since;
      if (since == null || !_past(since, summaryAfter, now)) continue;
      due[channel] = c.counted;
      c.counted = {};
      c.since = null;
    }
    return due;
  }

  /// Counts the posts [ids] in the channel's next summary too, because it
  /// takes the place of the one that told about them.
  void told(RadioChat channel, Iterable<int> ids) =>
      _channels[channel]?.counted.addAll(ids);

  /// Whether [wait] has gone by since [then]. A time still to come means the
  /// clock was set back, and nothing may wait for it to catch up.
  static bool _past(DateTime then, Duration wait, DateTime now) =>
      now.isBefore(then) || now.difference(then) >= wait;
}

class _Channel {
  /// When its last posts came, no more than [busyAfter] of them.
  final latest = <DateTime>[];

  /// The posts the next summary counts.
  Set<int> counted = {};

  /// When the first post came that no summary has told about yet.
  DateTime? since;
}
