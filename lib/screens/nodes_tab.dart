import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/contact_groups.dart';
import '../app/node_choices.dart';
import '../app/contact_room.dart';
import '../app/cover_mode.dart';
import '../app/favourites_view.dart';
import '../app/lookalike.dart';
import '../app/node_import.dart' show unprovenNodeProvider;
import '../app/direct_talks.dart';
import '../app/node_sort.dart';
import '../app/nodes_view.dart';
import '../app/safety.dart';
import '../app/stale_nodes.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import '../widgets/core_nav_bar.dart';
import 'background_layer.dart';
import 'chats_tab.dart';
import 'contact_cleanup_screen.dart';
import 'contact_groups_screen.dart';
import 'contact_actions.dart';
import 'contacts_export_screen.dart';
import 'manage_actions.dart';
import 'node_avatar.dart';
import 'node_details.dart';
import 'node_way.dart';
import 'node_import_screen.dart';
import 'server_screen.dart';
import '../widgets/chip_icon.dart';

export '../app/nodes_view.dart' show NodeFilter;

/// Repeaters and rooms open their own screen; anything else shows details.
void openNode(BuildContext context, WidgetRef ref, NodeSummary node) {
  if (node.type == NodeType.repeater || node.type == NodeType.room) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => ServerScreen(node: node)));
  } else {
    showNodeDetails(context, ref, node);
  }
}

/// Every node the radio knows, then those heard nearby but not added.
class NodesTab extends ConsumerStatefulWidget {
  const NodesTab({super.key, required this.radioKey});

  final String radioKey;

  @override
  ConsumerState<NodesTab> createState() => _NodesTabState();
}

class _NodesTabState extends ConsumerState<NodesTab> {
  final _search = TextEditingController();

  NodesViewNotifier get _view =>
      ref.read(nodesViewProvider(widget.radioKey).notifier);

  @override
  void initState() {
    super.initState();
    _search.text = ref.read(nodesViewProvider(widget.radioKey)).search;
  }

