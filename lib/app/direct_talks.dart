/// What the direct chats say about each contact: when they last wrote,
/// whether they can be reached, and whether the last message failed.
library;

import 'package:drift/drift.dart' show Variable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'stale_nodes.dart';

typedef DirectTalk = ({
  /// When they last wrote, or null when they never did. Never later than it
  /// was: a radio can hold a message for hours before this phone gets it.
  DateTime? wrote,
  ContactReachability reach,

  /// Whether the newest message in the chat is one of yours that failed.
  bool lastFailed,
});

/// A radio's direct chats, by [Threads.direct]. One question for all of
/// them, so a list with thousands of contacts doesn't ask for each.
final directTalksProvider =
    StreamProvider.family<Map<String, DirectTalk>, String>(
      (ref, radioKey) => uncovered(
        ref,
        const {},
        () => _watchTalks(ref.watch(databaseProvider), radioKey),
      ),
    );

Stream<Map<String, DirectTalk>> _watchTalks(MeshDatabase db, String radioKey) =>
    db
        .customSelect(
          'SELECT thread, '
          'MAX(CASE WHEN outgoing = 0 '
          'THEN MIN(sent_at * 1000, stored_at) END) AS wrote, '
          'MAX(outgoing = 0) AS came, '
          'MAX(outgoing = 1 AND status = ?) AS arrived, '
          'MAX(id) AS newest, '
          'MAX(CASE WHEN outgoing = 1 AND status = ? THEN id END) AS failed '
          "FROM messages WHERE radio_key = ? AND thread LIKE 'd:%' "
          'AND text_type != ? GROUP BY thread',
          variables: [
            Variable.withInt(MessageStatus.delivered.index),
            Variable.withInt(MessageStatus.failed.index),
            Variable.withString(radioKey),
            Variable.withInt(TextType.cliData.value),
          ],
          readsFrom: {db.messages},
        )
        .watch()
        .map(
          (rows) => {
            for (final row in rows)
              row.read<String>('thread'): (
                wrote: switch (row.readNullable<int>('wrote')) {
                  final ms? => DateTime.fromMillisecondsSinceEpoch(ms),
                  null => null,
                },
                reach: row.read<int>('came') == 1
                    ? ContactReachability.twoWay
                    : row.read<int>('arrived') == 1
                    ? ContactReachability.theyHeardYou
                    : ContactReachability.noAnswerYet,
                lastFailed:
                    row.readNullable<int>('failed') == row.read<int>('newest'),
              ),
          },
        );

/// The later of [heard], from adverts, and when they last wrote. Null when
/// neither is known or believable.
DateTime? laterHeard(DateTime? heard, DirectTalk? talk, DateTime now) {
  final wrote = plausibleHeard(talk?.wrote, now);
  if (heard == null || wrote == null) return heard ?? wrote;
  return wrote.isAfter(heard) ? wrote : heard;
}
