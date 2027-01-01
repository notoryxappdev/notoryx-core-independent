import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/hop_names.dart' show hopNamer;
import '../app/packet_filter.dart';
import '../app/packet_log.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../data/data.dart';
import '../radio/radio.dart';
import '../l10n/l10n.dart';
import 'packet_details.dart';
import '../widgets/share_button.dart';
import 'signal_stats_screen.dart' show exportStats;
import '../widgets/light_tap.dart';

/// Every packet the radio in use has heard over the air while connected:
/// what it was, how it travelled, who passed it on, and how strong it was.
class PacketLogScreen extends ConsumerStatefulWidget {
  const PacketLogScreen({super.key});

  @override
  ConsumerState<PacketLogScreen> createState() => _PacketLogScreenState();
}

class _PacketLogScreenState extends ConsumerState<PacketLogScreen> {
  /// What is shown; everything when empty.
  final _groups = <PacketGroup>{};

  Future<void> _export(List<HeardPacket> packets, [ShareFrom? share]) async {
    final l10n = context.l10n;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.grepPktWarnTitle(packets.length)),
        content: SingleChildScrollView(child: Text(l10n.grepPktWarn)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            key: const ValueKey('packets-export-ok'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(share == null ? l10n.save : l10n.gshrShare),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final now = ref.read(safetyClockProvider)().toUtc().toIso8601String();
    await exportStats(
      context,
      ref,
      'packets-${now.substring(0, 16).replaceAll(':', '')}.csv',
      packetsCsv(packets),
      share: share,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider);
    final all = ref.watch(packetLogProvider);
    final log = ref.read(packetLogProvider.notifier);
    final covered = ref.watch(coverModeProvider);
    // After a change of radio, those of the one before aren't this one's.
    final packets = covered
        ? const <HeardPacket>[]
        : [
            for (final p in all)
              if (radioKey == null ||
                  p.radioKey == null ||
                  p.radioKey == radioKey)
                p,
          ];
    final shown = packetsIn(packets, _groups);
    final contacts = radioKey == null
        ? const <Contact>[]
        : ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[];
    final name = hopNamer(ref, radioKey ?? '', onlineLabel: l10n.foundOnline);
    final radioName = ref.watch(radioNameProvider);
    // Those that were dropped to make room can't be told apart by radio.
    final heard = covered
        ? 0
        : packets.length == all.length
        ? log.heard
        : packets.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.packetsHeard),
        actions: [
          IconButton(
            tooltip: log.paused ? l10n.resumeAction : l10n.pauseAction,
            icon: Icon(log.paused ? Icons.play_arrow : Icons.pause),
            onPressed: () => log.setPaused(!log.paused),
          ),
          IconButton(
            tooltip: l10n.grepPktExport,
            icon: const Icon(Icons.save_alt),
            onPressed: shown.isEmpty ? null : () => _export(shown),
          ),
          ShareIconButton(
            key: const ValueKey('packets-share'),
            onShare: shown.isEmpty ? null : (from) => _export(shown, from),
          ),
          IconButton(
            tooltip: l10n.clear,
            icon: const Icon(Icons.delete_outline),
            onPressed: log.clear,
          ),
        ],
      ),
      body: packets.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  l10n.nothingHeardYetPacketsShowHere,
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              itemCount: shown.length + 1,
              itemBuilder: (context, i) {
                if (i > 0) {
                  final packet = shown[shown.length - i];
                  return _PacketTile(
                    packet: packet,
                    contacts: contacts,
                    name: name,
                    onTap: () => showPacketDetails(
                      context,
                      packet,
                      name: name,
                      radioName: radioName,
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final group in PacketGroup.values)
                            FilterChip(
                              key: ValueKey('packets-${group.name}'),
                              label: Text(packetGroupText(l10n, group)),
                              selected: _groups.contains(group),
                              onSelected: ticked(
                                (on) => setState(
                                  () => on
                                      ? _groups.add(group)
                                      : _groups.remove(group),
                                ),
                              ),
                            ),
                        ],
                      ),
                      Text(l10n.grepPktShown(shown.length, heard)),
                      if (heard > packets.length)
                        Text(
                          l10n.grepPktKept(PacketLog.capacity),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _PacketTile extends StatelessWidget {
  const _PacketTile({
    required this.packet,
    required this.contacts,
    required this.name,
    required this.onTap,
  });

  final HeardPacket packet;
  final List<Contact> contacts;

  /// Names a repeater by its short ID.
  final String Function(String hash) name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final h = packet.header;
    final time = TimeOfDay.fromDateTime(packet.at).format(context);
    final seconds = packet.at.second.toString().padLeft(2, '0');
    final signal =
        'SNR ${packet.snr.toStringAsFixed(1)} dB · RSSI ${packet.rssi} dBm';
    if (h == null) {
      return ListTile(
        dense: true,
        leading: const Icon(Icons.help_outline),
        title: Text(l10n.unreadablePacketBytes(packet.length)),
        subtitle: Text('$time:$seconds · $signal'),
        onTap: onTap,
      );
    }
    final hops = h.hops;
    final via = switch ((h.route, hops.isEmpty)) {
      (RouteKind.flood || RouteKind.transportFlood, true) =>
        l10n.heardDirectlyLog,
      (RouteKind.flood || RouteKind.transportFlood, false) => l10n.viaHops(
        hops.map(name).join(' → '),
      ),
      (_, true) => l10n.directLastHop,
      (_, false) => l10n.directNext(hops.map(name).join(' → ')),
    };
    return ListTile(
      dense: true,
      leading: Icon(_icon(h.payload)),
      title: Text(switch (h.advertKey) {
        final key? => l10n.advertFrom(_fullName(key)),
        null => packetKindText(context, packet),
      }),
      subtitle: Text(
        l10n.bytes(
          time,
          seconds,
          packetRouteText(l10n, packet),
          via,
          signal,
          packet.length,
        ),
      ),
      isThreeLine: true,
      onTap: onTap,
    );
  }

  String _fullName(String key) {
    for (final c in contacts) {
      if (c.publicKey == key) return c.name;
    }
    return '${key.substring(0, 8).toUpperCase()}…';
  }

  static IconData _icon(PayloadKind kind) => switch (kind) {
    PayloadKind.advert => Icons.campaign_outlined,
    PayloadKind.text => Icons.chat_bubble_outline,
    PayloadKind.groupText || PayloadKind.groupData => Icons.forum_outlined,
    PayloadKind.ack => Icons.done_all,
    PayloadKind.trace => Icons.route,
    PayloadKind.path => Icons.alt_route,
    PayloadKind.request ||
    PayloadKind.response ||
    PayloadKind.anonRequest => Icons.swap_horiz,
    _ => Icons.radio,
  };
}
