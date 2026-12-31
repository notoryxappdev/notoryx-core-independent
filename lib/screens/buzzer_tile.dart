import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/buzzer.dart';
import '../l10n/l10n.dart';

/// Switches the connected radio's buzzer. Shows nothing for a radio that
/// doesn't say whether its buzzer is on.
class BuzzerTile extends ConsumerStatefulWidget {
  const BuzzerTile({super.key});

  @override
  ConsumerState<BuzzerTile> createState() => _BuzzerTileState();
}

class _BuzzerTileState extends ConsumerState<BuzzerTile> {
  bool _busy = false;

  Future<void> _set(bool on) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.l10n.buzzFailed;
    setState(() => _busy = true);
    final taken = await ref.read(buzzerProvider.notifier).set(on: on);
    if (mounted) setState(() => _busy = false);
    if (!taken) messenger.showSnackBar(SnackBar(content: Text(failed)));
  }

  @override
  Widget build(BuildContext context) {
    final on = ref.watch(buzzerProvider).value;
    if (on == null) return const SizedBox.shrink();
    return SwitchListTile(
      key: const ValueKey('settings-buzzer'),
      secondary: const Icon(Icons.volume_up_outlined),
      title: Text(context.l10n.buzzTitle),
      subtitle: Text(context.l10n.buzzDetail),
      value: on,
      onChanged: _busy ? null : _set,
    );
  }
}
