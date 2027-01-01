import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/connection.dart';
import '../app/contact_groups.dart';
import '../app/cover_mode.dart';
import '../app/direct_talks.dart';
import '../app/node_choices.dart';
import '../app/node_import.dart' show unprovenKeysProvider;
import '../app/node_journal.dart';
import '../app/node_sort.dart';
import '../app/reading_rules.dart';
import '../app/safety.dart';
import '../app/stale_nodes.dart';
import '../app/units.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../presets/area_presets_provider.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/core_widgets.dart';
import '../widgets/notice.dart';
import 'background_layer.dart';
import 'contact_groups_screen.dart';
import 'conversation_screen.dart';
import 'coordinates_view.dart';
import 'follow_screen.dart';
import 'lookalike_note.dart';
import 'manage_actions.dart';
import 'node_avatar.dart';
import 'node_compass_screen.dart';
import 'node_details.dart';
import 'node_journal_screen.dart';
import 'node_way.dart';
import 'radio_settings_screen.dart';
import 'route_screen.dart';
import 'server_screen.dart';
import 'telemetry_screen.dart';
import 'terrain_profile_screen.dart';
import 'trace_screen.dart';

void _push(BuildContext context, Widget page) => unawaited(
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
);

/// Everything about one node: who it is, how well it's heard, what it may
/// read from your radio, and what you can do with it. It keeps up with
/// changes while it's open.
class NodePage extends ConsumerWidget {
  const NodePage({
    required this.node,
    this.from,
    this.fromTheirChat = false,
    this.note,
    this.guessed,
    super.key,
  });

  /// What was known where the page was opened. The radio's own list is used
  /// wherever it has the node.
  final NodeSummary node;

  /// Where distances are measured from, if not from the radio.
  final LatLng? from;

  /// Leaves out the button that opens their chat.
  final bool fromTheirChat;

  /// Something to know about it, said at the top.
  final String? note;

  /// In words, where it probably is, when it hasn't shared a position.
  final String? guessed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The pages close when the cover goes up. Nothing shows until they have.
    if (ref.watch(coverModeProvider)) return Scaffold(appBar: AppBar());
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider);
    final key = node.publicKey.toLowerCase();
    bool isIt(String other) => other.toLowerCase() == key;
    final contacts = radioKey == null
        ? null
        : ref.watch(contactsProvider(radioKey)).value;
    final contact = contacts?.where((c) => isIt(c.publicKey)).firstOrNull;
    final heard = radioKey == null
        ? null
        : ref
              .watch(discoveredProvider(radioKey))
              .value
              ?.where((d) => isIt(d.publicKey))
              .firstOrNull;
    final known = contact != null
        ? nodeFromContact(contact)
        : heard != null
        ? nodeFromDiscovered(heard)
        : node;
    final latitude = known.latitude ?? node.latitude;
    final longitude = known.longitude ?? node.longitude;
    final now = (
      publicKey: known.publicKey,
      name: known.name,
      type: known.type,
      latitude: latitude,
      longitude: longitude,
      lastAdvert: known.lastAdvert,
      isContact: contact != null || (contacts == null && node.isContact),
      favourite: known.favourite,
      outPathLength: known.outPathLength,
    );
    final position = latitude == null || longitude == null
        ? null
        : LatLng(latitude, longitude);

    final place = [
      SectionLabel(l10n.positionLabel),
      _Position(
        node: now,
        position: position,
        from: from,
        guessed: position == null ? guessed : null,
      ),
    ];
    // Someone who comes from the map wants to know where it is first.
    final fromMap = from != null || guessed != null;
    final blocks = [
      _Header(node: now, radioKey: radioKey),
      if (note case final note?)
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.md),
          child: Text(note, textAlign: TextAlign.center),
        ),
      if (contact != null && radioKey != null)
        LookalikeNote(radioKey: radioKey, publicKey: contact.publicKey),
      if (contact != null)
        _MainActions(contact: contact, node: now, chat: !fromTheirChat)
      else if (radioKey != null && contacts != null)
        _AddThem(node: now, radioKey: radioKey, heard: heard),
      if (fromMap) ...place,
      SectionLabel(l10n.uindHeard),
      _Facts(node: now, radioKey: radioKey, contact: contact),
      if (!fromMap) ...place,
      if (contact != null && now.type == NodeType.chat)
        _MayRead(contact: contact),
      SectionLabel(l10n.more),
      if (radioKey != null)
        ActionRow(
          icon: Icons.menu_book_outlined,
          title: l10n.journalButton,
          note: l10n.uindJournalNote,
          onTap: () => _push(
            context,
            JournalNodeScreen(radioKey: radioKey, nodeKey: key),
          ),
        ),
      if (contact != null) _MoreActions(contact: contact),
    ];
    return BackgroundLayer(
      scene: BackdropScene.nodes,
      themeOnly: true,
      child: Scaffold(
        appBar: AppBar(
          title: Text(nodeKind(now.type, l10n)),
          actions: [
            if (contact != null)
              IconButton(
                key: const ValueKey('node-star'),
                tooltip: now.favourite
                    ? l10n.removeFromFavourites
                    : l10n.addToFavourites,
                icon: Icon(now.favourite ? Icons.star : Icons.star_outline),
                onPressed: () => runContactAction(
                  context,
                  ref,
                  contact,
                  ContactAction.favourite,
                ),
              ),
          ],
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            // Long lines are hard to read on a wide window.
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: EdgeInsets.only(bottom: roomUnderList(context)),
              children: blocks,
            ),
          ),
        ),
      ),
    );
  }
}

