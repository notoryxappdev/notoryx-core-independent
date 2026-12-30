import 'package:flutter/material.dart';

import '../app/mentions.dart';
import '../l10n/l10n.dart';
import 'chats_tab.dart' show ChipBar;

/// Names to tap while an @ is being typed, for above the message box. Shows
/// nothing otherwise.
class MentionStrip extends StatelessWidget {
  const MentionStrip({
    super.key,
    required this.controller,
    required this.recent,
    required this.others,
  });

  final TextEditingController controller;

  /// Who wrote here lately, the newest first. Only asked for while an @ is
  /// being typed, like [others].
  final List<String> Function() recent;

  /// Everyone else who could be meant.
  final List<String> Function() others;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller,
    builder: (context, value, _) {
      final open = openMention(value);
      if (open == null) return const SizedBox.shrink();
      final names = mentionNames(
        open.typed,
        recent: recent(),
        others: others(),
      );
      if (names.isEmpty) return const SizedBox.shrink();
      // Part of the box, so tapping a name doesn't close the keyboard.
      return TextFieldTapRegion(
        child: ChipBar(
          children: [
            for (final name in names)
              ActionChip(
                avatar: const Icon(Icons.alternate_email, size: 18),
                label: Text(name),
                tooltip: context.l10n.mentionSomeone(name),
                onPressed: () =>
                    controller.value = completeMention(value, open, name),
              ),
          ],
        ),
      );
    },
  );
}