  @override
  void didUpdateWidget(NodesTab old) {
    super.didUpdateWidget(old);
    if (old.radioKey != widget.radioKey) {
      _search.text = ref.read(nodesViewProvider(widget.radioKey)).search;
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Nothing narrows the list any more.
  void _showAll() {
    _view.showAll();
    unawaited(setFavouritesOnly(ref.read(storeProvider), false));
  }

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final radioKey = widget.radioKey;
    final l10n = context.l10n;
    final view = ref.watch(nodesViewProvider(radioKey));
    // Cleared from elsewhere, by "Show all" or the cover going up.
    ref.listen(nodesViewProvider(radioKey).select((v) => v.search), (_, text) {
      if (text != _search.text) _search.text = text;
    });
    final contacts = ref.watch(contactsProvider(radioKey)).value ?? const [];
    final favouritesOnly = ref.watch(favouritesOnlyProvider).value ?? false;
    final allHeard = ref.watch(discoveredProvider(radioKey)).value ?? const [];
    final groups =
        ref.watch(contactGroupsProvider(radioKey)).value ??
        const <ContactGroup>[];
    final sort = ref.watch(nodeSortProvider).value ?? NodeSort.name;
    final heardTimes =
        ref.watch(heardTimesProvider(radioKey)).value ?? const {};
    final lookalikes = ref.watch(lookalikesProvider(radioKey));
    final talks = ref.watch(directTalksProvider(radioKey)).value ?? const {};
    final unread = ref.watch(unreadCountsProvider(radioKey)).value ?? const {};
    final ways = ref.watch(nodeRoutesProvider(radioKey)).value ?? const {};
    if (contacts.isEmpty && allHeard.isEmpty) {
      return CentredNote(l10n.noContactsOnRadio);
    }
    final now = ref.watch(safetyClockProvider)();
    final group = groups.where((g) => g.id == view.group).firstOrNull;
    bool shows(String name, int type, String key) =>
        (group != null || view.filter.passes(type)) &&
        nodeMatches(view.search, name: name, key: key);
    final heard = [
      if (!favouritesOnly && group == null)
        for (final d in allHeard)
          if (shows(d.name, d.type, d.publicKey)) d,
    ];
    final inGroup = group == null
        ? contacts
        : contacts.where((c) => group.members.contains(c.publicKey)).toList();
    final heardAt = {
      for (final c in contacts)
        c.publicKey: laterHeard(
          contactHeard(c, heardTimes[c.publicKey], now),
          talks[Threads.direct(c.publicKey)],
          now,
        ),
    };
    final sorted = sortContacts(
      inGroup.where(
        (c) =>
            shows(c.name, c.type, c.publicKey) &&
            (!favouritesOnly || isFavourite(c)),
      ),
      sort,
      heard: (c) => heardAt[c.publicKey],
    );
    final hidden =
        contacts.length + allHeard.length - sorted.length - heard.length;
    final parts = <HeardPart, List<Contact>>{};
    if (sort == NodeSort.heard) {
      for (final c in sorted) {
        (parts[heardPart(c, heardAt[c.publicKey], now)] ??= []).add(c);
      }
    }
    final state = ref.watch(connectionProvider);
    final max = state is Connected ? state.radio.device.maxContacts : null;
    final staleAfter =
        (ref.watch(staleAfterProvider).value ?? StaleAfter.fallback).after;
    final unproven = ref.watch(unprovenNodeProvider(radioKey));
    Widget row(Contact contact) => _ContactRow(
      key: ValueKey('node-${contact.publicKey}'),
      contact: contact,
      about: [
        _describe(l10n, contact),
        ?routeModeMark(l10n, ways[contact.publicKey]),
      ].join(' · '),
      heard: heardAt[contact.publicKey],
      now: now,
      staleAfter: staleAfter,
      talk: talks[Threads.direct(contact.publicKey)],
      unread: unread[Threads.direct(contact.publicKey)] ?? 0,
      lookalike: lookalikes.containsKey(contact.publicKey),
    );

    // Everything but the nodes is here as it is. A node is turned into its
    // row once it scrolls into view, as there can be thousands.
    final lines = <Object>[
      Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 8),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('nodes-search'),
                controller: _search,
                onChanged: _view.search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: l10n.searchNodes,
                  isDense: true,
                ),
              ),
            ),
            PopupMenuButton<void>(
              key: const ValueKey('nodes-menu'),
              tooltip: l10n.more,
              itemBuilder: (_) => [
                PopupMenuItem(enabled: false, child: Text(l10n.sortByTitle)),
                for (final choice in NodeSort.values)
                  CheckedPopupMenuItem(
                    checked: choice == sort,
                    onTap: () => setNodeSort(ref.read(storeProvider), choice),
                    child: Text(choice.label(l10n)),
                  ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  onTap: () => _push(ContactGroupsScreen(radioKey: radioKey)),
                  child: Text(l10n.groupTitle),
                ),
                PopupMenuItem(
                  onTap: () => _push(ContactCleanupScreen(radioKey: radioKey)),
                  child: Text(l10n.makeRoomForContacts),
                ),
                if (state is Connected && !ref.read(coverModeProvider)) ...[
                  PopupMenuItem(
                    onTap: () => unawaited(readContactsAgain(context, ref)),
                    child: Text(l10n.msndReadContacts),
                  ),
                  PopupMenuItem(
                    onTap: () => unawaited(forgetAllRoutes(context, ref)),
                    child: Text(l10n.msndForgetRoutes),
                  ),
                ],
                if (!ref.read(coverModeProvider)) ...[
                  PopupMenuItem(
                    onTap: () => _push(const NodeImportScreen()),
                    child: Text(l10n.nodeioImportTitle),
                  ),
                  if (!kIsWeb)
                    PopupMenuItem(
                      onTap: () => _push(const ContactsExportScreen()),
                      child: Text(l10n.nodeioExportTitle),
                    ),
                ],
              ],
            ),
          ],
        ),
      ),
      ChipBar(
        children: [
          FilterChip(
            key: const Key('favourites-only'),
            avatar: ChipIcon(
              favouritesOnly ? Icons.star : Icons.star_outline,
              picked: favouritesOnly,
            ),
            showCheckmark: false,
            label: Text(l10n.favouritesOnly),
            selected: favouritesOnly,
            onSelected: (on) => setFavouritesOnly(ref.read(storeProvider), on),
          ),
          for (final f in NodeFilter.values)
            ChoiceChip(
              key: ValueKey('nodes-filter-${f.name}'),
              label: Text(f.label(l10n)),
              selected: group == null && f == view.filter,
              showCheckmark: false,
              onSelected: (_) => _view.show(f),
            ),
          for (final g in groups)
            ChoiceChip(
              key: ValueKey('nodes-group-${g.id}'),
              avatar: ChipIcon(Icons.group_outlined, picked: g.id == group?.id),
              label: Text(g.name),
              selected: g.id == group?.id,
              showCheckmark: false,
              onSelected: (_) => _view.show(NodeFilter.all, group: g.id),
            ),
        ],
      ),
      if (hidden > 0) _HiddenLine(count: hidden, onShowAll: _showAll),
      if (group != null && inGroup.isEmpty) ...[
        _Note(l10n.groupNobody),
        Center(
          child: TextButton(
            onPressed: () => openGroup(context, radioKey, group.id),
            child: Text(l10n.groupChoose),
          ),
        ),
      ] else if (favouritesOnly && !contacts.any(isFavourite))
        _Note(l10n.noFavouritesYet)
      else if (sorted.isEmpty && heard.isEmpty)
        _Note(l10n.mapNoNodesMatch),
      if (max != null && max > 0)
        ContactMeterBar(
          meter: ContactMeter(contacts.length, max),
          onMakeRoom: () => _push(ContactCleanupScreen(radioKey: radioKey)),
        ),
      if (sort == NodeSort.heard)
        for (final MapEntry(key: part, value: nodes) in parts.entries) ...[
          _PartHeader(
            key: ValueKey('nodes-part-${part.name}'),
            label: part.label(l10n),
            count: nodes.length,
            open: !view.folded.contains(part),
            onTap: () => _view.fold(part),
          ),
          if (!view.folded.contains(part)) ...nodes,
        ]
      else
        ...sorted,
      if (heard.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.heardNearbyNotAdded,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (heard.length > 1 && max != null && max > contacts.length)
                TextButton(
                  onPressed: () => addSeveralDiscovered(
                    context,
                    ref,
                    heard,
                    max - contacts.length,
                  ),
                  child: Text(context.l10n.addSeveral),
                ),
              IconButton(
                key: const ValueKey('heard-delete-all'),
                tooltip: context.l10n.gautHeardDeleteAll,
                icon: const Icon(Icons.delete_sweep_outlined),
                onPressed: () =>
                    deleteAllHeard(context, ref, heard.first.radioKey),
              ),
            ],
          ),
        ),
        ...heard,
      ],
    ];
    return ListView.builder(
      padding: EdgeInsets.only(bottom: roomUnderList(context, button: true)),
      itemCount: lines.length,
      itemBuilder: (context, i) => switch (lines[i]) {
        final Contact contact => row(contact),
        final DiscoveredData node => _HeardRow(
          key: ValueKey('node-${node.publicKey}'),
          node: node,
          unproven: unproven(node),
          now: now,
          staleAfter: staleAfter,
        ),
        final Widget widget => widget,
        _ => null,
      },
    );
  }
}

