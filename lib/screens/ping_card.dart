import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/ping_series.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../l10n/l10n.dart';

/// Pings a repeater five times over one hop, and shows how long each took
/// and the signal in both directions.
class RepeaterPingCard extends ConsumerStatefulWidget {
  const RepeaterPingCard({required this.publicKey, super.key});

  final String publicKey;

  @override
  ConsumerState<RepeaterPingCard> createState() => _RepeaterPingCardState();
}

class _RepeaterPingCardState extends ConsumerState<RepeaterPingCard> {
  /// Lets the button come back when another series may start.
  Timer? _rested;

  @override
  void dispose() {
    _rested?.cancel();
    super.dispose();
  }

  static String _seconds(Duration d) =>
      '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = ref.watch(pingSeriesProvider);
    final mine = state.node == widget.publicKey;
    final rest = state.rest(ref.watch(safetyClockProvider)());
    _rested?.cancel();
    if (!state.running && rest > Duration.zero) {
      _rested = Timer(rest, () {
        if (mounted) setState(() {});
      });
    }
    final tries = mine ? state.tries : const <PingTry>[];
    final running = mine && state.running;
    final trouble = mine ? state.trouble : null;
    final small = Theme.of(context).textTheme.bodySmall;
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            leading: const Icon(Icons.network_ping),
            title: Text(l10n.ping2),
            subtitle: Text(l10n.grepPingHint(pingsInSeries)),
            trailing: running
                ? TextButton(
                    key: const ValueKey('ping-stop'),
                    onPressed: ref.read(pingSeriesProvider.notifier).stop,
                    child: Text(l10n.stop),
                  )
                : const Icon(Icons.chevron_right),
            onTap: state.running || rest > Duration.zero
                ? null
                : () => ref
                      .read(pingSeriesProvider.notifier)
                      .start(widget.publicKey),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (running) const LinearProgressIndicator(),
                for (final (i, t) in tries.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      t.lost
                          ? '${i + 1}. ${l10n.grepPingLost}'
                          : '${i + 1}. ${_seconds(t.took!)}. '
                                '${l10n.pingHeardBothWays(t.there!.toStringAsFixed(1), t.here!.toStringAsFixed(1))}',
                    ),
                  ),
                if (trouble != null)
                  Text(switch (trouble) {
                    PingTrouble.sos => l10n.grepPingSos,
                    PingTrouble.busy => l10n.grepPingBusy,
                    PingTrouble.notSent => l10n.theRadioCouldNotSendIt,
                  }),
                if (!running && tries.isNotEmpty) ...[
                  Text(
                    [
                      l10n.grepPingLostOf(state.lost, tries.length),
                      if (state.average case final average?)
                        l10n.grepPingTimes(
                          _seconds(average),
                          _seconds(state.slowest!),
                        ),
                    ].join(' '),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  if (state.average == null)
                    Text(l10n.pingNoAnswer, style: small),
                  if (state.lost > 0) Text(l10n.grepPingWhy, style: small),
                  if (state.shortAddress)
                    Text(l10n.grepPingShort, style: small),
                ],
                if (!state.running && rest > Duration.zero)
                  Text(l10n.grepPingRest(pingRest.inSeconds), style: small),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
