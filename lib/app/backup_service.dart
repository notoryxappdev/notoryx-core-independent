import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'sharing.dart' show FileSaver;
import '../data/backup.dart';
import '../data/backup_crypto.dart';
import '../data/core_import.dart';
import 'about.dart';
import 'connection.dart';
import 'demo_mode.dart';
import 'inbox.dart';
import 'language.dart';
import '../l10n/l10n.dart';
import 'db_encryption_control.dart';
import 'message_filters.dart';
import 'mqtt_servers.dart';
import 'quick_messages.dart';
import 'radios.dart';
import 'safety.dart';
import 'safety_radios.dart';
import 'secret_cleanup.dart';
import 'slot_settings.dart';

/// Saving and picking backup files. The app uses the system file dialogs;
/// tests swap in a fake.
abstract interface class BackupFiles {
  /// Asks where to save [bytes] as [name]. Returns false if cancelled.
  Future<bool> save(String name, Uint8List bytes);

  /// Asks for a file and reads it, or returns null if cancelled.
  Future<Uint8List?> pick();
}

final class SystemBackupFiles implements BackupFiles {
  SystemBackupFiles(this._l10n);

  /// The app's texts in its current language.
  final AppLocalizations Function() _l10n;

  @override
  Future<bool> save(String name, Uint8List bytes) async =>
      await FilePicker.saveFile(
        fileName: name,
        bytes: bytes,
        dialogTitle: _l10n().pdevSaveFile,
      ) !=
      null;

  @override
  Future<Uint8List?> pick() async {
    final file = await FilePicker.pickFile(dialogTitle: _l10n().pdevChooseFile);
    return file?.readAsBytes();
  }
}

final backupFilesProvider = Provider<BackupFiles>(
  (ref) => SystemBackupFiles(() => ref.read(appL10nProvider)),
);

/// Where backups are put together before saving. Tests replace this.
final backupTempProvider = FutureProvider<Directory>(
  (ref) => getTemporaryDirectory(),
);

/// PBKDF2 rounds for new backups. Tests use fewer to run quickly.
final backupIterationsProvider = Provider<int>((ref) => backupIterations);

/// Shortest password accepted for a backup.
const minBackupPassword = 8;

/// A backup file's name for [day], e.g. NOTORYX-backup-2026-11-07.notoryx.
String backupFileName(DateTime day) {
  String two(int n) => n.toString().padLeft(2, '0');
  return 'NOTORYX-backup-${day.year}-${two(day.month)}-${two(day.day)}'
      '.notoryx';
}

/// A backup opened with its password, ready to restore.
typedef OpenedBackup = ({BackupInfo info, Uint8List sqlite});

final backupServiceProvider = Provider<BackupService>(BackupService.new);

class BackupService {
  BackupService(this._ref);

  final Ref _ref;

  /// Makes an encrypted backup of everything and asks where to save it.
  /// Returns false if the person cancelled the save. With [handOver] the
  /// finished file goes there instead, for the share sheet: it gets the same
  /// encrypted bytes and never anything else.
  Future<bool?> backUp(
    String password, {
    Future<bool?> Function(FileSaver save, String name, Uint8List bytes)?
    handOver,
  }) async {
    refuseInDemo(_ref.read(demoModeProvider));
    final db = _ref.read(databaseProvider);
    final temp = await _ref.read(backupTempProvider.future);
    final app = await _ref.read(appVersionProvider.future);
    final payload = await backupPayload(
      db,
      temp: temp,
      appVersion: app.version,
      key: await _databaseKey(),
    );
    final iterations = _ref.read(backupIterationsProvider);
    // Key stretching takes a few seconds on a phone: keep it off the UI.
    final sealed = await Isolate.run(
      () => sealBackup(payload, password, iterations: iterations),
    );
    final save = _ref.read(backupFilesProvider).save;
    final name = backupFileName(DateTime.now());
    return handOver == null ? save(name, sealed) : handOver(save, name, sealed);
  }

  /// Asks for a backup file. Null if cancelled.
  Future<Uint8List?> pick() async {
    refuseInDemo(_ref.read(demoModeProvider));
    return _ref.read(backupFilesProvider).pick();
  }

  /// Opens a picked file with its password. Throws [BackupException].
  Future<OpenedBackup> open(Uint8List file, String password) async {
    final payload = await Isolate.run(() => openBackup(file, password));
    return readPayload(
      payload,
      currentSchema: _ref.read(databaseProvider).schemaVersion,
    );
  }

  /// Adds the message history from a NOTORYX Core backup [file] to this
  /// app, keeping everything already here. Throws [CoreImportException].
  Future<({int added, int skippedRadios})> importFromCore(
    Uint8List file,
    String password,
  ) async {
    refuseInDemo(_ref.read(demoModeProvider));
    final messages = await Isolate.run(
      () => coreHistory(openCoreBackup(file, password)),
    );
    final result = await _ref.read(storeProvider).importCoreMessages(messages);
    if (result.added > 0) await _ref.read(messageFiltersProvider).judgeAgain();
    return result;
  }

  /// Replaces everything on this device with [backup]. Only while no radio
  /// is connected, so nothing writes to the database meanwhile.
  /// The database's key. Null when it isn't encrypted, which includes
  /// devices without secure storage.
  Future<String?> _databaseKey() async {
    try {
      return await _ref.read(dbKeyStoreProvider).read();
    } on Object {
      return null;
    }
  }

  Future<RestoreSummary> restore(OpenedBackup backup) async {
    refuseInDemo(_ref.read(demoModeProvider));
    final state = _ref.read(connectionProvider);
    if (state is! Disconnected && state is! ViewingSaved ||
        _ref.read(otherRadiosProvider).any((r) => r.live)) {
      throw const BackupException(BackupProblem.connected);
    }
    // While it can still be told which server it is for.
    await _ref.read(mqttServerEditorProvider).bindEarlierPassword();
    final summary = await restoreDatabase(
      _ref.read(databaseProvider),
      backup.sqlite,
      temp: await _ref.read(backupTempProvider.future),
    );
    // These hold settings they read once.
    _ref
      ..invalidate(secretCleanupProvider)
      ..invalidate(slotSettingsMovedProvider)
      ..invalidate(pinnedChatsProvider)
      ..invalidate(safetyProvider)
      ..invalidate(quickMessagesProvider)
      ..invalidate(sosOnAllProvider);
    if (_ref.exists(radiosProvider)) {
      await _ref.read(radiosProvider).readAgain();
    }
    // An earlier version may have made it, and kept passwords in it.
    await _ref.read(secretCleanupProvider.future);
    return summary;
  }
}
