import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/quiet_call.dart' show shownSafetyProvider;
import '../data/data.dart';
import '../l10n/l10n.dart';
import 'notice.dart';

/// Pulling the list in [child] down reads it from the radio again. Without
/// a radio there is nothing to read, and during an SOS the radio is left to
/// that.
class ReadAgain extends ConsumerWidget {
  const ReadAgain({required this.read, required this.child, super.key});

  final Future<Object?> Function(MeshSync sync) read;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = switch (ref.watch(connectionProvider)) {
      Connected(:final sync) => sync,
      _ => null,
    };
    // One that the cover hides must not be told by a list that won't move.
    final sos = ref.watch(shownSafetyProvider.select((s) => s.sosActive));
    final scrolling = ScrollConfiguration.of(context);
    return RefreshIndicator(
      // Always there, so what the list was showing isn't lost when the
      // radio comes and goes.
      notificationPredicate: (n) =>
          sync != null &&
          !sos &&
          n.metrics.axis == Axis.vertical &&
          defaultScrollNotificationPredicate(n),
      onRefresh: () async {
        try {
          await read(sync!);
        } on Exception {
          if (context.mounted) {
            showNotice(context, context.l10n.errRadioDidNotAnswer);
          }
        }
      },
      // A list shorter than the page has to give way to the pull too.
      child: ScrollConfiguration(
        behavior: scrolling.copyWith(
          physics: AlwaysScrollableScrollPhysics(
            parent: scrolling.getScrollPhysics(context),
          ),
        ),
        child: child,
      ),
    );
  }
}
