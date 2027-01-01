import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../widgets/share_button.dart';
import '../app/battery_watch.dart' show BatteryRow;
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/distance_text.dart';
import '../app/field_stats.dart';
import '../app/position.dart';
import '../app/range_rings.dart' show DistanceUnit;
import '../app/radio_stats.dart';
import '../app/remembered_nodes.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import '../widgets/core_widgets.dart';
import 'battery_watch_screen.dart';
import 'node_details.dart';
import 'node_journal_screen.dart';
import 'path_graph_screen.dart';
import 'pin_pad.dart';
import 'radio_noise_screen.dart';
import 'signal_stats_screen.dart';
import '../widgets/light_tap.dart';
import '../widgets/empty_note.dart';

/// How often the page works out its figures again, so ages stay true.
const fieldStatsEvery = Duration(seconds: 30);

/// Figures about the mesh around the radio, from every node the app
/// remembers. Looking at it sends nothing.
class FieldStatsScreen extends ConsumerStatefulWidget {
  const FieldStatsScreen({super.key});

  @override
  ConsumerState<FieldStatsScreen> createState() => _FieldStatsScreenState();
}

class _FieldStatsScreenState extends ConsumerState<FieldStatsScreen> {
  FieldRange _range = FieldRange.day;
  Timer? _again;
  LatLng? _phone;

  @override
  void initState() {
    super.initState();
    _again = Timer.periodic(fieldStatsEvery, (_) {
      if (!mounted) return;
      if (ref.read(radioKeyProvider) case final key?) {
        ref.invalidate(directRepeatersProvider(key));
      }
      setState(() {});
    });
    unawaited(_locate());
  }

  /// Asks the connected radio for its figures, and works out the rest again.
  Future<void> _refresh(String radioKey) async {
    if (ref.read(connectionProvider) case Connected(:final sync)) {
      await sync.sampleRadioStats();
    }
    if (!mounted) return;
    ref.invalidate(directRepeatersProvider(radioKey));
    setState(() {});
  }

