import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../theme/core_palette.dart';
import '../theme/core_theme.dart';

/// Gives the phone's status and navigation bars icons that show on the
/// theme in use, also on pages without a title bar.
class SystemBars extends StatelessWidget {
  const SystemBars({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: systemBarsFor(CorePalette.of(context)),
    child: child,
  );
}
