import 'package:flutter/material.dart';

import '../app/fleet.dart';
import '../app/fleet_bulk.dart';
import '../app/time_ago.dart';
import '../l10n/l10n.dart';

/// The icon and words for how a repeater is doing.
({IconData icon, String label}) fleetStatusLook(
  FleetStatus status,
  AppLocalizations l10n,
) => switch (status) {
  FleetStatus.notPolled => (
    icon: Icons.help_outline,
    label: l10n.fleetStatusNotPolled,
  ),
  FleetStatus.quiet => (
    icon: Icons.signal_wifi_off_outlined,
    label: l10n.fleetStatusQuiet,
  ),
  FleetStatus.lowBattery => (
    icon: Icons.battery_alert_outlined,
    label: l10n.fleetStatusLowBattery,
  ),
  FleetStatus.firmwareBehind => (
    icon: Icons.system_update_alt,
    label: l10n.fleetStatusFirmwareBehind,
  ),
  FleetStatus.healthy => (
    icon: Icons.check_circle_outline,
    label: l10n.fleetStatusHealthy,
  ),
};

/// Why a poll failed, as the middle of a sentence.
String fleetFailureReason(FleetFailure failure, AppLocalizations l10n) =>
    switch (failure) {
      FleetFailure.notInContacts => l10n.fleetWhyNotInContacts,
      FleetFailure.loginRefused => l10n.fleetWhyLoginRefused,
      FleetFailure.noAnswer => l10n.fleetWhyNoAnswer,
      FleetFailure.other => l10n.fleetWhyOther,
    };

/// Why a repeater couldn't be read or changed, as the middle of a
/// sentence.
String fleetProblemReason(FleetBulkProblem problem, AppLocalizations l10n) =>
    switch (problem) {
      FleetBulkProblem.notInContacts => l10n.fleetWhyNotInContacts,
      FleetBulkProblem.loginRefused => l10n.fleetWhyLoginRefused,
      FleetBulkProblem.notAdmin => l10n.fleetWhyNotAdmin,
      FleetBulkProblem.noAnswer => l10n.fleetWhyNoAnswer,
      FleetBulkProblem.refused => l10n.fleetWhyRefused,
      FleetBulkProblem.noRadio => l10n.fleetWhyNoRadio,
      FleetBulkProblem.other => l10n.fleetWhyOther,
    };

/// How long something has been running, such as `3 d 4 h`.
String fleetDuration(int seconds) {
  final d = Duration(seconds: seconds);
  if (d.inDays > 0) return '${d.inDays} d ${d.inHours % 24} h';
  if (d.inHours > 0) return '${d.inHours} h ${d.inMinutes % 60} min';
  if (d.inMinutes > 0) return '${d.inMinutes} min';
  return '${d.inSeconds} s';
}

/// One repeater: its name, how it is doing, and what it last reported.
class FleetHealthCard extends StatelessWidget {
  const FleetHealthCard({
    required this.repeater,
    required this.status,
    required this.now,
    this.lastHeard,
    this.onTap,
    super.key,
  });

  final FleetRepeater repeater;
  final FleetStatus status;
  final DateTime now;

  /// When it was last heard, by a poll or an advert.
  final DateTime? lastHeard;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final h = repeater.health;
    final look = fleetStatusLook(status, l10n);
    final trouble =
        status == FleetStatus.quiet || status == FleetStatus.lowBattery;
    final heard = lastHeard;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(repeater.label, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(
                    look.icon,
                    size: 20,
                    color: trouble ? theme.colorScheme.error : null,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      look.label,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: trouble ? theme.colorScheme.error : null,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _Reading(l10n.infoBattery, switch (h.batteryVolts) {
                null => null,
                final v => '${v.toStringAsFixed(2)} V',
              }),
              _Reading(
                l10n.noiseFloor,
                h.noiseFloor == null ? null : '${h.noiseFloor} dBm',
              ),
              _Reading(
                l10n.fleetLastSnr,
                h.snr == null ? null : 'SNR ${h.snr!.toStringAsFixed(1)} dB',
              ),
              _Reading(
                l10n.statUpFor,
                h.upSeconds == null ? null : fleetDuration(h.upSeconds!),
              ),
              _Reading(l10n.fleetFirmware, h.firmware),
              _Reading(
                l10n.neighbors,
                h.neighbours == null ? null : '${h.neighbours}',
              ),
              _Reading(
                l10n.fleetLastHeard,
                heard == null
                    ? l10n.never
                    : timeAgo(heard.millisecondsSinceEpoch ~/ 1000, now, l10n),
              ),
              if (h.failure case final failure?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    l10n.fleetPollFailed(fleetFailureReason(failure, l10n)),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Reading extends StatelessWidget {
  const _Reading(this.label, this.value);

  final String label;

  /// Null when it isn't known yet.
  final String? value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value ?? context.l10n.fleetNotKnown,
            textAlign: TextAlign.end,
          ),
        ),
      ],
    ),
  );
}
