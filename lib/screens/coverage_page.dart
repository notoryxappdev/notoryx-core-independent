import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/coverage_capture.dart';
import '../l10n/l10n.dart';
import 'coverage_capture_screen.dart';
import 'coverage_gaps_screen.dart';
import 'coverage_hunt_screen.dart';
import 'hexagons_screen.dart';
import 'wardrive_screen.dart';
import 'terrain_coverage_screen.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

/// The settings key of the tool shown last.
const coveragePageKey = 'coverage_page_tool';

/// The tools on the coverage page, in the order of its bar.
enum CoverageTool {
  capture,
  wardrive,
  hexagons,
  gaps,
  antenna,
  hunt;

  /// Whether it works here. Hexagons and gaps need parts browsers lack.
  bool get available => !kIsWeb || (this != hexagons && this != gaps);
}

/// Everything about coverage on one page, with a bar to switch between the
/// tools. Each is built when first opened and then kept, so switching loses
/// nothing.
class CoveragePage extends ConsumerStatefulWidget {
  const CoveragePage({super.key});

  @override
  ConsumerState<CoveragePage> createState() => _CoveragePageState();
}

class _CoveragePageState extends ConsumerState<CoveragePage>
    with SingleTickerProviderStateMixin {
  final _tools = [
    for (final t in CoverageTool.values)
      if (t.available) t,
  ];
  late final _tabs = TabController(length: _tools.length, vsync: this);
  final _opened = <CoverageTool>{};

  /// Null until the last tool used is read.
  CoverageTool? _shown;

  @override
  void initState() {
    super.initState();
    _tabs; // Made now: dispose may come before the first use.
    unawaited(_restore());
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    String? name;
    try {
      name = await ref.read(storeProvider).setting(coveragePageKey);
    } on Object {
      // Then it opens on the first one.
    }
    if (!mounted || _shown != null) return;
    final last = CoverageTool.values.asNameMap()[name];
    _show(_tools.contains(last) ? last! : CoverageTool.capture, save: false);
  }

  void _show(CoverageTool tool, {bool save = true}) {
    setState(() {
      _shown = tool;
      _opened.add(tool);
    });
    _tabs.index = _tools.indexOf(tool);
    if (save) {
      unawaited(
        ref.read(storeProvider).saveSetting(coveragePageKey, tool.name),
      );
    }
  }

  Widget _page(CoverageTool tool) => switch (tool) {
    CoverageTool.capture => const CoverageCaptureScreen(),
    CoverageTool.wardrive => const WardriveScreen(),
    CoverageTool.hexagons => HexagonsScreen(
      onGaps: () => _show(CoverageTool.gaps),
    ),
    CoverageTool.gaps => const CoverageGapsScreen(),
    CoverageTool.antenna => const TerrainCoverageScreen(),
    CoverageTool.hunt => const CoverageHuntScreen(),
  };

  static (IconData, String) _button(AppLocalizations l10n, CoverageTool tool) =>
      switch (tool) {
        CoverageTool.capture => (Icons.radar, l10n.covTabCapture),
        CoverageTool.wardrive => (Icons.directions_car_outlined, l10n.wardrive),
        CoverageTool.hexagons => (Icons.hexagon_outlined, l10n.covTabHexagons),
        CoverageTool.gaps => (Icons.signal_cellular_off, l10n.covTabGaps),
        CoverageTool.antenna => (
          Icons.landscape_outlined,
          l10n.terrainCovTitle,
        ),
        CoverageTool.hunt => (Icons.settings_input_antenna, l10n.covTabHunt),
      };

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final l10n = context.l10n;
    final shown = _shown;
    final capturing = ref.watch(
      coverageCaptureProvider.select((run) => run != null),
    );
    return CaptureLeaveGuard(
      child: Scaffold(
        body: shown == null
            ? const Center(child: CircularProgressIndicator())
            : IndexedStack(
                index: _tools.indexOf(shown),
                children: [
                  for (final t in _tools)
                    // Hidden tools stay alive but are skipped by the
                    // keyboard and stop their animations.
                    TickerMode(
                      enabled: t == shown,
                      child: ExcludeFocus(
                        excluding: t != shown,
                        child: _opened.contains(t)
                            ? _page(t)
                            : const SizedBox.shrink(),
                      ),
                    ),
                ],
              ),
        bottomNavigationBar: Material(
          elevation: 3,
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (capturing && shown != CoverageTool.capture)
                  ListTile(
                    key: const ValueKey('coverage-capture-running'),
                    dense: true,
                    leading: const Icon(Icons.fiber_manual_record),
                    title: Text(l10n.captureRunning),
                    onTap: () => _show(CoverageTool.capture),
                  ),
                TabBar(
                  controller: _tabs,
                  isScrollable: true,
                  tabAlignment: TabAlignment.center,
                  onTap: (i) => _show(_tools[i]),
                  tabs: [
                    for (final t in _tools)
                      if (_button(l10n, t) case (final icon, final name))
                        Tab(
                          key: ValueKey('coverage-${t.name}'),
                          icon: Icon(icon),
                          text: name,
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
