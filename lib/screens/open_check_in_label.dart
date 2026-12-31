import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../radio/protocol/open_check_in.dart';

/// The word for [status] in the app's language.
String openCheckInStatusWord(AppLocalizations l10n, OpenCheckInStatus status) =>
    switch (status) {
      OpenCheckInStatus.safe => l10n.openCheckInSafe,
      OpenCheckInStatus.needsHelp => l10n.openCheckInNeedsHelp,
      OpenCheckInStatus.onTheWay => l10n.openCheckInOnTheWay,
      OpenCheckInStatus.atMeetingPoint => l10n.openCheckInAtMeetingPoint,
    };

/// The picture that goes with [status]. Always shown with its word.
IconData openCheckInStatusIcon(OpenCheckInStatus status) => switch (status) {
  OpenCheckInStatus.safe => Icons.check_circle_outline,
  OpenCheckInStatus.needsHelp => Icons.sos,
  OpenCheckInStatus.onTheWay => Icons.directions_walk,
  OpenCheckInStatus.atMeetingPoint => Icons.flag_outlined,
};

/// Under a check-in that came from another app: what it says as a picture
/// and a word, and that nobody checked who sent it. Takes no room under
/// any other message.
class OpenCheckInLabel extends StatelessWidget {
  const OpenCheckInLabel(this.body, {super.key});

  /// The message's text.
  final String body;

  @override
  Widget build(BuildContext context) {
    if (openCheckInTextId(body) == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    final status = openCheckInTextStatus(body);
    final small = Theme.of(context).textTheme.labelSmall;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (status != null)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(
                  child: Icon(openCheckInStatusIcon(status), size: 18),
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    openCheckInStatusWord(l10n, status),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
              ],
            ),
          Text(l10n.openCheckInUnverified, style: small),
        ],
      ),
    );
  }
}
