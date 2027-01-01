import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/read_new.dart';
import '../l10n/l10n.dart';

/// Shows [child], with a bar over it to stop while something is read aloud.
class ReadingBar extends ConsumerWidget {
  const ReadingBar({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reading = ref.watch(readingAloudProvider);
    final media = MediaQuery.of(context);
    return Column(
      children: [
        if (reading) const _Bar(key: ValueKey('reading-bar')),
        // Always the same widgets around it, so it is never built anew.
        Expanded(
          key: const ValueKey('under-reading-bar'),
          child: MediaQuery(
            data: reading ? media.removePadding(removeTop: true) : media,
            child: child,
          ),
        ),
      ],
    );
  }
}

class _Bar extends ConsumerWidget {
  const _Bar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.secondaryContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
          child: Row(
            children: [
              ExcludeSemantics(
                child: Icon(
                  Icons.volume_up_outlined,
                  color: colors.onSecondaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l10n.clangReading,
                  style: TextStyle(color: colors.onSecondaryContainer),
                ),
              ),
              TextButton(
                key: const ValueKey('reading-stop'),
                style: TextButton.styleFrom(
                  foregroundColor: colors.onSecondaryContainer,
                  minimumSize: const Size(64, 48),
                ),
                onPressed: () =>
                    unawaited(ref.read(readingAloudProvider.notifier).stop()),
                child: Text(l10n.stop),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
