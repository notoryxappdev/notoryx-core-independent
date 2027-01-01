import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/observer_reach.dart';
import '../app/who_heard.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';

/// Asks the analyzer server who heard the message with the packet [id], and
/// lists the stations. The first time for each server it only says what
/// would be sent, and waits for a yes.
Future<void> showWhoHeard(BuildContext context, String id) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => WhoHeardSheet(id: id),
    );

class WhoHeardSheet extends ConsumerStatefulWidget {
  const WhoHeardSheet({required this.id, super.key});

  final String id;

  @override
  ConsumerState<WhoHeardSheet> createState() => _WhoHeardSheetState();
}

class _WhoHeardSheetState extends ConsumerState<WhoHeardSheet> {
  WhoHeard? _answer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  /// Asks right away on a server the person said yes to before.
  Future<void> _start() async {
    if (!mounted) return;
    final asker = ref.read(whoHeardProvider);
    final server = await asker.server();
    if (await asker.agreed(server) && mounted) await _ask();
  }

  Future<void> _ask() async {
    if (_busy) return;
    setState(() => _busy = true);
    final asker = ref.read(whoHeardProvider);
    final server = await asker.server();
    await asker.agree(server);
    final answer = await asker.ask(server, widget.id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _answer = answer;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final text = Theme.of(context).textTheme;
    final host = ref.watch(observerReachProvider).host;
    final answer = _answer;
    final stations = answer is HeardByStations
        ? answer.stations
        : const <HeardStation>[];
    return SafeArea(
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.all(Gap.lg),
        itemCount: stations.length + 2,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Gap.sm,
              children: [
                Semantics(
                  header: true,
                  child: Text(l10n.cmsgAskTitle, style: text.titleLarge),
                ),
                Text(l10n.cmsgAskSends(host), style: text.bodySmall),
                if (answer != null && !_busy)
                  Semantics(liveRegion: true, child: _Outcome(answer)),
              ],
            );
          }
          if (i <= stations.length) {
            final s = stations[i - 1];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.hearing),
              title: Text(s.name),
              subtitle: Text(
                [
                  if (s.hops case final hops?) l10n.hopsCount(hops),
                  if (s.snr case final snr?) '${snr.toStringAsFixed(1)} dB',
                ].join(' · '),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.only(top: Gap.lg),
            child: FilledButton.icon(
              key: const ValueKey('who-heard-ask'),
              onPressed: _busy ? null : _ask,
              icon: _busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.travel_explore),
              label: Text(
                _busy
                    ? l10n.reachChecking
                    : answer == null
                    ? l10n.cmsgAskNow(host)
                    : l10n.cmsgAskAgain,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// What came of asking, in one or a few lines.
class _Outcome extends StatelessWidget {
  const _Outcome(this.answer);

  final WhoHeard answer;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Text(switch (answer) {
      final HeardByStations heard => [
        l10n.cmsgAskStations(heard.stations.length),
        if (heard.mostHops case final hops?) l10n.cmsgAskMostHops(hops),
        if (heard.bestSnr case final snr?)
          l10n.cmsgAskSignal(snr.toStringAsFixed(1)),
      ].join('\n'),
      HeardByNobody() => l10n.cmsgAskNone,
      WhoHeardFailed(tooMany: true) => l10n.cmsgAskBusy,
      WhoHeardFailed() => l10n.cmsgAskFailed,
    }, style: Theme.of(context).textTheme.titleSmall);
  }
}
