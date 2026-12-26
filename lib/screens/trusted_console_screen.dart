import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/risky_commands.dart';
import '../data/data.dart';
import '../radio/radio.dart';
import '../l10n/l10n.dart';
import 'key_loss_guard.dart';

/// Runs commands on a trusted contact's radio, if they've allowed you.
class TrustedConsoleScreen extends ConsumerStatefulWidget {
  const TrustedConsoleScreen({required this.contact, super.key});

  final Contact contact;

  @override
  ConsumerState<TrustedConsoleScreen> createState() =>
      _TrustedConsoleScreenState();
}

class _TrustedConsoleScreenState extends ConsumerState<TrustedConsoleScreen> {
  final _command = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _command.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _command.text.trim();
    final state = ref.read(connectionProvider);
    if (text.isEmpty || state is! Connected || _sending) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    if (commandLosesKey(text)) {
      if (!await confirmRemoteKeyLoss(context, widget.contact.name)) return;
      if (!mounted) return;
    } else if (isDestructiveCommand(text)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(l10n.cliDestructiveTitle),
          content: Text(l10n.cliDestructiveBody(riskyCommandName(text))),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.cliRunIt),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    setState(() => _sending = true);
    try {
      await state.sync.sendCommand(
        PublicKey.fromHex(widget.contact.publicKey),
        text,
        type: TextType.cliCommand,
      );
      _command.clear();
    } on ArgumentError {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.thatCommandIsTooLong)),
      );
    } on RadioRequestException {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.theRadioCouldNotSendIt)),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final radioKey = ref.watch(radioKeyProvider);
    final connected = ref.watch(connectionProvider) is Connected;
    final lines = radioKey == null
        ? const <Message>[]
        : ref
                  .watch(
                    consoleProvider((
                      radioKey: radioKey,
                      thread: Threads.direct(widget.contact.publicKey),
                    )),
                  )
                  .value ??
              const <Message>[];
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.commandLine2(widget.contact.name)),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              context.l10n.theseRunOnSRadioIt(widget.contact.name),
              style: theme.textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: lines.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SelectableText(
                  '${lines[i].outgoing ? '> ' : ''}${lines[i].body}',
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _command,
                      enabled: connected,
                      autocorrect: false,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        labelText: connected
                            ? context.l10n.command
                            : context.l10n.connectRadioToSendCommands,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: context.l10n.sendCommand,
                    icon: const Icon(Icons.send),
                    onPressed: connected && !_sending ? _send : null,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
