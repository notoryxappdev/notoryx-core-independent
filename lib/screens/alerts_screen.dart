import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/mesh_alerts.dart';
import '../app/notifications.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/choice_tile.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/core_widgets.dart';
import 'background_layer.dart';
import 'battery_watch_screen.dart';
import 'busy_channel_tile.dart';
import 'message_alert_tiles.dart';
import 'repeater_changes_screen.dart';
import 'safety_screen.dart';
import 'telemetry_screen.dart';
import 'zone_alerts_screen.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

const _cardMargin = EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm);

/// Every alert in one place. The ones about the mesh and your own radio are
/// set here; the others open the page they are part of.
class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Notifications may have been turned on or off while away.
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.invalidate(notificationsAllowedProvider),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final l10n = context.l10n;
    final small = Theme.of(context).textTheme.bodySmall;
    final settings = ref.watch(meshAlertSettingsProvider).value;
    final save = ref.read(meshAlertSettingsProvider.notifier).save;
    final allowed = ref.watch(notificationsAllowedProvider).value ?? true;
    final radioKey = ref.watch(radioKeyProvider);
    final radioName = ref.watch(radioNameProvider);
    return BackgroundLayer(
      scene: BackdropScene.more,
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.alertsTitle)),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: EdgeInsets.only(
                top: Gap.sm,
                bottom: roomUnderList(context),
              ),
              children: [
                if (!allowed)
                  GlassCard(
                    margin: _cardMargin,
                    child: ListTile(
                      leading: const Icon(Icons.notifications_off_outlined),
                      title: Text(l10n.alertsNotificationsOff),
                      subtitle: switch (ref.watch(
                        notificationSettingsProvider,
                      )) {
                        final open? => Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                            key: const ValueKey('alerts-phone-settings'),
                            onPressed: () => unawaited(
                              open().catchError(
                                (Object e) => ref
                                    .read(connectionLogProvider)
                                    .add('notification settings: $e'),
                              ),
                            ),
                            child: Text(l10n.pdevNotifySettings),
                          ),
                        ),
                        null => null,
                      },
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
                  child: Text(l10n.onlyWhileTheAppIsRunning, style: small),
                ),
                SectionLabel(l10n.toolsSectionMessages),
                const GlassCard(
                  margin: _cardMargin,
                  child: MessageAlertTiles(),
                ),
                const GlassCard(margin: _cardMargin, child: BusyChannelTile()),
                SectionLabel(l10n.alertsMesh),
                if (settings != null) ...[
                  _AlertCard(
                    title: l10n.alertBack,
                    detail: l10n.alertBackDetail,
                    on: settings.back,
                    onChanged: (on) => save(settings.copyWith(back: on)),
                    silence: ChoiceTile(
                      title: l10n.alertSilence,
                      value: settings.backAfter,
                      choices: {
                        for (final time in MeshAlertSettings.backChoices)
                          time: alertTime(l10n, time),
                      },
                      onChanged: (time) =>
                          save(settings.copyWith(backAfter: time)),
                    ),
                  ),
                  _AlertCard(
                    title: l10n.alertNew,
                    detail: l10n.alertNewDetail,
                    on: settings.newNodes,
                    onChanged: (on) => save(settings.copyWith(newNodes: on)),
                  ),
                  _AlertCard(
                    title: l10n.alertQuiet,
                    detail: l10n.alertQuietDetail,
                    on: settings.quiet,
                    onChanged: (on) => save(settings.copyWith(quiet: on)),
                    silence: ChoiceTile(
                      title: l10n.alertSilence,
                      value: settings.quietAfter,
                      choices: {
                        for (final time in MeshAlertSettings.quietChoices)
                          time: alertTime(l10n, time),
                      },
                      onChanged: (time) =>
                          save(settings.copyWith(quietAfter: time)),
                    ),
                  ),
                ],
                GlassCard(
                  margin: _cardMargin,
                  child: ListTile(
                    title: Text(l10n.alertSilent),
                    subtitle: Text(l10n.alertSilentDetail),
                  ),
                ),
                SectionLabel(l10n.alertMore),
                if (radioKey != null)
                  ActionRow(
                    title: l10n.alertSensors,
                    note: l10n.alertSensorsDetail,
                    icon: Icons.sensors,
                    onTap: () => _open(
                      TelemetryScreen(
                        nodeKey: radioKey,
                        name: radioName ?? '',
                        isSelf: true,
                      ),
                    ),
                  ),
                // Left out under the cover: it would ask for the PIN.
                if (!ref.watch(coverModeProvider))
                  ActionRow(
                    title: l10n.zoneAlerts,
                    icon: Icons.fence_outlined,
                    onTap: () => _open(const ZoneAlertsScreen()),
                  ),
                ActionRow(
                  title: l10n.sosAndCheckIns,
                  note: l10n.alertSafetyDetail,
                  icon: Icons.health_and_safety_outlined,
                  onTap: () => _open(const SafetyScreen()),
                ),
                if (!ref.watch(coverModeProvider))
                  ActionRow(
                    title: l10n.battTitle,
                    icon: Icons.battery_charging_full,
                    onTap: () => _open(const BatteryWatchScreen()),
                  ),
                ActionRow(
                  title: l10n.chgTitle,
                  icon: Icons.cell_tower,
                  onTap: () => _open(const RepeaterChangesScreen()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// An alert that can be turned on, with how long a silence it waits for.
class _AlertCard extends StatelessWidget {
  const _AlertCard({
    required this.title,
    required this.detail,
    required this.on,
    required this.onChanged,
    this.silence,
  });

  final String title;
  final String detail;
  final bool on;
  final ValueChanged<bool> onChanged;

  /// Shown while the alert is on.
  final Widget? silence;

  @override
  Widget build(BuildContext context) => GlassCard(
    margin: _cardMargin,
    child: Column(
      children: [
        SwitchListTile(
          title: Text(title),
          subtitle: Text(detail),
          value: on,
          onChanged: onChanged,
        ),
        if (on) ?silence,
      ],
    ),
  );
}