/// The picture, which can be changed, the name, kind and route, and the key.
class _Header extends ConsumerWidget {
  const _Header({required this.node, required this.radioKey});

  final NodeSummary node;
  final String? radioKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final radioKey = this.radioKey;
    final kind = nodeKind(node.type, l10n);
    final unproven =
        !node.isContact &&
        radioKey != null &&
        ref.watch(unprovenKeysProvider(radioKey)).contains(node.publicKey);
    final way = radioKey == null
        ? null
        : ref.watch(nodeRoutesProvider(radioKey)).value?[node.publicKey];
    final about = [
      if (node.isContact) ...[
        kind,
        routeText(node.outPathLength, l10n),
        ?routeModeMark(l10n, way),
      ] else
        l10n.kindHeardNotAdded(kind),
      if (unproven) l10n.nodeioMark,
    ].join(' · ');
    final key = node.publicKey;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, Gap.sm),
      child: Column(
        children: [
          Tooltip(
            message: l10n.nodeLookButton,
            excludeFromSemantics: true,
            child: Semantics(
              button: true,
              label: l10n.nodeLookButton,
              child: InkWell(
                key: const ValueKey('node-look'),
                customBorder: const CircleBorder(),
                onTap: () => showNodeLookPicker(
                  context,
                  ref,
                  publicKey: key,
                  name: node.name,
                  type: node.type,
                ),
                child: ExcludeSemantics(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      NodeAvatar(
                        publicKey: key,
                        name: node.name,
                        type: node.type,
                        radius: 40,
                      ),
                      PositionedDirectional(
                        end: -4,
                        bottom: -2,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: p.raised,
                            shape: BoxShape.circle,
                            border: Border.all(color: p.lineStrong),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(5),
                            child: Icon(
                              Icons.photo_camera_outlined,
                              size: 16,
                              color: p.ink,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: Gap.md),
          Semantics(
            header: true,
            child: Text(
              node.name,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          Text(
            about,
            textAlign: TextAlign.center,
            style: TextStyle(color: p.muted),
          ),
          Tooltip(
            message: l10n.copyKey,
            excludeFromSemantics: true,
            child: Semantics(
              button: true,
              onTapHint: l10n.copyKey,
              child: InkWell(
                key: const ValueKey('node-copy-key'),
                borderRadius: BorderRadius.circular(8),
                onTap: () async {
                  await Clipboard.setData(ClipboardData(text: key));
                  if (context.mounted) showNotice(context, l10n.fleetKeyCopied);
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: Gap.sm,
                    children: [
                      Flexible(
                        child: Text(
                          '${key.substring(0, math.min(16, key.length))}…',
                          style: CorePalette.mono(color: p.inkSoft),
                        ),
                      ),
                      Icon(Icons.copy, size: 16, color: p.muted),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Adds a node that isn't a contact yet, and says what that is good for.
class _AddThem extends ConsumerWidget {
  const _AddThem({
    required this.node,
    required this.radioKey,
    required this.heard,
  });

  final NodeSummary node;
  final String radioKey;
  final DiscoveredData? heard;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.xs, Gap.lg, Gap.sm),
    child: Column(
      spacing: Gap.sm,
      children: [
        FilledButton.icon(
          key: const ValueKey('node-add'),
          icon: const Icon(Icons.person_add_alt),
          label: Text(context.l10n.addContact),
          onPressed: () => addDiscovered(
            context,
            ref,
            heard ??
                // Known from elsewhere, such as the journal.
                DiscoveredData(
                  radioKey: radioKey,
                  publicKey: node.publicKey,
                  name: node.name,
                  type: node.type.value,
                  latitude: node.latitude,
                  longitude: node.longitude,
                  lastAdvert: node.lastAdvert,
                  heardAt: node.lastAdvert * 1000,
                ),
          ),
        ),
        Text(
          context.l10n.uindAddNote,
          textAlign: TextAlign.center,
          style: TextStyle(color: CorePalette.of(context).muted),
        ),
      ],
    ),
  );
}

/// The few things people come here for, as tiles of one size.
class _MainActions extends ConsumerWidget {
  const _MainActions({
    required this.contact,
    required this.node,
    required this.chat,
  });

  final Contact contact;
  final NodeSummary node;

  /// Whether to lead to their chat.
  final bool chat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final server = node.type == NodeType.repeater || node.type == NodeType.room;
    final hops = contact.outPathLength;
    final tiles = [
      if (node.type == NodeType.chat && chat)
        _ActionTile(
          icon: Icons.chat_bubble_outline,
          label: l10n.message,
          onTap: () => _push(
            context,
            ConversationScreen(
              thread: Threads.direct(contact.publicKey),
              title: contact.name,
            ),
          ),
        ),
      if (server)
        _ActionTile(
          icon: Icons.login,
          label: l10n.open,
          onTap: () => _push(context, ServerScreen(node: node)),
        ),
      _ActionTile(
        icon: Icons.sensors,
        label: l10n.telemetry,
        onTap: () => _push(
          context,
          TelemetryScreen(
            nodeKey: contact.publicKey,
            name: contact.name,
            type: node.type,
          ),
        ),
      ),
      if (hops != pathUnknown && (hops & 0x3F > 0 || server))
        _ActionTile(
          icon: Icons.route,
          label: l10n.traceRoute,
          onTap: () => _push(context, TraceScreen(contact: contact)),
        ),
      _ActionTile(
        icon: Icons.alt_route,
        label: l10n.routeButton,
        onTap: () => _push(context, RouteScreen(contact: contact)),
      ),
      _ActionTile(
        key: const ValueKey('node-share'),
        icon: Icons.qr_code_2,
        label: l10n.gshrShare,
        onTap: () =>
            runContactAction(context, ref, contact, ContactAction.share),
      ),
    ];
    final wide = MediaQuery.textScalerOf(context).scale(14) / 14 * 96;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, 0),
      child: LayoutBuilder(
        builder: (context, box) => TileGrid(
          columns: (box.maxWidth / (wide + 10)).floor().clamp(1, tiles.length),
          children: tiles,
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: CoreTile(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Gap.sm,
              vertical: Gap.md,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: Gap.sm,
              children: [
                Icon(icon, color: p.ink, size: 22),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: p.ink,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lines on one tile.
class _Card extends StatelessWidget {
  const _Card(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
    child: CoreTile(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Gap.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

/// A name and its value under it, so both have room with large text.
class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, {this.child, this.icon, this.onTap});

  final String label;
  final String value;

  /// Shown before [value], such as signal bars.
  final Widget? child;

  /// What [onTap] does, at the end of the line.
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    return MergeSemantics(
      child: Semantics(
        button: onTap != null,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Gap.lg,
                vertical: Gap.xs,
              ),
              child: Row(
                spacing: Gap.sm,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: TextStyle(color: p.muted, fontSize: 13),
                        ),
                        Wrap(
                          spacing: Gap.sm,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ?child,
                            Text(value, style: TextStyle(color: p.ink)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (icon case final icon?)
                    Icon(icon, size: 20, color: p.muted),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// When and how well it was heard, whether it can be reached, and its
/// groups.
class _Facts extends ConsumerWidget {
  const _Facts({
    required this.node,
    required this.radioKey,
    required this.contact,
  });

  final NodeSummary node;
  final String? radioKey;
  final Contact? contact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final now = ref.watch(safetyClockProvider)();
    String ago(DateTime at) =>
        timeAgo(at.millisecondsSinceEpoch ~/ 1000, now, l10n);
    final advert = plausibleHeard(advertTime(node.lastAdvert), now);
    final advertFact = _Fact(
      l10n.lastAdvertLabel,
      node.lastAdvert <= 0
          ? l10n.agoNever
          : advert == null
          // Their clock is wrong, so an age would be wrong too.
          ? l10n.statHeardUnknown
          : ago(advert),
    );
    final radioKey = this.radioKey;
    if (radioKey == null) return _Card([advertFact]);

    final key = node.publicKey.toLowerCase();
    final thread = Threads.direct(node.publicKey);
    final byPhone = ref.watch(heardTimesProvider(radioKey)).value?[key];
    final talk = ref.watch(directTalksProvider(radioKey)).value?[thread];
    final contact = this.contact;
    final last = contact != null
        ? laterHeard(contactHeard(contact, byPhone, now), talk, now)
        : plausibleHeard(byPhone, now) ?? advert;
    final direct = ref
        .watch(journalSightingsProvider((radioKey: radioKey, nodeKey: key)))
        .value
        ?.where((s) => s.hops == 0 && s.snr != null)
        .lastOrNull;
    final person = contact != null && node.type == NodeType.chat;
    final unread =
        ref.watch(unreadCountsProvider(radioKey)).value?[thread] ?? 0;
    final groups = [
      for (final g
          in ref.watch(contactGroupsProvider(radioKey)).value ??
              const <ContactGroup>[])
        if (g.members.contains(node.publicKey)) g.name,
    ];
    return _Card([
      _Fact(l10n.sortByHeard, last == null ? l10n.statHeardUnknown : ago(last)),
      _Fact(
        l10n.uindDirect,
        direct == null
            ? l10n.uindNotDirect
            : ago(DateTime.fromMillisecondsSinceEpoch(direct.at)),
        child: direct == null ? null : SnrReading(direct.snr!),
      ),
      advertFact,
      if (person) ...[
        _Fact(l10n.reachabilityLabel, switch (talk?.reach) {
          ContactReachability.twoWay => l10n.reachabilityTwoWay,
          ContactReachability.theyHeardYou => l10n.reachabilityTheyHeardYou,
          null ||
          ContactReachability.noAnswerYet => l10n.reachabilityNoAnswerYet,
        }),
        if (talk?.lastFailed ?? false) _Fact(l10n.message, l10n.uindLastFailed),
        if (unread > 0) _Fact(l10n.filterUnread, l10n.unreadCount(unread)),
      ],
      if (contact != null)
        _Fact(
          l10n.groupTitle,
          groups.isEmpty ? l10n.groupNone : groups.join(', '),
          icon: Icons.edit_outlined,
          onTap: () => showGroupsFor(
            context,
            radioKey: radioKey,
            publicKey: contact.publicKey,
            name: contact.name,
          ),
        ),
    ]);
  }
}

/// What one person may read from your radio, and whether they may use its
/// command line. Each switch says when the radio's own setting overrules it.
class _MayRead extends ConsumerStatefulWidget {
  const _MayRead({required this.contact});

  final Contact contact;

  @override
  ConsumerState<_MayRead> createState() => _MayReadState();
}

class _MayReadState extends ConsumerState<_MayRead> {
  /// While a change is on its way. A second one would start from the
  /// switches as they were, and undo the first.
  bool _saving = false;

  Future<void> _save(Future<void> Function() change) async {
    setState(() => _saving = true);
    try {
      await change();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final contact = widget.contact;
    final connection = ref.watch(connectionProvider);
    final modes = connection is Connected
        ? connection.radio.self.telemetryModes
        : null;
    final canChange = modes != null && !_saving;
    Widget reading(ReadingKind kind, IconData icon, String title) {
      final said = modes == null
          ? null
          : switch (readingRule(kind, modes, contact.flags)) {
              ReadingRule.theirs => null,
              ReadingRule.nobody => l10n.uindRuleNobody,
              ReadingRule.everyone => l10n.uindRuleEveryone,
              ReadingRule.needsBattery => l10n.uindRuleBattery,
            };
      return SwitchListTile(
        key: ValueKey('node-read-${kind.name}'),
        secondary: Icon(icon),
        title: Text(title),
        subtitle: said == null ? null : Text(said),
        value: contact.flags & kind.flag != 0,
        onChanged: !canChange
            ? null
            : (on) => _save(
                () => setContactReadings(
                  context,
                  ref,
                  contact,
                  withReading(
                    contact.flags,
                    kind,
                    on: on,
                    batteryMode: modes.base,
                  ),
                ),
              ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(l10n.readingsForTitle(contact.name)),
        _Card([
          if (modes == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, 0),
              child: Text(l10n.connectToTheRadioFirst),
            ),
          reading(ReadingKind.battery, Icons.battery_std, l10n.infoBattery),
          reading(ReadingKind.position, Icons.place_outlined, l10n.position),
          reading(ReadingKind.sensors, Icons.sensors, l10n.filterSensors),
          _Fact(
            l10n.radioSettings,
            l10n.readingsForNote,
            icon: Icons.chevron_right_rounded,
            onTap: () => _push(context, const RadioSettingsScreen()),
          ),
          SwitchListTile(
            key: const ValueKey('node-allow-cli'),
            secondary: const Icon(Icons.terminal),
            title: Text(l10n.letThemUseMyCli),
            subtitle: Text(l10n.uindCliNote),
            value: contact.flags & contactFlagRemoteCommands != 0,
            onChanged: !canChange
                ? null
                : (_) => _save(
                    () => runContactAction(
                      context,
                      ref,
                      contact,
                      ContactAction.allowCli,
                    ),
                  ),
          ),
        ]),
      ],
    );
  }
}

/// Where it is, how far off, and what can be done with that.
class _Position extends ConsumerWidget {
  const _Position({
    required this.node,
    required this.position,
    required this.from,
    required this.guessed,
  });

  final NodeSummary node;
  final LatLng? position;
  final LatLng? from;
  final String? guessed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final position = this.position;
    if (position == null) {
      return _Card([_Fact(l10n.positionLabel, guessed ?? l10n.notShared)]);
    }
    final radio = ref.watch(radioPositionProvider);
    final atRadio = radio == null ? null : LatLng(radio.lat, radio.lon);
    final start = from ?? atRadio;
    void openCompass() =>
        _push(context, NodeCompassScreen(name: node.name, target: position));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Card([
          _Fact(l10n.positionLabel, positionTextFor(ref, position)),
          if (start != null)
            _Fact(
              // A list may measure from the phone instead.
              start == atRadio
                  ? l10n.distanceFromYourRadio
                  : l10n.sensorDistance,
              distanceText(start, position, ref.watch(distanceUnitProvider)),
            ),
        ]),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
          child: Wrap(
            spacing: Gap.sm,
            runSpacing: Gap.sm,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.navigation_outlined),
                label: Text(l10n.compassButton),
                onPressed: openCompass,
              ),
              OutlinedButton.icon(
                key: const Key('node-copy-position'),
                icon: const Icon(Icons.copy),
                label: Text(l10n.copyCoordinates),
                onPressed: () => showCoordinatesSheet(context, position),
              ),
              if (node.isContact)
                OutlinedButton.icon(
                  key: const Key('follow-node'),
                  icon: const Icon(Icons.radar),
                  label: Text(l10n.followButton),
                  onPressed: () => openFollow(
                    context,
                    ref,
                    nodeKey: node.publicKey,
                    name: node.name,
                    lastKnown: position,
                  ),
                ),
              OutlinedButton.icon(
                icon: const Icon(Icons.terrain),
                label: Text(l10n.terrainButton),
                onPressed: () {
                  if (start == null) {
                    showNotice(context, l10n.terrainNeedsPosition);
                    return;
                  }
                  _push(
                    context,
                    TerrainProfileScreen(
                      from: start,
                      to: position,
                      name: node.name,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What is needed less often, each with a line on what it does.
class _MoreActions extends ConsumerWidget {
  const _MoreActions({required this.contact});

  final Contact contact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    Future<void> act(ContactAction action) =>
        runContactAction(context, ref, contact, action);
    return Column(
      children: [
        ActionRow(
          icon: Icons.verified_outlined,
          title: l10n.contactCard,
          note: l10n.uindCardNote,
          onTap: () => act(ContactAction.card),
        ),
        ActionRow(
          icon: Icons.cell_tower,
          title: l10n.passOnContact,
          note: l10n.uindPassOnNote,
          onTap: () => act(ContactAction.passOn),
        ),
        ActionRow(
          icon: Icons.update,
          title: l10n.forgetLastAdvertTime,
          note: l10n.uindForgetNote,
          onTap: () => act(ContactAction.forget),
        ),
        if (contact.type == NodeType.chat.value)
          ActionRow(
            icon: Icons.terminal,
            title: l10n.useTheirCommandLine,
            note: l10n.uindTheirCliNote,
            onTap: () => act(ContactAction.theirCli),
          ),
        ActionRow(
          icon: Icons.person_remove_outlined,
          title: l10n.removeContact,
          titleColour: CorePalette.of(context).alert,
          onTap: () async {
            final store = ref.read(storeProvider);
            // This row goes with the contact, maybe before the answer is in.
            final navigator = Navigator.of(context);
            final page = ModalRoute.of(context);
            await act(ContactAction.remove);
            final left = await store.contact(
              contact.radioKey,
              contact.publicKey,
            );
            // Nothing here is about them any more.
            if (left == null && (page?.isCurrent ?? false)) navigator.pop();
          },
        ),
      ],
    );
  }
}
