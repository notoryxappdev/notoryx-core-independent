import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/chat_order.dart';
import '../app/cover_mode.dart';
import '../app/gifs.dart';
import '../app/inbox.dart';
import '../app/node_look.dart' show emojiInName;
import '../app/notifications.dart';
import '../app/quick_messages.dart';
import '../app/side_chat.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import '../widgets/back_closes.dart';
import '../widgets/choice_tile.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/notice.dart';
import '../widgets/read_again.dart';
import 'background_layer.dart';
import 'channel_mismatch_banner.dart';
import 'chat_alerts.dart';
import 'clear_chat.dart';
import 'conversation_screen.dart';
import 'manage_actions.dart';
import 'message_status_icon.dart';
import 'node_avatar.dart';
import 'scheduled_screen.dart';
import 'search_screen.dart';
import 'unread_slots_note.dart';
import 'unsent_strip.dart';

/// Opens the chat [thread].
void openThread(
  BuildContext context, {
  required String thread,
  required String title,
  bool isChannel = false,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        ConversationScreen(thread: thread, title: title, isChannel: isChannel),
  ),
);

/// The chats of the radio [key], in no order. None while the cover is up.
List<InboxEntry> watchInbox(WidgetRef ref, AppLocalizations l10n, String key) {
  if (ref.watch(coverModeProvider)) return const [];
  final latest = ref.watch(conversationsProvider(key)).value ?? const [];
  final contacts = ref.watch(contactsProvider(key)).value ?? const [];
  final unread = ref.watch(unreadCountsProvider(key)).value ?? const {};
  final alerts = ref.watch(chatAlertsProvider(key)).value ?? const {};
  final drafts = ref.watch(draftsProvider(key)).value ?? const {};
  final pinned = ref.watch(pinnedChatsProvider(key)).value ?? const {};
  final names = {for (final c in contacts) c.publicKey: c.name};
  final newest = {for (final m in latest) m.thread: m};
  InboxEntry entry(String thread, String title, [Channel? channel]) =>
      InboxEntry(
        thread: thread,
        title: title,
        channel: channel,
        latest: newest[thread],
        unread: unread[thread] ?? 0,
        alerts: alerts[thread] ?? ChatAlerts.all,
        pinned: pinned.contains(chatId(thread, channel)),
        draft: drafts[thread],
      );
  String nameOf(String thread) {
    final person = thread.substring(2);
    return names[person] ?? l10n.unknownThread(person.substring(0, 6));
  }

  return [
    for (final ch in ref.watch(channelsProvider(key)).value ?? const [])
      entry(Threads.channel(ch.slot), ch.name, ch),
    for (final m in latest)
      if (m.kind == MessageKind.direct) entry(m.thread, nameOf(m.thread)),
  ];
}

/// Every chat on the radio, channels and people together: pinned ones
/// first, then in the order the person picked.
class ChatsTab extends ConsumerStatefulWidget {
  const ChatsTab({super.key, required this.radioKey});

  final String radioKey;

  @override
  ConsumerState<ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends ConsumerState<ChatsTab> {
  final _scroll = ScrollController();

  /// On the oldest unread chat, which is scrolled to once per visit.
  final _oldestUnreadKey = GlobalKey();
  bool _wentToUnread = false;
  InboxFilter _filter = InboxFilter.all;

  /// What is looked for, while the search is open in place of the chips.
  TextEditingController? _query;

  /// Whether the cover was up when this was last built.
  bool? _covered;

  /// The chat beside the list, kept as it is while the layout changes.
  final _besideKey = GlobalKey();

  /// Every chat, as last shown.
  List<InboxEntry> _everything = const [];

  /// The own order after a move, until it's stored.
  List<String>? _moved;

  /// What the list shows while a chat is dragged, so that nothing that comes
  /// in moves the rows under the finger.
  List<InboxEntry>? _held;
  Timer? _letGo;

  @override
  void dispose() {
    _letGo?.cancel();
    _query?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _goToOldestUnread() {
    if (_wentToUnread) return;
    _wentToUnread = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _oldestUnreadKey.currentContext;
      if (!mounted || row == null) return;
      Scrollable.ensureVisible(
        row,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        alignment: 0.5,
      );
    });
  }

