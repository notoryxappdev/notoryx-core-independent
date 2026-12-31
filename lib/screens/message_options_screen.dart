import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/demo_mode.dart';
import '../app/try_counts.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/choice_tile.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/core_widgets.dart';
import 'background_layer.dart';
import 'read_new_tiles.dart';
import 'translation_tiles.dart';

const _cardMargin = EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm);

/// How messages are sent, read out and translated.
class MessageOptionsScreen extends ConsumerWidget {
  const MessageOptionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return BackgroundLayer(
      scene: BackdropScene.more,
      themeOnly: true,
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.clangMsgOptions)),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: EdgeInsets.only(bottom: roomUnderList(context)),
              children: [
                SectionLabel(l10n.clangTries),
                const GlassCard(margin: _cardMargin, child: TryCountTiles()),
                // Neither works in the demo.
                if (!ref.watch(demoModeProvider)) ...[
                  SectionLabel(l10n.clangRead),
                  const GlassCard(margin: _cardMargin, child: ReadNewTiles()),
                  SectionLabel(l10n.clangTr),
                  const GlassCard(
                    margin: _cardMargin,
                    child: TranslationTiles(),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// How often a direct message is tried, what that means, and the way back
/// to the usual counts.
class TryCountTiles extends ConsumerWidget {
  const TryCountTiles({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final counts = ref.watch(tryCountsProvider).value ?? usualTries;
    void save(TryCounts next) =>
        unawaited(setTryCounts(ref.read(storeProvider), next));
    final choices = {for (final n in tryChoices) n: l10n.deliveryTries(n)};
    final wait = leastWait(counts.route + counts.flood).inSeconds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChoiceTile<int>(
          key: const ValueKey('tries-route'),
          icon: Icons.route_outlined,
          title: l10n.clangTriesRoute,
          value: counts.route,
          choices: choices,
          onChanged: (n) => save((route: n, flood: counts.flood)),
        ),
        ChoiceTile<int>(
          key: const ValueKey('tries-flood'),
          icon: Icons.cell_tower,
          title: l10n.clangTriesFlood,
          value: counts.flood,
          choices: choices,
          onChanged: (n) => save((route: counts.route, flood: n)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Text(
            [
              l10n.clangTriesFails(wait),
              l10n.clangTriesDetail,
              l10n.clangTriesSafety,
            ].join('\n\n'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        if (counts != usualTries)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton(
                key: const ValueKey('tries-usual'),
                onPressed: () => save(usualTries),
                child: Text(l10n.clangTriesUsual),
              ),
            ),
          ),
      ],
    );
  }
}