  /// Only when location is already allowed; the page never asks.
  Future<void> _locate() async {
    final at = await ref.read(allowedPhonePositionProvider)();
    if (mounted && at != null) setState(() => _phone = at);
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  void _openNodes(String title, List<RememberedNode> nodes) =>
      _open(StatNodesScreen(title: title, nodes: nodes));

  @override
  Widget build(BuildContext context) {
    // It holds names and places, and could be open when the cover goes up.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final radioKey = ref.watch(radioKeyProvider);
    if (radioKey == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.statFieldTitle)),
        body: EmptyNote(
          icon: Icons.query_stats,
          title: l10n.connectToTheRadioFirst,
        ),
      );
    }
    final self = switch (ref.watch(connectionProvider)) {
      Connected(:final radio) => radio.self,
      _ => null,
    };
    final here =
        _phone ??
        switch ((self?.latitude, self?.longitude)) {
          (final double lat, final double lon) when lat != 0 || lon != 0 =>
            LatLng(lat, lon),
          _ => null,
        };
    final all = ref.watch(rememberedNodesProvider(radioKey));
    final now = ref.read(safetyClockProvider)();
    final stats = fieldStats(all, now: now, range: _range, here: here);
    final sample = ref
        .watch(radioStatsHistoryProvider(radioKey))
        .value
        ?.lastOrNull;
    final direct =
        ref.watch(directRepeatersProvider(radioKey)).value ??
        const <DirectRepeater>[];
    final weak = ref.watch(weakBatteriesProvider(radioKey));
    final unit = ref.watch(distanceUnitProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.statFieldTitle),
        actions: [
          IconButton(
            key: const ValueKey('field-export'),
            tooltip: l10n.rcardExport,
            icon: const Icon(Icons.save_alt),
            onPressed: stats.nodes.isEmpty
                ? null
                : () => exportStats(
                    context,
                    ref,
                    'field-statistics.csv',
                    fieldStatsCsv(stats, here: here),
                  ),
          ),
          ShareIconButton(
            key: const ValueKey('field-share'),
            onShare: stats.nodes.isEmpty
                ? null
                : (from) => exportStats(
                    context,
                    ref,
                    'field-statistics.csv',
                    fieldStatsCsv(stats, here: here),
                    share: from,
                  ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _refresh(radioKey),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          key: const ValueKey('field-list'),
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.lg, Gap.lg, 0),
              child: Text(
                l10n.statFieldIntro(all.length),
                key: const ValueKey('field-total'),
                style: theme.textTheme.bodySmall,
              ),
            ),
            SectionLabel(l10n.statRadioNow),
            _Card([
              if (sample == null)
                Text(l10n.noReadingsSavedYet)
              else ...[
                StatLine(l10n.statsNoiseFloor, l10n.dbm2(sample.noiseFloor)),
                Text(
                  noiseVerdict(sample.noiseFloor, l10n),
                  style: theme.textTheme.bodySmall,
                ),
                Text(
                  l10n.airtimeSinceTheRadioStartedSending(
                    formatAirtime(sample.txAirSeconds),
                    formatAirtime(sample.rxAirSeconds),
                  ),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ]),
            SectionLabel(l10n.statAround),
            _CountRows(
              rows: [
                for (final g in HeardGroup.values)
                  (
                    id: g.name,
                    label: _heardText(g, l10n),
                    nodes: stats.heard[g]!,
                  ),
              ],
              onOpen: _openNodes,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.xl, Gap.lg, 0),
              child: Wrap(
                spacing: Gap.sm,
                children: [
                  for (final r in FieldRange.values)
                    ChoiceChip(
                      key: ValueKey('field-${r.name}'),
                      label: Text(_rangeText(r, l10n)),
                      selected: r == _range,
                      onSelected: ticked((_) => setState(() => _range = r)),
                    ),
                ],
              ),
            ),
            SectionLabel(l10n.statLastHeardChart),
            _Card([
              _HeardBars(
                range: _range,
                bars: [for (final b in stats.bars) b.length],
              ),
              const SizedBox(height: Gap.sm),
              Text(l10n.statChartNote, style: theme.textTheme.bodySmall),
            ]),
            SectionLabel(l10n.statKinds),
            _CountRows(
              rows: [
                for (final MapEntry(:key, :value) in stats.kinds.entries)
                  (
                    id: 'kind-${key.name}',
                    label: _kindText(key, l10n),
                    nodes: value,
                  ),
              ],
              onOpen: _openNodes,
            ),
            SectionLabel(l10n.statReach),
            _CountRows(
              rows: [
                for (final MapEntry(:key, :value) in stats.reach.entries)
                  (
                    id: 'reach-${key.name}',
                    label: _reachText(key, l10n),
                    nodes: value,
                  ),
              ],
              onOpen: _openNodes,
            ),
            SectionLabel(l10n.statDistance),
            if (stats.nearest case final near? when near.isNotEmpty) ...[
              for (final p in near) _PlacedRow(p, unit: unit),
              if (stats.farthest.isNotEmpty) ...[
                SectionLabel(l10n.statFarthest),
                for (final p in stats.farthest) _PlacedRow(p, unit: unit),
              ],
            ] else
              _Card([
                Text(here == null ? l10n.statNoPlace : l10n.statNoneWithPlace),
              ]),
            SectionLabel(l10n.statBestDirect),
            if (direct.isEmpty)
              _Card([Text(l10n.statNoneDirect)])
            else
              for (final r in direct)
                ActionRow(
                  key: ValueKey('direct-${r.node.publicKey}'),
                  icon: nodeIcon(r.node.type),
                  title: r.node.name,
                  note: timeAgo(r.at.millisecondsSinceEpoch ~/ 1000, now, l10n),
                  trailing: SnrReading(r.snr),
                  onTap: () => openStatNode(context, ref, r.node),
                ),
            SectionLabel(l10n.statNeedsLook),
            if (weak.isEmpty && stats.quietFavourites.isEmpty)
              _Card([Text(l10n.statAllWell)])
            else ...[
              for (final row in weak)
                _WeakRow(row, onTap: () => _open(const BatteryWatchScreen())),
              for (final n in stats.quietFavourites.take(10))
                ActionRow(
                  key: ValueKey('quiet-${n.publicKey}'),
                  icon: Icons.star_outline,
                  title: n.name,
                  note: l10n.statQuietFavourite(
                    timeAgo(
                      (n.heardAt?.millisecondsSinceEpoch ?? 0) ~/ 1000,
                      now,
                      l10n,
                    ),
                  ),
                  onTap: () => openStatNode(context, ref, n),
                ),
            ],
            SectionLabel(l10n.statMore),
            ActionRow(
              icon: Icons.signal_cellular_alt,
              title: l10n.statSignalTitle,
              onTap: () => _open(const SignalStatsScreen()),
            ),
            ActionRow(
              icon: Icons.graphic_eq,
              title: l10n.noiseFloorHistory,
              onTap: () => _open(const RadioNoiseScreen()),
            ),
            ActionRow(
              icon: Icons.account_tree_outlined,
              title: l10n.pathGraph,
              onTap: () => _open(const PathGraphScreen()),
            ),
            ActionRow(
              icon: Icons.menu_book_outlined,
              title: l10n.nodeJournal,
              onTap: () => _open(const NodeJournalScreen()),
            ),
          ],
        ),
      ),
    );
  }
}

