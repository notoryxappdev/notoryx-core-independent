import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/calls_for_help.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/hop_names.dart' show hopNamer;
import '../app/message_paths.dart';
import '../app/passed_on.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';

PassedOn? _watch(WidgetRef ref, Message message) => passedOn(
  message,
  copiesOf(
    message,
    ref.watch(messageCopiesProvider(message.radioKey)).value ?? const {},
    radioName: ref.watch(radioNameProvider) ?? '',
  ),
  now: ref.read(safetyClockProvider)(),
  connected: switch (ref.watch(connectionProvider)) {
    Connected(:final radio) => radio.key == message.radioKey,
    _ => false,
  },
);

/// On your own channel post, once at least one copy came back: a mast and
/// how many times it was heard being passed on. Takes no room otherwise.
class PassedOnSign extends ConsumerWidget {
  const PassedOnSign({required this.message, required this.onTap, super.key});

  final Message message;

  /// Shows more about it.
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!message.outgoing || message.kind != MessageKind.channel) {
      return const SizedBox.shrink();
    }
    final times = _watch(ref, message)?.times ?? 0;
    if (times == 0) return const SizedBox.shrink();
    final style = Theme.of(context).textTheme.labelMedium;
    return Semantics(
      button: true,
      label: context.l10n.cmsgPassedOn(times),
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: context.l10n.cmsgPassedOn(times),
        child: InkWell(
          key: const ValueKey('passed-on'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 44),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cell_tower, size: 18, color: style?.color),
                const SizedBox(width: 4),
                Text('× $times', style: style),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// In the delivery details of your own channel post: whether repeaters were
/// heard passing it on, how often and by whom, and what that doesn't say.
class PassedOnSection extends ConsumerStatefulWidget {
  const PassedOnSection({
    required this.message,
    required this.onPaths,
    this.onAsk,
    super.key,
  });

  final Message message;

  /// Shows the ways the copies came.
  final VoidCallback onPaths;

  /// Asks a server who heard it; null when that can't be offered.
  final VoidCallback? onAsk;

  @override
  ConsumerState<PassedOnSection> createState() => _PassedOnSectionState();
}

class _PassedOnSectionState extends ConsumerState<PassedOnSection> {
  Timer? _done;

  @override
  void initState() {
    super.initState();
    // What it says changes by itself once the listening is over.
    final wait = listeningUntil(widget.message)
        .difference(ref.read(safetyClockProvider)());
    if (!wait.isNegative && wait < const Duration(minutes: 2)) {
      _done = Timer(wait + const Duration(milliseconds: 100), () {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _done?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final heard = _watch(ref, message);
    if (heard == null || ref.watch(coverModeProvider)) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    final name = hopNamer(ref, message.radioKey, onlineLabel: l10n.foundOnline);
    final text = Theme.of(context).textTheme;
    final help = isCallForHelp(message.body);
    final asks = widget.onAsk;
    return Column(
      key: const ValueKey('passed-on-details'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: Gap.md),
        Semantics(
          liveRegion: true,
          child: Text(switch (heard.state) {
            PassedOnState.heard => l10n.cmsgPassedOn(heard.times),
            PassedOnState.listening => l10n.cmsgListening,
            PassedOnState.nobody => l10n.cmsgNobody,
            PassedOnState.area => l10n.cmsgPassedArea,
            PassedOnState.unknown => l10n.cmsgPassedUnknown,
          }, style: text.titleSmall),
        ),
        if (heard.state == PassedOnState.nobody)
          Padding(
            padding: const EdgeInsets.only(top: Gap.sm),
            child: Text(help ? l10n.cmsgNobodyHelp : l10n.cmsgNobodyTry),
          ),
        if (heard.state == PassedOnState.heard) ...[
          Padding(
            padding: const EdgeInsets.only(top: Gap.sm),
            child: Text(
              heard.atLeast
                  ? l10n.cmsgRepeatersAtLeast(heard.by.length)
                  : l10n.cmsgRepeaters(heard.by.length),
            ),
          ),
          for (final r in heard.by)
            Padding(
              padding: const EdgeInsets.only(top: Gap.xs),
              child: Text(
                '${name(r.hash)} · ${r.snr.toStringAsFixed(1)} dB',
                style: text.bodySmall,
              ),
            ),
          TextButton.icon(
            onPressed: widget.onPaths,
            icon: const Icon(Icons.route),
            label: Text(l10n.animShow),
          ),
        ],
        Padding(
          padding: const EdgeInsets.only(top: Gap.sm),
          child: Text(l10n.cmsgNotRead, style: text.bodySmall),
        ),
        if (asks != null)
          TextButton.icon(
            key: const ValueKey('ask-who-heard'),
            onPressed: asks,
            icon: const Icon(Icons.travel_explore),
            label: Text(l10n.cmsgAskTitle),
          ),
      ],
    );
  }
}
