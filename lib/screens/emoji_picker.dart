import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/emoji_choices.dart';
import '../l10n/l10n.dart';

/// Lets the person pick an emoji to react with. Null when they don't.
Future<String?> pickEmoji(BuildContext context) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => FractionallySizedBox(
    heightFactor: MediaQuery.sizeOf(context).height < 600 ? 0.85 : 0.55,
    child: const _EmojiSheet(),
  ),
);

class _EmojiSheet extends ConsumerWidget {
  const _EmojiSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final used = ref.watch(usedEmojiProvider).value ?? const [];
    return SafeArea(
      top: false,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(
              child: Text(
                l10n.cviewEmojiNote,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
          if (used.isNotEmpty) ...[
            _Heading(l10n.cviewEmojiRecent),
            _Grid(used),
          ],
          for (final MapEntry(key: group, value: emoji)
              in emojiChoices.entries) ...[
            _Heading(switch (group) {
              EmojiGroup.faces => l10n.cviewEmojiFaces,
              EmojiGroup.gestures => l10n.cviewEmojiGestures,
              EmojiGroup.hearts => l10n.cviewEmojiHearts,
              EmojiGroup.objects => l10n.cviewEmojiObjects,
            }),
            _Grid(emoji),
          ],
          const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    sliver: SliverToBoxAdapter(
      child: Semantics(
        header: true,
        child: Text(text, style: Theme.of(context).textTheme.titleSmall),
      ),
    ),
  );
}

class _Grid extends StatelessWidget {
  const _Grid(this.emoji);

  final List<String> emoji;

  @override
  Widget build(BuildContext context) {
    // Larger text needs larger places, down to a finger's width.
    final size = MediaQuery.textScalerOf(context).scale(26);
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      sliver: SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: size + 34,
          mainAxisExtent: size * 1.4 + 14,
        ),
        itemCount: emoji.length,
        itemBuilder: (context, i) => IconButton(
          tooltip: context.l10n.react(emoji[i]),
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.pop(context, emoji[i]),
          icon: Text(emoji[i], style: const TextStyle(fontSize: 26)),
        ),
      ),
    );
  }
}
