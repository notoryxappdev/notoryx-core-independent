import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/battery_level.dart';
import '../app/cover_mode.dart';
import '../app/connection.dart';
import '../app/packet_log.dart';
import '../app/path_graph.dart';
import '../app/quiet_call.dart';
import '../app/radio_connector.dart';
import '../app/radio_stats.dart';
import '../app/safety.dart';
import '../app/telemetry.dart';
import '../app/whats_new.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/core_widgets.dart';
import '../widgets/radio_hero_card.dart';
import 'chats_tab.dart';
import 'connect_screen.dart';
import 'coverage_page.dart';
import 'getting_started_card.dart';
import 'manage_actions.dart';
import 'mesh_health_strip.dart';
import 'own_status_strip.dart';
import 'path_graph_screen.dart';
import 'radio_noise_screen.dart';
import 'radios_screen.dart';
import 'repeater_test_screen.dart';
import 'settings_screen.dart';
import 'sos_ask.dart';
import 'updates_screen.dart';
import 'safety_screen.dart';
import 'search_screen.dart';
import 'telemetry_screen.dart';
import 'timeline_screen.dart';
import 'trip_hub_screen.dart';
import 'who_repeats_me_screen.dart';
import '../app/mesh_alerts.dart' show silentLinkProvider;

void _open(BuildContext context, Widget page) => unawaited(
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
);

/// The first tab: the radio at a glance, then the things done most, then
/// who is around and the tools for the field.
class HomeTab extends ConsumerWidget {
  const HomeTab({
    super.key,
    required this.radioKey,
    required this.radioName,
    required this.onShowNodes,
    required this.onShowChats,
  });

  final String radioKey;
  final String radioName;
  final VoidCallback onShowNodes;
  final VoidCallback onShowChats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connection = ref.watch(connectionProvider);
    final online = connection is Connected;
    final main = [
      _Hero(radioKey: radioKey, radioName: radioName),
      if (!online && connection is! Reconnecting && connection is! Connecting)
        ActionRow(
          key: const ValueKey('home-connect'),
          icon: Icons.bluetooth_searching_rounded,
          title: context.l10n.connect,
          note: savedViewNote(context, connection),
          onTap: () => _open(context, const ConnectScreen()),
        ),
      _KnownNodes(radioKey: radioKey, onTap: onShowNodes),
      if (online)
        _QuickRow(
          radioKey: radioKey,
          onShowNodes: onShowNodes,
          onShowChats: onShowChats,
        ),
      _SafetyBlock(radioKey: radioKey),
      const MeshHealthStrip(),
      const AppUpdateNote(),
      OwnStatusStrip(radioKey: radioKey, radioName: radioName),
    ];
    final around = [
      _NearbyRepeaters(radioKey: radioKey),
      const _Trip(),
      const _FieldTools(),
    ];
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          // Stays put: Radio settings and Connect are always in reach.
          const _Header(),
          const RadioSwitcher(),
          Expanded(
            child: LayoutBuilder(
              builder: (context, room) => ListView(
                key: const ValueKey('home-tab'),
                padding: EdgeInsets.only(bottom: roomUnderList(context)),
                children: [
                  const GettingStartedCard(),
                  if (room.maxWidth >= wideLayout)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 6, child: Column(children: main)),
                        Expanded(flex: 5, child: Column(children: around)),
                      ],
                    )
                  else ...[
                    ...main,
                    ...around,
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Why no radio is attached, in a sentence.
String savedViewNote(BuildContext context, RadioConnectionState connection) =>
    switch (connection) {
      _ when databaseSetAside => context.l10n.earlierChatsSetAside,
      ViewingSaved(radioKey: '') => context.l10n.noRadioYetConnect,
      ViewingSaved(:final error?) => connectionErrorText(context.l10n, error),
      _ => context.l10n.noRadioConnectedReadOnly,
    };

class _Header extends ConsumerWidget {
  const _Header();

  /// Asks first: the button sits next to search and the settings.
  Future<void> _disconnect(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(connectionProvider.notifier);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.uishDisconnectTitle),
        content: Text(context.l10n.uishDisconnectBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('home-disconnect-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.disconnect),
          ),
        ],
      ),
    );
    if (sure ?? false) await controller.disconnect();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final saved = ref.watch(connectionProvider) is ViewingSaved;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.xs, Gap.xs, Gap.xs),
      child: Row(
        children: [
          const NotoryxMark(),
          const SizedBox(width: Gap.sm),
          Expanded(
            child: Text(
              'NOTORYX',
              style: CorePalette.mono(weight: FontWeight.w700, color: p.ink),
            ),
          ),
          IconButton(
            tooltip: l10n.searchMessages,
            icon: const Icon(Icons.search),
            onPressed: () => _open(
              context,
              SearchScreen(radioKey: ref.read(radioKeyProvider) ?? ''),
            ),
          ),
          IconButton(
            tooltip: l10n.setgTitle,
            icon: Badge(
              isLabelVisible: ref.watch(newsUnreadProvider).value ?? false,
              child: const Icon(Icons.tune),
            ),
            onPressed: () => _open(context, const SettingsScreen()),
          ),
          if (saved)
            IconButton(
              tooltip: l10n.connectARadio,
              icon: const Icon(Icons.link),
              onPressed: () => _open(context, const ConnectScreen()),
            )
          else ...[
            IconButton(
              tooltip: l10n.connTitle,
              icon: const Icon(Icons.settings_input_antenna),
              onPressed: () => _open(context, const ConnectScreen()),
            ),
            IconButton(
              tooltip: l10n.disconnect,
              icon: const Icon(Icons.link_off),
              onPressed: () => unawaited(_disconnect(context, ref)),
            ),
          ],
        ],
      ),
    );
  }
}

