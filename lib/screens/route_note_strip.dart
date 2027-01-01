import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/calls_for_help.dart';
import '../app/connection.dart';
import '../app/route_note.dart';
import '../app/safety.dart' show safetyProvider;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'flood_confirm.dart';

/// One line above the message box when the route to [contact] looks old or
/// keeps failing, with a new route or keeping this one. It never stops a
/// message, and is gone while an SOS runs or something that belongs to
/// anyone's safety is being typed.
class RouteNoteStrip extends ConsumerWidget {
  const RouteNoteStrip({
    required this.contact,
    required this.controller,
    super.key,
  });

  final Contact contact;
  final TextEditingController controller;

  Future<void> _renew(
    BuildContext context,
    WidgetRef ref,
    RouteDoubt doubt,
  ) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    if (!await confirmFlood(context, contact.name) || !context.mounted) return;
    final state = ref.read(connectionProvider);
    if (state is! Connected) return;
    final store = ref.read(storeProvider);

    String said;
    try {
      await state.sync.resetRoute(PublicKey.fromHex(contact.publicKey));
      said = l10n.routeResetTheNextMessageFloods;
      // The radio doesn't always say that the old route is gone.
      await keepDoubtfulRoute(store, contact, doubt);
    } on RadioRequestException {
      said = l10n.theRadioCouldNotResetThe;
    }
    messenger.showSnackBar(SnackBar(content: Text(said)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final doubt = ref
        .watch(
          routeNoteProvider((
            radioKey: contact.radioKey,
            publicKey: contact.publicKey,
          )),
        )
        .value;
    final connected = ref.watch(
      connectionProvider.select((c) => c is Connected),
    );
    final calling = ref.watch(
      safetyProvider.select((s) => s.value?.sosActive ?? false),
    );
    if (doubt == null || !connected || calling) return const SizedBox.shrink();
    final l10n = context.l10n;
    return ValueListenableBuilder(
      valueListenable: controller,
      builder: (context, typed, child) =>
          isSafetyText(typed.text) ? const SizedBox.shrink() : child!,
      child: Padding(
        key: const ValueKey('route-note'),
        padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(switch (doubt) {
              RouteDoubt.failing => l10n.grepRouteFailing,
              RouteDoubt.old => l10n.grepRouteOld(oldRouteAfter.inDays),
            }, style: Theme.of(context).textTheme.bodySmall),
            Wrap(
              children: [
                TextButton(
                  onPressed: () => _renew(context, ref, doubt),
                  child: Text(l10n.grepRouteNew),
                ),
                TextButton(
                  onPressed: () => keepDoubtfulRoute(
                    ref.read(storeProvider),
                    contact,
                    doubt,
                  ),
                  child: Text(l10n.grepRouteKeep),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
