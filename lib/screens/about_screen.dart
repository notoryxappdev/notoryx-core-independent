import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/about.dart';
import '../app/cover_mode.dart';
import '../app/connection.dart';
import 'backup_screen.dart';
import 'field_guide_screen.dart';
import 'internet_use_screen.dart';
import 'updates_screen.dart';
import '../l10n/l10n.dart';

/// The app's version, where it comes from, and the details to put in a
/// problem report.
class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key});

  Future<void> _copy(BuildContext context, String text, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: text));
    messenger.showSnackBar(SnackBar(content: Text(done)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final app = ref.watch(appVersionProvider).value;
    final platform = ref.watch(platformDescriptionProvider);
    final connection = ref.watch(connectionProvider);
    final details = app == null
        ? null
        : reportDetails(app: app, platform: platform, connection: connection);

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.about)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            app?.name ?? 'NOTORYX Independent',
            style: theme.textTheme.headlineSmall,
          ),
          Text(
            app == null
                ? context.l10n.versionLoading
                : context.l10n.versionBuild(app.version, app.build),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            context.l10n.anIndependentMeshCoreCompanionAppPart,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 24),
          Text(context.l10n.reportAProblem, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            context.l10n.openAnIssueOnTheReleases,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          if (details != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(
                  details,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.tonalIcon(
              onPressed: details == null
                  ? null
                  : () => _copy(context, details, context.l10n.detailsCopied),
              icon: const Icon(Icons.copy),
              label: Text(context.l10n.copyDetails),
            ),
          ),
          const SizedBox(height: 24),
          _Link(
            label: context.l10n.downloadsAndReports,
            url: releasesUrl,
            onCopy: () => _copy(context, releasesUrl, context.l10n.linkCopied),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.menu_book_outlined),
            title: Text(context.l10n.fieldGuide),
            subtitle: Text(context.l10n.shortHelpThatWorksOffline),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const FieldGuideScreen()),
            ),
          ),
          ListTile(
            key: const ValueKey('about-updates'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.new_releases_outlined),
            title: Text(context.l10n.newsUpdates),
            subtitle: Text(context.l10n.newsUpdatesNote),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const UpdatesScreen()),
            ),
          ),
          ListTile(
            key: const ValueKey('about-privacy'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.privacy_tip_outlined),
            title: Text(context.l10n.coveragePrivacyTitle),
            subtitle: Text(context.l10n.privNote),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const InternetUseScreen(),
              ),
            ),
          ),
          // Left out under the cover: it would ask for the PIN.
          if (!ref.watch(coverModeProvider))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.backup_outlined),
              title: Text(context.l10n.backupAndRestore),
              subtitle: Text(context.l10n.moveYourChatsToANew),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const BackupScreen()),
              ),
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: Text(context.l10n.openSourceLicences),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showLicensePage(
              context: context,
              applicationName: app?.name ?? 'NOTORYX Independent',
              applicationVersion: app?.version,
            ),
          ),
        ],
      ),
    );
  }
}

class _Link extends StatelessWidget {
  const _Link({required this.label, required this.url, required this.onCopy});

  final String label;
  final String url;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.link),
    title: Text(label),
    subtitle: SelectableText(url),
    trailing: IconButton(
      tooltip: context.l10n.copyLink2(label),
      icon: const Icon(Icons.copy),
      onPressed: onCopy,
    ),
  );
}
