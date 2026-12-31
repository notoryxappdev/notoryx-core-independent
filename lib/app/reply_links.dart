/// What the replies written on this phone answer.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'cover_mode.dart';

/// The message picked for each reply written here, by message id. See
/// [MeshStore.watchReplyLinks].
final replyLinksProvider = StreamProvider<Map<int, int>>(
  (ref) => uncovered(
    ref,
    const {},
    () => ref.watch(storeProvider).watchReplyLinks(),
  ),
);

/// The messages with these ids, joined by commas: what replies on screen
/// answer, but the chat hasn't loaded.
final olderOriginalsProvider = StreamProvider.autoDispose
    .family<List<Message>, String>(
      (ref, ids) => uncovered(
        ref,
        const [],
        () => ref.watch(storeProvider).watchMessagesById([
          for (final id in ids.split(','))
            ?int.tryParse(id),
        ]),
      ),
    );

/// The ids for [olderOriginalsProvider]: what [messages] answer by [links],
/// without those that are in [messages].
String missingOriginals(List<Message> messages, Map<int, int> links) {
  if (links.isEmpty) return '';
  final here = {for (final m in messages) m.id};
  return [
    for (final m in messages)
      if (links[m.id] case final to? when m.outgoing && !here.contains(to)) to,
  ].join(',');
}