String _heardText(HeardGroup g, AppLocalizations l10n) => switch (g) {
  HeardGroup.quarter => l10n.statHeard15Min,
  HeardGroup.hour => l10n.statHeardHour,
  HeardGroup.day => l10n.statHeardDay,
  HeardGroup.older => l10n.statHeardOlder,
  HeardGroup.unknown => l10n.statHeardUnknown,
};

String _rangeText(FieldRange r, AppLocalizations l10n) => switch (r) {
  FieldRange.hour => l10n.range1h,
  FieldRange.day => l10n.range24h,
  FieldRange.week => l10n.range7Days,
  FieldRange.month => l10n.timelineMonth,
  FieldRange.all => l10n.rangeAll,
};

String _kindText(NodeType t, AppLocalizations l10n) =>
    t == NodeType.unknown ? l10n.nodeioKindUnknown : nodeKind(t, l10n);

String _reachText(ReachGroup g, AppLocalizations l10n) => switch (g) {
  ReachGroup.direct => l10n.routeHops(0),
  ReachGroup.one => l10n.routeHops(1),
  ReachGroup.two => l10n.routeHops(2),
  ReachGroup.more => l10n.statThreeOrMore,
  ReachGroup.none => l10n.statNoRoute,
};

/// Opens what the app has on [node]: its details for a contact, else its
/// page in the journal.
void openStatNode(BuildContext context, WidgetRef ref, RememberedNode node) =>
    unawaited(
      showNodeDetails(context, ref, (
        publicKey: node.publicKey,
        name: node.name,
        type: node.type,
        latitude: node.position?.latitude,
        longitude: node.position?.longitude,
        lastAdvert: node.lastAdvert,
        isContact: node.isContact,
        favourite: node.favourite,
        outPathLength: node.outPathLength,
      )),
    );

