import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/share_button.dart';
import '../app/language.dart';
import '../app/connection.dart';
import '../app/trace.dart';
import '../app/trace_card.dart';
import '../data/data.dart';
import '../radio/radio.dart';
import '../l10n/l10n.dart';
import 'trace_card_view.dart';
import '../app/demo_mode.dart';

/// Saves a trace card picture. Returns whether it was saved. Tests replace
/// this.
final traceCardSaverProvider =
    Provider<Future<bool> Function(String name, Uint8List bytes)>(
      (ref) =>
          (name, bytes) async =>
              !demoRefuses(ref) &&
              await FilePicker.saveFile(
                    fileName: name,
                    bytes: bytes,
                    dialogTitle: ref.read(appL10nProvider).pdevSaveFile,
                  ) !=
                  null,
    );

/// Sends a trace along the route to [contact] and back, then shows how
/// well each hop heard the one before.
class TraceScreen extends ConsumerStatefulWidget {
  const TraceScreen({required this.contact, super.key});

  final Contact contact;

  @override
  ConsumerState<TraceScreen> createState() => _TraceScreenState();
}

sealed class _TraceState {
  const _TraceState();
}

final class _Running extends _TraceState {
  const _Running();
}

/// Incremental fallback: the full trace timed out; now probing shorter paths
/// to find exactly where the route breaks.
final class _FindingFallback extends _TraceState {
  const _FindingFallback(this.hopsStripped, this.totalHops);

  final int hopsStripped;
  final int totalHops;
}

final class _Done extends _TraceState {
  const _Done({
    required this.card,
    this.partial = false,
    this.hopsStripped = 0,
    this.totalHops = 0,
  });

  final TraceCard card;

  /// True when the full round-trip timed out and a shorter path answered.
  final bool partial;

  /// Number of outbound hops that did not respond.
  final int hopsStripped;

  /// Total outbound hops in the original plan.
  final int totalHops;
}

final class _Failed extends _TraceState {
  const _Failed(this.reason);

  final String reason;
}

class _TraceScreenState extends ConsumerState<TraceScreen> {
  _TraceState _state = const _Running();
  final _cardKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    final connection = ref.read(connectionProvider);
    final plan = planTrace(widget.contact);
    if (connection is! Connected) {
      setState(() => _state = _Failed(context.l10n.connectToTheRadioFirst));
      return;
    }
    if (plan == null) {
      setState(() => _state = _Failed(context.l10n.noRouteToTrace));
      return;
    }
    setState(() => _state = const _Running());
    final hops = plan.hops;
    final hashBytes = plan.hashBytes;
    // The plan is a symmetric round-trip: [out0, …, outN, outN-1, …, out0].
    // The number of outbound hops is (hops.length + 1) / 2.
    final outLen = (hops.length + 1) ~/ 2;
    var sentAt = DateTime.now();
    try {
      TraceData? trace = await connection.sync.trace(
        hops,
        hashBytes: hashBytes,
      );

      // Incremental fallback: when the full trace times out, strip one
      // outbound hop at a time and retry until something answers or we run out
      // of hops to try.
      var hopsStripped = 0;
      while (trace == null && hopsStripped < outLen - 1) {
        hopsStripped++;
        if (!mounted) return;
        setState(() => _state = _FindingFallback(hopsStripped, outLen));
        // Time only the attempt that answers, not the ones that timed out.
        sentAt = DateTime.now();
        trace = await connection.sync.trace(
          shortenTrace(hops, hopsStripped),
          hashBytes: hashBytes,
        );
      }

      final returnedAt = DateTime.now();
      if (!mounted) return;
      if (trace == null) {
        setState(() => _state = _Failed(context.l10n.traceDidntComeBack));
        return;
      }
      final contacts = await ref
          .read(storeProvider)
          .watchContacts(connection.radio.key)
          .first;
      if (!mounted) return;
      final self = connection.radio.self;
      setState(
        () => _state = _Done(
          card: TraceCard.fromTrace(
            trace: trace!,
            contacts: contacts,
            senderName: self.name,
            // A partial trace never reached the contact, so a shared card
            // must not claim it did.
            targetName: hopsStripped == 0 ? widget.contact.name : null,
            sentAt: sentAt,
            returnedAt: returnedAt,
            selfLatitude: self.latitude,
            selfLongitude: self.longitude,
          ),
          partial: hopsStripped > 0,
          hopsStripped: hopsStripped,
          totalHops: outLen,
        ),
      );
    } on RadioRequestException {
      if (mounted) {
        setState(() => _state = _Failed(context.l10n.radioCouldNotSendTrace));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.traceTo(widget.contact.name)),
        actions: [
          if (_state case _Done(:final card)) ...[
            IconButton(
              tooltip: context.l10n.traceCardCopyText,
              icon: const Icon(Icons.copy_all),
              onPressed: () => _copyText(card),
            ),
            IconButton(
              tooltip: context.l10n.traceCardSavePicture,
              icon: const Icon(Icons.image_outlined),
              onPressed: _savePicture,
            ),
            ShareIconButton(
              what: context.l10n.gshrSharePicture,
              onShare: _savePicture,
            ),
          ],
          IconButton(
            tooltip: context.l10n.traceAgain,
            icon: const Icon(Icons.refresh),
            onPressed: _state is _Running || _state is _FindingFallback
                ? null
                : _run,
          ),
        ],
      ),
      body: switch (_state) {
        _Running() => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 12),
              Text(context.l10n.tracingTheRoute),
            ],
          ),
        ),
        _FindingFallback(:final hopsStripped, :final totalHops) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 12),
              Text(context.l10n.tracingTheRoute),
              SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Text(
                  context.l10n.traceFindingStop(
                    totalHops - hopsStripped,
                    totalHops,
                  ),
                  style: TextStyle(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontSize: 13,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
        _Failed(:final reason) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(reason, textAlign: TextAlign.center),
          ),
        ),
        _Done(
          :final card,
          :final partial,
          :final hopsStripped,
          :final totalHops,
        ) =>
          ListView(
            padding: const EdgeInsets.all(12),
            children: [
              if (partial)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 14,
                        color: theme.colorScheme.error,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          context.l10n.tracePartial(
                            totalHops - hopsStripped,
                            totalHops,
                          ),
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(
                  context.l10n.signalToNoiseForEachHop,
                  style: theme.textTheme.bodySmall,
                ),
              ),
              TraceCardView(card: card, boundaryKey: _cardKey),
            ],
          ),
      },
    );
  }

  Future<void> _copyText(TraceCard card) async {
    final text = card.toText(context.l10n);
    final done = context.l10n.traceCardCopied;
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: text));
    messenger.showSnackBar(SnackBar(content: Text(done)));
  }

  Future<void> _savePicture([ShareFrom? share]) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final save = ref.read(traceCardSaverProvider);
    final bytes = await traceCardPng(_cardKey);
    if (bytes == null) return;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final saved = await handOver(share, save, 'trace-$stamp.png', bytes);
    if (!mounted || saved == null) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(saved ? l10n.traceCardSaved : l10n.traceCardNotSaved),
      ),
    );
  }
}
