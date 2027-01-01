import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/hop_names.dart';
import '../app/path_days.dart';
import '../app/path_flow.dart';
import '../app/path_graph.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../data/data.dart';
import '../l10n/l10n.dart';
import 'network_diagram.dart';
import 'path_flow_screen.dart';
import 'path_map_screen.dart';
import 'typed_trace_screen.dart';
import '../widgets/light_tap.dart';
import '../widgets/empty_note.dart';
import '../app/troubleshooting.dart' show Trouble;
import 'troubleshooting_screen.dart';

/// How the paths are shown.
enum _View { list, busiest, network }

/// Every path heard, grouped by the repeater it reached you through, as a
/// ranking of the busiest repeaters, or drawn as rings around you.
class PathGraphScreen extends ConsumerStatefulWidget {
  const PathGraphScreen({super.key});

  @override
  ConsumerState<PathGraphScreen> createState() => _PathGraphScreenState();
}

class _PathGraphScreenState extends ConsumerState<PathGraphScreen> {
  _View _view = _View.list;
  PathPeriod _period = PathPeriod.all;

  @override
  Widget build(BuildContext context) {
    final radioKey = ref.watch(radioKeyProvider) ?? '';
    final all = ref.watch(heardPathsProvider(radioKey)).value ?? const [];
    final now = ref.watch(safetyClockProvider)();
    // Counted by the day only for the shorter periods.
    final days = _period == PathPeriod.all || ref.watch(coverModeProvider)
        ? null
        : ref.watch(pathDaysProvider(radioKey)).value;
    final paths = _period == PathPeriod.all
        ? all
        : days?.rows(radioKey, _period, now) ?? const <HeardPathRow>[];
    final since = days?.startsLate(_period, now);
    final name = hopNamer(ref, radioKey, onlineLabel: context.l10n.foundOnline);
    final direct = directRepeaters(paths);
    final ranking = _view == _View.busiest
        ? busiest(paths)
        : const <BusyRepeater>[];
    void flow(String hash) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PathFlowScreen(radioKey: radioKey, hash: hash, paths: paths),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.pathGraph),
        actions: [
          IconButton(
            tooltip: context.l10n.ttraceTitle,
            icon: const Icon(Icons.keyboard_alt_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const TypedTraceScreen()),
            ),
          ),
          IconButton(
            tooltip: context.l10n.clearPaths,
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: all.isEmpty
                ? null
                : () async {
                    final days = ref.read(pathDaysProvider(radioKey).notifier);
                    await clearHeardPaths(ref.read(databaseProvider), radioKey);
                    await days.clear();
                  },
          ),
        ],
      ),
      body: RefreshIndicator(
        // Not the counts by day: those are saved only now and then, and
        // reading them again would lose the newest.
        onRefresh: () async {
          ref.invalidate(heardPathsProvider(radioKey));
          await ref.read(heardPathsProvider(radioKey).future);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(context.l10n.pathGraphIntro),
            ),
            if (all.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final period in PathPeriod.values)
                      ChoiceChip(
                        key: ValueKey('path-${period.name}'),
                        label: Text(switch (period) {
                          PathPeriod.today => context.l10n.rangeToday,
                          PathPeriod.week => context.l10n.grepPathWeek(
                            pathDaysKept,
                          ),
                          PathPeriod.all => context.l10n.grepPathAll,
                        }),
                        selected: _period == period,
                        onSelected: ticked(
                          (_) => setState(() => _period = period),
                        ),
                      ),
                  ],
                ),
              ),
            if (since != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  context.l10n.grepPathSince(
                    MaterialLocalizations.of(context)
                        .formatMediumDate(DateTime.parse(since)),
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (direct.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: SegmentedButton<_View>(
                  key: const Key('path-view'),
                  segments: [
                    ButtonSegment(
                      value: _View.list,
                      icon: const Icon(Icons.list),
                      label: Text(context.l10n.pathViewList),
                    ),
                    ButtonSegment(
                      value: _View.busiest,
                      icon: const Icon(Icons.bar_chart),
                      label: Text(context.l10n.grepPathBusiest),
                    ),
                    ButtonSegment(
                      value: _View.network,
                      icon: const Icon(Icons.hub_outlined),
                      label: Text(context.l10n.pathViewNetwork),
                    ),
                  ],
                  selected: {_view},
                  onSelectionChanged: (v) => setState(() => _view = v.first),
                ),
              ),
            if (direct.isEmpty)
              EmptyNote(
                inList: true,
                icon: Icons.route_outlined,
                title: all.isEmpty
                    ? context.l10n.noPathsYet
                    : context.l10n.grepPathNone,
                actions: [
                  if (all.isEmpty)
                    OutlinedButton(
                      onPressed: () => openTrouble(context, Trouble.hearNobody),
                      child: Text(context.l10n.trblNobody),
                    ),
                ],
              )
            else if (_view == _View.busiest)
              for (final r in ranking)
                PassedOnTile(
                  name: name(r.hash),
                  count: r.passed,
                  outOf: ranking.first.passed,
                  onTap: () => flow(r.hash),
                )
            else if (_view == _View.network)
              _NetworkView(
                net: pathNetwork(paths),
                label: (id) => id == networkSelf ? context.l10n.you : name(id),
                onOpen: flow,
              )
            else
              ListTile(
                title: Text(
                  context.l10n.heardDirectly,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            for (final r
                in _view == _View.list ? direct : const <DirectRepeater>[])
              ExpansionTile(
                leading: const Icon(Icons.cell_tower),
                title: Text(name(r.hash)),
                subtitle: Text(
                  r.averageSnr == null
                      ? context.l10n.heardTimesNoSnr(r.heard)
                      : context.l10n.heardTimes(
                          r.heard,
                          r.averageSnr!.toStringAsFixed(1),
                        ),
                ),
                children: [
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.swap_horiz),
                    title: Text(context.l10n.grepPathFlow),
                    onTap: () => flow(r.hash),
                  ),
                  for (final p in r.paths)
                    ListTile(
                      dense: true,
                      title: Text(
                        [
                          for (final h in pathHops(p.hops)) name(h),
                          context.l10n.you,
                        ].join(' → '),
                      ),
                      trailing: Text('×${p.count}'),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PathMapScreen(
                            radioKey: radioKey,
                            title: context.l10n.animTitle,
                            paths: [pathHops(p.hops)],
                            // The first repeater is as far back as it's known.
                            start: (label: context.l10n.animSomeone, at: null),
                            end: (
                              label: context.l10n.yourRadio,
                              at: radioSpot(ref.read(connectionProvider)),
                            ),
                            estimate: true,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _NetworkView extends StatelessWidget {
  const _NetworkView({
    required this.net,
    required this.label,
    required this.onOpen,
  });

  final PathNetwork net;
  final String Function(String id) label;

  /// Opens what went through a repeater.
  final void Function(String id) onOpen;

  void _show(BuildContext context, String id) {
    final n = net.nodes[id]!;
    final l = context.l10n;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l.networkDot(label(id), n.ring, n.relayed)),
          action: SnackBarAction(
            label: l.grepPathFlow,
            onPressed: () => onOpen(id),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final size = Size(box.maxWidth, box.maxWidth.clamp(220, 520));
              final layout = layoutNetwork(net, size);
              return Semantics(
                label: context.l10n.networkSemantics(
                  net.nodes.length - 1,
                  layout.rings,
                ),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) {
                    final id = layout.hit(d.localPosition);
                    if (id != null && id != networkSelf) _show(context, id);
                  },
                  child: SizedBox.fromSize(
                    key: const Key('path-network'),
                    size: size,
                    child: CustomPaint(
                      painter: NetworkPainter(
                        net: net,
                        layout: layout,
                        scheme: scheme,
                        labelStyle:
                            (Theme.of(context).textTheme.labelSmall ??
                                    const TextStyle())
                                .copyWith(
                                  color: scheme.onSurface,
                                  fontWeight: FontWeight.w700,
                                ),
                        label: label,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          Text(
            context.l10n.networkHint,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