/// Lines on one tile.
class _Card extends StatelessWidget {
  const _Card(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
    child: CoreTile(
      child: Padding(
        padding: const EdgeInsets.all(Gap.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

/// How many nodes there are of each sort; a tap lists them.
class _CountRows extends StatelessWidget {
  const _CountRows({required this.rows, required this.onOpen});

  final List<({String id, String label, List<RememberedNode> nodes})> rows;
  final void Function(String title, List<RememberedNode> nodes) onOpen;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
    child: CoreTile(
      child: Column(
        children: [
          for (final row in rows)
            ListTile(
              key: ValueKey('count-${row.id}'),
              title: Text(row.label),
              trailing: Text(
                '${row.nodes.length}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              onTap: row.nodes.isEmpty
                  ? null
                  : () => onOpen(row.label, row.nodes),
            ),
        ],
      ),
    ),
  );
}

class _PlacedRow extends ConsumerWidget {
  const _PlacedRow(this.placed, {required this.unit});

  final PlacedNode placed;
  final DistanceUnit unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final point = context.l10n.compassPoints.split(',')[placed.point];
    final far = shownDistance(placed.metres, unit);
    return ActionRow(
      key: ValueKey('placed-${placed.node.publicKey}'),
      icon: nodeIcon(placed.node.type),
      title: placed.node.name,
      note: placed.metres < 1 ? far : '$far $point',
      onTap: () => openStatNode(context, ref, placed.node),
    );
  }
}

class _WeakRow extends StatelessWidget {
  const _WeakRow(this.row, {required this.onTap});

  final BatteryRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ActionRow(
    key: ValueKey('weak-${row.nodeKey}'),
    icon: Icons.battery_alert,
    title: row.name,
    note: context.l10n.statWeakBattery(
      (row.summary.latest?.volts ?? 0).toStringAsFixed(2),
      (row.summary.percent ?? 0).round(),
    ),
    onTap: onTap,
  );
}

/// One bar for each stretch of time, the newest on the right.
class _HeardBars extends StatelessWidget {
  const _HeardBars({required this.range, required this.bars});

  final FieldRange range;
  final List<int> bars;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final most = bars.fold(0, math.max);
    final total = bars.fold(0, (a, b) => a + b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label: l10n.statChartSpoken(total, most),
          child: ExcludeSemantics(
            child: SizedBox(
              height: 96,
              child: CustomPaint(
                key: const ValueKey('field-bars'),
                painter: _BarPainter(
                  bars: bars,
                  bar: theme.colorScheme.primary,
                  ground: theme.colorScheme.outlineVariant,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: Gap.xs),
        ExcludeSemantics(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                l10n.statAgo(switch (range) {
                  FieldRange.all => l10n.timelineMonth,
                  _ => _rangeText(range, l10n),
                }),
                style: theme.textTheme.bodySmall,
              ),
              Text(l10n.statNow, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
        Text(l10n.statMost(most), style: theme.textTheme.bodySmall),
      ],
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({required this.bars, required this.bar, required this.ground});

  final List<int> bars;
  final Color bar;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    final most = math.max(1, bars.fold(0, math.max));
    final wide = size.width / bars.length;
    final paint = Paint()..color = bar;
    for (final (i, count) in bars.indexed) {
      if (count == 0) continue;
      // One node is always enough to see.
      final tall = math.max(3.0, count / most * (size.height - 2));
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(
            i * wide + 1,
            size.height - 1 - tall,
            math.max(1, wide - 2),
            tall,
          ),
          topLeft: const Radius.circular(2),
          topRight: const Radius.circular(2),
        ),
        paint,
      );
    }
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      Paint()..color = ground,
    );
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.bars != bars || old.bar != bar || old.ground != ground;
}

/// The nodes behind a number.
class StatNodesScreen extends ConsumerWidget {
  const StatNodesScreen({required this.title, required this.nodes, super.key});

  final String title;
  final List<RememberedNode> nodes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    final now = ref.read(safetyClockProvider)();
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView.builder(
        itemCount: nodes.length,
        itemBuilder: (context, i) {
          final n = nodes[i];
          return ListTile(
            key: ValueKey('stat-node-${n.publicKey}'),
            leading: Icon(nodeIcon(n.type)),
            title: Text(n.name),
            subtitle: Text(
              '${_kindText(n.type, l10n)} · '
              '${timeAgo((n.heardAt?.millisecondsSinceEpoch ?? 0) ~/ 1000, now, l10n)}',
            ),
            onTap: () => openStatNode(context, ref, n),
          );
        },
      ),
    );
  }
}
