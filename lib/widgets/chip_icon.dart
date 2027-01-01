import 'package:flutter/material.dart';

import '../theme/core_palette.dart';

/// The picture on a chip that can be picked. A picked chip is filled with
/// the accent colour, which the usual icon colour doesn't read on.
class ChipIcon extends StatelessWidget {
  const ChipIcon(this.icon, {required this.picked, super.key});

  final IconData icon;
  final bool picked;

  @override
  Widget build(BuildContext context) => Icon(
    icon,
    size: 18,
    color: picked ? CorePalette.of(context).onAccent : null,
  );
}
