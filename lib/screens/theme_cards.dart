import 'package:flutter/material.dart';

import '../app/appearance.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/core_widgets.dart';

/// Every theme as a card with a tiny picture of the app in its colours, two
/// beside each other, or one where large text needs the room. [chosen] is
/// marked.
class ThemeCards extends StatelessWidget {
  const ThemeCards({
    required this.chosen,
    required this.onChosen,
    this.keyPrefix = '',
    super.key,
  });

  final AppThemeChoice chosen;
  final ValueChanged<AppThemeChoice> onChosen;

  /// Tells the cards of two lists on one page apart.
  final String keyPrefix;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
    child: LayoutBuilder(
      builder: (context, room) => TileGrid(
        columns: room.maxWidth < MediaQuery.textScalerOf(context).scale(145) * 2
            ? 1
            : 2,
        children: [
          for (final theme in AppThemeChoice.values)
            _ThemeCard(
              key: ValueKey('${keyPrefix}theme-${theme.name}'),
              theme: theme,
              chosen: theme == chosen,
              onTap: () => onChosen(theme),
            ),
        ],
      ),
    ),
  );
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.theme,
    required this.chosen,
    required this.onTap,
    super.key,
  });

  final AppThemeChoice theme;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final l10n = context.l10n;
    return Semantics(
      container: true,
      inMutuallyExclusiveGroup: true,
      checked: chosen,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: chosen ? p.accent : p.line,
            width: chosen ? 3 : 1,
          ),
        ),
        child: CoreTile(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ThemePicture(theme),
                const SizedBox(height: Gap.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        theme.label(l10n),
                        style: TextStyle(
                          color: p.ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (chosen)
                      Icon(Icons.check_circle, size: 20, color: p.accent),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  theme.description(l10n),
                  style: TextStyle(color: p.muted, fontSize: 12.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The app in small: a heading, the radio's card, a message from someone
/// and one of your own.
class ThemePicture extends StatelessWidget {
  const ThemePicture(this.choice, {super.key});

  final AppThemeChoice choice;

  @override
  Widget build(BuildContext context) {
    final p =
        choice.palette ??
        CorePalette.fromScheme(
          schemeFor(choice, MediaQuery.platformBrightnessOf(context)),
        );
    return ExcludeSemantics(
      child: Container(
        height: 92,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: p.page,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.lineStrong),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Row(
              spacing: 4,
              children: [
                _Bar(p.ink, width: 34, height: 5),
                const Spacer(),
                _Bar(p.signal, width: 6),
                _Bar(p.second, width: 6),
                _Bar(p.third, width: 6),
              ],
            ),
            Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: p.card,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                spacing: 6,
                children: [
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: p.accent, width: 3),
                    ),
                  ),
                  Flexible(child: _Bar(p.ink, width: 30, height: 4)),
                  Flexible(child: _Bar(p.muted, width: 18, height: 4)),
                ],
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: _Bar(p.high, width: 48, height: 11),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: _Bar(p.mine, width: 56, height: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar(this.colour, {required this.width, this.height = 6});

  final Color colour;
  final double width, height;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: colour,
      borderRadius: BorderRadius.circular(height / 2),
    ),
  );
}
