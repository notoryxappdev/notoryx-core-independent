import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/about.dart';
import '../app/connection.dart';
import '../app/connection_history.dart';
import '../app/cover_mode.dart';
import '../app/packet_log.dart';
import '../app/radio_connector.dart';
import '../app/radio_features.dart';
import '../app/radio_stats.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../app/troubleshooting.dart' show noiseReadingLasts;
import '../data/data.dart' show ConnectedRadio;
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import '../widgets/core_widgets.dart';
import '../widgets/notice.dart';
import 'connection_log_screen.dart';
import 'help_page.dart';
import 'mesh_health_strip.dart';
import 'setting_catalog.dart';
import 'settings_screen.dart';
import 'support_file_screen.dart';
import 'troubleshooting_screen.dart';

/// Battery and storage as the connected radio gives them now.
final _powerProvider = FutureProvider.autoDispose<BatteryAndStorage?>((
  ref,
) async {
  final sync = ref.watch(
    connectionProvider.select((c) => c is Connected ? c.sync : null),
  );
  try {
    return await sync?.batteryAndStorage();
  } on RadioRequestException {
    return null;
  }
});

/// How everything is doing, on one page: the connection, the mesh, the
/// radio and what it can do, with the way to the tools that say more.
class DiagnosticsScreen extends ConsumerWidget {
  const DiagnosticsScreen({super.key});

  /// How much of the connection's history is shown.
  static const _historyShown = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final connection = ref.watch(connectionProvider);
    final key = ref.watch(radioKeyProvider) ?? '';
    final app = ref.watch(appVersionProvider).value;
    final contacts = ref.watch(contactsProvider(key)).value?.length ?? 0;
    final others = ref.watch(discoveredProvider(key)).value?.length ?? 0;
    final packets = ref.watch(packetLogProvider.select((p) => p.length));
    final history = ref.watch(connectionHistoryProvider).value ?? const [];
    final cover = ref.watch(coverModeProvider);
    // The cover shows no chats, so it counts none either.
    final channels = cover
        ? 0
        : ref.watch(channelsProvider(key)).value?.length ?? 0;
    final hidden = ref.watch(hiddenSettingsProvider);

    void open(Widget page) => unawaited(
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
    );

    return HelpPage(
      title: l10n.diagTitle,
      onRefresh: () async {
        ref
          ..invalidate(radioFeaturesProvider)
          ..invalidate(_powerProvider);
        if (connection is Connected) await connection.sync.sampleRadioStats();
      },
      children: [
        ActionRow(
          key: const ValueKey('diag-troubleshooting'),
          icon: Icons.build_outlined,
          title: l10n.trblTitle,
          note: l10n.trblNote,
          onTap: () => open(const TroubleshootingScreen()),
        ),
        // Left out under the cover: it would ask for the PIN.
        if (!cover)
          ActionRow(
            key: const ValueKey('diag-support-file'),
            icon: Icons.description_outlined,
            title: l10n.diagFile,
            note: l10n.diagFileNote,
            onTap: () => open(const SupportFileScreen()),
          ),
        SectionLabel(l10n.status),
        HelpText(l10n.diagTapCopy),
        const MeshHealthStrip(),
        _Facts([
          (
            l10n.status,
            switch (connection) {
              Connected(:final target) => switch (target) {
                BleTarget() => '${l10n.widgetConnected}, ${l10n.bluetooth}',
                UsbTarget() => '${l10n.widgetConnected}, USB',
                TcpTarget() => '${l10n.widgetConnected}, ${l10n.wifiHeader}',
                DemoTarget() => '${l10n.widgetConnected}, ${l10n.demoTitle}',
              },
              Reconnecting() => l10n.widgetReconnecting,
              Connecting() => l10n.widgetConnecting,
              _ => l10n.mqttNotConnected,
            },
          ),
          if (app != null)
            (l10n.app, l10n.versionBuild(app.version, app.build)),
          (l10n.navContacts, '$contacts'),
          (l10n.navNodes, '${contacts + others}'),
          (l10n.filterChannels, '$channels'),
          (l10n.packetsHeard, '$packets'),
        ]),
        if (connection is Connected) ...[
          SectionLabel(l10n.sectionRadio),
          _RadioFacts(connection.radio),
          SectionLabel(l10n.diagFeatures),
          HelpText(l10n.diagFeaturesNote),
          const _Features(),
        ],
        SectionLabel(l10n.diagHistory),
        if (history.isEmpty)
          HelpText(l10n.diagNoHistory)
        else ...[
          for (final event in history.reversed.take(_historyShown))
            _HistoryRow(event),
          if (!cover)
            ActionRow(
              icon: Icons.receipt_long_outlined,
              title: l10n.connectionLog,
              onTap: () => open(const ConnectionLogScreen()),
            ),
        ],
        SectionLabel(l10n.toolsSectionNetwork),
        for (final id in const [
          'noise-floor',
          'packets-heard',
          'repeater-test',
          'who-repeats-me',
        ])
          if (!hidden.contains(id))
            SettingRow(SettingEntry.tool(id, SettingGroup.diagnostics)),
      ],
    );
  }
}

