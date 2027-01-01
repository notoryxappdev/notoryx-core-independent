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
import '../app/node_sort.dart';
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

/// The kinds of node the list can be narrowed to.
enum NodeFilter {
  all,
  people,
  repeaters,
  rooms,
  sensors;

  bool passes(int type) => switch (this) {
    all => true,
    people => NodeType.fromByte(type) == NodeType.chat,
    repeaters => NodeType.fromByte(type) == NodeType.repeater,
    rooms => NodeType.fromByte(type) == NodeType.room,
    sensors => NodeType.fromByte(type) == NodeType.sensor,
  };

  String label(AppLocalizations l10n) => switch (this) {
    all => l10n.filterAll,
    people => l10n.filterPeople,
    repeaters => l10n.filterRepeaters,
    rooms => l10n.filterRooms,
    sensors => l10n.filterSensors,
  };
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
  NodeFilter _filter = NodeFilter.all;

  /// The id of the group shown instead of a kind of node.
  String? _group;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _shows(String name, int type) =>
      _filter.passes(type) &&
      name.toLowerCase().contains(_search.text.trim().toLowerCase());

  void _show(NodeFilter filter, {String? group}) => setState(() {
    _filter = filter;
    _group = group;
  });

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final radioKey = widget.radioKey;
    final l10n = context.l10n;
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
    final ways = ref.watch(nodeRoutesProvider(radioKey)).value ?? const {};
    if (contacts.isEmpty && allHeard.isEmpty) {
      return CentredNote(l10n.noContactsOnRadio);
    }
    final now = ref.watch(safetyClockProvider)();
    final group = groups.where((g) => g.id == _group).firstOrNull;
    final heard = [
      if (!favouritesOnly && group == null)
        for (final d in allHeard)
          if (_shows(d.name, d.type)) d,
    ];
    final inGroup = group == null
        ? contacts
        : contacts.where((c) => group.members.contains(c.publicKey)).toList();
    DateTime? heardAt(Contact c) =>
        contactHeard(c, heardTimes[c.publicKey], now);
    final sorted = sortContacts(
      inGroup.where(
        (c) => _shows(c.name, c.type) && (!favouritesOnly || isFavourite(c)),
      ),
      sort,
      heard: heardAt,
    );
    final state = ref.watch(connectionProvider);
    final max = state is Connected ? state.radio.device.maxContacts : null;
    final staleAfter =
        (ref.watch(staleAfterProvider).value ?? StaleAfter.fallback).after;
    final unproven = ref.watch(unprovenNodeProvider(radioKey));
    Widget subtitle(String text, DateTime? heard, {bool always = false}) {
      final stale = isStale(heard, now, staleAfter);
      if (heard == null || !(stale || always)) return Text(text);
      final ago = timeAgo(heard.millisecondsSinceEpoch ~/ 1000, now, l10n);
      return _HeardSubtitle(
        text: text,
        icon: stale ? Icons.history_toggle_off : Icons.schedule,
        heard: stale ? l10n.staleBadge(ago) : l10n.journalLastHeard(ago),
      );
    }

