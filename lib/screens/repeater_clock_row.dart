import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/repeater_clock.dart';
import '../app/repeater_logins.dart';
import '../app/repeater_report.dart' show spanText;
import '../app/safety.dart' show safetyClockProvider;
import '../data/data.dart';
import '../l10n/l10n.dart';

/// Sets the clock of the repeater [publicKey] from this phone's and says how
/// that went.
Future<void> setClockFromPage(
  BuildContext context,
  WidgetRef ref,
  String publicKey, {
  bool quietWhenSet = false,
}) async {
  final l10n = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final state = ref.read(connectionProvider);
  if (state is! Connected) {
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.connectToTheRadioFirst)),
    );
    return;
  }
  final result = await ref
      .read(clockWorkProvider(publicKey).notifier)
      .set(state.sync);
  if (!context.mounted) return;
  final text = switch (result) {
    ClockSyncResult.set => quietWhenSet ? null : l10n.rclockSet,
    ClockSyncResult.backwards => l10n.rclockBackwards,
    ClockSyncResult.failed => l10n.rclockFailed,
    ClockSyncResult.noReply => l10n.rclockNoReply,
    ClockSyncResult.notSent => l10n.theRadioCouldNotSendIt,
  };
  if (text != null) messenger.showSnackBar(SnackBar(content: Text(text)));
}

/// What a repeater's or room server's clock says now, counting along, with
/// how far it is off. An admin can ask for it and set it here.
class RepeaterClockRow extends ConsumerStatefulWidget {
  const RepeaterClockRow({
    required this.radioKey,
    required this.publicKey,
    super.key,
  });

  final String radioKey;
  final String publicKey;

  @override
  ConsumerState<RepeaterClockRow> createState() => _RepeaterClockRowState();
}

class _RepeaterClockRowState extends ConsumerState<RepeaterClockRow> {
  Timer? _next;

  @override
  void dispose() {
    _next?.cancel();
    super.dispose();
  }

  /// Looks again when the shown minute is over. Not much later than that
  /// after the phone slept, as a timer stands still meanwhile.
  void _lookAgain(DateTime shown) {
    _next?.cancel();
    final left = 60000 - shown.millisecondsSinceEpoch % 60000;
    _next = Timer(Duration(milliseconds: math.min(left, 15000)), () {
      if (mounted) setState(() {});
    });
  }

  String _timeText(DateTime time, DateTime now) {
    final words = MaterialLocalizations.of(context);
    final local = time.toLocal();
    final clock = words.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return DateUtils.isSameDay(local, now.toLocal())
        ? clock
        : '${words.formatShortDate(local)} $clock';
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(coverModeProvider)) return const SizedBox.shrink();
    final l10n = context.l10n;
    final small = Theme.of(context).textTheme.bodySmall;
    final admin =
        ref.watch(serverRolesProvider)[widget.publicKey] == ServerRole.admin;
    final work = ref.watch(clockWorkProvider(widget.publicKey));
    final worker = ref.read(clockWorkProvider(widget.publicKey).notifier);
    final now = ref.watch(safetyClockProvider)();
    var reading = ref.watch(
      clockReadingProvider((
        radioKey: widget.radioKey,
        publicKey: widget.publicKey,
      )),
    );
    if (reading != null && !reading.holdsAt(now)) reading = null;
    final time = reading?.at(now);
    if (time != null) {
      _lookAgain(time);
    } else {
      _next?.cancel();
    }
    final off = reading?.offBy(now, limit: clockSyncAbove);
    final note = switch (work) {
      ClockWork.noAnswer when time == null => l10n.noReplyFromServer,
      ClockWork.notSent when time == null => l10n.theRadioCouldNotSendIt,
      _ => null,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: MergeSemantics(
            child: Row(
              children: [
                Expanded(child: Text(l10n.tclkClock, style: small)),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    time != null
                        ? _timeText(time, now)
                        : work == ClockWork.asking
                        ? l10n.tclkAsking
                        : l10n.tclkNotKnown,
                    key: const ValueKey('tclk-time'),
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (off != null)
          Text(
            off.isNegative
                ? l10n.tclkBehind(spanText(off.inSeconds.abs()))
                : l10n.tclkAhead(spanText(off.inSeconds)),
            key: const ValueKey('tclk-off'),
          ),
        if (note != null) Semantics(liveRegion: true, child: Text(note)),
        if (admin && off != null)
          TextButton(
            key: const ValueKey('tclk-sync'),
            onPressed: work == ClockWork.setting
                ? null
                : () => setClockFromPage(context, ref, widget.publicKey),
            child: Text(l10n.rclockSync),
          ),
        if (admin && time == null)
          TextButton(
            key: const ValueKey('tclk-ask'),
            onPressed: work == ClockWork.asking || work == ClockWork.setting
                ? null
                : worker.ask,
            child: Text(l10n.tclkAsk),
          ),
      ],
    );
  }
}
