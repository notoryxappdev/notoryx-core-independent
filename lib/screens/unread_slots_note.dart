import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../l10n/l10n.dart';

/// Says that the radio didn't answer about some of its channels, and that
/// nothing was lost by it. Shows nothing when it told of all.
class UnreadSlotsNote extends ConsumerWidget {
  const UnreadSlotsNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(unreadSlotsProvider).value?.length ?? 0;
    if (count == 0) return const SizedBox.shrink();
    return ListTile(
      key: const ValueKey('unread-slots'),
      leading: const Icon(Icons.info_outline),
      title: Text(context.l10n.msndSlotsUnread(count)),
    );
  }
}
