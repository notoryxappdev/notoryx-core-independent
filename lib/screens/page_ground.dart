import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_background.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';

/// [theme] with the ground put behind every page.
ThemeData grounded(ThemeData theme) => theme.copyWith(
  pageTransitionsTheme: groundedTransitions(theme.pageTransitionsTheme),
);

/// Gives every page of the app the theme's leather or glow, in one place, so
/// the look doesn't change from page to page. A page with a `BackgroundLayer`
/// of its own draws that instead.
PageTransitionsTheme groundedTransitions(PageTransitionsTheme from) =>
    PageTransitionsTheme(
      builders: {
        for (final platform in TargetPlatform.values)
          platform: _Grounded(
            from.builders[platform] ?? const ZoomPageTransitionsBuilder(),
          ),
      },
    );

/// The system's own page change, with the ground behind the page.
class _Grounded extends PageTransitionsBuilder {
  const _Grounded(this.own);

  final PageTransitionsBuilder own;

  @override
  Duration get transitionDuration => own.transitionDuration;

  @override
  Duration get reverseTransitionDuration => own.reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      own.delegatedTransition;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => own.buildTransitions(
    route,
    context,
    animation,
    secondaryAnimation,
    PageGround(child: child),
  );

  @override
  bool operator ==(Object other) => other is _Grounded && other.own == own;

  @override
  int get hashCode => Object.hash(_Grounded, own);
}

/// The theme's ground behind a page. It stands still, as it is often under
/// text, and leaves the page alone when the person has a background of their
/// own: that one is only for pages made for it.
class PageGround extends ConsumerStatefulWidget {
  const PageGround({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<PageGround> createState() => PageGroundState();
}

class PageGroundState extends ConsumerState<PageGround> {
  final _layers = <Object>{};
  bool _hidden = false;

  /// Told by a layer on the page that it draws the ground itself, or with
  /// [on] false that it no longer does.
  void drawnBy(Object layer, {required bool on}) {
    on ? _layers.add(layer) : _layers.remove(layer);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _hidden != _layers.isNotEmpty) {
        setState(() => _hidden = _layers.isNotEmpty);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bare = ref.watch(appBackgroundProvider.select((bg) => bg.isCustom));
    final theme = Theme.of(context);
    // Always the same widgets around the page, so it is never built anew.
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: bare || _hidden
              ? const SizedBox.shrink()
              : const ThemeBackdrop(scene: BackdropScene.more, still: true),
        ),
        BackdropGround(
          leather: !bare && CorePalette.of(context).leather,
          child: Theme(
            data: bare
                ? theme
                : theme.copyWith(scaffoldBackgroundColor: Colors.transparent),
            child: widget.child,
          ),
        ),
      ],
    );
  }
}