String _kind(AppLocalizations l10n, int type) =>
    switch (NodeType.fromByte(type)) {
      NodeType.repeater => l10n.kindRepeater,
      NodeType.room => l10n.kindRoom,
      NodeType.sensor => l10n.kindSensor,
      NodeType.none || NodeType.unknown => l10n.nodeioKindUnknown,
      _ => l10n.kindPerson,
    };

String _describe(AppLocalizations l10n, Contact c) {
  final kind = _kind(l10n, c.type);
  if (c.outPathLength == pathUnknown) return l10n.kindNoRouteYet(kind);
  return l10n.kindWithHops(kind, c.outPathLength & 0x3F);
}

/// How many nodes the search and filters keep out of the list, and a way to
/// see them all.
class _HiddenLine extends StatelessWidget {
  const _HiddenLine({required this.count, required this.onShowAll});

  final int count;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 8, 0),
    child: SizedBox(
      width: double.infinity,
      // The button goes under the words when there is no room beside them.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.filter_alt_outlined, size: 18),
              const SizedBox(width: 8),
              Flexible(child: Text(context.l10n.uindHidden(count))),
            ],
          ),
          TextButton(
            key: const ValueKey('nodes-show-all'),
            onPressed: onShowAll,
            child: Text(context.l10n.gmapShowAll),
          ),
        ],
      ),
    ),
  );
}

/// The heading of a part of the list. Tapping it folds the part away.
class _PartHeader extends StatelessWidget {
  const _PartHeader({
    required this.label,
    required this.count,
    required this.open,
    required this.onTap,
    super.key,
  });

  final String label;
  final int count;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      header: true,
      button: true,
      expanded: open,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '$label ($count)',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                Icon(open ? Icons.expand_less : Icons.expand_more),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// One contact in the list.
class _ContactRow extends ConsumerWidget {
  const _ContactRow({
    required this.contact,
    required this.about,
    required this.heard,
    required this.now,
    required this.staleAfter,
    required this.talk,
    required this.unread,
    required this.lookalike,
    super.key,
  });

  final Contact contact;

  /// Its kind and route.
  final String about;
  final DateTime? heard;
  final DateTime now;
  final Duration? staleAfter;
  final DirectTalk? talk;
  final int unread;