    return ListView(
      padding: EdgeInsets.only(bottom: roomUnderList(context, button: true)),
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('nodes-search'),
                  controller: _search,
                  onChanged: (_) => setState(() {}),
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
                    onTap: () =>
                        _push(ContactCleanupScreen(radioKey: radioKey)),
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
              avatar: Icon(favouritesOnly ? Icons.star : Icons.star_outline),
              showCheckmark: false,
              label: Text(l10n.favouritesOnly),
              selected: favouritesOnly,
              onSelected: (on) =>
                  setFavouritesOnly(ref.read(storeProvider), on),
            ),
            for (final f in NodeFilter.values)
              ChoiceChip(
                key: ValueKey('nodes-filter-${f.name}'),
                label: Text(f.label(l10n)),
                selected: group == null && f == _filter,
                showCheckmark: false,
                onSelected: (_) => _show(f),
              ),
            for (final g in groups)
              ChoiceChip(
                key: ValueKey('nodes-group-${g.id}'),
                avatar: const Icon(Icons.group_outlined),
                label: Text(g.name),
                selected: g.id == group?.id,
                showCheckmark: false,
                onSelected: (_) => _show(NodeFilter.all, group: g.id),
              ),
          ],
        ),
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
        for (final contact in sorted)
          GlassCard(
            child: ListTile(
              leading: NodeAvatar(
                publicKey: contact.publicKey,
                name: contact.name,
                type: NodeType.fromByte(contact.type),
                icon: _icon(contact.type),
              ),
              title: Text(contact.name),
              subtitle: subtitle(
                [
                  _describe(context.l10n, contact),
                  ?routeModeMark(l10n, ways[contact.publicKey]),
                ].join(' · '),
                heardAt(contact),
                always: sort == NodeSort.heard,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isFavourite(contact))
                    Icon(Icons.star, semanticLabel: context.l10n.favourite),
                  if (lookalikes.containsKey(contact.publicKey))
                    IconButton(
                      tooltip: l10n.lookalikeTitle,
                      icon: Icon(
                        Icons.people_alt_outlined,
                        color: CorePalette.of(context).warn,
                      ),
                      onPressed: () => showNodeDetails(
                        context,
                        ref,
                        nodeFromContact(contact),
                      ),
                    ),
                  IconButton(
                    tooltip: context.l10n.detailsFor(contact.name),
                    icon: const Icon(Icons.info_outline),
                    onPressed: () =>
                        showNodeDetails(context, ref, nodeFromContact(contact)),
                  ),
                ],
              ),
              onTap: NodeType.fromByte(contact.type) == NodeType.chat
                  ? () => openThread(
                      context,
                      thread: Threads.direct(contact.publicKey),
                      title: contact.name,
                    )
                  : () => openNode(context, ref, nodeFromContact(contact)),
              onLongPress: () =>
                  showContactActions(context, ref, contact: contact),
            ),
          ),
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
          for (final node in heard)
            GlassCard(
              child: ListTile(
                leading: NodeAvatar(
                  publicKey: node.publicKey,
                  name: node.name,
                  type: NodeType.fromByte(node.type),
                  icon: _icon(node.type),
                ),
                title: Text(node.name),
                subtitle: subtitle(
                  unproven(node)
                      ? '${_kind(context.l10n, node.type)} · '
                            '${context.l10n.nodeioMark}'
                      : _kind(context.l10n, node.type),
                  advertTime(node.lastAdvert),
                ),
                trailing: TextButton(
                  onPressed: () => addDiscovered(context, ref, node),
                  child: Text(context.l10n.add),
                ),
              ),
            ),
        ],
      ],
    );
  }

  static IconData _icon(int type) => switch (NodeType.fromByte(type)) {
    NodeType.repeater => Icons.cell_tower,
    NodeType.room => Icons.forum_outlined,
    NodeType.sensor => Icons.sensors,
    _ => Icons.person_outline,
  };

  static String _kind(AppLocalizations l10n, int type) =>
      switch (NodeType.fromByte(type)) {
        NodeType.repeater => l10n.kindRepeater,
        NodeType.room => l10n.kindRoom,
        NodeType.sensor => l10n.kindSensor,
        NodeType.none || NodeType.unknown => l10n.nodeioKindUnknown,
        _ => l10n.kindPerson,
      };

  static String _describe(AppLocalizations l10n, Contact c) {
    final kind = _kind(l10n, c.type);
    if (c.outPathLength == pathUnknown) return l10n.kindNoRouteYet(kind);
    return l10n.kindWithHops(kind, c.outPathLength & 0x3F);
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

/// A list row's subtitle with when the node was last heard under it, such as
/// "stale · 3 days ago". Marked with an icon as well as words, so it doesn't
/// rely on colour.
class _HeardSubtitle extends StatelessWidget {
  const _HeardSubtitle({
    required this.text,
    required this.icon,
    required this.heard,
  });

  final String text;
  final IconData icon;
  final String heard;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text),
        Row(
          children: [
            Icon(icon, size: 16, color: style?.color),
            const SizedBox(width: 4),
            Flexible(child: Text(heard, style: style)),
          ],
        ),
      ],
    );
  }
}