  /// The chat that is open beside the list, unless another channel has taken
  /// its slot since.
  SideChat? _beside(List<InboxEntry> everything) {
    final chat = ref.watch(sideChatProvider);
    if (chat == null || chat.radioKey != widget.radioKey) return null;
    if (!chat.isChannel) return chat;
    final now = everything.where((e) => e.thread == chat.thread).firstOrNull;
    return now == null || (chat.id != null && chat.id != now.id) ? null : chat;
  }

  void _closeBeside() => ref.read(sideChatProvider.notifier).close();

  /// Shows a chat: beside the list where there is room, else as a page.
  void _open({
    required String thread,
    required String title,
    required bool isChannel,
  }) {
    final entry = _everything.where((e) => e.thread == thread).firstOrNull;
    // A channel that is gone from the radio has no place in the list.
    if (chatsSideBySide(context) && (!isChannel || entry != null)) {
      return ref
          .read(sideChatProvider.notifier)
          .open(
            SideChat(
              radioKey: widget.radioKey,
              thread: thread,
              title: title,
              isChannel: isChannel,
              id: entry?.id,
            ),
          );
    }
    openThread(context, thread: thread, title: title, isChannel: isChannel);
  }

  /// The window got too narrow for both, so the chat becomes a page.
  void _toPage() {
    final chat = ref.read(sideChatProvider);
    if (!mounted || chat == null || chatsSideBySide(context)) return;
    _closeBeside();
    openThread(
      context,
      thread: chat.thread,
      title: chat.title,
      isChannel: chat.isChannel,
    );
  }

  /// Nothing typed or opened on one side of the cover shows on the other.
  void _atCover(bool up) {
    final before = _covered;
    _covered = up;
    if (before == null || before == up) return;
    _held = null;
    _filter = InboxFilter.all;
    if (_query case final query?) _dropSearch(query);
  }

  void _search() => setState(() => _query = TextEditingController());

  void _endSearch() {
    final query = _query;
    if (query == null) return;
    setState(() => _dropSearch(query));
  }

  void _dropSearch(TextEditingController query) {
    _query = null;
    // The box still uses it in this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => query.dispose());
  }

