import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/safety.dart';
import '../app/safety_chats.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';

/// Asks whether to send an SOS to [who]. For a screen reader or a keyboard,
/// where nothing is held down: the focus starts on Cancel.
Future<bool> askToSendSos(BuildContext context, {required String who}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.uishSosAskTitle),
        content: Text(context.l10n.uishSosAskBody(who)),
        actions: [
          TextButton(
            key: const ValueKey('sos-ask-cancel'),
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('sos-ask-send'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.uishSosSend),
          ),
        ],
      ),
    ) ??
    false;

/// A chat an SOS can go to, with the channel it is.
typedef SosRecipient = ({String thread, String name, NamedChannel? channel});

/// Lets someone with nobody chosen pick who gets the SOS, and asks for one
/// more tap. Null when they gave up, and then nothing was changed.
Future<SosRecipient?> chooseSosRecipient(BuildContext context) =>
    showModalBottomSheet<SosRecipient>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _SosChooser(),
    );

/// Makes [to] the main chat and sends the SOS there. Keeping the choice
/// must not hold up the SOS, or stop it: [onError] is told when it fails.
/// [send] is the SOS button's, so that the page shows it under the cover too.
Future<bool> sendFirstSos(
  Safety safety,
  SosRecipient to, {
  required Future<bool> Function() send,
  required void Function(Object error) onError,
}) {
  safety.choose(to.thread, channel: to.channel);
  unawaited(safety.keepTarget().catchError(onError));
  return send();
}

class _SosChooser extends ConsumerStatefulWidget {
  const _SosChooser();

  @override
  ConsumerState<_SosChooser> createState() => _SosChooserState();
}

class _SosChooserState extends ConsumerState<_SosChooser> {
  SosRecipient? _picked;

  /// Off for a moment after picking, so a double tap on a name can't send.
  bool _ready = false;
  Timer? _wait;

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  void _pick(SosRecipient to) {
    _wait?.cancel();
    _wait = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _ready = true);
    });
    setState(() {
      _picked = to;
      _ready = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final radioKey = ref.watch(radioKeyProvider) ?? '';
    // A slot of one radio means another channel on the next one.
    ref.listen(radioKeyProvider, (_, _) => setState(() => _picked = null));
    final choices = <SosRecipient>[
      for (final c
          in ref.watch(channelsProvider(radioKey)).value ?? const <Channel>[])
        (
          thread: Threads.channel(c.slot),
          name: c.name,
          channel: (key: toHex(c.secret), name: c.name),
        ),
      for (final c
          in ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[])
        if (c.type == NodeType.chat.value)
          (thread: Threads.direct(c.publicKey), name: c.name, channel: null),
    ];
    final picked = _picked;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: picked == null
          ? [
              Semantics(
                header: true,
                child: Text(l10n.uishSosWho, style: theme.textTheme.titleLarge),
              ),
              const SizedBox(height: 4),
              Text(choices.isEmpty ? l10n.uishSosNobody : l10n.uishSosWhoNote),
              const SizedBox(height: 8),
              for (final c in choices)
                ListTile(
                  key: ValueKey('sos-to-${c.thread}'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    c.thread.startsWith('c:') ? Icons.tag : Icons.person,
                  ),
                  title: Text(c.name),
                  onTap: () => _pick(c),
                ),
            ]
          : [
              Semantics(
                header: true,
                liveRegion: true,
                child: Text(
                  l10n.uishSosAskTitle,
                  style: theme.textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: 4),
              Text(l10n.uishSosAskBody(picked.name)),
              const SizedBox(height: 16),
              OutlinedButton(
                key: const ValueKey('sos-choose-cancel'),
                autofocus: true,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: () => Navigator.pop(context),
                child: Text(l10n.cancel),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const ValueKey('sos-choose-send'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(64),
                  backgroundColor: theme.colorScheme.error,
                  foregroundColor: theme.colorScheme.onError,
                ),
                onPressed: _ready ? () => Navigator.pop(context, picked) : null,
                icon: const Icon(Icons.sos_rounded),
                label: Text(l10n.uishSosSend),
              ),
            ],
    );
  }
}
