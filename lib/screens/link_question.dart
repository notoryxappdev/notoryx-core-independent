import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/mesh_links.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'manage_actions.dart';

/// Asks before adding what a [link] from outside the app holds: any web page
/// can open one, so nothing goes on the radio by itself.
Future<void> askAboutLink(
  BuildContext context,
  WidgetRef ref,
  MeshLink link,
) async {
  final l10n = context.l10n;
  final yes = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(l10n.gshrLinkTitle),
      content: Text(switch (link) {
        ChannelLink(:final name) => l10n.gshrLinkChannel(_short(name)),
        ContactLink(:final name) => l10n.gshrLinkContact(_short(name)),
        AdvertLink(:final packet) => l10n.gshrLinkContact(
          _short(advertName(packet)),
        ),
      }),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('link-add'),
          onPressed: () => Navigator.of(dialog).pop(true),
          child: Text(l10n.add),
        ),
      ],
    ),
  );
  if ((yes ?? false) && context.mounted) await addLink(context, ref, link);
}

/// A name from outside, kept to a length that leaves room for the buttons.
String _short(String name) =>
    name.characters.length > 60 ? '${name.characters.take(60)}…' : name;

/// The name in a whole advert [packet], or the start of its key.
String advertName(Uint8List packet) {
  final length = PacketHeader.parse(packet)?.payloadLength ?? 0;
  final advert = length <= 0 || length > packet.length
      ? null
      : parseAdvertPayload(packet.sublist(packet.length - length));
  return advert?.name ?? advert?.publicKey.substring(0, 8).toUpperCase() ?? '?';
}
