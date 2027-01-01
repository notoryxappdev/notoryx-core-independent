import 'dart:convert';
import 'dart:math' as math;

/// How long confirmations took lately: for each contact, and for each number
/// of hops. A message waits by this for its own, so that on a slow mesh
/// nothing is sent again while the answer is still on its way.
///
/// The way a message took is `f` for a flood, or else its number of hops. A
/// contact's times are kept for each way, as another route means another
/// time.
class AnswerTimes {
  AnswerTimes();

  /// Reads what [encode] gave. Starts empty when that can't be read.
  factory AnswerTimes.decode(String? raw) {
    final times = AnswerTimes();
    if (raw == null) return times;
    try {
      for (final MapEntry(:key, :value)
          in (jsonDecode(raw) as Map<String, Object?>).entries) {
        if (value case [final int count, final int ms]
            when count > 0 && _usable(ms)) {
          times._all[key] = (count: math.min(count, _window), ms: ms);
        }
      }
    } on Object {
      return AnswerTimes();
    }
    return times;
  }

  /// Older times count for less once there are this many.
  static const _window = 20;

  /// How many times it takes before a contact's own count, and those of
  /// everyone at the same distance.
  static const enoughForContact = 5;
  static const enoughForWay = 10;

  /// How many contacts are remembered, with each way counted by itself.
  static const _kept = 300;

  final _all = <String, ({int count, int ms})>{};

  /// Start of the settings with each radio's times.
  static const settings = 'answer_times:';

  /// The setting that holds this for [radioKey].
  static String setting(String radioKey) => '$settings$radioKey';

  /// The way of a message that went out by flood, or along [hops].
  static String way({required bool flooded, int hops = 0}) =>
      flooded ? 'f' : '$hops';

  static bool _usable(int ms) => ms > 0 && ms <= 10 * 60 * 1000;

  /// Notes that [contact] confirmed a message that went [way] after [ms].
  void answered(String contact, String way, int ms) {
    _add('$contact|$way', ms);
    _add('|$way', ms);
  }

  /// Notes that nothing came back from [contact] within [ms]. That says
  /// little about others at the same distance, as they may just be gone.
  void unanswered(String contact, String way, int ms) =>
      _add('$contact|$way', ms);

  /// Notes that a try that went [way] had no answer within [ms], from someone
  /// who did answer a later one.
  void missed(String way, int ms) => _add('|$way', ms);

  void _add(String key, int ms) {
    if (!_usable(ms)) return;
    final old = _all.remove(key);
    final count = math.min((old?.count ?? 0) + 1, _window);
    final before = old?.ms ?? ms;
    _all[key] = (count: count, ms: before + (ms - before) ~/ count);
    while (_all.length > _kept) {
      _all.remove(
        _all.keys.firstWhere(
          (k) => !k.startsWith('|'),
          orElse: () => _all.keys.first,
        ),
      );
    }
  }

  /// How long answers usually take, or null while too few are known.
  Duration? usual(String contact, String way) {
    final own = _all['$contact|$way'], like = _all['|$way'];
    final best = own != null && own.count >= enoughForContact
        ? own
        : like != null && like.count >= enoughForWay
        ? like
        : null;
    return best == null ? null : Duration(milliseconds: best.ms);
  }

  /// No wait is longer than this because of what was learned.
  static const longest = Duration(seconds: 60);

  /// How long to wait for [contact] to confirm a message that went [way]:
  /// half as long again as usual. Never less than [least], which is what the
  /// radio asked for, and never more than twice that.
  Duration waitFor(String contact, String way, {required Duration least}) {
    final usually = usual(contact, way);
    if (usually == null) return least;
    final wanted = usually * 1.5;
    final most = least * 2 < longest ? least * 2 : longest;
    final wait = wanted < most ? wanted : most;
    return wait > least ? wait : least;
  }

  String encode() => jsonEncode({
    for (final MapEntry(:key, value: t) in _all.entries) key: [t.count, t.ms],
  });
}
