import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/advert_reach.dart';
import '../app/connection.dart';
import '../app/hop_names.dart';
import '../app/safety.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart' show RadioRequestException;
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/core_widgets.dart';
import 'background_layer.dart';

/// Sends your advert across the mesh and lists the repeaters that passed it
/// on where this radio could hear it.
class AdvertReachScreen extends ConsumerWidget {
  const AdvertReachScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final relays = relaysIn(
      ref.watch(advertReachProvider.select((send) => send.paths)),
    );
    final name = hopNamer(
      ref,
      ref.watch(radioKeyProvider) ?? '',
      onlineLabel: l10n.foundOnline,
    );
    return BackgroundLayer(
      scene: BackdropScene.more,
      themeOnly: true,
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.reachAdvertTitle)),
        body: ListView(
          padding: EdgeInsets.fromLTRB(
            Gap.lg,
            Gap.sm,
            Gap.lg,
            roomUnderList(context),
          ),
          children: [
            Text(l10n.reachAdvertIntro),
            _SendAdvert(passedOn: relays.length),
            for (final r in relays) _RelayTile(relay: r, name: name),
            if (relays.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: Gap.lg),
                child: Text(l10n.reachAdvertShortIds, style: _quiet(context)),
              ),
          ],
        ),
      ),
    );
  }
}

TextStyle _quiet(BuildContext context) =>
    TextStyle(color: CorePalette.of(context).muted, fontSize: 13);

/// The button, the time left, and how it went in words. It's apart from the
/// list of repeaters because it's drawn again every second.
class _SendAdvert extends ConsumerStatefulWidget {
  const _SendAdvert({required this.passedOn});

  /// How many repeaters passed the advert on so far.
  final int passedOn;

  @override
  ConsumerState<_SendAdvert> createState() => _SendAdvertState();
}

class _SendAdvertState extends ConsumerState<_SendAdvert> {
  late final Timer _tick;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      await ref.read(advertReachProvider.notifier).send();
    } on RadioRequestException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.theRadioCouldNotSendIt)),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final send = ref.watch(advertReachProvider);
    final now = ref.watch(safetyClockProvider)();
    final connected = ref.watch(connectionProvider) is Connected;
    final listening = send.stage == AdvertReachStage.listening;
    final wait = secondsLeft(send.sentAt, advertWaitTime, now);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: Gap.lg),
        FilledButton.icon(
          icon: const Icon(Icons.campaign_outlined),
          label: Text(
            send.stage == AdvertReachStage.notSent
                ? l10n.deliverySendAdvert
                : l10n.sendAgain,
          ),
          onPressed: connected && !_sending && !listening && wait == 0
              ? _send
              : null,
        ),
        if (!connected)
          Text(l10n.connectToTheRadioFirst, style: _quiet(context))
        else if (wait > 0 && !listening)
          Text(l10n.reachAdvertWait(wait), style: _quiet(context)),
        const SizedBox(height: Gap.sm),
        if (listening)
          _listening(secondsLeft(send.sentAt, advertListenTime, now))
        else if (send.stage != AdvertReachStage.notSent)
          _result(send.stage, send.sentAt!),
      ],
    );
  }

  Widget _listening(int seconds) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: ExcludeSemantics(
      child: SizedBox.square(
        dimension: 24,
        child: CircularProgressIndicator(
          value: seconds / advertListenTime.inSeconds,
          strokeWidth: 3,
        ),
      ),
    ),
    title: Semantics(
      liveRegion: true,
      child: Text(context.l10n.reachAdvertListening),
    ),
    subtitle: Text(context.l10n.reachAdvertSecondsLeft(seconds)),
  );

  Widget _result(AdvertReachStage stage, DateTime sentAt) {
    final l10n = context.l10n;
    final time = TimeOfDay.fromDateTime(sentAt).format(context);
    final count = widget.passedOn;
    final cutShort = stage == AdvertReachStage.cutShort;
    final (title, detail) = switch (count) {
      0 when cutShort => (l10n.reachAdvertCutShort(time), null),
      0 => (l10n.reachAdvertNone, l10n.reachAdvertNoneHint(time)),
      _ when cutShort => (
        l10n.reachAdvertPassedOn(count),
        l10n.reachAdvertCutShort(time),
      ),
      _ => (l10n.reachAdvertPassedOn(count), l10n.reachAdvertOthers(time)),
    };
    return Semantics(
      liveRegion: true,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(count == 0 ? Icons.info_outline : Icons.cell_tower),
        title: Text(title),
        subtitle: detail == null ? null : Text(detail),
      ),
    );
  }
}

/// A repeater that passed the advert on, how well this radio heard it, and
/// the paths it ended.
class _RelayTile extends StatelessWidget {
  const _RelayTile({required this.relay, required this.name});

  final AdvertRelay relay;
  final String Function(String hash) name;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(top: Gap.sm),
      child: CoreTile(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Gap.lg,
            vertical: Gap.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Gap.xs,
            children: [
              SizedBox(
                width: double.infinity,
                child: OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  overflowSpacing: Gap.xs,
                  children: [
                    Text(
                      name(relay.hash),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (relay.snr case final snr?) SnrReading(snr),
                  ],
                ),
              ),
              if (relay.snr == null)
                Text(l10n.reachAdvertNotDirect, style: _quiet(context)),
              for (final path in relay.paths)
                Text(
                  [
                    l10n.you,
                    for (final hash in path) name(hash),
                    l10n.you,
                  ].join(' → '),
                  style: _quiet(context),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
