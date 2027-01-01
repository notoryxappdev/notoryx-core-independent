import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/gifs.dart';
import '../app/message_filters.dart';
import '../app/sentinel.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/notice.dart';
import 'background_layer.dart';
import 'chats_tab.dart';
import 'more_filter_tiles.dart';
import '../widgets/empty_note.dart';

/// Why a post is hidden, in words.
String hiddenReasonText(AppLocalizations l10n, HiddenReason reason) =>
    switch (reason.kind) {
      HiddenKind.repeat => l10n.filterWhyRepeat,
      HiddenKind.rule => l10n.filterWhyRule(reason.words ?? ''),
      HiddenKind.marked => l10n.filterWhyMarked,
      HiddenKind.alike => l10n.filterWhyAlike,
      HiddenKind.crowd => l10n.clangWhyCrowd,
      HiddenKind.run => l10n.clangWhyRun,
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
        body: _UnderSwitch(
          radioKey: radioKey,
          thread: thread,
          child: switch (hidden) {
            null => const SizedBox.shrink(),
            (posts: [], mayBeMore: false) => EmptyNote(
              icon: Icons.visibility_outlined,
              title: l10n.filterHiddenNone,
            ),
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
      ),
    );
  }
}

/// The posts of one channel, under the switch for filtering it.
class _UnderSwitch extends StatelessWidget {
  const _UnderSwitch({
    required this.radioKey,
    required this.thread,
    required this.child,
  });

  final String radioKey;
  final String? thread;
  final Widget child;

  @override
  Widget build(BuildContext context) => switch (thread) {
    null => child,
    final thread => Column(
      children: [
        ChannelFilterTile(radioKey: radioKey, thread: thread),
        Expanded(child: child),
      ],
    ),
  };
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
            Text(previewText(post.body), style: TextStyle(color: p.ink)),
            Text(hiddenReasonText(l10n, reason), style: quiet),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: OutlinedButton(
                onPressed: () {
                  final filters = ref.read(messageFiltersProvider);
                  unawaited(filters.show(post));
                  showNotice(
                    context,
                    asSpam ? l10n.filterShownAlike : l10n.filterShown,
                    undo: () => unawaited(filters.hideAgain(post)),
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
