import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/share_button.dart';
import '../app/backup_service.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../data/backup_crypto.dart';
import '../data/core_import.dart';
import '../l10n/l10n.dart';
import 'key_loss_guard.dart';
import 'pin_pad.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

/// Save everything to an encrypted file, or bring it back on a new phone.
class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  final _password = TextEditingController();
  final _again = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _show = false;
  String? _working;

  @override
  void dispose() {
    _password.dispose();
    _again.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  String? get _passwordProblem {
    final p = _password.text;
    if (p.length < minBackupPassword) {
      return context.l10n.atLeastCharacters(minBackupPassword);
    }
    if (_again.text != p) return context.l10n.passwordsDontMatch;
    return null;
  }

  Future<void> _backUp([ShareFrom? share]) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    setState(() => _working = l10n.encryptingBusy);
    try {
      final saved = await ref
          .read(backupServiceProvider)
          .backUp(
            _password.text,
            handOver: share == null
                ? null
                : (save, name, bytes) => handOver(share, save, name, bytes),
          );
      if (saved == null) return;
      if (saved) {
        _password.clear();
        _again.clear();
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text(saved ? l10n.backupSavedKeepPassword : l10n.notSaved),
        ),
      );
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.backupFailed(e))));
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  Future<void> _restore() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final service = ref.read(backupServiceProvider);
    final file = await service.pick();
    if (file == null || !mounted) return;
    final password = await _askPassword();
    if (password == null || !mounted) return;
    setState(() => _working = l10n.openingBusy);
    try {
      final backup = await service.open(file, password);
      if (!mounted) return;
      setState(() => _working = null);
      final when = backup.info.exportedAt.toLocal();
      final materialL10n = MaterialLocalizations.of(context);
      final choice = await askKeyLoss(
        context,
        title: l10n.replaceEverythingOnThisDevice,
        body:
            '${l10n.theBackupFromAppReplacesAll(materialL10n.formatMediumDate(when), TimeOfDay.fromDateTime(when).format(context), backup.info.appVersion)}'
            '\n\n${l10n.keyLossRestore}',
        proceed: l10n.replace,
        backUp: l10n.saveBackupFile,
      );
      if (!mounted) return;
      if (choice == KeyLossChoice.backUp) {
        // Saving needs a password, so go to its box when there isn't one.
        if (_passwordProblem == null) return await _backUp();
        _passwordFocus.requestFocus();
        return;
      }
      if (choice != KeyLossChoice.proceed) return;
      setState(() => _working = l10n.restoringBusy);
      final summary = await service.restore(backup);
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.restoredSummary(summary.messages, summary.radios)),
        ),
      );
    } on BackupException catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(backupProblemText(l10n, e.problem))),
      );
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.restoreFailed(e))));
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  Future<void> _importCore() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final service = ref.read(backupServiceProvider);
    final file = await service.pick();
    if (file == null || !mounted) return;
    final password = await _askPassword();
    if (password == null || !mounted) return;
    setState(() => _working = l10n.bringingInCoreHistory);
    try {
      final result = await service.importFromCore(file, password);
      messenger.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 8),
          content: Text(
            result.skippedRadios == 0
                ? l10n.coreHistoryAdded(result.added)
                : l10n.coreHistoryAddedSomeSkipped(
                    result.added,
                    result.skippedRadios,
                  ),
          ),
        ),
      );
    } on CoreImportException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(switch (e.problem) {
            CoreImportProblem.notCoreBackup => l10n.notACoreBackup,
            CoreImportProblem.wrongPassword => l10n.coreBackupWrongPassword,
            CoreImportProblem.noHistory => l10n.coreBackupHasNoHistory,
          }),
        ),
      );
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.restoreFailed(e))));
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  Future<String?> _askPassword() => showDialog<String>(
    context: context,
    builder: (context) => const _PasswordDialog(),
  );

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    // This screen would give the cover away, so it asks for the real PIN.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final theme = Theme.of(context);
    final state = ref.watch(connectionProvider);
    final disconnected = state is Disconnected || state is ViewingSaved;
    final problem = _passwordProblem;
    final busy = _working != null;

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.backupAndRestore)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_working case final working?)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(
                children: [
                  const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Text(working),
                ],
              ),
            ),
          Text(context.l10n.backUp, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            context.l10n.savesEverythingInThisAppChats,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            focusNode: _passwordFocus,
            obscureText: !_show,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: context.l10n.password,
              suffixIcon: IconButton(
                tooltip: _show
                    ? context.l10n.hidePassword
                    : context.l10n.showPassword,
                icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _show = !_show),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _again,
            obscureText: !_show,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: context.l10n.passwordAgain,
              errorText: _password.text.isEmpty ? null : problem,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.l10n.thereIsNoWayToRecover,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: problem == null && !busy ? _backUp : null,
            icon: const Icon(Icons.save_alt),
            label: Text(context.l10n.saveBackupFile),
          ),
          const SizedBox(height: 8),
          ShareButton(
            key: const ValueKey('backup-share'),
            label: context.l10n.gshrShareBackup,
            onShare: problem == null && !busy ? _backUp : null,
          ),
          const Divider(height: 40),
          Text(context.l10n.restore, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            disconnected
                ? context.l10n.restoreExplainer
                : context.l10n.disconnectBeforeRestore,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: disconnected && !busy ? _restore : null,
            icon: const Icon(Icons.restore),
            label: Text(context.l10n.chooseBackupFile),
          ),
          const Divider(height: 40),
          Text(
            context.l10n.fromNotoryxCore,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            context.l10n.fromNotoryxCoreBody,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: busy ? null : _importCore,
            icon: const Icon(Icons.move_down),
            label: Text(context.l10n.chooseCoreBackupFile),
          ),
        ],
      ),
    );
  }
}

/// Why a backup can't be used, in [l10n]'s language.
String backupProblemText(AppLocalizations l10n, BackupProblem problem) =>
    switch (problem) {
      BackupProblem.notBackup => l10n.pdevBackupNotOurs,
      BackupProblem.newerVersion => l10n.pdevBackupNewer,
      BackupProblem.damaged => l10n.pdevBackupDamaged,
      BackupProblem.wrongPassword => l10n.pdevBackupPassword,
      BackupProblem.connected => l10n.disconnectRadioFirst,
    };

/// Asks for a backup's password. Owns its text box, so it is disposed only
/// once the dialog has finished closing.
class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog();

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.backupPassword),
    content: TextField(
      controller: _controller,
      autofocus: true,
      obscureText: true,
      decoration: InputDecoration(labelText: context.l10n.password),
      onSubmitted: (v) => Navigator.pop(context, v),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text),
        child: Text(context.l10n.open),
      ),
    ],
  );
}
