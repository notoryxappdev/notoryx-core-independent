import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../app/connection.dart';
import '../app/troubleshooting.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/core_widgets.dart';
import 'area_screen.dart';
import 'connect_screen.dart';
import 'help_page.dart';
import 'nodes_tab.dart';
import 'radio_noise_screen.dart';
import 'repeater_test_screen.dart';
import 'route_screen.dart';

/// Opens this app's page in the phone's settings. Tests replace this.
final phoneSettingsProvider = Provider<Future<void> Function()>(
  (ref) => Geolocator.openAppSettings,
);

String troubleTitle(AppLocalizations l10n, Trouble trouble) =>
    switch (trouble) {
      Trouble.notDelivered => l10n.trblNotDelivered,
      Trouble.cannotConnect => l10n.trblNoConnect,
      Trouble.hearNobody => l10n.trblNobody,
    };

/// Opens the checks for [trouble].
Future<void> openTrouble(BuildContext context, Trouble trouble) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => TroubleScreen(trouble)));

/// The three problems to choose from.
class TroubleshootingScreen extends StatelessWidget {
  const TroubleshootingScreen({super.key});

  @override
  Widget build(BuildContext context) => HelpPage(
    title: context.l10n.trblTitle,
    children: [
      for (final (trouble, icon) in const [
        (Trouble.notDelivered, Icons.sms_failed_outlined),
        (Trouble.cannotConnect, Icons.bluetooth_disabled),
        (Trouble.hearNobody, Icons.hearing_disabled),
      ])
        ActionRow(
          key: ValueKey('trouble-${trouble.name}'),
          icon: icon,
          title: troubleTitle(context.l10n, trouble),
          onTap: () => unawaited(openTrouble(context, trouble)),
        ),
    ],
  );
}

/// The checks for one problem, each with what was found and the way to put
/// it right.
class TroubleScreen extends ConsumerWidget {
  const TroubleScreen(this.trouble, {super.key});

  final Trouble trouble;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final checks = ref.watch(troubleChecksProvider(trouble));
    Future<void> again() => ref.refresh(troubleChecksProvider(trouble).future);
    final found = checks.value;
    final start = found == null ? null : startHere(found);
    return HelpPage(
      title: troubleTitle(l10n, trouble),
      actions: [
        IconButton(
          tooltip: l10n.reachCheckNow,
          icon: const Icon(Icons.refresh),
          onPressed: checks.isLoading ? null : () => unawaited(again()),
        ),
      ],
      onRefresh: again,
      children: [
        if (found == null)
          Padding(
            padding: const EdgeInsets.all(32),
            child: checks.hasError
                ? Text(l10n.diagFailed, textAlign: TextAlign.center)
                : const Center(child: CircularProgressIndicator()),
          )
        else ...[
          if (!found.any((c) => c.state == CheckState.problem))
            HelpText(l10n.trblNoProblem),
          for (final check in found)
            _CheckCard(check: check, start: check.id == start),
        ],
      ],
    );
  }
}

class _CheckCard extends ConsumerWidget {
  const _CheckCard({required this.check, required this.start});

  final TroubleCheck check;

  /// Whether this is the one to look at first.
  final bool start;

  String _title(AppLocalizations l10n) => switch (check.id) {
    CheckId.connected => l10n.trblConnected,
    CheckId.route => l10n.trblRoute,
    CheckId.heardLately => l10n.trblHeard,
    CheckId.inRange => l10n.trblInRange,
    CheckId.bluetooth => l10n.trblBt,
    CheckId.otherApp => l10n.trblOtherApp,
    CheckId.nearby => l10n.trblNearby,
    CheckId.otherLink => l10n.trblOtherLink,
    CheckId.noise => l10n.trblNoise,
    CheckId.area => l10n.trblArea,
    CheckId.antenna => l10n.trblAntenna,
  };

