import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/internet_posts.dart';
import '../app/missed_posts.dart' show notePostDeleted;
import '../app/place_post.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../l10n/l10n.dart';
import 'emergency_label.dart';

/// A post from an MQTT server among a channel's messages. It is plain text
/// only: no links, pictures or places from someone nobody has checked.
class InternetPostBubble extends ConsumerWidget {
  const InternetPostBubble({
    required this.post,
    required this.radioKey,
    super.key,
  });

  final InternetPost post;
  final String radioKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall;
    final at = DateTime.fromMillisecondsSinceEpoch(post.gotAt * 1000);
    final local = MaterialLocalizations.of(context);
    // It can be from days ago, and it can be a call for help.
    final time = [
      if (!DateUtils.isSameDay(at, ref.read(safetyClockProvider)()))
        local.formatShortMonthDay(at),
      local.formatTimeOfDay(TimeOfDay.fromDateTime(at)),
    ].join(' ');
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        margin: const EdgeInsetsDirectional.only(top: 4, bottom: 4, end: 48),
        padding: const EdgeInsetsDirectional.only(start: 12, bottom: 8),
        decoration: BoxDecoration(
          border: Border.all(color: theme.colorScheme.outline),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.cloud_outlined,
                            size: 16,
                            color: quiet?.color,
                          ),
                          const SizedBox(width: 6),
                          Expanded(child: Text(l10n.mqMark, style: quiet)),
                        ],
                      ),
                      Text(post.sender, style: theme.textTheme.labelLarge),
                      Text(placeWords(post.body) ?? post.body),
                      EmergencyLabel(post.body),
                      Text(time, style: quiet),
                    ],
                  ),
                ),
              ),
            ),
            // New posts can come while the menu is open, and this place in
            // the list is then another post's. The choices stay with the one
            // the menu was opened for.
            PopupMenuButton<void>(
              tooltip: l10n.mqPostMenu,
              itemBuilder: (_) {
                final store = ref.read(storeProvider);
                return [
                  PopupMenuItem(
                    onTap: () =>
                        Clipboard.setData(ClipboardData(text: post.body)),
                    child: Text(l10n.copyText),
                  ),
                  PopupMenuItem(
                    onTap: () async {
                      await notePostDeleted(
                        store,
                        radioKey,
                        channel: post.channel,
                        sentAt: post.sentAt,
                        body: post.body,
                      );
                      await forgetInternetPosts(
                        store,
                        radioKey,
                        which: post.same,
                      );
                    },
                    child: Text(l10n.delete),
                  ),
                ];
              },
            ),
          ],
        ),
      ),
    );
  }
}