class _Hero extends ConsumerWidget {
  const _Hero({required this.radioKey, required this.radioName});

  final String radioKey;
  final String radioName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final connection = ref.watch(connectionProvider);
    final online = connection is Connected;
    final quiet = online && ref.watch(silentLinkProvider);
    final volts = batteryVolts(
      ref.watch(latestTelemetryProvider(radioKey)).value?[radioKey],
    );
    final packet = ref.watch(packetLogProvider).lastOrNull;
    // Until something is heard, the radio's own last figures.
    final stats = ref
        .watch(radioStatsHistoryProvider(radioKey))
        .value
        ?.lastOrNull;
    final nodes =
        (ref.watch(contactsProvider(radioKey)).value?.length ?? 0) +
        (ref.watch(discoveredProvider(radioKey)).value?.length ?? 0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.xs, Gap.lg, Gap.sm),
      child: RadioHeroCard(
        name: radioName.isEmpty ? l10n.widgetNoRadio : radioName,
        status: switch (connection) {
          Connected(:final target) when quiet => l10n.uishHeroQuiet(
            _link(target),
          ),
          Connected(:final target) => l10n.heroLive(_link(target)),
          Reconnecting() => l10n.widgetReconnecting,
          Connecting() => l10n.widgetConnecting,
          _ => l10n.heroOffline,
        },
        online: online,
        quiet: quiet,
        nodes: nodes,
        volts: online ? volts : null,
        percent: online && volts != null
            ? batteryPercent(
                volts,
                ref.watch(ownBatteryTypeProvider(radioKey)).value,
              )
            : null,
        snr: online ? packet?.snr ?? stats?.lastSnr : null,
        rssi: online ? packet?.rssi ?? stats?.lastRssi : null,
        beat: packet?.at,
        onTap: radioKey.isEmpty
            ? null
            : () => _open(
                context,
                TelemetryScreen(
                  nodeKey: radioKey,
                  name: radioName,
                  isSelf: true,
                ),
              ),
      ),
    );
  }

  static String _link(RadioTarget target) => switch (target) {
    BleTarget() => 'BLE',
    UsbTarget() => 'USB',
    TcpTarget() => 'TCP',
    DemoTarget() => 'DEMO',
  };
}

class _KnownNodes extends ConsumerWidget {
  const _KnownNodes({required this.radioKey, required this.onTap});

  final String radioKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final contacts = ref.watch(contactsProvider(radioKey)).value ?? const [];
    if (contacts.isEmpty) return const SizedBox.shrink();
    int count(NodeType type) =>
        contacts.where((c) => c.type == type.value).length;
    final max = switch (ref.watch(connectionProvider)) {
      Connected(:final radio) => radio.device.maxContacts,
      _ => null,
    };
    return ActionRow(
      key: const ValueKey('home-known-nodes'),
      icon: Icons.hub_outlined,
      title: [
        (l10n.filterPeople, count(NodeType.chat)),
        (l10n.filterRepeaters, count(NodeType.repeater)),
        (l10n.filterRooms, count(NodeType.room)),
        // Joined so a line never breaks between a kind and its number.
      ].where((g) => g.$2 > 0).map((g) => '${g.$1}\u00A0${g.$2}').join(' · '),
      note: max == null || max == 0
          ? null
          : l10n.contactsOfMax(contacts.length, max),
      onTap: onTap,
    );
  }
}

/// The everyday actions in one row: announce this radio, open its first
/// channel, and look at the nodes.
class _QuickRow extends ConsumerWidget {
  const _QuickRow({
    required this.radioKey,
    required this.onShowNodes,
    required this.onShowChats,
  });