  /// What was found, or what to do. Null when there is nothing to add.
  String? _detail(AppLocalizations l10n) {
    final names = check.names.take(5).join(', ');
    return switch ((check.id, check.state)) {
      (CheckId.route || CheckId.heardLately, CheckState.unknown) =>
        l10n.trblNoOne,
      (CheckId.route, CheckState.problem) => l10n.trblRouteBad(names),
      (CheckId.heardLately, CheckState.problem) => l10n.trblHeardBad(names),
      (CheckId.inRange, CheckState.problem) => l10n.trblInRangeBad,
      (CheckId.bluetooth, CheckState.problem) =>
        check.denied ? l10n.trblBtDenied : l10n.trblBtOff,
      (CheckId.otherApp, CheckState.unknown) => l10n.trblOtherAppHow,
      (CheckId.nearby, CheckState.unknown) => l10n.trblNearbyHow,
      (CheckId.otherLink, CheckState.unknown) => l10n.trblOtherLinkHow,
      (CheckId.noise, CheckState.problem) => l10n.trblNoiseBad(check.value!),
      (CheckId.noise, CheckState.ok) => '${check.value} dBm',
      (CheckId.area, CheckState.problem) =>
        '${check.value}. ${l10n.trblAreaBad}',
      (CheckId.area, CheckState.ok) => check.value,
      (CheckId.area, CheckState.unknown) => l10n.trblAreaNone,
      (CheckId.antenna, _) => l10n.trblAntennaHow,
      _ => null,
    };
  }

  /// Where to put it right, for what isn't in order.
  ({String label, void Function() go})? _fix(
    BuildContext context,
    WidgetRef ref,
  ) {
    if (check.state == CheckState.ok) return null;
    final l10n = context.l10n;
    final connected = ref.watch(connectionProvider) is Connected;
    void open(Widget page) => unawaited(
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
    );
    return switch (check.id) {
      CheckId.connected || CheckId.otherLink => (
        label: l10n.connectARadio,
        go: () => open(const ConnectScreen()),
      ),
      CheckId.route when check.contact != null => (
        label: l10n.routeButton,
        go: () => open(RouteScreen(contact: check.contact!)),
      ),
      CheckId.heardLately when check.state == CheckState.problem => (
        label: l10n.navNodes,
        go: () => open(const _NodesPage()),
      ),
      CheckId.inRange when connected => (
        label: l10n.nearbyRepeaterTest,
        go: () => open(const RepeaterTestScreen()),
      ),
      CheckId.bluetooth => (
        label: l10n.trblPhoneSettings,
        go: () => unawaited(ref.read(phoneSettingsProvider)()),
      ),
      CheckId.noise when connected => (
        label: l10n.noiseFloorHistory,
        go: () => open(const RadioNoiseScreen()),
      ),
      CheckId.area => (
        label: l10n.localMeshSettings,
        go: () => open(const AreaScreen()),
      ),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colours = CorePalette.of(context);
    // Never by colour alone: the icon and the words say it too.
    final (icon, colour, word) = switch (check.state) {
      CheckState.ok => (Icons.check_circle, colours.signal, l10n.trblOk),
      CheckState.problem => (Icons.error, colours.alert, l10n.trblProblem),
      CheckState.unknown => (
        Icons.help_outline,
        colours.muted,
        l10n.trblUnknown,
      ),
    };
    final fix = _fix(context, ref);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
      child: CoreTile(
        child: Column(
          key: ValueKey('check-${check.id.name}'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              leading: Icon(icon, color: colour),
              title: Text(_title(l10n)),
              subtitle: Text([word, ?_detail(l10n)].join('\n')),
              trailing: start
                  ? Text(
                      l10n.trblStart,
                      style: TextStyle(
                        color: colours.ink,
                        fontWeight: FontWeight.w700,
                      ),
                    )
                  : null,
            ),
            if (fix != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.md),
                child: OutlinedButton(
                  onPressed: fix.go,
                  child: Text(fix.label),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The list of nodes as a page of its own.
class _NodesPage extends ConsumerWidget {
  const _NodesPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.navNodes)),
    body: NodesTab(radioKey: ref.watch(radioKeyProvider) ?? ''),
  );
}
