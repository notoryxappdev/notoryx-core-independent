import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/share_button.dart';
import '../app/bookmarks.dart';
import '../app/connection.dart';
import '../app/place_post.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/notice.dart';
import 'background_layer.dart';
import 'chats_tab.dart';
import '../widgets/light_tap.dart';
import '../widgets/empty_note.dart';

/// The messages saved with one radio, the newest first, to read again, copy
/// or open in their chat.
class BookmarksScreen extends ConsumerStatefulWidget {
  const BookmarksScreen({super.key, required this.radioKey});

  final String radioKey;

  @override
  ConsumerState<BookmarksScreen> createState() => _BookmarksScreenState();
}

class _BookmarksScreenState extends ConsumerState<BookmarksScreen> {
  /// With this many or fewer, looking is quicker than searching.
  static const _few = 5;

  final _search = TextEditingController();
  BookmarkKind _kind = BookmarkKind.all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _copy(String text, {required String done}) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showNotice(context, done);
  }

  Future<void> _remove(Bookmark b) async {
    final store = ref.read(storeProvider);
    await store.removeBookmark(b.id);
    if (!mounted) return;
    showNotice(
      context,
      context.l10n.bookmarksRemoved,
      undo: () => unawaited(store.restoreBookmark(b)),
    );
  }

  Future<void> _open(Bookmark b) async {
    final chat = await chatOfBookmark(ref.read(storeProvider), b);
    if (!mounted) return;
    if (chat == null) {
      showNotice(context, context.l10n.bookmarksChatGone(b.title));
      return;
    }
    openThread(
      context,
      thread: chat.thread,
      title: chat.title,
      isChannel: chat.isChannel,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final all = ref.watch(bookmarksProvider(widget.radioKey)).value;
    final query = _search.text.trim();
    // Only worth choosing when there are both.
    final both =
        (all ?? const []).any(BookmarkKind.direct.has) &&
        (all ?? const []).any(BookmarkKind.channel.has);
    final kind = both ? _kind : BookmarkKind.all;
    final found = findBookmarks(all ?? const [], query, l10n);
    final shown = [...found.where(kind.has)];
    return BackgroundLayer(
      scene: BackdropScene.chats,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.bookmarksTitle),
          actions: [
            if (shown.isNotEmpty)
              IconButton(
                tooltip: l10n.bookmarksCopyAll,
                icon: const Icon(Icons.copy_all_outlined),
                onPressed: () => _copy(
                  bookmarksAsText(shown, l10n),
                  done: l10n.bookmarksCopied(shown.length),
                ),
              ),
            if (shown.isNotEmpty)
              ShareIconButton(
                key: const ValueKey('bookmarks-share'),
                onShare: (_) =>
                    shareText(context, ref, bookmarksAsText(shown, l10n)),
              ),
          ],
        ),
        body: switch (all) {
          null => null,
          [] when query.isEmpty => EmptyNote(
            icon: Icons.bookmark_border_rounded,
            title: l10n.bookmarksEmpty,
          ),
          _ => ListView(
            padding: EdgeInsets.only(bottom: roomUnderList(context)),
            children: [
              if (all.length > _few || query.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: TextField(
                    key: const ValueKey('bookmarks-search'),
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: l10n.bookmarksSearch,
                      isDense: true,
                    ),
                  ),
                ),
              if (both)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final k in BookmarkKind.values)
                        ChoiceChip(
                          key: ValueKey('bookmarks-${k.name}'),
                          label: Text(switch (k) {
                            BookmarkKind.all => l10n.filterAll,
                            BookmarkKind.direct => l10n.filterDirect,
                            BookmarkKind.channel => l10n.filterChannels,
                          }),
                          selected: kind == k,
                          onSelected: ticked((_) => setState(() => _kind = k)),
                        ),
                    ],
                  ),
                ),
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(Gap.xl),
                  child: Text(
                    query.isEmpty
                        ? l10n.gautBookmarksNone
                        : l10n.nothingFoundFor(query),
                    textAlign: TextAlign.center,
                  ),
                ),
              for (final b in shown)
                _BookmarkCard(
                  key: ValueKey('bookmark-${b.id}'),
                  bookmark: b,
                  onOpen: () => _open(b),
                  onCopy: () => _copy(b.body, done: l10n.sarneg_copied),
                  onRemove: () => _remove(b),
                ),
            ],
          ),
        },
      ),
    );
  }
}

/// One saved message: where it's from, what it says and when it was sent.
class _BookmarkCard extends StatelessWidget {
  const _BookmarkCard({
    super.key,
    required this.bookmark,
    required this.onOpen,
    required this.onCopy,
    required this.onRemove,
  });

  final Bookmark bookmark;
  final VoidCallback onOpen;
  final VoidCallback onCopy;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final l10n = context.l10n;
    final sent = DateTime.fromMillisecondsSinceEpoch(bookmark.sentAt * 1000);
    final quiet = TextStyle(color: p.muted, fontSize: 13);
    return GlassCard(
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            Gap.lg,
            Gap.md,
            Gap.sm,
            Gap.xs,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  Icon(
                    bookmark.thread.startsWith('c:')
                        ? Icons.tag
                        : Icons.person_outline,
                    size: 16,
                    color: p.muted,
                  ),
                  Expanded(
                    child: Text(bookmarkSource(bookmark, l10n), style: quiet),
                  ),
                ],
              ),
              const SizedBox(height: Gap.xs),
              Text(
                placeWords(bookmark.body) ?? bookmark.body,
                style: TextStyle(color: p.ink, fontSize: 15),
              ),
              SizedBox(
                width: double.infinity,
                child: OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      l10n.sent(
                        MaterialLocalizations.of(context).formatShortDate(sent),
                        TimeOfDay.fromDateTime(sent).format(context),
                      ),
                      style: quiet,
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: l10n.sarneg_copy,
                          icon: const Icon(Icons.copy_outlined, size: 20),
                          onPressed: onCopy,
                        ),
                        IconButton(
                          tooltip: l10n.remove,
                          icon: const Icon(Icons.delete_outline, size: 20),
                          onPressed: onRemove,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