  final String radioKey;
  final VoidCallback onShowChats;
  final VoidCallback onShowNodes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final channels = ref.watch(channelsProvider(radioKey)).value;
    final channel = channels?.where((c) => c.slot == 0).firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.xs, Gap.lg, 0),
      child: TileGrid(
        columns: 3,
        children: [
          _QuickTile(
            key: const ValueKey('home-announce'),
            icon: Icons.campaign_rounded,
            label: l10n.homeAnnounce,
            onTap: () => showAdvertChoice(context, ref),
          ),
          if (channel != null)
            _QuickTile(
              key: const ValueKey('home-channel'),
              icon: Icons.forum_rounded,
              label: channel.name,
              onTap: () => openThread(
                context,
                thread: Threads.channel(channel.slot),
                title: channel.name,
                isChannel: true,
              ),
            )
          else if (channels != null)
            _QuickTile(
              key: const ValueKey('home-channels'),
              icon: Icons.forum_rounded,
              label: l10n.chatsTitle,
              onTap: onShowChats,
            ),
          _QuickTile(
            key: const ValueKey('home-nodes'),
            icon: Icons.radar_rounded,
            label: l10n.navNodes,
            onTap: onShowNodes,
          ),
        ],
      ),
    );
  }
}

class _QuickTile extends StatelessWidget {
  const _QuickTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    return Semantics(
      button: true,
      child: CoreTile(
        radius: 22,
        strength: 0.08,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 15),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: Gap.sm,
            children: [
              Icon(icon, color: p.ink, size: 26),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: p.ink,
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The SOS button and Check in, with who they go to.
class _SafetyBlock extends ConsumerWidget {
  const _SafetyBlock({required this.radioKey});

  final String radioKey;

  Future<void> _send(
    BuildContext context,
    WidgetRef ref,
    Future<bool> Function(Safety safety) action,
    String done,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.l10n.theRadioCouldNotSendIt;
    final away = context.l10n.netHelpAwayBody;
    var said = done;
    try {
      if (!await action(ref.read(safetyProvider.notifier))) said = away;
    } on SafetyException catch (e) {
      said = e.message;
    } on RadioRequestException {
      said = failed;
    }
    messenger.showSnackBar(SnackBar(content: Text(said)));
  }

  /// The SOS with nobody chosen yet: who gets it is picked first.
  Future<void> _firstSos(BuildContext context, WidgetRef ref) async {
    final to = await chooseSosRecipient(context);
    if (to == null || !context.mounted) return;
    final log = ref.read(connectionLogProvider);
    await _send(
      context,
      ref,
      (safety) => sendFirstSos(
        safety,
        to,
        send: ref.read(openedSosProvider.notifier).send,
        onError: (e) => log.add('keeping the main chat: $e'),
      ),
      context.l10n.sosSentTo(to.name, ref.read(sosRepeatProvider).inMinutes),
    );
  }

  Future<void> _checkIn(BuildContext context, WidgetRef ref, String who) async {
    final l10n = context.l10n;
    final kind = await showModalBottomSheet<CheckInKind>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final kind in CheckInKind.values)
              ListTile(
                key: ValueKey('check-in-${kind.name}'),
                leading: const Icon(Icons.check_circle_outline),
                title: Text(kind.shown(l10n)),
                onTap: () => Navigator.pop(sheet, kind),
              ),
          ],
        ),
      ),
    );
    if (kind == null || !context.mounted) return;
    await _send(
      context,
      ref,
      (safety) => safety.checkIn(kind),
      l10n.checkInSent(who, kind.shown(l10n)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final online = ref.watch(connectionProvider) is Connected;
    final safety = ref.watch(shownSafetyProvider);
    final names = {
      for (final c in ref.watch(channelsProvider(radioKey)).value ?? const [])
        Threads.channel(c.slot): c.name,
      for (final c in ref.watch(contactsProvider(radioKey)).value ?? const [])
        Threads.direct(c.publicKey): c.name,
    };
    final who = safety.recipients.map((t) => names[t]).nonNulls.join(', ');
    final ready = safety.recipients.isNotEmpty;
    // With nobody chosen yet, this leads to choosing who, not to a dead end.
    void choose() => _open(context, const SafetyScreen());
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.md, Gap.lg, Gap.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!safety.sosActive)
            HoldToSendButton(
              key: const ValueKey('home-sos'),
              label: l10n.holdForSos,
              who: ready ? who : null,
              enabled: online,
              onSend: () => ready
                  ? _send(
                      context,
                      ref,
                      (_) => ref.read(openedSosProvider.notifier).send(),
                      l10n.sosSentTo(
                        who,
                        ref.read(sosRepeatProvider).inMinutes,
                      ),
                    )
                  : unawaited(_firstSos(context, ref)),
            ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const ValueKey('home-check-in'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              backgroundColor: p.glass(0.07),
            ),
            onPressed: !online
                ? null
                : ready
                ? () => _checkIn(context, ref, who)
                : choose,
            icon: const Icon(Icons.check_circle_outline, size: 20),
            label: Text(l10n.homeCheckIn),
          ),
          const SizedBox(height: Gap.sm),
          Text(
            !online
                ? l10n.connectRadioToSend
                : ready
                ? l10n.homeSosHint(who)
                : l10n.chooseMainChatFirst,
            style: TextStyle(color: p.muted, fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}

/// Up to three repeaters this radio hears directly, best signal first.
class _NearbyRepeaters extends ConsumerWidget {
  const _NearbyRepeaters({required this.radioKey});

  final String radioKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final online = ref.watch(connectionProvider) is Connected;
    final now = ref.read(safetyClockProvider)();
    final paths = ref.watch(heardPathsProvider(radioKey)).value ?? const [];
    final best = nearestRepeaters(paths, now);
    final repeaters = [
      for (final c in ref.watch(contactsProvider(radioKey)).value ?? const [])
        if (c.type == NodeType.repeater.value)
          (name: c.name as String, publicKey: c.publicKey as String),
    ];
    return Column(
      children: [
        SectionLabel(l10n.homeBestRepeaters),
        if (best.isEmpty)
          ActionRow(
            key: const ValueKey('home-no-repeaters'),
            title: l10n.homeNoRepeatersYet,
            titleColour: CorePalette.of(context).muted,
            note: online ? l10n.homeFindRepeaters : null,
            onTap: online
                ? () => _open(context, const RepeaterTestScreen())
                : null,
          ),
        for (final r in best)
          ActionRow(
            icon: Icons.cell_tower_rounded,
            title: hopName(r.hash, repeaters),
            trailing: SnrReading(r.averageSnr!),
            onTap: () => _open(context, const WhoRepeatsMeScreen()),
          ),
      ],
    );
  }
}

/// The repeaters heard directly in the day before [now], best average
/// signal first, at most [count].
List<DirectRepeater> nearestRepeaters(
  List<HeardPathRow> paths,
  DateTime now, {
  int count = 3,
}) {
  final since = now.subtract(const Duration(days: 1)).millisecondsSinceEpoch;
  final heard = directRepeaters([
    for (final p in paths)
      if (p.lastAt >= since) p,
  ]).where((r) => r.averageSnr != null).toList();
  heard.sort((a, b) => b.averageSnr!.compareTo(a.averageSnr!));
  return heard.take(count).toList();
}

class _Trip extends ConsumerWidget {
  const _Trip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final safety = ref.watch(safetyProvider).value ?? const SafetyState();
    final online = ref.watch(connectionProvider) is Connected;
    String time(DateTime t) => TimeOfDay.fromDateTime(t).format(context);
    return Column(
      children: [
        SectionLabel(l10n.homeTrip),
        ActionRow(
          key: const ValueKey('home-safety'),
          icon: Icons.health_and_safety_outlined,
          title: l10n.safety,
          note: switch (safety) {
            SafetyState(timerOn: true, :final due?) => l10n.nextCheckInDue(
              time(due),
            ),
            SafetyState(:final lastCheckIn?) => l10n.lastCheckIn(
              time(lastCheckIn),
            ),
            _ => l10n.safetyTooltip,
          },
          onTap: () => _open(context, const SafetyScreen()),
        ),
        // Left out under the cover: it would ask for the PIN.
        if (online && !ref.watch(coverModeProvider))
          ActionRow(
            icon: Icons.hiking_rounded,
            title: l10n.tripPlan,
            note: l10n.tripToolSubtitle,
            onTap: () => _open(context, const TripHubScreen()),
          ),
      ],
    );
  }
}

class _FieldTools extends ConsumerWidget {
  const _FieldTools();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final online = ref.watch(connectionProvider) is Connected;
    final tools = <(IconData, String, Widget)>[
      if (online) ...[
        (Icons.graphic_eq, l10n.noiseFloorHistory, const RadioNoiseScreen()),
        (Icons.map_outlined, l10n.coverage, const CoveragePage()),
        (
          Icons.cell_tower_rounded,
          l10n.nearbyRepeaterTest,
          const RepeaterTestScreen(),
        ),
      ],
      (Icons.route_rounded, l10n.pathGraph, const PathGraphScreen()),
      (Icons.view_timeline_outlined, l10n.timeline, const TimelineScreen()),
    ];
    return Column(
      children: [
        SectionLabel(l10n.homeFieldTools),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
          child: TileGrid(
            children: [
              for (final (icon, label, page) in tools)
                ToolCard(
                  icon: icon,
                  label: label,
                  onTap: () => _open(context, page),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