  @override
  Widget build(BuildContext context) {
    _atCover(ref.watch(coverModeProvider));
    final everything = _everything = watchInbox(
      ref,
      context.l10n,
      widget.radioKey,
    );
    final chat = _beside(everything);
    final query = _query;
    final list = query == null
        ? ReadAgain(
            read: (sync) => sync.readAllChannels(),
            child: _list(context, everything, chat?.thread),
          )
        : BackCloses(
            key: const ValueKey('chats-searching'),
            onBack: _endSearch,
            child: _Search(
              radioKey: widget.radioKey,
              query: query,
              onOpen: _open,
              onClose: _endSearch,
            ),
          );
    final beside = chat == null
        ? null
        : BackCloses(
            key: _besideKey,
            onBack: _closeBeside,
            child: ConversationScreen(
              key: ValueKey((chat.radioKey, chat.thread, chat.id)),
              thread: chat.thread,
              title: chat.title,
              isChannel: chat.isChannel,
              onClose: _closeBeside,
            ),
          );
    if (!chatsSideBySide(context)) {
      if (beside == null) return list;
      // What was asked on top of the chat, such as when to send a message,
      // still has to reach it.
      final busy = ref.read(sideChatProvider.notifier).busy;
      if (busy != null) {
        unawaited(
          busy.whenComplete(() {
            if (mounted) setState(() {});
          }),
        );
      }
      if (busy != null || !(ModalRoute.isCurrentOf(context) ?? true)) {
        return beside;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _toPage());
      return list;
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: (MediaQuery.sizeOf(context).width * 0.36).clamp(340.0, 440.0),
          child: list,
        ),
        const VerticalDivider(width: 1),
        Expanded(child: beside ?? CentredNote(context.l10n.uichPickChat)),
      ],
    );
  }

  /// The list of chats, with the one that is [open] beside it marked.
  Widget _list(
    BuildContext context,
    List<InboxEntry> everything,
    String? open,
  ) {
    final l10n = context.l10n;
    final key = widget.radioKey;
    final mismatches =
        ref.watch(channelMismatchesProvider(widget.radioKey)).value ?? const [];
    final unread = ref.watch(unreadSlotsProvider).value ?? const <int>{};
    if (everything.isEmpty && mismatches.isEmpty && unread.isEmpty) {
      return CentredNote(l10n.noChatsYet);
    }
    ref.listen(chatOrderProvider(key), (_, _) => _moved = null);
    final sort = ref.watch(chatSortProvider(key)).value ?? ChatSort.newest;
    final own = ref.watch(chatOrderProvider(key)).value ?? const [];
    final shown =
        _held ??
        arrangeInbox(
          everything,
          filter: _filter,
          sort: sort,
          own: _moved ?? own,
        );
    final oldestUnread = shown
        .where((e) => e.unread > 0)
        .fold<InboxEntry?>(
          null,
          (a, b) =>
              a == null || (b.latest?.sentAt ?? 0) < (a.latest?.sentAt ?? 0)
              ? b
              : a,
        );
    // Hidden rows would make it unclear where a chat was dropped.
    final canDrag = sort == ChatSort.own && _filter == InboxFilter.all;
    if (oldestUnread != null && !canDrag) _goToOldestUnread();
    final notes = [
      ChannelMismatchBanner(radioKey: widget.radioKey),
      const UnreadSlotsNote(),
      const ScheduledStrip(),
      UnsentStrip(radioKey: widget.radioKey, onOpen: _openByThread),
      if (shown.isEmpty)
        Padding(
          padding: const EdgeInsets.all(Gap.xl),
          child: Text(
            _filter == InboxFilter.unread
                ? l10n.nothingUnread
                : l10n.noChatsYet,
            textAlign: TextAlign.center,
          ),
        ),
    ];
    final pins = shown.where((e) => e.pinned).length;
    final padding = EdgeInsets.only(
      top: Gap.xs,
      bottom: roomUnderList(context, button: true),
    );
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _FilterBar(
                selected: _filter,
                unread: everything.where((e) => e.wantsReading).length,
                onSelected: (f) => setState(() => _filter = f),
              ),
            ),
            IconButton(
              key: const ValueKey('chats-search'),
              tooltip: l10n.searchMessages,
              icon: const Icon(Icons.search),
              onPressed: _search,
            ),
            IconButton(
              key: const ValueKey('chats-sort'),
              tooltip: '${l10n.cviewSort}: ${_sortLabel(l10n, sort)}',
              icon: const Icon(Icons.sort),
              onPressed: () => _pickSort(sort, everything),
            ),
          ],
        ),
        Expanded(
          child: canDrag
              ? Listener(
                  onPointerUp: (_) => _dropped(),
                  onPointerCancel: (_) => _dropped(),
                  child: ReorderableListView.builder(
                    scrollController: _scroll,
                    padding: padding,
                    buildDefaultDragHandles: false,
                    dragBoundaryProvider: (list) =>
                        _PinBorder.of(list, _scroll, pins: pins),
                    header: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: notes,
                    ),
                    itemCount: shown.length,
                    onReorderStart: (_) {
                      _letGo?.cancel();
                      setState(() => _held = shown);
                    },
                    onReorderItem: (from, to) => _move(shown, from, to),
                    itemBuilder: (context, i) => _DragRow(
                      key: ValueKey('own-${shown[i].thread}'),
                      index: i,
                      title: shown[i].title,
                      child: _swipe(shown[i], _row(shown[i], open)),
                    ),
                  ),
                )
              : ListView(
                  controller: _scroll,
                  padding: padding,
                  children: [
                    ...notes,
                    for (final e in shown)
                      KeyedSubtree(
                        key: e.thread == oldestUnread?.thread
                            ? _oldestUnreadKey
                            : null,
                        child: _swipe(e, _row(e, open)),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  static String _sortLabel(AppLocalizations l10n, ChatSort sort) =>
      switch (sort) {
        ChatSort.newest => l10n.cviewSortNewest,
        ChatSort.unread => l10n.cviewSortUnread,
        ChatSort.name => l10n.cviewSortName,
        ChatSort.own => l10n.cviewSortOwn,
      };

  Future<void> _pickSort(ChatSort sort, List<InboxEntry> everything) async {
    final l10n = context.l10n;
    final picked = await pickChoice(
      context,
      title: l10n.cviewSort,
      value: sort,
      choices: {for (final s in ChatSort.values) s: _sortLabel(l10n, s)},
    );
    if (picked == null || picked == sort) return;
    await setChatSort(
      ref.read(storeProvider),
      widget.radioKey,
      picked,
      now: [for (final e in arrangeInbox(everything, sort: sort)) e.id],
    );
    if (picked == ChatSort.own && mounted) {
      showNotice(context, l10n.cviewOwnNote);
    }
  }

  /// Lets new messages move the rows again, once a dropped one has settled.
  void _dropped() {
    if (_held == null) return;
    _letGo?.cancel();
    _letGo = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _held = null);
    });
  }

  /// Moves the chat at [from] in [shown] to [to], both as the list is with
  /// it gone. A pinned chat stays among the pinned ones, and the others
  /// below them.
  Future<void> _move(List<InboxEntry> shown, int from, int to) async {
    final order = [for (final e in shown) e.id];
    final pins = shown.where((e) => e.pinned).length;
    final place = shown[from].pinned
        ? math.min(to, pins - 1)
        : math.max(to, pins);
    order.insert(place, order.removeAt(from));
    setState(() {
      _held = null;
      _moved = order;
    });
    await saveChatOrder(ref.read(storeProvider), widget.radioKey, order);
  }

  /// The same with buttons, for the chat [e], [by] one place. Says where it
  /// is then.
  Future<void> _moveBy(InboxEntry e, int by) async {
    final (:at, :among) = _placeOf(e);
    final to = at + by;
    if (at < 0 || to < 0 || to >= among.length) return;
    final all = _ownOrder();
    final from = all.indexWhere((x) => x.thread == e.thread);
    await _move(all, from, from + by);
    if (mounted) {
      showNotice(
        context,
        context.l10n.cviewMoved(e.title, to + 1, among.length),
      );
    }
  }

  /// The whole list in the person's own order.
  List<InboxEntry> _ownOrder() => arrangeInbox(
    _everything,
    sort: ChatSort.own,
    own: _moved ?? ref.read(chatOrderProvider(widget.radioKey)).value ?? [],
  );

  /// Where [e] is among the chats it can change places with.
  ({int at, List<InboxEntry> among}) _placeOf(InboxEntry e) {
    final among = [
      for (final x in _ownOrder())
        if (x.pinned == e.pinned) x,
    ];
    return (at: among.indexWhere((x) => x.thread == e.thread), among: among);
  }

  Widget _row(InboxEntry e, String? open) => GlassCard(
    child: _ChatRow(
      key: ValueKey('chat-${e.thread}'),
      entry: e,
      open: e.thread == open,
      onTap: () =>
          _open(thread: e.thread, title: e.title, isChannel: e.isChannel),
      onLongPress: () => _showActions(e),
    ),
  );

  /// Also reaches a chat the list doesn't show, such as one whose channel
  /// is no longer on the radio.
  Future<void> _openByThread(String thread) async {
    final chat = await chatLinkFor(
      ref.read(storeProvider),
      widget.radioKey,
      thread,
    );
    if (!mounted) return;
    _open(thread: thread, title: chat.title, isChannel: chat.isChannel);
  }

  Future<void> _togglePin(InboxEntry e) =>
      setPinned(ref.read(storeProvider), widget.radioKey, e.id, !e.pinned);

  Future<void> _markRead(InboxEntry e) => readChat(
    ref.read(storeProvider),
    ref.read(messageNotifierProvider),
    widget.radioKey,
    e.thread,
  );

  /// Swipe one way to mark a chat read, the other to pin it. Holding it
  /// offers the same, for anyone who can't swipe.
  Widget _swipe(InboxEntry e, Widget child) {
    final l10n = context.l10n;
    return Dismissible(
      key: ValueKey('swipe-${e.thread}'),
      direction: e.unread > 0
          ? DismissDirection.horizontal
          : DismissDirection.endToStart,
      confirmDismiss: (direction) async {
        unawaited(
          direction == DismissDirection.startToEnd
              ? _markRead(e)
              : _togglePin(e),
        );
        return false;
      },
      background: _SwipeHint(icon: Icons.done_all, label: l10n.markAsRead),
      secondaryBackground: _SwipeHint(
        icon: e.pinned ? Icons.push_pin_outlined : Icons.push_pin,
        label: e.pinned ? l10n.unpinChat : l10n.pinChat,
        atEnd: true,
      ),
      child: child,
    );
  }

  Future<void> _showActions(InboxEntry e) async {
    final l10n = context.l10n;
    final store = ref.read(storeProvider);
    final alerts = await store.alertsFor(widget.radioKey, e.thread);
    final canUnread =
        e.unread == 0 &&
        await store.lastIncomingAt(widget.radioKey, e.thread) != null;
    if (!mounted) return;
    final own =
        ref.read(chatSortProvider(widget.radioKey)).value == ChatSort.own;
    final (:at, :among) = own
        ? _placeOf(e)
        : (at: -1, among: const <InboxEntry>[]);
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) {
        ListTile action(
          String id,
          IconData icon,
          String label, [
          String? note,
        ]) => ListTile(
          key: ValueKey('chat-action-$id'),
          leading: Icon(icon),
          title: Text(label),
          subtitle: note == null ? null : Text(note),
          onTap: () => Navigator.pop(sheet, id),
        );
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              action(
                'pin',
                e.pinned ? Icons.push_pin_outlined : Icons.push_pin,
                e.pinned ? l10n.unpinChat : l10n.pinChat,
              ),
              if (at > 0) action('up', Icons.arrow_upward, l10n.cviewMoveUp),
              if (at >= 0 && at < among.length - 1)
                action('down', Icons.arrow_downward, l10n.cviewMoveDown),
              if (e.unread > 0) action('read', Icons.done_all, l10n.markAsRead),
              if (canUnread)
                action(
                  'unread',
                  Icons.mark_chat_unread_outlined,
                  l10n.markAsUnread,
                ),
              action(
                'alerts',
                chatAlertsIcon(alerts),
                l10n.chatAlertsTitle,
                chatAlertsLabel(l10n, alerts),
              ),
              if (e.isChannel)
                action('channel', Icons.tune, l10n.channelOptions),
              action('clear', Icons.delete_outline, l10n.clearChat),
            ],
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    switch (picked) {
      case 'pin':
        await _togglePin(e);
      case 'up':
        await _moveBy(e, -1);
      case 'down':
        await _moveBy(e, 1);
      case 'read':
        await _markRead(e);
      case 'unread':
        // While it is open it would be read again at once.
        final open = ref.read(sideChatProvider);
        if (open?.radioKey == widget.radioKey && open?.thread == e.thread) {
          _closeBeside();
          await WidgetsBinding.instance.endOfFrame;
        }
        await store.markUnread(widget.radioKey, e.thread);
      case 'alerts':
        await pickChatAlerts(
          context,
          store,
          radioKey: widget.radioKey,
          thread: e.thread,
        );
      case 'clear':
        await clearChat(
          context,
          ref,
          radioKey: widget.radioKey,
          thread: e.thread,
          channel: e.channel,
        );
      case 'channel':
        await showChannelActions(context, ref, channel: e.channel!);
    }
  }
}

