import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/channel_keys.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart' show toHex;
import '../widgets/utf8_limit.dart';

/// The longest channel name a radio keeps, in bytes.
const _maxName = 31;

/// A channel as typed.
typedef TypedChannel = ({String name, Uint8List key});

/// Asks for a channel's name and key. With [channel] it shows that one's,
/// and gives back a channel only when the key was changed. [known] are the
/// channels the radio has, which can't be added again.
Future<TypedChannel?> askChannelKey(
  BuildContext context, {
  required List<Channel> known,
  Channel? channel,
}) => showDialog<TypedChannel>(
  context: context,
  builder: (_) => _ChannelKeyDialog(known: known, channel: channel),
);

class _ChannelKeyDialog extends StatefulWidget {
  const _ChannelKeyDialog({required this.known, this.channel});

  final List<Channel> known;
  final Channel? channel;

  @override
  State<_ChannelKeyDialog> createState() => _ChannelKeyDialogState();
}

class _ChannelKeyDialogState extends State<_ChannelKeyDialog> {
  late final _name = TextEditingController(text: widget.channel?.name);
  late final _key = TextEditingController(
    text: switch (widget.channel) {
      final c? => toHex(c.secret),
      null => '',
    },
  );
  bool _copied = false;

  @override
  void dispose() {
    _name.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _key.text.trim()));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final own = widget.channel;
    final name = _name.text.trim();
    final key = parseChannelKey(_key.text);
    final same = own != null && key != null && listEquals(key, own.secret);
    final taken = key == null || same
        ? null
        : widget.known.where((c) => listEquals(c.secret, key)).firstOrNull;
    final ready = key != null && taken == null && !same && name.isNotEmpty;
    return AlertDialog(
      scrollable: true,
      title: Text(own?.name ?? l10n.gautKeyAdd),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('channel-key-name'),
            controller: _name,
            onChanged: (_) => setState(() {}),
            inputFormatters: [Utf8LimitFormatter(_maxName)],
            decoration: InputDecoration(labelText: l10n.channelName),
          ),
          TextField(
            key: const ValueKey('channel-key'),
            controller: _key,
            onChanged: (_) => setState(() => _copied = false),
            autocorrect: false,
            enableSuggestions: false,
            minLines: 1,
            maxLines: 3,
            style: const TextStyle(fontFamily: 'monospace'),
            decoration: InputDecoration(
              labelText: l10n.keyLabel,
              helperText: l10n.gautKeyHint,
              helperMaxLines: 3,
              errorMaxLines: 3,
              errorText: taken == null ? null : l10n.gautKeyAlready(taken.name),
              suffixIcon: own == null
                  ? null
                  : IconButton(
                      tooltip: _copied ? l10n.sarneg_copied : l10n.sarneg_copy,
                      icon: Icon(_copied ? Icons.check : Icons.copy_outlined),
                      onPressed: () => unawaited(_copy()),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Text(l10n.gautKeyWarning),
          if (own != null) ...[
            const SizedBox(height: 8),
            Text(l10n.gautKeyChangeNote),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(own == null ? l10n.cancel : l10n.close),
        ),
        FilledButton(
          onPressed: ready
              ? () => Navigator.pop(context, (name: name, key: key))
              : null,
          child: Text(l10n.join),
        ),
      ],
    );
  }
}
