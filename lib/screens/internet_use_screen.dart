import 'package:flutter/material.dart';

import '../app/internet_use.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/core_widgets.dart';
import 'help_page.dart';

/// In plain words, everything in the app that uses the internet or the
/// person's own network, and what sets it off.
class InternetUseScreen extends StatelessWidget {
  const InternetUseScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final small = Theme.of(context).textTheme.bodySmall;
    return HelpPage(
      title: l10n.coveragePrivacyTitle,
      children: [
        HelpText(l10n.privIntro),
        for (final when in InternetWhen.values) ...[
          SectionLabel(switch (when) {
            InternetWhen.always => l10n.privAlways,
            InternetWhen.onRequest => l10n.privOnRequest,
            InternetWhen.switchedOn => l10n.privSwitchedOn,
            InternetWhen.localOnly => l10n.privLocalOnly,
          }),
          for (final use in internetUses)
            if (use.when == when)
              Padding(
                key: ValueKey('internet-${use.id}'),
                padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
                child: CoreTile(
                  child: Padding(
                    padding: const EdgeInsets.all(Gap.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          use.title(l10n),
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: Gap.xs),
                        Text(use.text(l10n)),
                        if (use.hosts.isNotEmpty) ...[
                          const SizedBox(height: Gap.xs),
                          Text(
                            l10n.privServers(use.hosts.join(', ')),
                            style: small,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
        ],
      ],
    );
  }
}
