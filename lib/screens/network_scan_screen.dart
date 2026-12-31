import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/network_scan.dart';
import '../app/saved_networks.dart';
import '../l10n/l10n.dart';
import '../presets/area_presets_provider.dart';
import '../presets/community_presets.dart';
import '../radio/radio.dart' show AwayReason;
import '../widgets/choice_tile.dart';
import 'area_screen.dart';
import 'away_banner.dart';
import 'network_sightings_screen.dart';
import 'saved_networks_screen.dart';

/// What to tell about [problem], with what the radio said as [detail].
String scanProblemText(
  AppLocalizations l10n,
  ScanProblem problem, [
  String? detail,
]) => switch (problem) {
  ScanProblem.noRadio => l10n.netNeedsRadio,
  ScanProblem.sos => l10n.netNotDuringSos,
  ScanProblem.trip => l10n.netNotDuringTrip,
  ScanProblem.drive => l10n.netNotDuringDrive,
  ScanProblem.stopped => l10n.scanFailed(detail ?? ''),
  ScanProblem.notRestored => l10n.netNotRestored,
};

/// Tries one network after another for repeaters and traffic.
class NetworkScanScreen extends ConsumerStatefulWidget {
  const NetworkScanScreen({super.key});

  @override
  ConsumerState<NetworkScanScreen> createState() => _NetworkScanScreenState();
}

class _NetworkScanScreenState extends ConsumerState<NetworkScanScreen> {
  bool _thorough = false;
  Duration _listen = const Duration(seconds: 45);

  /// The networks unticked, by their settings.
  final _left = <String>{};

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scan = ref.watch(networkScanProvider);
    final scanner = ref.read(networkScanProvider.notifier);
    final current = ref.watch(radioSettingsProvider);
    final blocked = ref.watch(scanBlockedProvider);
    final targets = current == null || scan.running
        ? const <ScanTarget>[]
        : scanTargets(
            current: current,
            heard: ref.watch(sightingsProvider).value ?? const [],
            saved: ref.watch(savedNetworksProvider).value ?? const [],
            presets: [
              ...?ref.watch(communityPresetsProvider).value,
              ...?ref.watch(areaPresetsProvider).value,
            ],
          );
    final chosen = [
      for (final t in targets)
        if (!_left.contains(settingsSummary(t.settings))) t,
    ];
    // About 10 seconds each to ask: settle, ping, listen.
    final each = _thorough ? _listen.inSeconds + 2 : 10;
    final minutes = (chosen.length * each / 60).ceil().clamp(1, 999);
    final notBack =
        ref.watch(awayFromHomeNetworkProvider) == AwayReason.notBack;
    // They name who is around, and so where the person was.
    final covered = ref.watch(coverModeProvider);
    final results = [if (!covered) ...scan.results]
      ..sort((a, b) {
        final byHits = b.hits.length.compareTo(a.hits.length);
        return byHits != 0 ? byHits : b.packets.compareTo(a.packets);
      });
    return Scaffold(
      appBar: AppBar(title: Text(l10n.networkScan)),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.bookmark_outline),
            title: Text(l10n.netSaved),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _push(const SavedNetworksScreen()),
          ),
          ListTile(
            leading: const Icon(Icons.history),
            title: Text(l10n.netSightings),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _push(const NetworkSightingsScreen()),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _thorough
                  ? l10n.netThoroughIntro(minutes)
                  : l10n.networkScanIntro(minutes),
            ),
          ),
          if (!scan.running) ...[
            ChoiceTile<bool>(
              title: l10n.netHow,
              value: _thorough,
              choices: {false: l10n.netQuick, true: l10n.netThorough},
              onChanged: (v) => setState(() => _thorough = v),
            ),
            if (_thorough)
              ChoiceTile<Duration>(
                title: l10n.netListenFor,
                value: _listen,
                choices: {
                  for (final d in scanListenChoices) d: '${d.inSeconds} s',
                },
                onChanged: (d) => setState(() => _listen = d),
              ),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: scan.running
                ? OutlinedButton(
                    onPressed: scanner.cancel,
                    child: Text(l10n.cancelScan),
                  )
                : FilledButton(
                    onPressed: blocked == null && chosen.isNotEmpty
                        ? () => scanner.start(
                            chosen,
                            listenOnly: _thorough ? _listen : null,
                          )
                        : null,
                    child: Text(l10n.startScan),
                  ),
          ),
          if (scan.running) ...[
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: LinearProgressIndicator(
                value: scan.total == 0 ? null : scan.done / scan.total,
              ),
            ),
            ListTile(title: Text(l10n.scanProgress(scan.done, scan.total))),
          ] else if (blocked != null)
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(scanProblemText(l10n, blocked)),
            ),
          // Here it has its own button to cancel.
          if (notBack && !scan.running) const AwayBanner(),
          if (scan.problem case final problem?
              when problem != blocked &&
                  !(notBack && problem == ScanProblem.notRestored))
            ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text(scanProblemText(l10n, problem, scan.detail)),
            ),
          for (final r in results) _ResultTile(result: r, busy: scan.running),
          if (targets.isNotEmpty)
            ExpansionTile(
              title: Text(l10n.netWhich(chosen.length, targets.length)),
              children: [
                for (final t in targets)
                  CheckboxListTile(
                    value: chosen.contains(t),
                    title: Text(_targetName(l10n, t)),
                    subtitle: Text(
                      [
                        if (t.isCurrent) l10n.netInUse,
                        if (t.source == ScanSource.heard) l10n.netHeardBefore,
                        if (t.source == ScanSource.saved) l10n.netIsSaved,
                        settingsSummary(t.settings),
                      ].join('\n'),
                    ),
                    onChanged: (on) => setState(() {
                      final id = settingsSummary(t.settings);
                      on == true ? _left.remove(id) : _left.add(id);
                    }),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

String _targetName(AppLocalizations l10n, ScanTarget t) =>
    t.name.isEmpty ? l10n.yourCurrentSettings : t.name;

/// What one network had to offer.
class _ResultTile extends ConsumerWidget {
  const _ResultTile({required this.result, required this.busy});

  final ScanResult result;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final names = <String, String>{
      for (final c
          in ref
                  .watch(contactsProvider(ref.watch(radioKeyProvider) ?? ''))
                  .value ??
              const [])
        c.publicKey: c.name,
    };
    final target = result.target;
    final hits = result.hits;
    return ListTile(
      title: Text(_targetName(l10n, target)),
      subtitle: Text(
        [
          if (target.isCurrent) l10n.netInUse,
          settingsSummary(target.settings),
          if (result.error case final error?)
            l10n.netRefused(error)
          else ...[
            hits.isEmpty
                ? l10n.noRepeatersHeard
                : l10n.repeatersHeard(
                    hits.length,
                    [
                      for (final h in hits)
                        names[h.publicKey] ??
                            h.publicKey.substring(0, 8).toUpperCase(),
                    ].join(', '),
                  ),
            if (result.packets > 0) l10n.netPackets(result.packets),
          ],
        ].join('\n'),
      ),
      isThreeLine: true,
      onTap: busy || target.isCurrent || result.error != null
          ? null
          : () => switch (target.preset) {
              final preset? => reviewArea(context, ref, preset),
              null => joinNetwork(context, ref, target.name, target.settings),
            },
    );
  }
}