/// A chat in the person's own order, with a handle to drag it by. The
/// handle is outside [child], so dragging never starts a swipe.
class _DragRow extends StatelessWidget {
  const _DragRow({
    required this.index,
    required this.title,
    required this.child,
    super.key,
  });

  final int index;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: child),
      ReorderableDragStartListener(
        index: index,
        child: SizedBox.square(
          dimension: 48,
          child: Icon(
            Icons.drag_handle,
            semanticLabel: context.l10n.cviewDrag(title),
          ),
        ),
      ),
    ],
  );
}

/// Keeps a dragged chat on its side of the border between the pinned chats
/// and the others.
class _PinBorder extends DragBoundaryDelegate<Rect> {
  _PinBorder(this._scroll, this._start) : _from = _scroll.offset;

  /// The border below the first [pins] rows of [list], as it is when a drag
  /// starts. Null when no row next to it is built.
  static _PinBorder? of(
    BuildContext list,
    ScrollController scroll, {
    required int pins,
  }) {
    double? border;
    void look(Element at) {
      final widget = at.widget;
      if (widget is! _DragRow) return at.visitChildElements(look);
      if (pins == 0 || widget.index != pins && widget.index != pins - 1) {
        return;
      }
      final box = at.renderObject! as RenderBox;
      border = box
          .localToGlobal(Offset(0, widget.index == pins ? 0 : box.size.height))
          .dy;
    }

    list.visitChildElements(look);
    return border == null ? null : _PinBorder(scroll, border!);
  }

