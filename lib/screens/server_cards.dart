import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/region_tag.dart';
import '../app/repeater_command_line.dart';
import '../app/repeater_logins.dart' show loginDoubtProvider;
import '../app/repeater_report.dart';
import '../app/repeater_tools.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/protocol/region_scope.dart';
import '../radio/radio.dart';
import 'node_details.dart';
import '../widgets/light_tap.dart';

/// Asks a repeater or room server something, and keeps track of whether
/// it's still being asked and why no answer came. Answers can take a while,
/// so the card stays alive when it's scrolled out of view.
mixin _Asking<W extends ConsumerStatefulWidget>
    on ConsumerState<W>, AutomaticKeepAliveClientMixin<W> {
  @override
  bool get wantKeepAlive => true;

  bool _busy = false;
  String? _note;

  Future<T?> _ask<T>(Future<T?> Function(NodeQueries nodes) question) async {
    final l10n = context.l10n;
    final state = ref.read(connectionProvider);
    if (state is! Connected) {
      setState(() => _note = l10n.connectToTheRadioFirst);
      return null;
    }
    setState(() {
      _busy = true;
      _note = null;
    });
    T? answer;
    String? note;
    try {
      answer = await question(state.sync.nodes);
      if (answer == null) note = l10n.noReplyFromServer;
    } on NoRouteToNode {
      note = l10n.regionsNoRoute;
    } on RadioRequestException {
      note = l10n.radioCouldNotSendRequest;
    }
    if (!mounted) return null;
    setState(() {
      _busy = false;
      _note = note;
    });
    return answer;
  }
}

/// A card's title with a button beside it, or under it when the words are
/// too long for one line.
class CardHeader extends StatelessWidget {
  const CardHeader({
    required this.title,
    required this.busy,
    required this.action,
    required this.onAction,
    super.key,
  });

  final String title;

  /// Shows progress in place of the button.
  final bool busy;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: OverflowBar(
      alignment: MainAxisAlignment.spaceBetween,
      overflowAlignment: OverflowBarAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        if (busy)
          SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              semanticsLabel: title,
            ),
          )
        else
          TextButton(onPressed: onAction, child: Text(action)),
      ],
    ),
  );
}

/// A titled card with an Ask button, a note when it went wrong, and what
/// came back.
class _AskCard extends StatelessWidget {
  const _AskCard({
    required this.title,
    required this.busy,
    required this.asked,
    required this.onAsk,
    required this.note,
    required this.children,
  });

  final String title;
  final bool busy;
  final bool asked;
  final VoidCallback onAsk;
  final String? note;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CardHeader(
            title: title,
            busy: busy,
            action: asked ? context.l10n.refresh : context.l10n.askNow,
            onAction: onAsk,
          ),
          if (note case final note?)
            Semantics(liveRegion: true, child: Text(note)),
          ...children,
        ],
      ),
    ),
  );
}

/// The name for a key [prefix]: a contact's, then a node heard nearby, then
/// the prefix itself.
String Function(String prefix) _namesFor(WidgetRef ref, String radioKey) {
  final contacts = ref.watch(contactsProvider(radioKey)).value ?? const [];
  final heard = ref.watch(discoveredProvider(radioKey)).value ?? const [];
  return (prefix) =>
      contacts.where((c) => c.publicKey.startsWith(prefix)).firstOrNull?.name ??
      heard.where((d) => d.publicKey.startsWith(prefix)).firstOrNull?.name ??
      prefix.toUpperCase();
}

/// The nodes a repeater hears directly, for anyone logged in to it.
class NeighboursCard extends ConsumerStatefulWidget {
  const NeighboursCard({
    required this.radioKey,
    required this.repeater,
    this.refresh,
    super.key,
  });

  final String radioKey;
  final PublicKey repeater;

  /// Asks again each time it says something changed.
  final Listenable? refresh;

  @override
  ConsumerState<NeighboursCard> createState() => _NeighboursCardState();
}

