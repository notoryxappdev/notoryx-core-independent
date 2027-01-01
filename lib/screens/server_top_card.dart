import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/battery_watch.dart' show batteryServerChecksProvider;
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/repeater_report.dart' show spanText;
import '../app/repeater_tools.dart' show ServerPermission;
import '../app/safety.dart' show safetyClockProvider;
import '../app/status_check.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import 'node_avatar.dart';
import 'node_details.dart';
import 'repeater_clock_row.dart';
import 'repeater_login_card.dart';

/// What a server lets this person do, in the app's language.
String serverRoleText(ServerRole role, AppLocalizations l10n) => switch (role) {
  ServerRole.guest => l10n.uipgGuest,
  ServerRole.readOnly => ServerPermission.readOnly.shown(l10n),
  ServerRole.readWrite => ServerPermission.readWrite.shown(l10n),
  ServerRole.admin => ServerPermission.admin.shown(l10n),
};

/// The top of a repeater's or room server's page: who it is, the login, its
/// battery and clock, when it was last checked, and how a check that is
/// under way is getting on.
class ServerTopCard extends ConsumerWidget {
  const ServerTopCard({
    required this.node,
    required this.onLoggedIn,
    super.key,
  });

  final NodeSummary node;

  /// Called after each login that worked, once the clock has been seen to.
  final VoidCallback onLoggedIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider);
    final route = radioKey == null
        ? node.outPathLength
        : ref.watch(
            contactsProvider(radioKey).select(
              (all) =>
                  all.value
                      ?.where((c) => c.publicKey == node.publicKey)
                      .firstOrNull
                      ?.outPathLength ??
                  node.outPathLength,
            ),
          );
    return RepeaterLoginCard(
      node: node,
      onLoggedIn: onLoggedIn,
      header: Row(
        children: [
          NodeAvatar(
            publicKey: node.publicKey,
            name: node.name,
            type: node.type,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${nodeKind(node.type, l10n)} · ${routeText(route, l10n)}',
            ),
          ),
        ],
      ),
      details: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (radioKey != null) ...[
            _LastCheck(radioKey: radioKey, publicKey: node.publicKey),
            RepeaterClockRow(radioKey: radioKey, publicKey: node.publicKey),
          ],
          _Progress(publicKey: node.publicKey, route: route),
        ],
      ),
    );
  }
}

/// The battery at the last check and how long ago that was, also from an
/// earlier visit or another page.
class _LastCheck extends ConsumerStatefulWidget {
  const _LastCheck({required this.radioKey, required this.publicKey});

  final String radioKey;
  final String publicKey;

  @override
  ConsumerState<_LastCheck> createState() => _LastCheckState();
}

class _LastCheckState extends ConsumerState<_LastCheck> {
  /// Keeps "5 min ago" right while the page stays open.
  late final Timer _tick = Timer.periodic(const Duration(seconds: 30), (_) {
    if (mounted) setState(() {});
  });

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(coverModeProvider)) return const SizedBox.shrink();
    final l10n = context.l10n;
    final last = ref
        .watch(
          batteryServerChecksProvider((
            radioKey: widget.radioKey,
            nodeKey: widget.publicKey,
          )),
        )
        .value
        ?.lastOrNull;
    final now = ref.watch(safetyClockProvider)();
    return Column(
      children: [
        if (last != null)
          _Fact(
            key: const ValueKey('uipg-battery'),
            label: l10n.infoBattery,
            value: '${(last.batteryMv / 1000).toStringAsFixed(2)} V',
          ),
        _Fact(
          key: const ValueKey('uipg-last-check'),
          label: l10n.uipgLastCheck,
          value: last == null
              ? l10n.never
              : timeAgo(last.at.millisecondsSinceEpoch ~/ 1000, now, l10n),
        ),
      ],
    );
  }
}

/// One thing known about the server.
class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value, super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          const SizedBox(width: 12),
          Flexible(child: Text(value, textAlign: TextAlign.end)),
        ],
      ),
    ),
  );
}

/// How a status check is getting on: the route it took, which try it is and
/// how long an answer may take. Afterwards, why none came.
class _Progress extends ConsumerWidget {
  const _Progress({required this.publicKey, required this.route});

  final String publicKey;

  /// The route saved for the server, as contacts keep it.
  final int? route;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final (trying, trouble) = ref.watch(
      statusCheckProvider(publicKey).select((s) => (s.trying, s.trouble)),
    );
    if (trying == null) {
      if (trouble == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Semantics(
          liveRegion: true,
          child: Text(switch (trouble) {
            StatusTrouble.notConnected => l10n.connectToTheRadioFirst,
            StatusTrouble.notSent => l10n.radioCouldNotSendRequest,
            StatusTrouble.noAnswer => l10n.noReplyFromServer,
          }, key: const ValueKey('uipg-trouble')),
        ),
      );
    }
    final wait = trying.wait;
    final text = [
      if (trying.flooded case final flooded?)
        flooded ? l10n.rloginRouteFlood : routeText(route, l10n),
      if (trying.of > 1) l10n.rloginAttempt(trying.number, trying.of),
      if (wait != null)
        l10n.uipgWaitUpTo(spanText((wait.inMilliseconds / 1000).ceil())),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(text, key: const ValueKey('uipg-progress')),
          ),
          // The words say it all, so the bar is only for looking at.
          if (wait != null && !MediaQuery.disableAnimationsOf(context))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: ExcludeSemantics(
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(trying.number),
                  tween: Tween(begin: 0, end: 1),
                  duration: wait,
                  builder: (_, done, _) => LinearProgressIndicator(value: done),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