  final ScrollController _scroll;
  final double _start, _from;

  /// Whether the dragged chat is a pinned one, from where it was at first.
  bool? _pinned;

  @override
  bool isWithinBoundary(Rect dragged) =>
      nearestPositionWithinBoundary(dragged) == dragged;

  @override
  Rect nearestPositionWithinBoundary(Rect dragged) {
    // The list can scroll under the finger.
    final border = _start + _from - _scroll.offset;
    final pinned = _pinned ??= dragged.center.dy < border;
    // A bit away from it, so the list doesn't count the row as past it.
    final top = pinned
        ? math.min(dragged.top, border - 0.5 - dragged.height)
        : math.max(dragged.top, border + 0.5);
    return Rect.fromLTWH(dragged.left, top, dragged.width, dragged.height);
  }
}

/// All, Unread, Direct and Channels, as one row of chips.
class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.selected,
    required this.unread,
    required this.onSelected,
  });

  final InboxFilter selected;
  final int unread;
  final ValueChanged<InboxFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    String label(InboxFilter f) => switch (f) {
      InboxFilter.all => l10n.filterAll,
      InboxFilter.unread =>
        unread == 0 ? l10n.filterUnread : '${l10n.filterUnread} $unread',
      InboxFilter.direct => l10n.filterDirect,
      InboxFilter.channels => l10n.filterChannels,
    };
    return ChipBar(
      children: [
        for (final f in InboxFilter.values)
          ChoiceChip(
            key: ValueKey('chats-filter-${f.name}'),
            label: Text(label(f)),
            selected: f == selected,
            showCheckmark: false,
            onSelected: (_) => onSelected(f),
          ),
      ],
    );
  }
}