/// Names and values. Tapping one copies it.
class _Facts extends StatelessWidget {
  const _Facts(this.facts);

  final List<(String, String)> facts;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
    child: CoreTile(
      child: Column(
        children: [
          for (final (name, value) in facts)
            ListTile(
              dense: true,
              title: Text(name),
              trailing: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * 0.5,
                ),
                child: Text(value, textAlign: TextAlign.end),
              ),
              onTap: () async {
                final copied = context.l10n.sarneg_copied;
                await Clipboard.setData(ClipboardData(text: '$name: $value'));
                if (context.mounted) showNotice(context, copied);
              },
            ),
        ],
      ),
    ),
  );
}

class _RadioFacts extends ConsumerWidget {
  const _RadioFacts(this.radio);

  final ConnectedRadio radio;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final self = radio.self;
    final device = radio.device;
    final power = ref.watch(_powerProvider).value;
    final stats = ref
        .watch(radioStatsHistoryProvider(radio.key))
        .value
        ?.lastOrNull;
    // An old reading would pass for how things are now.
    final fresh =
        stats != null &&
        ref
                .watch(safetyClockProvider)()
                .difference(DateTime.fromMillisecondsSinceEpoch(stats.at))
                .abs() <
            noiseReadingLasts;
    return _Facts([
      (l10n.infoModel, device.manufacturer ?? l10n.diagUnknown),
      (l10n.infoFirmware, device.firmwareVersion ?? l10n.diagUnknown),
      if (power != null) ...[
        (l10n.infoBattery, '${(power.millivolts / 1000).toStringAsFixed(2)} V'),
        if ((power.usedKb, power.totalKb) case (final used?, final total?))
          (l10n.infoStorage, l10n.storageUsed(used, total)),
      ],
      (
        l10n.loraSettings,
        '${self.frequencyMhz.toStringAsFixed(3)} MHz, '
            '${self.bandwidthKhz} kHz, SF${self.spreadingFactor}, '
            'CR 4/${self.codingRate}',
      ),
      (l10n.transmitPower, '${self.txPowerDbm} dBm'),
      (
        l10n.statsNoiseFloor,
        fresh && stats.noiseFloor != 0
            ? '${stats.noiseFloor} dBm'
            : l10n.diagUnknown,
      ),
    ]);
  }
}

class _Features extends ConsumerWidget {
  const _Features();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colours = CorePalette.of(context);
    final features = ref.watch(radioFeaturesProvider);
    final found = features.value;
    if (found == null) {
      return Padding(
        padding: const EdgeInsets.all(Gap.lg),
        child: features.isLoading
            ? const Center(child: CircularProgressIndicator())
            : Text(l10n.diagUnknown),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
      child: CoreTile(
        child: Column(
          children: [
            for (final MapEntry(key: feature, value: support) in found.entries)
              ListTile(
                key: ValueKey('feature-${feature.name}'),
                dense: true,
                leading: switch (support) {
                  FeatureSupport.supported => Icon(
                    Icons.check,
                    color: colours.signal,
                  ),
                  FeatureSupport.unsupported => Icon(
                    Icons.close,
                    color: colours.muted,
                  ),
                  FeatureSupport.unknown => Icon(
                    Icons.question_mark,
                    color: colours.muted,
                  ),
                },
                title: Text(feature.label(l10n)),
                subtitle: Text(switch (support) {
                  FeatureSupport.supported => l10n.diagYes,
                  FeatureSupport.unsupported => l10n.diagNo,
                  FeatureSupport.unknown => l10n.diagUnknown,
                }),
              ),
          ],
        ),
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow(this.event);

  final LinkEvent event;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (icon, what) = switch (event.change) {
      LinkChange.connected => (Icons.link, l10n.widgetConnected),
      LinkChange.connecting => (Icons.sync, l10n.widgetConnecting),
      LinkChange.reconnecting => (Icons.sync, l10n.widgetReconnecting),
      LinkChange.disconnected => (Icons.link_off, l10n.mqttNotConnected),
    };
    final why = switch (event.cause) {
      LinkCause.person => l10n.diagByYou,
      LinkCause.dropped => l10n.diagDropped,
      LinkCause.automatic => l10n.diagAuto,
      LinkCause.failed => l10n.diagFailed,
      LinkCause.unknown => null,
    };
    final texts = MaterialLocalizations.of(context);
    return ListTile(
      dense: true,
      leading: Icon(icon),
      title: Text(what),
      subtitle: Text(
        [
          '${texts.formatShortDate(event.at)}, '
              '${TimeOfDay.fromDateTime(event.at).format(context)}',
          ?why,
        ].join('\n'),
      ),
    );
  }
}
