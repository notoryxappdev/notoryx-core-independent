import 'package:flutter/material.dart';

import '../app/reactions.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';

/// What holding a message offers, in the order it's listed.
enum MessageAction {
  reply,
  sendNow,
  sendAgain,
  stopTrying,
  copy,
  bookmark,
  removeBookmark,
  forward,
  translate,
  readAloud,
  markUnread,
  details,
  path,
  whoHeard,
  hideAsSpam,
  report,
  block,
  delete,
}

/// Lists what can be done with [message], which [sender] wrote, and returns
/// the choice. Reactions are offered too when there's an [onReact], and
/// [onMoreReactions] leads to the rest of them.
Future<MessageAction?> showMessageActions(
  BuildContext context, {
  required Message message,
  required String sender,
  required Set<MessageAction> offered,
  void Function(String emoji)? onReact,
  VoidCallback? onMoreReactions,
}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    // Scrolls, because it can hold more rows than fit on a small phone.
    child: ListView(
      shrinkWrap: true,
      children: [
        if (onReact != null) _Reactions(onReact, onMore: onMoreReactions),
        for (final action in MessageAction.values)
          if (offered.contains(action))
            _ActionTile(action: action, message: message, sender: sender),
      ],
    ),
  ),
);

class _Reactions extends StatelessWidget {
  const _Reactions(this.onReact, {this.onMore});

  final void Function(String emoji) onReact;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
    child: Wrap(
      alignment: WrapAlignment.center,
      spacing: 4,
      children: [
        for (final emoji in quickReactions)
          IconButton(
            tooltip: context.l10n.react(emoji),
            onPressed: () {
              Navigator.pop(context);
              onReact(emoji);
            },
            icon: Text(emoji, style: const TextStyle(fontSize: 26)),
          ),
        if (onMore case final more?)
          IconButton(
            key: const ValueKey('more-emoji'),
            tooltip: context.l10n.cviewMoreEmoji,
            onPressed: () {
              Navigator.pop(context);
              more();
            },
            icon: const Icon(Icons.add_reaction_outlined, size: 26),
          ),
      ],
    ),
  );
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.action,
    required this.message,
    required this.sender,
  });

  final MessageAction action;
  final Message message;
  final String sender;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (icon, label) = switch (action) {
      MessageAction.reply => (Icons.reply, l10n.reply),
      MessageAction.sendNow => (Icons.send, l10n.sendNow),
      MessageAction.sendAgain => (Icons.refresh, l10n.sendAgain),
      MessageAction.stopTrying => (Icons.stop_circle_outlined, l10n.stopTrying),
      MessageAction.copy => (Icons.copy, l10n.copyText),
      MessageAction.bookmark => (
        Icons.bookmark_add_outlined,
        l10n.bookmarkMessage,
      ),
      MessageAction.removeBookmark => (
        Icons.bookmark_remove_outlined,
        l10n.removeBookmark,
      ),
      MessageAction.forward => (Icons.forward, l10n.forward),
      MessageAction.translate => (Icons.translate, l10n.translate),
      MessageAction.readAloud => (Icons.volume_up_outlined, l10n.readAloud),
      MessageAction.markUnread => (
        Icons.mark_chat_unread_outlined,
        l10n.markUnreadFromHere,
      ),
      MessageAction.details => (Icons.info_outline, l10n.deliveryDetails),
      MessageAction.path => (Icons.route, l10n.animShow),
      MessageAction.whoHeard => (Icons.travel_explore, l10n.cmsgAskTitle),
      MessageAction.hideAsSpam => (
        Icons.visibility_off_outlined,
        l10n.hideAsSpam,
      ),
      MessageAction.report => (Icons.flag_outlined, l10n.sntReport),
      MessageAction.block => (Icons.block, l10n.block(sender)),
      MessageAction.delete => (Icons.delete_outline, l10n.delete),
    };
    final hint = switch (action) {
      MessageAction.hideAsSpam => l10n.hideAsSpamHint,
      MessageAction.block when message.kind == MessageKind.channel =>
        l10n.blockChannelNameHint,
      MessageAction.block => l10n.blockDirectHint,
      _ => null,
    };
    final colour = action == MessageAction.delete
        ? CorePalette.of(context).alert
        : null;
    return ListTile(
      key: ValueKey('message-${action.name}'),
      leading: Icon(icon),
      iconColor: colour,
      textColor: colour,
      title: Text(label),
      subtitle: hint == null ? null : Text(hint),
      onTap: () => Navigator.pop(context, action),
    );
  }
}