/// A row of chips that scrolls sideways when it doesn't fit.
class ChipBar extends StatelessWidget {
  const ChipBar({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: Gap.md, vertical: 2),
    child: Row(spacing: Gap.sm, children: children),
  );
}

class _ChatRow extends StatelessWidget {
  const _ChatRow({
    super.key,
    required this.entry,
    required this.open,
    required this.onTap,
    required this.onLongPress,
  });

  final InboxEntry entry;

  /// Whether it is the chat beside the list.
  final bool open;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final l10n = context.l10n;
    final e = entry;
    final bold = e.wantsReading;
    final quieter = e.alerts != ChatAlerts.all;
    final message = e.latest;
    final said = message == null
        ? null
        : [
            if (message.outgoing) l10n.youLabel else ?message.senderName,
            previewText(message.body),
          ].join(': ');
    final stamp = message == null
        ? null
        : Text(
            chatStamp(context, message.sentAt),
            style: CorePalette.mono(
              size: 11.5,
              color: bold ? p.signal : p.muted,
            ),
          );
    // Beside the name there would be no room left for it.
    final largeText = MediaQuery.textScalerOf(context).scale(10) > 14;
    return Semantics(
      selected: open ? true : null,
      child: Ink(
        color: open ? p.accentBox : null,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          onSecondaryTap: onLongPress,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(Gap.sm, 12, 14, 12),
            child: Row(
              children: [
                // A bar down the side marks a chat with something new in it.
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: bold ? p.accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const SizedBox(width: 4, height: 42),
                ),
                const SizedBox(width: 10),
                if (e.channel case final channel?)
                  _ChannelMark(channel: channel)
                else
                  NodeAvatar(
                    publicKey: e.thread.substring(2),
                    name: e.title,
                    type: NodeType.chat,
                    radius: 26,
                  ),
                const SizedBox(width: Gap.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Row(
                        spacing: 6,
                        children: [
                          Flexible(
                            child: Text(
                              e.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.ink,
                                fontSize: 16.5,
                                fontWeight: bold
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                          if (e.pinned)
                            Icon(
                              Icons.push_pin,
                              size: 14,
                              color: p.muted,
                              semanticLabel: l10n.pinnedChat,
                            ),
                        ],
                      ),
                      if (e.draft case final draft?)
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: l10n.draftPrefix,
                                style: TextStyle(
                                  color: p.warn,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              TextSpan(text: draft),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.muted, fontSize: 13.5),
                        )
                      else if (said != null)
                        Text.rich(
                          TextSpan(
                            children: [
                              if (message!.outgoing)
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Padding(
                                    padding: const EdgeInsetsDirectional.only(
                                      end: 4,
                                    ),
                                    child: _HowFar(message),
                                  ),
                                ),
                              TextSpan(text: said),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: bold ? p.inkSoft : p.muted,
                            fontSize: 13.5,
                          ),
                        ),
                      if (largeText) ?stamp,
                    ],
                  ),
                ),
                const SizedBox(width: Gap.sm),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: Gap.xs,
                  children: [
                    if (!largeText) ?stamp,
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 6,
                      children: [
                        if (quieter)
                          Icon(
                            chatAlertsIcon(e.alerts),
                            size: 16,
                            color: p.muted,
                            semanticLabel: chatAlertsLabel(l10n, e.alerts),
                          ),
                        if (e.unread > 0)
                          Badge(
                            label: Text(e.unread > 99 ? '99+' : '${e.unread}'),
                            backgroundColor: quieter ? p.high : null,
                            textColor: quieter ? p.ink : null,
                          ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The search in the list of chats: what to look for on top, and chats and
/// messages that hold it below.
class _Search extends StatelessWidget {
  const _Search({
    required this.radioKey,
    required this.query,
    required this.onOpen,
    required this.onClose,
  });

  final String radioKey;
  final TextEditingController query;
  final OpenFound onOpen;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsetsDirectional.only(start: Gap.lg),
        child: Row(
          children: [
            const ExcludeSemantics(child: Icon(Icons.search)),
            const SizedBox(width: Gap.sm),
            Expanded(child: ChatSearchField(controller: query)),
            IconButton(
              key: const ValueKey('chats-search-close'),
              tooltip: context.l10n.uichCloseSearch,
              icon: const Icon(Icons.close),
              onPressed: onClose,
            ),
          ],
        ),
      ),
      Expanded(
        child: ValueListenableBuilder(
          valueListenable: query,
          builder: (context, value, _) => ChatSearchResults(
            radioKey: radioKey,
            query: value.text,
            onOpen: onOpen,
            bottom: roomUnderList(context, button: true),
          ),
        ),
      ),
    ],
  );
}

/// When a chat last had a message: the time today, yesterday, else the date.
/// [sentAt] is in seconds.
String chatStamp(BuildContext context, int sentAt, {DateTime? now}) {
  final at = DateTime.fromMillisecondsSinceEpoch(sentAt * 1000);
  final today = now ?? DateTime.now();
  if (DateUtils.isSameDay(at, today)) {
    return TimeOfDay.fromDateTime(at).format(context);
  }
  return DateUtils.isSameDay(at, DateUtils.addDaysToDate(today, -1))
      ? context.l10n.uichYesterday
      : MaterialLocalizations.of(context).formatShortMonthDay(at);
}

/// A channel wears a rounded square and a person a circle, so the two
/// differ by shape and not only colour.
class _ChannelMark extends StatelessWidget {
  const _ChannelMark({required this.channel});

  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final colour = CorePalette.of(context).hue(channel.slot);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colour.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(16),
      ),
      child: SizedBox.square(
        dimension: 52,
        child: switch (emojiInName(channel.name)) {
          final emoji? => NameEmoji(emoji, size: 26),
          null => Icon(
            channel.slot == 0 ? Icons.public : Icons.tag,
            size: 24,
            color: colour,
          ),
        },
      ),
    );
  }
}

class _SwipeHint extends StatelessWidget {
  const _SwipeHint({
    required this.icon,
    required this.label,
    this.atEnd = false,
  });

  final IconData icon;
  final String label;
  final bool atEnd;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 28),
    child: Row(
      mainAxisAlignment: atEnd
          ? MainAxisAlignment.end
          : MainAxisAlignment.start,
      spacing: Gap.sm,
      children: [Icon(icon, size: 20), Text(label)],
    ),
  );
}

/// A line in the middle of an empty page.
class CentredNote extends StatelessWidget {
  const CentredNote(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(Gap.xl),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyLarge,
      ),
    ),
  );
}

/// How far the newest message of a chat has got, when you wrote it.
class _HowFar extends ConsumerWidget {
  const _HowFar(this.message);

  final Message message;

  @override
  Widget build(BuildContext context, WidgetRef ref) => MessageStatusIcon(
    message.status,
    queued: ref.watch(
      queuedProvider.select((q) => q.value?.contains(message.id) ?? false),
    ),
  );
}
