import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_lock.dart';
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
  bool _between = false;

  /// For one frame there is nothing at all. Otherwise the new app would take
  /// over the pages of the old one, which keep their place by a global key.
  void _startOver() {
    setState(() => _between = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _between = false;
        _start++;
      });
    });
  }

  @override
  Widget build(BuildContext context) => _between
      ? const SizedBox.shrink()
      : ProviderScope(key: ValueKey(_start), child: widget.child);
}

/// Shows [child], or why nothing can be shown when the phone's secure
/// storage doesn't give the key to the saved chats.
class StorageGate extends ConsumerWidget {
  const StorageGate({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(databaseGivenUpProvider, (_, gone) {
      if (gone.value ?? false) AppRoot.startOver(context);
    });
    return switch (ref.watch(storageProblemProvider).value) {
      final problem? => StorageProblemPage(details: problem.reason),
      null => child,
    };
  }
}

/// Explains that the saved chats can't be opened now, and what to do. Stands
/// outside the app's pages, so it has no page to open others on.
class StorageProblemPage extends ConsumerStatefulWidget {
  const StorageProblemPage({required this.details, super.key});

  /// What the system said.
  final String details;

  @override
  ConsumerState<StorageProblemPage> createState() => _StorageProblemPageState();
}

class _StorageProblemPageState extends ConsumerState<StorageProblemPage> {
  bool _showDetails = false;
  bool _asking = false;
  bool _working = false;
  String? _failed;

  /// Begins without the saved chats, once the phone says it is the owner who
  /// asks. A phone with no lock can't say.
  Future<void> _begin() async {
    final l10n = context.l10n;
    setState(() {
      _working = true;
      _failed = null;
    });
    String? failed;
    try {
      if (await ref.read(appAuthenticatorProvider)() == AuthResult.failed) {
        failed = l10n.authFailedNothingChanged;
      } else {
        await ref.read(setChatsAsideProvider)();
        if (mounted) AppRoot.startOver(context);
      }
    } on Object catch (e) {
      failed = '$e';
    }
    if (!mounted) return;
    setState(() {
      _working = false;
      _failed = failed;
    });
  }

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
                const SizedBox(height: 8),
                if (!_asking)
                  TextButton(
                    key: const ValueKey('storage-start-over'),
                    onPressed: () => setState(() => _asking = true),
                    child: Text(l10n.pdevStartOver),
                  )
                else ...[
                  // No dialog: there is no page to open one on.
                  const Divider(),
                  Text(l10n.pdevStartOver, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      '${l10n.pdevStartOverWhat}\n\n${l10n.pdevPinReturns}',
                    ),
                  ),
                  if (_failed case final failed?) ...[
                    const SizedBox(height: 8),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        failed,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  OutlinedButton(
                    key: const ValueKey('storage-start-over-yes'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                    onPressed: _working ? null : _begin,
                    child: Text(l10n.pdevStartOverYes),
                  ),
                  TextButton(
                    key: const ValueKey('storage-start-over-no'),
                    onPressed: _working
                        ? null
                        : () => setState(() => _asking = false),
                    child: Text(l10n.cancel),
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
