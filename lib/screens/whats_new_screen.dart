import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/about.dart';
import '../app/whats_new.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/core_widgets.dart';
import 'help_page.dart';

/// What each version brought. Opening it takes the unread mark away.
class WhatsNewScreen extends ConsumerStatefulWidget {
  const WhatsNewScreen({super.key});

  @override
  ConsumerState<WhatsNewScreen> createState() => _WhatsNewScreenState();
}

class _WhatsNewScreenState extends ConsumerState<WhatsNewScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Built first, so that it can't put the mark back afterwards.
      await ref.read(newsUnreadProvider.future);
      if (mounted) await ref.read(newsUnreadProvider.notifier).seen();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final build = int.tryParse(
      ref.watch(appVersionProvider).value?.build ?? '',
    );
    final installed = build == null ? null : installedNews(build);
    return HelpPage(
      title: l10n.newsTitle,
      children: [
        for (final v in versionNews)
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.md),
            child: CoreTile(
              child: Padding(
                key: ValueKey('news-${v.build}'),
                padding: const EdgeInsets.all(Gap.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        l10n.newsVersion('${v.build}'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (v.build == installed)
                      Text(
                        l10n.newsInstalled,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      )
                    else if (build != null && v.build > build)
                      Text(l10n.newsComing),
                    for (final line in v.news)
                      Padding(
                        padding: const EdgeInsets.only(top: Gap.sm),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const ExcludeSemantics(child: Text('•  ')),
                            Expanded(child: Text(line(l10n))),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
