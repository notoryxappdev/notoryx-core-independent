import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/storage_check.dart';
import '../l10n/l10n.dart';

/// Holds everything the app keeps in memory, and can start it over.
class AppRoot extends StatefulWidget {
  const AppRoot({required this.child, super.key});

  final Widget child;

  /// Starts the app over, as if it had just been opened.
  static void startOver(BuildContext context) =>
      context.findAncestorStateOfType<_AppRootState>()?._startOver();

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  int _start = 0;

  void _startOver() => setState(() => _start++);

  @override
  Widget build(BuildContext context) =>
      ProviderScope(key: ValueKey(_start), child: widget.child);
}

/// Shows [child], or why nothing can be shown when the phone's secure
/// storage doesn't give the key to the saved chats.
class StorageGate extends ConsumerWidget {
  const StorageGate({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      switch (ref.watch(storageProblemProvider).value) {
        final problem? => StorageProblemPage(details: problem.reason),
        null => child,
      };
}

/// Explains that the saved chats can't be opened now, and what to do. Stands
/// outside the app's pages, so it has no page to open others on.
class StorageProblemPage extends StatefulWidget {
  const StorageProblemPage({required this.details, super.key});

  /// What the system said.
  final String details;

  @override
  State<StorageProblemPage> createState() => _StorageProblemPageState();
}

class _StorageProblemPageState extends State<StorageProblemPage> {
  bool _showDetails = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                const ExcludeSemantics(
                  child: Icon(Icons.key_off_outlined, size: 56),
                ),
                const SizedBox(height: 16),
                Semantics(
                  header: true,
                  child: Text(
                    l10n.pdevStorageTitle,
                    style: theme.textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                ),
                for (final text in [
                  l10n.pdevStorageWhy,
                  l10n.pdevStorageDo,
                  l10n.pdevStorageSafety,
                  l10n.pdevStorageDont,
                ]) ...[const SizedBox(height: 12), Text(text)],
                const SizedBox(height: 24),
                FilledButton(
                  key: const ValueKey('storage-try-again'),
                  onPressed: () => AppRoot.startOver(context),
                  child: Text(l10n.tryNow),
                ),
                const SizedBox(height: 8),
                TextButton(
                  key: const ValueKey('storage-details'),
                  onPressed: () => setState(() => _showDetails = !_showDetails),
                  child: Text(l10n.pdevDetails),
                ),
                if (_showDetails)
                  Text(widget.details, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
