import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_lock.dart';
import '../app/app_pin.dart';
import '../app/storage_check.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import 'storage_problem.dart';

/// Asks once more before something that can't be taken back.
Future<bool> _sure(
  BuildContext context, {
  required String title,
  required String what,
  required String yes,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(what),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            key: const ValueKey('way-out-sure'),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

/// The way past a lock that only the PIN opens, once the PIN can't be read
/// any more: the app begins empty. Opened on top of the lock, and shows
/// nothing that is saved.
class LockWayOutScreen extends ConsumerStatefulWidget {
  const LockWayOutScreen({super.key});

  @override
  ConsumerState<LockWayOutScreen> createState() => _LockWayOutScreenState();
}

class _LockWayOutScreenState extends ConsumerState<LockWayOutScreen> {
  bool _working = false;
  String? _failed;

  Future<void> _go() async {
    final l10n = context.l10n;
    setState(() {
      _working = true;
      _failed = null;
    });
    String? failed;
    try {
      // A phone with no lock of its own can't say who is asking.
      if (await ref.read(appLockProvider.notifier).askPhone() ==
          AuthResult.failed) {
        failed = l10n.authFailedNothingChanged;
      } else if (mounted &&
          await _sure(
            context,
            title: l10n.pdevStartOver,
            what: l10n.pdevStartOverLast,
            yes: l10n.pdevStartOverYes,
          )) {
        final startOver = await ref.read(leaveLockedChatsProvider)();
        if (!mounted) return;
        if (startOver) {
          AppRoot.startOver(context);
        } else {
          // The PIN can be read again: back to where it is typed.
          Navigator.of(context).pop();
        }
        return;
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
      appBar: AppBar(title: Text(l10n.appLock)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    l10n.pdevStartOver,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                for (final text in [
                  l10n.pdevPinUnreadable,
                  l10n.pdevStartOverWhat,
                  l10n.pdevPinReturns,
                ]) ...[const SizedBox(height: 12), Text(text)],
                if (_failed case final failed?) ...[
                  const SizedBox(height: 12),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      failed,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                OutlinedButton(
                  key: const ValueKey('way-out-go'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  onPressed: _working ? null : _go,
                  child: Text(l10n.pdevStartOverYes),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Offers to empty secure storage when it still doesn't work after the
/// person has started over.
class StorageResetTile extends ConsumerStatefulWidget {
  const StorageResetTile({super.key});

  @override
  ConsumerState<StorageResetTile> createState() => _StorageResetTileState();
}

class _StorageResetTileState extends ConsumerState<StorageResetTile> {
  bool _working = false;

  Future<void> _reset() async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    if (!await _sure(
      context,
      title: l10n.pdevReset,
      what: l10n.pdevResetWhat,
      yes: l10n.pdevResetYes,
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _working = true);
    String said;
    try {
      if (await ref.read(appLockProvider.notifier).askPhone() ==
          AuthResult.failed) {
        said = l10n.authFailedNothingChanged;
      } else if (await ref.read(resetSecretsProvider)()) {
        if (mounted) AppRoot.startOver(context);
        return;
      } else {
        said = l10n.pdevResetNotNeeded;
        ref.invalidate(appPinProvider);
      }
    } on DbEncryptionException {
      said = l10n.pdevNotEncrypted;
    } on Object {
      said = l10n.pdevResetFailed;
    }
    if (!mounted) return;
    setState(() => _working = false);
    messenger.showSnackBar(SnackBar(content: Text(said)));
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(offersResetProvider)) return const SizedBox.shrink();
    final l10n = context.l10n;
    return ListTile(
      key: const ValueKey('storage-reset'),
      leading: const Icon(Icons.key_off_outlined),
      title: Text(l10n.pdevReset),
      subtitle: Text(l10n.pdevResetWhy),
      enabled: !_working,
      onTap: _reset,
    );
  }
}
