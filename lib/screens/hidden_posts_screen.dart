import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/message_filters.dart';
import '../app/sentinel.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/core_nav_bar.dart';
import 'background_layer.dart';
import 'chats_tab.dart';

/// Why a post is hidden, in words.
String hiddenReasonText(AppLocalizations l10n, HiddenReason reason) =>
    switch (reason.kind) {
      HiddenKind.repeat => l10n.filterWhyRepeat,
      HiddenKind.rule => l10n.filterWhyRule(reason.words ?? ''),
      HiddenKind.marked => l10n.filterWhyMarked,
      HiddenKind.alike => l10n.filterWhyAlike,
    };

/// Hidden posts, newest first, and whether there may be older ones.
typedef HiddenPosts = ({List<Message> posts, bool mayBeMore});

/// What the filters hid, in [thread] or in every chat. Null until it's read.
/// Leaves out posts that would stay hidden anyway, because their sender is
/// flagged.
HiddenPosts? watchHiddenPosts(
  WidgetRef ref,
  String radioKey, {
  String? thread,
}) {
  final sentinel = ref.watch(sentinelProvider);
  final posts = ref
      .watch(
        thread == null
            ? hiddenPostsProvider(radioKey)
            : hiddenInChatProvider((radioKey: radioKey, thread: thread)),
      )
      .value;
  if (posts == null) return null;
  return (
    posts: [
      for (final m in posts)
        if (!sentinel.hides(m)) m,
    ],
    mayBeMore: posts.length == hiddenPostsListed,
  );
}

/// Says what was [done], with a way to take it back for a few seconds.
void offerUndo(BuildContext context, String done, VoidCallback undo) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(done),
          duration: const Duration(seconds: 6),
          // Or it would still cover the message box in the next chat opened.
          // With a screen reader it takes longer to get to.
          persist: MediaQuery.accessibleNavigationOf(context),
          action: SnackBarAction(label: context.l10n.undo, onPressed: undo),
        ),
      );

/// The posts the filters hid, why, and a way to show them again.
class HiddenPostsScreen extends ConsumerWidget {
  const HiddenPostsScreen({super.key, required this.radioKey, this.thread});

  final String radioKey;

  /// The only chat to list posts from. Null for every chat.
  final String? thread;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final hidden = watchHiddenPosts(ref, radioKey, thread: thread);
    final names = {
      for (final c in ref.watch(channelsProvider(radioKey)).value ?? const [])
        if (c.name.isNotEmpty) Threads.channel(c.slot): c.name,
    };
    // A channel that has left the radio keeps its posts but not its name.
    String chatName(Message m) =>
        names[m.thread] ?? l10n.channelSlot(int.parse(m.thread.substring(2)));

    return BackgroundLayer(
      scene: BackdropScene.more,
      themeOnly: true,
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.filterHidden)),
        body: switch (hidden) {
          null => const SizedBox.shrink(),
          (posts: [], mayBeMore: false) => CentredNote(l10n.filterHiddenNone),
          (:final posts, :final mayBeMore) => Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView.builder(
                padding: EdgeInsets.only(
                  top: Gap.sm,
                  bottom: roomUnderList(context),
                ),
                itemCount: posts.length + (mayBeMore ? 1 : 0),
                itemBuilder: (context, i) => i == posts.length
                    ? Padding(
                        padding: const EdgeInsets.all(Gap.lg),
                        child: Text(
                          l10n.filterHiddenLast(hiddenPostsListed),
                          textAlign: TextAlign.center,
                        ),
                      )
                    : _HiddenPost(
                        key: ValueKey('hidden-${posts[i].id}'),
                        post: posts[i],
                        chat: chatName(posts[i]),
                      ),
              ),
            ),
          ),
        },
      ),
    );
  }
}

class _HiddenPost extends ConsumerWidget {
  const _HiddenPost({super.key, required this.post, required this.chat});

  final Message post;
  final String chat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final reason = hiddenReason(post)!;
    final asSpam =
        reason.kind == HiddenKind.marked || reason.kind == HiddenKind.alike;
    final quiet = TextStyle(color: p.muted, fontSize: 13);
    return GlassCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Gap.lg,
          vertical: Gap.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Gap.xs,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: Gap.sm,
              children: [
                Text(chat, style: quiet),
                Text(
                  chatStamp(context, post.sentAt),
                  style: CorePalette.mono(size: 11.5, color: p.muted),
                ),
              ],
            ),
            Text(
              post.senderName ?? l10n.someone,
              style: TextStyle(color: p.ink, fontWeight: FontWeight.w600),
            ),
            Text(post.body, style: TextStyle(color: p.ink)),
            Text(hiddenReasonText(l10n, reason), style: quiet),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: OutlinedButton(
                onPressed: () {
                  final filters = ref.read(messageFiltersProvider);
                  unawaited(filters.show(post));
                  offerUndo(
                    context,
                    asSpam ? l10n.filterShownAlike : l10n.filterShown,
                    () => unawaited(filters.hideAgain(post)),
                  );
                },
                child: Text(asSpam ? l10n.filterNotSpam : l10n.filterShow),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