class _NeighboursCardState extends ConsumerState<NeighboursCard>
    with AutomaticKeepAliveClientMixin, _Asking<NeighboursCard> {
  NeighbourList? _list;
  DateTime? _at;
  bool _strongest = false;

  @override
  void initState() {
    super.initState();
    widget.refresh?.addListener(_load);
  }

  @override
  void didUpdateWidget(NeighboursCard old) {
    super.didUpdateWidget(old);
    if (old.refresh == widget.refresh) return;
    old.refresh?.removeListener(_load);
    widget.refresh?.addListener(_load);
  }

  @override
  void dispose() {
    widget.refresh?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (_busy) return;
    final list = await _ask((nodes) => nodes.neighbours(widget.repeater));
    if (list == null) return;
    unawaited(
      keepNeighboursSeen(
        ref.read(storeProvider),
        widget.radioKey,
        widget.repeater.hex,
        [
          for (final n in list.neighbours)
            (prefix: n.prefix, secondsAgo: n.secondsAgo),
        ],
        DateTime.now(),
      ),
    );
    setState(() {
      _list = list;
      _at = DateTime.now();
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.l10n;
    final list = _list;
    final nameOf = _namesFor(ref, widget.radioKey);
    final sorted = [...?list?.neighbours]
      ..sort(
        _strongest
            ? (a, b) => b.snr.compareTo(a.snr)
            : (a, b) => a.secondsAgo.compareTo(b.secondsAgo),
      );
    final asked = (_at ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    return _AskCard(
      title: l10n.neighbors,
      busy: _busy,
      asked: list != null,
      onAsk: _load,
      note: _note,
      children: [
        if (list != null && sorted.isEmpty) Text(l10n.itHasnTHeardAnyNeighbors),
        if (sorted.length > 1)
          Wrap(
            spacing: 8,
            children: [
              for (final (strongest, label) in [
                (false, l10n.sortNewest),
                (true, l10n.sortStrongest),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _strongest == strongest,
                  onSelected: ticked(
                    (_) => setState(() => _strongest = strongest),
                  ),
                ),
            ],
          ),
        for (final n in sorted)
          Padding(
            key: ValueKey('neighbour-${n.prefix}'),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              l10n.db(
                nameOf(n.prefix),
                n.snr.toStringAsFixed(1),
                timeAgo(asked - n.secondsAgo, DateTime.now(), l10n),
              ),
            ),
          ),
        if (list != null && list.neighbours.length < list.total)
          Text(
            l10n.partOfList(list.neighbours.length, list.total),
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

/// Who may use a repeater or room server, for its admins, with a way to
/// change it.
class AccessListCard extends ConsumerStatefulWidget {
  const AccessListCard({
    required this.radioKey,
    required this.server,
    super.key,
  });

  final String radioKey;
  final PublicKey server;

  @override
  ConsumerState<AccessListCard> createState() => _AccessListCardState();
}

class _AccessListCardState extends ConsumerState<AccessListCard>
    with AutomaticKeepAliveClientMixin, _Asking<AccessListCard> {
  List<AccessEntry>? _entries;

  Future<void> _load() async {
    final entries = await _ask((nodes) => nodes.accessList(widget.server));
    if (entries != null) setState(() => _entries = entries);
  }

  Future<void> _change(
    AccessEntry entry,
    String name,
    String key,
    ServerPermission permission,
  ) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    if (permission == ServerPermission.remove) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.removeNameQuestion(name)),
          content: Text(l10n.accessRemoveBody(name)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.remove),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    final state = ref.read(connectionProvider);
    if (state is! Connected) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.connectToTheRadioFirst)),
      );
      return;
    }
    String done;
    try {
      await sendTypedCommand(
        state.sync,
        ref.read(loginDoubtProvider(widget.server.hex).notifier),
        widget.server,
        setPermissionCommand(key, permission),
      );
      done = l10n.accessSent;
    } on RadioRequestException {
      done = l10n.theRadioCouldNotSendIt;
    }
    messenger.showSnackBar(SnackBar(content: Text(done)));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.l10n;
    final entries = _entries;
    final nameOf = _namesFor(ref, widget.radioKey);
    final contacts =
        ref.watch(contactsProvider(widget.radioKey)).value ?? const [];
    return _AskCard(
      title: l10n.whoHasAccess,
      busy: _busy,
      asked: entries != null,
      onAsk: _load,
      note: _note,
      children: [
        if (entries != null && entries.isEmpty) Text(l10n.nobodyHasAccess),
        for (final entry in entries ?? const <AccessEntry>[])
          _row(l10n, entry, nameOf(entry.prefix), contacts),
      ],
    );
  }

  Widget _row(
    AppLocalizations l10n,
    AccessEntry entry,
    String name,
    List<Contact> contacts,
  ) {
    final you = widget.radioKey.startsWith(entry.prefix);
    // The server needs a whole key to change someone, but only the start of
    // it to remove them.
    final wholeKey = contacts
        .where((c) => c.publicKey.startsWith(entry.prefix))
        .firstOrNull
        ?.publicKey;
    final now = ServerPermission.values[entry.role];
    return ListTile(
      key: ValueKey('access-${entry.prefix}'),
      contentPadding: EdgeInsets.zero,
      title: Text(you ? l10n.routeYou : name),
      subtitle: Text(now.shown(l10n)),
      // Changing yourself could lock you out, so that stays in the console.
      trailing: you
          ? null
          : PopupMenuButton<ServerPermission>(
              tooltip: l10n.accessControl,
              onSelected: (p) =>
                  _change(entry, name, wholeKey ?? entry.prefix, p),
              itemBuilder: (_) => [
                for (final p in ServerPermission.values)
                  if (p == ServerPermission.remove ||
                      (wholeKey != null && p != now))
                    PopupMenuItem(value: p, child: Text(p.shown(l10n))),
              ],
            ),
    );
  }
}

/// A repeater's firmware version and its owner's note, for anyone logged in.
class RepeaterInfoCard extends ConsumerStatefulWidget {
  const RepeaterInfoCard({required this.repeater, super.key});

  final PublicKey repeater;

  @override
  ConsumerState<RepeaterInfoCard> createState() => _RepeaterInfoCardState();
}

class _RepeaterInfoCardState extends ConsumerState<RepeaterInfoCard>
    with AutomaticKeepAliveClientMixin, _Asking<RepeaterInfoCard> {
  OwnerInfo? _info;

  Future<void> _load() async {
    final info = await _ask((nodes) => nodes.ownerInfo(widget.repeater));
    if (info != null) setState(() => _info = info);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return _AskCard(
      title: context.l10n.aboutThisRepeater,
      busy: _busy,
      asked: _info != null,
      onAsk: _load,
      note: _note,
      children: [
        if (_info case final info?) ...[
          Text('${context.l10n.infoFirmware}: ${info.firmware}'),
          if (info.note.isNotEmpty)
            SelectableText(context.l10n.ownerNote(info.note)),
        ],
      ],
    );
  }
}

/// The regions a repeater passes on. It answers without a login, if there's
/// a route to it.
class RepeaterRegionsCard extends ConsumerStatefulWidget {
  const RepeaterRegionsCard({required this.repeater, super.key});

  final PublicKey repeater;

  @override
  ConsumerState<RepeaterRegionsCard> createState() =>
      _RepeaterRegionsCardState();
}

class _RepeaterRegionsCardState extends ConsumerState<RepeaterRegionsCard>
    with AutomaticKeepAliveClientMixin, _Asking<RepeaterRegionsCard> {
  RepeaterRegions? _regions;

  Future<void> _load() async {
    final regions = await _ask((nodes) => nodes.regions(widget.repeater));
    if (regions != null) setState(() => _regions = regions);
  }

  Future<void> _show(List<String> names) async {
    final store = ref.read(storeProvider);
    final messenger = ScaffoldMessenger.of(context);
    final done = context.l10n.regionsShown;
    final known = regionNames(await store.setting(regionKnownSetting));
    await store.saveSetting(
      regionKnownSetting,
      {...known, for (final n in names) ?cleanRegionName(n)}.join(', '),
    );
    messenger.showSnackBar(SnackBar(content: Text(done)));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.l10n;
    final regions = _regions;
    return _AskCard(
      title: l10n.regionsPassedOn,
      busy: _busy,
      asked: regions != null,
      onAsk: _load,
      note: _note,
      children: [
        if (regions != null) ...[
          if (regions.names.isEmpty)
            Text(l10n.regionsNone)
          else
            Wrap(
              spacing: 6,
              children: [
                for (final name in regions.names) Chip(label: Text(name)),
              ],
            ),
          const SizedBox(height: 4),
          Text(regions.anyRegion ? l10n.regionsAny : l10n.regionsOnly),
          if (regions.names.isNotEmpty)
            TextButton(
              onPressed: () => _show(regions.names),
              child: Text(l10n.regionsShow),
            ),
        ],
      ],
    );
  }
}
