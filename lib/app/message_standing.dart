/// How a message stands with what the person hides, blocks and mutes. Both
/// alerts and reading aloud go by this.
library;

import '../data/data.dart';
import '../radio/protocol/open_check_in.dart';
import 'blocking.dart';
import 'calls_for_help.dart';
import 'message_filters.dart';

typedef MessageStanding = ({
  /// It names the person.
  bool mentioned,

  /// It names them or calls for help.
  bool urgent,

  /// Another app's check-in says its sender needs help.
  bool help,

  /// Only that check-in could take it past what its chat is set to.
  bool quiet,
});

/// How [message] stands for someone called one of [names]. Null when they
/// don't want to hear about it. Unless it is told [asCall], a check-in from
/// another app gets no further through a quiet channel than a post.
Future<MessageStanding?> standingOf(
  MeshStore store,
  Message message, {
  required Iterable<String> names,
  bool asCall = true,
}) async {
  if (hiddenReason(message) != null) return null;
  if ((await readBlockList(store)).blocks(message)) return null;
  final mentioned = names.any((name) => mentions(message.body, name));
  final sos = raisesSosAlarm(message.body);
  // Someone asking for help through another app is told even in a muted
  // channel.
  final help = asCall && openCheckInNeedsHelp(message.body);
  final urgent = mentioned || sos || help;
  final wanted = await store.alertsFor(message.radioKey, message.thread);
  if (wanted == ChatAlerts.none && !help) return null;
  if (wanted == ChatAlerts.mentions && !urgent) return null;
  return (
    mentioned: mentioned,
    urgent: urgent,
    help: help,
    quiet:
        wanted == ChatAlerts.none ||
        (wanted == ChatAlerts.mentions && !mentioned && !sos),
  );
}
