import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/packet_filter.dart';
import '../app/packet_log.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'traffic_layer.dart' show payloadKindLabel;

/// How [packet] travels, in the app's language.
String packetRouteText(AppLocalizations l10n, HeardPacket packet) =>
    switch (isFlooding(packet)) {
      true => l10n.grepPktFlood,
      false => l10n.grepPktDirect,
      null => l10n.trafficOther,
    };

/// Everything there is to say about one packet, with its bytes to copy.
/// [name] names a repeater by its short ID.
Future<void> showPacketDetails(
  BuildContext context,
  HeardPacket packet, {
  required String Function(String hash) name,
  String? radioName,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (_) =>
      PacketDetails(packet: packet, name: name, radioName: radioName),
);

class PacketDetails extends StatelessWidget {
  const PacketDetails({
    required this.packet,
    required this.name,
    this.radioName,
    super.key,
  });

  final HeardPacket packet;
  final String Function(String hash) name;

  /// The radio that heard it.
  final String? radioName;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final h = packet.header;
    final raw = toHex(packet.raw).toUpperCase();
    final date = MaterialLocalizations.of(context);
    final at = packet.at.toLocal();
    final seconds = at.second.toString().padLeft(2, '0');
    final rows = [
      (
        l10n.grepPktTime,
        '${date.formatMediumDate(at)} '
            '${TimeOfDay.fromDateTime(at).format(context)} ($seconds s)',
      ),
      if (radioName case final radio?) (l10n.grepPktRadio, radio),
      (l10n.trafficRouteHeading, packetRouteText(l10n, packet)),
      if (h != null && h.hopCount > 0)
        (l10n.grepPktHops(h.hopCount), h.hops.map(name).join(' → ')),
      (
        l10n.grepPktSignal,
        'SNR ${packet.snr.toStringAsFixed(1)} dB · RSSI ${packet.rssi} dBm',
      ),
      if (packetHash(packet) case final hash?) (l10n.grepPktHash, hash),
      (l10n.trafficRawPacket(packet.length), raw),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            h == null
                ? l10n.unreadablePacketBytes(packet.length)
                : packetKindText(context, packet),
            style: theme.textTheme.titleLarge,
          ),
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: theme.textTheme.labelMedium),
                  SelectableText(value),
                ],
              ),
            ),
          const SizedBox(height: 8),
          TextButton.icon(
            key: const ValueKey('packet-copy'),
            icon: const Icon(Icons.copy),
            label: Text(l10n.grepPktCopy),
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              await Clipboard.setData(ClipboardData(text: raw));
              messenger.showSnackBar(
                SnackBar(content: Text(l10n.grepPktCopied)),
              );
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
        ],
      ),
    );
  }
}

/// What [packet] carries, in the app's language.
String packetKindText(BuildContext context, HeardPacket packet) =>
    switch (packet.header?.payload) {
      PayloadKind.control => context.l10n.grepPktControl,
      final kind => payloadKindLabel(context, kind ?? PayloadKind.unknown),
    };

/// The name of [group] on its chip.
String packetGroupText(AppLocalizations l10n, PacketGroup group) =>
    switch (group) {
      PacketGroup.adverts => l10n.trafficAdvert,
      PacketGroup.channel => l10n.trafficChannelMessage,
      PacketGroup.direct => l10n.trafficDirectMessage,
      PacketGroup.receipts => l10n.trafficAcknowledgement,
      PacketGroup.paths => l10n.trafficPath,
      PacketGroup.traces => l10n.trafficTrace,
      PacketGroup.control => l10n.grepPktControl,
      PacketGroup.other => l10n.trafficOther,
    };
