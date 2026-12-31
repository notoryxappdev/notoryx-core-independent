import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

/// How to do a wardrive, in seven short parts.
class WardriveGuideScreen extends StatelessWidget {
  const WardriveGuideScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final parts = [
      (Icons.play_arrow, l10n.wdGuideStart, l10n.wdGuideStartBody),
      (Icons.tune, l10n.wdGuideModes, l10n.wdGuideModesBody),
      (Icons.palette_outlined, l10n.wdGuideColours, l10n.wdGuideColoursBody),
      (Icons.volume_down_outlined, l10n.wdGuideManners, l10n.wdGuideMannersBody),
      (
        Icons.settings_input_antenna,
        l10n.wdGuideAntenna,
        l10n.wdGuideAntennaBody,
      ),
      (
        Icons.battery_charging_full,
        l10n.wdGuideScreen,
        l10n.wdGuideScreenBody,
      ),
      (Icons.ios_share, l10n.wdGuideShare, l10n.wdGuideShareBody),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.wdGuide)),
      body: ListView(
        children: [
          for (final (i, (icon, title, body)) in parts.indexed)
            ExpansionTile(
              leading: Icon(icon),
              title: Text(title),
              initiallyExpanded: i == 0,
              expandedAlignment: AlignmentDirectional.centerStart,
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [Text(body)],
            ),
        ],
      ),
    );
  }
}
