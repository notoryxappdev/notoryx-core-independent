import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/gifs.dart';
import '../app/inbox.dart';
import '../app/internet_posts.dart';
import '../app/missed_posts.dart' show noteChannelCleared;
import '../app/safety.dart' show safetyClockProvider;
import '../app/notifications.dart';
import '../app/quick_messages.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import '../widgets/core_nav_bar.dart';
import 'background_layer.dart';
import 'channel_mismatch_banner.dart';
import 'chat_alerts.dart';
import 'conversation_screen.dart';
import 'manage_actions.dart';
import 'message_status_icon.dart';
import 'node_avatar.dart';
import 'scheduled_screen.dart';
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

/// Every chat on the radio, channels and people together: pinned ones
/// first, then the newest.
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

  @override
  void dispose() {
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

  List<InboxEntry> _entries() {
    if (ref.watch(coverModeProvider)) return const [];
    final key = widget.radioKey;
    final latest = ref.watch(conversationsProvider(key)).value ?? const [];
    final contacts = ref.watch(contactsProvider(key)).value ?? const [];
    final unread = ref.watch(unreadCountsProvider(key)).value ?? const {};
    final alerts = ref.watch(chatAlertsProvider(key)).value ?? const {};
    final drafts = ref.watch(draftsProvider(key)).value ?? const {};
    final pinned = ref.watch(pinnedThreadsProvider(key)).value ?? const {};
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
          pinned: pinned.contains(thread),
          draft: drafts[thread],
        );
    String nameOf(String thread) {
      final person = thread.substring(2);
      return names[person] ??
          context.l10n.unknownThread(person.substring(0, 6));
    }

    return [
      for (final ch in ref.watch(channelsProvider(key)).value ?? const [])
        entry(Threads.channel(ch.slot), ch.name, ch),
      for (final m in latest)
        if (m.kind == MessageKind.direct) entry(m.thread, nameOf(m.thread)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final everything = _entries();
    final mismatches =
        ref.watch(channelMismatchesProvider(widget.radioKey)).value ?? const [];
    if (everything.isEmpty && mismatches.isEmpty) {
      return CentredNote(l10n.noChatsYet);
    }
    final shown = arrangeInbox(everything, filter: _filter);
    final oldestUnread = shown.lastWhere(
      (e) => e.unread > 0,
      orElse: () => const InboxEntry(thread: '', title: ''),
    );
    if (oldestUnread.thread.isNotEmpty) _goToOldestUnread();
    return Column(
      children: [
        _FilterBar(
          selected: _filter,
          unread: everything.where((e) => e.wantsReading).length,
          onSelected: (f) => setState(() => _filter = f),
        ),
        Expanded(
          child: ListView(
            controller: _scroll,
            padding: EdgeInsets.only(
              top: Gap.xs,
              bottom: roomUnderList(context, button: true),
            ),
            children: [
              ChannelMismatchBanner(radioKey: widget.radioKey),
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
              for (final e in shown)
                KeyedSubtree(
                  key: e.thread == oldestUnread.thread
                      ? _oldestUnreadKey
                      : null,
                  child: _swipe(e, _row(e)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(InboxEntry e) => GlassCard(
    child: _ChatRow(
      key: ValueKey('chat-${e.thread}'),
      entry: e,
      onTap: () => openThread(
        context,
        thread: e.thread,
        title: e.title,
        isChannel: e.isChannel,
      ),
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
    openThread(
      context,
      thread: thread,
      title: chat.title,
      isChannel: chat.isChannel,
    );
  }

  Future<void> _togglePin(InboxEntry e) =>
      setPinned(ref.read(storeProvider), widget.radioKey, e.thread, !e.pinned);

  Future<void> _markRead(InboxEntry e) => readChat(
    ref.read(storeProvider),
    ref.read(messageNotifierProvider),
    widget.radioKey,
    e.thread,
  );

  /// Deletes everything in a chat from this phone, once the person agrees.
  Future<void> _clear(InboxEntry e) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.clearChatTitle),
        content: Text(context.l10n.clearChatBody),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.clearChat),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final store = ref.read(storeProvider);
    if (ref.read(connectionProvider) case Connected(:final sync)) {
      for (final id in await store.messagesIn(
        widget.radioKey,
        e.thread,
        sync.retrying,
      )) {
        await sync.stopTrying(id);
      }
    }
    // Their notifications go too, which needs the messages to still be there.
    await _markRead(e);
    final clearedAt = ref.read(safetyClockProvider)();
    await store.clearThread(widget.radioKey, e.thread);
    if (e.channel case final channel?) {
      final mark = channelMark(channel.secret);
      await noteChannelCleared(store, widget.radioKey, mark, clearedAt);
      await forgetInternetPosts(
        store,
        widget.radioKey,
        which: (p) => p.channel == mark,
      );
    }
  }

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
      case 'read':
        await _markRead(e);
      case 'unread':
        await store.markUnread(widget.radioKey, e.thread);
      case 'alerts':
        await pickChatAlerts(
          context,
          store,
          radioKey: widget.radioKey,
          thread: e.thread,
        );
      case 'clear':
        await _clear(e);
      case 'channel':
        await showChannelActions(context, ref, channel: e.channel!);
    }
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
    required this.onTap,
    required this.onLongPress,
  });

  final InboxEntry entry;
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
            style: CorePalette.mono(size: 11.5, color: p.muted),
          );
    // Beside the name there would be no room left for it.
    final largeText = MediaQuery.textScalerOf(context).scale(10) > 14;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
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
                                child: MessageStatusIcon(message.status),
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
    );
  }
}

/// When a chat last had a message: the time today, else the date.
/// [sentAt] is in seconds.
String chatStamp(BuildContext context, int sentAt, {DateTime? now}) {
  final at = DateTime.fromMillisecondsSinceEpoch(sentAt * 1000);
  final today = now ?? DateTime.now();
  return DateUtils.isSameDay(at, today)
      ? TimeOfDay.fromDateTime(at).format(context)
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
        child: Icon(
          channel.slot == 0 ? Icons.public : Icons.tag,
          size: 24,
          color: colour,
        ),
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
