/// Which messages in a chat belong together: one after the other from the
/// same person, a short while apart. They show the name once.
library;

import '../data/data.dart';

/// The longest pause within a run.
const runPause = Duration(minutes: 10);

/// Whether [next], right below [before] in a chat, goes on from it.
bool sameRun(Message before, Message next) {
  if (before.outgoing != next.outgoing) return false;
  if ((next.sentAt - before.sentAt).abs() > runPause.inSeconds) return false;
  if (next.outgoing) return true;
  return before.senderName == next.senderName &&
      before.authorPrefix == next.authorPrefix &&
      // Anyone can post under a name, so a signed post and one that isn't
      // never look like one.
      before.signer == next.signer &&
      before.signatureValid == next.signatureValid;
}
