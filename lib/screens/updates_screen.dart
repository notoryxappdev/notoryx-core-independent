import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/about.dart';
import '../app/connection.dart';
import '../app/time_ago.dart';
import '../app/updates.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/core_widgets.dart';
import '../widgets/linked_text.dart' show pageOpenerProvider;
import '../widgets/notice.dart';
import 'help_page.dart';

/// Whether a newer app or newer radio firmware is out. It asks when the
/// person taps the button, or once a day if they switch that on, and only
/// ever tells them: downloading is up to them.
class UpdatesScreen extends ConsumerWidget {
  const UpdatesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final updates = ref.watch(updatesProvider).value ?? const Updates();
    final notifier = ref.read(updatesProvider.notifier);
    final app = ref.watch(appVersionProvider).value;
    final firmware = switch (ref.watch(connectionProvider)) {
      Connected(:final radio) => radio.device.firmwareVersion,
      _ => null,
    };
    final checked = updates.checkedAt;
    return HelpPage(
      title: l10n.newsUpdates,
      children: [
        _UpdateCard(
          key: const ValueKey('update-app'),
          icon: Icons.phone_android,
          title: l10n.app,
          installed: app?.version,
          news: ref.watch(appUpdateProvider),
          problem: updates.appProblem,
          page: appReleasePage,
        ),
        _UpdateCard(
          key: const ValueKey('update-firmware'),
          icon: Icons.memory,
          title: l10n.infoFirmware,
          installed: firmware,
          news: ref.watch(firmwareUpdateProvider),
          problem: updates.firmwareProblem,
          page: firmwareReleasePage,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, 0),
          child: FilledButton.icon(
            key: const ValueKey('update-check'),
            onPressed: updates.checking
                ? null
                : () => unawaited(notifier.checkNow()),
            icon: updates.checking
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            label: Text(l10n.reachCheckNow),
          ),
        ),
        HelpText(
          checked == null
              ? l10n.newsNever
              : l10n.newsChecked(
                  timeAgo(
                    checked.millisecondsSinceEpoch ~/ 1000,
                    ref.read(updateClockProvider)(),
                    l10n,
                  ),
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
          child: CoreTile(
            child: SwitchListTile(
              key: const ValueKey('update-daily'),
              title: Text(l10n.newsDaily),
              subtitle: Text(l10n.newsDailyNote),
              value: updates.daily,
              onChanged: (on) => unawaited(notifier.setDaily(on)),
            ),
          ),
        ),
      ],
    );
  }
}

/// The installed version of one of the two, and what is known about newer
/// ones.
class _UpdateCard extends ConsumerWidget {
  const _UpdateCard({
    super.key,
    required this.icon,
    required this.title,
    required this.installed,
    required this.news,
    required this.problem,
    required this.page,
  });

  final IconData icon;
  final String title;
  final String? installed;
  final UpdateNews news;
  final UpdateProblem problem;
  final Uri Function(String tag) page;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final version = news.version;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
      child: CoreTile(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: Icon(icon),
              title: Text(title),
              subtitle: Text(
                [
                  if (installed case final has?) l10n.newsHave(has),
                  ?switch (problem) {
                    UpdateProblem.none => null,
                    UpdateProblem.noAnswer => l10n.newsFailed,
                    UpdateProblem.unreadable => l10n.newsUnreadable,
                  },
                  ?switch (news.state) {
                    UpdateState.newer => l10n.newsNewer(version!),
                    UpdateState.current => l10n.newsCurrent,
                    // Still worth saying what the newest is.
                    UpdateState.unknown =>
                      version == null ? null : l10n.newsNewer(version),
                  },
                ].join('\n'),
              ),
            ),
            if (news.tag case final tag? when news.state != UpdateState.current)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.md),
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final opened = await ref.read(pageOpenerProvider)(
                      page(tag),
                    );
                    if (!opened && context.mounted) {
                      showNotice(context, l10n.openLinkFailed);
                    }
                  },
                  icon: const Icon(Icons.open_in_new),
                  label: Text(l10n.newsOpenPage),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A quiet line saying that a newer app or newer radio firmware is out,
/// which can be put away. Shows nothing when there is nothing to say.
class AppUpdateNote extends ConsumerWidget {
  const AppUpdateNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final hidden = ref.watch(updatesProvider).value?.hidden ?? const {};
    final notes = [
      (l10n.app, ref.watch(appUpdateProvider)),
      (l10n.infoFirmware, ref.watch(firmwareUpdateProvider)),
    ];
    return Column(
      children: [
        for (final (what, news) in notes)
          if (news.state == UpdateState.newer && !hidden.contains(news.tag))
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
              child: CoreTile(
                child: ListTile(
                  key: ValueKey('update-note-${news.tag}'),
                  leading: const Icon(Icons.new_releases_outlined),
                  title: Text('$what: ${l10n.newsNewer(news.version!)}'),
                  trailing: IconButton(
                    tooltip: l10n.close,
                    icon: const Icon(Icons.close),
                    onPressed: () =>
                        ref.read(updatesProvider.notifier).hide(news.tag!),
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const UpdatesScreen(),
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }
}
