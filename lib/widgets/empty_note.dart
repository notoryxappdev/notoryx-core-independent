import 'package:flutter/material.dart';

import '../theme/core_palette.dart';

/// What an empty page shows: a picture, what is missing, how it gets there,
/// and where it helps a button or two. Scrolls when it doesn't fit.
class EmptyNote extends StatelessWidget {
  const EmptyNote({
    super.key,
    required this.icon,
    required this.title,
    this.hint,
    this.actions = const [],
    this.inList = false,
  });

  final IconData icon;
  final String title;
  final String? hint;
  final List<Widget> actions;

  /// Inside a list that scrolls already.
  final bool inList;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final text = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        // So a pull down to refresh works here too.
        physics: inList
            ? const NeverScrollableScrollPhysics()
            : const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          Gap.xl,
          Gap.xl,
          Gap.xl,
          Gap.xl + MediaQuery.paddingOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 88,
                  height: 88,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: p.accent.withValues(alpha: 0.14),
                  ),
                  child: Icon(icon, size: 40, color: p.ink),
                ),
              ),
              const SizedBox(height: Gap.lg),
              Text(title, textAlign: TextAlign.center, style: text.titleMedium),
              if (hint case final hint?) ...[
                const SizedBox(height: Gap.sm),
                Text(
                  hint,
                  textAlign: TextAlign.center,
                  style: text.bodyMedium?.copyWith(color: p.muted),
                ),
              ],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: Gap.lg),
                Wrap(
                  spacing: Gap.sm,
                  runSpacing: Gap.sm,
                  alignment: WrapAlignment.center,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
