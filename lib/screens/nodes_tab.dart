import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/contact_room.dart';
import '../app/favourites_view.dart';
import '../app/stale_nodes.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../widgets/core_nav_bar.dart';
import 'background_layer.dart';
import 'chats_tab.dart';
import 'contact_cleanup_screen.dart';
import 'manage_actions.dart';
import 'node_avatar.dart';
import 'node_details.dart';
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

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _shows(String name, int type) =>
      _filter.passes(type) &&
      name.toLowerCase().contains(_search.text.trim().toLowerCase());

  @override
  Widget build(BuildContext context) {
    final radioKey = widget.radioKey;
    final l10n = context.l10n;
    final contacts = ref.watch(contactsProvider(radioKey)).value ?? const [];
    final favouritesOnly = ref.watch(favouritesOnlyProvider).value ?? false;
    final allHeard = ref.watch(discoveredProvider(radioKey)).value ?? const [];
    if (contacts.isEmpty && allHeard.isEmpty) {
      return CentredNote(l10n.noContactsOnRadio);
    }
    final heard = [
      if (!favouritesOnly)
        for (final d in allHeard)
          if (_shows(d.name, d.type)) d,
    ];
    // Favourites first, each group by name (the store already sorts by name).
    final listed = contacts.where((c) => _shows(c.name, c.type));
    final sorted = [
      ...listed.where(isFavourite),
      if (!favouritesOnly) ...listed.where((c) => !isFavourite(c)),
    ];
    final state = ref.watch(connectionProvider);
    final max = state is Connected ? state.radio.device.maxContacts : null;
    final staleAfter =
        (ref.watch(staleAfterProvider).value ?? StaleAfter.fallback).after;
    final now = DateTime.now();
    Widget subtitle(String text, int lastAdvert) =>
        isStale(advertTime(lastAdvert), now, staleAfter)
        ? _StaleSubtitle(text: text, lastAdvert: lastAdvert, now: now)
        : Text(text);
    return ListView(
      padding: EdgeInsets.only(bottom: roomUnderList(context, button: true)),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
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
                selected: f == _filter,
                showCheckmark: false,
                onSelected: (_) => setState(() => _filter = f),
              ),
          ],
        ),
        if (favouritesOnly && sorted.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              context.l10n.noFavouritesYet,
              textAlign: TextAlign.center,
            ),
          ),
        if (!favouritesOnly && sorted.isEmpty && heard.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(l10n.mapNoNodesMatch, textAlign: TextAlign.center),
          ),
        if (max != null && max > 0)
          ContactMeterBar(
            meter: ContactMeter(contacts.length, max),
            onMakeRoom: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ContactCleanupScreen(radioKey: radioKey),
              ),
            ),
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
                _describe(context.l10n, contact),
                contact.lastAdvert,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (contact.flags & 1 == 1)
                    Icon(Icons.star, semanticLabel: context.l10n.favourite),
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
                  _kind(context.l10n, node.type),
                  node.lastAdvert,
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
        _ => l10n.kindPerson,
      };

  static String _describe(AppLocalizations l10n, Contact c) {
    final kind = _kind(l10n, c.type);
    if (c.outPathLength == pathUnknown) return l10n.kindNoRouteYet(kind);
    return l10n.kindWithHops(kind, c.outPathLength & 0x3F);
  }
}

/// A list row's subtitle with "stale · 3 days ago" under it, marked with an
/// icon as well as words so it doesn't rely on colour.
class _StaleSubtitle extends StatelessWidget {
  const _StaleSubtitle({
    required this.text,
    required this.lastAdvert,
    required this.now,
  });

  final String text;
  final int lastAdvert;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text),
        Row(
          children: [
            Icon(Icons.history_toggle_off, size: 16, color: style?.color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                context.l10n.staleBadge(timeAgo(lastAdvert, now, context.l10n)),
                style: style,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
