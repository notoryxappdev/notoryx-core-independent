import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../theme/core_palette.dart';

/// One tab on the [CoreNavBar].
typedef NavItem = ({IconData icon, String label, int unread});

/// Space to leave after a list so its end clears the floating bar, and the
/// + button too with [button].
double roomUnderList(BuildContext context, {bool button = false}) =>
    MediaQuery.paddingOf(context).bottom + Gap.lg + (button ? 72 : 0);

/// The floating bar along the bottom: a frosted pill with a lighter one
/// that slides under the tab you're on.
class CoreNavBar extends StatelessWidget {
  const CoreNavBar({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
  });

  final List<NavItem> items;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final still = MediaQuery.disableAnimationsOf(context);
    final corners = BorderRadius.circular(28);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: Gap.md),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.xs, Gap.lg, 0),
        // Without a height factor this would fill the screen.
        child: Align(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ClipRRect(
              borderRadius: corners,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                child: Material(
                  color: p.dark
                      ? Color.lerp(
                          p.page,
                          p.surface,
                          0.35,
                        )!.withValues(alpha: 0.86)
                      : Colors.white.withValues(alpha: 0.86),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: AnimatedAlign(
                          duration: still
                              ? Duration.zero
                              : const Duration(milliseconds: 240),
                          curve: Curves.easeOutCubic,
                          alignment: AlignmentDirectional(
                            items.length < 2
                                ? 0
                                : 2 * selected / (items.length - 1) - 1,
                            0,
                          ),
                          child: FractionallySizedBox(
                            widthFactor: 1 / items.length,
                            heightFactor: 1,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: Gap.sm,
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: p.accent,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          for (final (i, item) in items.indexed)
                            Expanded(
                              child: _NavButton(
                                item: item,
                                selected: i == selected,
                                onTap: () {
                                  if (i != selected) {
                                    HapticFeedback.selectionClick();
                                  }
                                  onSelected(i);
                                },
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = CorePalette.of(context);
    final colour = selected ? p.onAccent : p.muted;
    final unread = item.unread;
    return Semantics(
      button: true,
      selected: selected,
      label: unread == 0
          ? item.label
          : '${item.label}, ${context.l10n.unreadCount(unread)}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        // The sliding highlight shows the press; a square flash behind it
        // would only smear it.
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Badge(
                  isLabelVisible: unread > 0,
                  label: Text(unread > 99 ? '99+' : '$unread'),
                  child: Icon(item.icon, size: 22, color: colour),
                ),
                const SizedBox(height: 3),
                // The bar can't grow sideways, so long words shrink to fit.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    item.label,
                    maxLines: 1,
                    style: TextStyle(
                      color: colour,
                      fontSize: 11,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