  /// Whether its name could be taken for a favourite's.
  final bool lookalike;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final type = NodeType.fromByte(contact.type);
    void details() => showNodeDetails(context, ref, nodeFromContact(contact));
    void actions() => showContactActions(context, ref, contact: contact);
    return GlassCard(
      child: GestureDetector(
        // To a screen reader this would be a second, nameless button. Holding
        // the row offers the same.
        excludeFromSemantics: true,
        onSecondaryTap: actions,
        child: ListTile(
          leading: NodeAvatar(
            publicKey: contact.publicKey,
            name: contact.name,
            type: type,
          ),
          title: Text(contact.name),
          subtitle: _NodeSubtitle(
            text: about,
            heard: heard,
            now: now,
            staleAfter: staleAfter,
            marks: [
              if (unread > 0)
                _Mark(Icons.mark_chat_unread, l10n.unreadCount(unread), p.ink),
              if (talk?.lastFailed ?? false)
                _Mark(Icons.error_outline, l10n.uindLastFailed, p.alert),
              if (type == NodeType.chat)
                switch (talk?.reach) {
                  ContactReachability.twoWay => _Mark(
                    Icons.swap_horiz,
                    l10n.reachabilityTwoWay,
                    p.muted,
                  ),
                  ContactReachability.theyHeardYou => _Mark(
                    Icons.done_all,
                    l10n.reachabilityTheyHeardYou,
                    p.muted,
                  ),
                  ContactReachability.noAnswerYet => _Mark(
                    Icons.hourglass_empty,
                    l10n.reachabilityNoAnswerYet,
                    p.muted,
                  ),
                  // Nothing was ever written, so there is nothing to say.
                  null => null,
                },
            ].nonNulls.toList(),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isFavourite(contact))
                Icon(Icons.star, semanticLabel: l10n.favourite),
              if (lookalike)
                IconButton(
                  tooltip: l10n.lookalikeTitle,
                  icon: Icon(Icons.people_alt_outlined, color: p.warn),
                  onPressed: details,
                ),
              IconButton(
                tooltip: l10n.detailsFor(contact.name),
                icon: const Icon(Icons.info_outline),
                onPressed: details,
              ),
            ],
          ),
          onTap: type == NodeType.chat
              ? () => openThread(
                  context,
                  thread: Threads.direct(contact.publicKey),
                  title: contact.name,
                )
              : () => openNode(context, ref, nodeFromContact(contact)),
          onLongPress: actions,
        ),
      ),
    );
  }
}

/// One node heard nearby. Tapping it shows what is known about it.
class _HeardRow extends ConsumerWidget {
  const _HeardRow({
    required this.node,
    required this.unproven,
    required this.now,
    required this.staleAfter,
    super.key,
  });

  final DiscoveredData node;

  /// Whether it came from a file and was never heard.
  final bool unproven;
  final DateTime now;
  final Duration? staleAfter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return GlassCard(
      child: ListTile(
        leading: NodeAvatar(
          publicKey: node.publicKey,
          name: node.name,
          type: NodeType.fromByte(node.type),
        ),
        title: Text(node.name),
        subtitle: _NodeSubtitle(
          text: [
            _kind(l10n, node.type),
            if (unproven) l10n.nodeioMark,
          ].join(' · '),
          heard: plausibleHeard(advertTime(node.lastAdvert), now),
          now: now,
          staleAfter: staleAfter,
        ),
        trailing: TextButton(
          onPressed: () => addDiscovered(context, ref, node),
          child: Text(l10n.add),
        ),
        onTap: () => showNodeDetails(context, ref, nodeFromDiscovered(node)),
      ),
    );
  }
}

/// Said where the list would be when it's empty.
class _Note extends StatelessWidget {
  const _Note(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Text(message, textAlign: TextAlign.center),
  );
}

/// A list row's subtitle: what it is, when it was last heard, and [marks]
/// for what needs a look. Everything has an icon as well as words, so it
/// doesn't rely on colour.
class _NodeSubtitle extends StatelessWidget {
  const _NodeSubtitle({
    required this.text,
    required this.heard,
    required this.now,
    required this.staleAfter,
    this.marks = const [],
  });

  final String text;

  /// Null when that isn't known.
  final DateTime? heard;
  final DateTime now;
  final Duration? staleAfter;
  final List<_Mark> marks;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final muted = Theme.of(context).textTheme.bodySmall?.color;
    final heard = this.heard;
    final stale = isStale(heard, now, staleAfter);
    final ago = heard == null
        ? null
        : timeAgo(heard.millisecondsSinceEpoch ~/ 1000, now, l10n);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text),
        Wrap(
          spacing: 12,
          children: [
            _Mark(
              stale ? Icons.history_toggle_off : Icons.schedule,
              ago == null
                  ? l10n.uindHeardUnknown
                  : stale
                  ? l10n.staleBadge(ago)
                  : l10n.journalLastHeard(ago),
              muted,
            ),
            ...marks,
          ],
        ),
      ],
    );
  }
}

/// A small icon with its words.
class _Mark extends StatelessWidget {
  const _Mark(this.icon, this.text, this.colour);

  final IconData icon;
  final String text;
  final Color? colour;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 16, color: colour),
      const SizedBox(width: 4),
      Flexible(
        child: Text(
          text,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colour),
        ),
      ),
    ],
  );
}
