/// The one place that says whether a text is a call for help, for the
/// choices that must never hide, delay, change or quieten one.
library;

import '../radio/protocol/open_check_in.dart';
import 'bots.dart';
import 'spam_filter.dart';

/// Whether [body] calls for help: an SOS however it's written, word that
/// someone missed their check-in, or a check-in from another app that says
/// its sender needs help.
bool callsForHelp(String body) =>
    mentionsSos(body) || openCheckInNeedsHelp(body);

/// Whether [body] belongs to anyone's safety: a call for help, a check-in,
/// or a question whether someone is OK. Such a text goes out exactly as it
/// was written, because other phones read it by its words.
bool isSafetyText(String body) => neverHidden(body) || isSafetyTraffic(body);
