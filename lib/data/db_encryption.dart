/// Encrypting the on-device database, and getting back safely if that is
/// interrupted.
///
/// The key is random and lives in the platform's secure storage, never in
/// the database. Whether a file is encrypted is read from its header.
library;

import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'database.dart';
import 'mesh_store.dart';
import 'secure_storage.dart';

/// Where the database key is kept.
abstract interface class DbKeyStore {
  Future<String?> read();
  Future<void> write(String key);
  Future<void> delete();

  /// Moves the key out of the way, to where [read] doesn't look. It belongs
  /// to the file set aside at [at].
  Future<void> putAside(String at);
}

final class SecureDbKeyStore implements DbKeyStore {
  const SecureDbKeyStore();

  static const _storage = secureStorage;
  static const _name = 'notoryx_db_key';

  @override
  Future<String?> read() => _storage.read(key: _name);

  @override
  Future<void> write(String key) => _storage.write(key: _name, value: key);

  @override
  Future<void> delete() => _storage.delete(key: _name);

  @override
  Future<void> putAside(String at) async {
    final key = await read();
    if (key == null) return;
    final aside = '${_name}_$at';
    // One that is there already is the right one.
    if (await _storage.read(key: aside) == null) {
      await _storage.write(key: aside, value: key);
    }
    await delete();
  }
}

/// Why encryption couldn't be changed.
enum DbEncryptionProblem { noSecureStorage, notChanged }

/// Encryption couldn't be changed. Nothing has been altered.
final class DbEncryptionException implements Exception {
  const DbEncryptionException(this.problem);

  final DbEncryptionProblem problem;

  @override
  String toString() => 'DbEncryptionException(${problem.name})';
}

/// The database is encrypted and the phone's secure storage, which has the
/// key, doesn't give it out. Nothing has been altered.
final class DbKeyUnavailable implements Exception {
  const DbKeyUnavailable(this.reason);

  /// Secure storage answers, but says it has no key.
  const DbKeyUnavailable.missing() : reason = 'There is no key.';

  /// What the system said.
  final String reason;

  @override
  String toString() => 'DbKeyUnavailable: $reason';
}

const _plainHeader = 'SQLite format 3';

/// Whether [file] is not encrypted. A file that doesn't exist yet counts.
bool isPlainDatabase(File file) {
  if (!file.existsSync() || file.lengthSync() == 0) return true;
  final raf = file.openSync();
  try {
    return String.fromCharCodes(raf.readSync(_plainHeader.length)) ==
        _plainHeader;
  } finally {
    raf.closeSync();
  }
}

/// A new random key, as hex.
String generateDbKey([Random? random]) {
  final rng = random ?? Random.secure();
  return [
    for (var i = 0; i < 32; i++)
      rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// The safety copy kept only while a conversion runs. It is whole: see
/// [_withSafetyCopy].
File dbSafetyCopy(File file) => File('${file.path}.converting');

/// What becomes the safety copy, while it is still being written.
File _unfinishedCopy(File file) => File('${file.path}.converting-part');

/// What SQLite keeps beside a database while it is being changed.
const _besideEnds = ['-journal', '-wal', '-shm'];

/// In the name of a file the person had set aside by starting over.
const _asideMark = '.set-aside-';

/// In the name of a file that version 0.1.0+59 and earlier set aside without
/// asking, when its key was gone.
const _earlierAsideMark = '.unreadable-';

/// The files set aside from [file], by when that was.
Map<int, File> _setAside(
  File file, [
  List<String> marks = const [_asideMark, _earlierAsideMark],
]) {
  final files = file.parent.existsSync()
      ? file.parent.listSync().whereType<File>()
      : const <File>[];
  return {
    for (final mark in marks)
      for (final e in files)
        if (e.path.startsWith('${file.path}$mark'))
          ?int.tryParse(e.path.substring('${file.path}$mark'.length)): e,
  };
}

/// Whether anything was ever set aside from [file].
bool chatsWereSetAside(File file) => _setAside(file).isNotEmpty;

/// Whether the person ever started over without what was in [file]. Chats an
/// earlier version set aside by itself don't count.
bool personStartedOver(File file) =>
    _setAside(file, const [_asideMark]).isNotEmpty;

/// Whether chats that were encrypted are among those set aside from [file].
/// Then what comes after them is encrypted as well, on every system.
bool encryptedChatsWereSetAside(File file) =>
    _setAside(file).values.any((aside) => !isPlainDatabase(aside));

/// When the newest of the encrypted files set aside from [file] was, as it
/// stands in its name. Null when there is none.
String? _lastSetAside(File file) {
  final found = [
    for (final MapEntry(key: at, value: aside) in _setAside(file).entries)
      if (!isPlainDatabase(aside)) at,
  ]..sort();
  return found.isEmpty ? null : '${found.last}';
}

/// Takes the key in [store] away. [file] isn't encrypted, so the key is left
/// over, or it is that of a file set aside while it couldn't be read.
Future<void> _clearKey(File file, DbKeyStore store) async {
  final aside = _lastSetAside(file);
  await (aside == null ? store.delete() : store.putAside(aside));
}

/// The key to open [file] with, after repairing anything an interrupted
/// conversion left. Null means open it without a key.
///
/// When an encrypted file's key doesn't come, whether secure storage fails or
/// says there is none, this throws [DbKeyUnavailable] and leaves the file
/// alone. Only the person decides to start without it: [setAsideDatabase].
Future<String?> prepareDatabase(File file, DbKeyStore store) async {
  final safety = dbSafetyCopy(file), unfinished = _unfinishedCopy(file);
  // Stopped before anything was changed.
  if (unfinished.existsSync()) await unfinished.delete();
  // It only outlives a conversion that didn't finish.
  if (safety.existsSync()) {
    // SQLite would play what the conversion left into the copy. Until the
    // copy has the file's name it is used again at the next start.
    for (final end in _besideEnds) {
      final left = File('${file.path}$end');
      if (left.existsSync()) await left.delete();
    }
    await safety.rename(file.path);
  }
  if (isPlainDatabase(file)) {
    try {
      if (await store.read() != null) await _clearKey(file, store);
    } on Object {
      // It opens without a key. Encrypting it clears this up first.
    }
    return null;
  }
  return _keyFrom(store);
}

/// The key in [store]. Throws [DbKeyUnavailable] without one.
Future<String> _keyFrom(DbKeyStore store) async {
  final String? key;
  try {
    key = await store.read();
  } on Object catch (e) {
    throw DbKeyUnavailable('$e');
  }
  if (key == null) throw const DbKeyUnavailable.missing();
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) {
    throw const DbKeyUnavailable('What is saved is not a key.');
  }
  return key;
}

/// Sets [file] aside, so that the app can begin with a new one. Nothing is
/// deleted. Gives where it is now, or null when nothing was done because the
/// file can be opened after all.
///
/// With [evenIfOpen] it is set aside whether or not it can be opened, and
/// whether or not it is encrypted: for when the lock can't be.
Future<File?> setAsideDatabase(
  File file,
  DbKeyStore store, {
  bool evenIfOpen = false,
  DateTime Function() clock = DateTime.now,
}) async {
  if (!file.existsSync()) return null;
  if (!evenIfOpen) {
    if (isPlainDatabase(file)) return null;
    try {
      await _keyFrom(store);
      return null;
    } on DbKeyUnavailable {
      // As the person was told.
    }
  }
  final path = file.path;
  final to = '$path$_asideMark${clock().millisecondsSinceEpoch}';
  // The copies go first: one left behind would bring the old chats back.
  for (final copy in [dbSafetyCopy(file), _unfinishedCopy(file)]) {
    if (copy.existsSync()) {
      await copy.rename('$to${copy.path.substring(path.length)}');
    }
  }
  final aside = await file.rename(to);
  // What belongs to the old file mustn't be taken for the new one's.
  for (final end in _besideEnds) {
    final part = File('$path$end');
    if (part.existsSync()) await part.rename('$to$end');
  }
  return aside;
}

/// Runs [change] on [db] with a copy of it beside [file], which takes its
/// place at the next start when this doesn't get to its end. So the copy only
/// gets its name once it is whole and can be opened.
///
/// When [change] fails, the app goes on with [db] if that still reads, and
/// the copy goes: it would take the place of everything that comes in from
/// now on. Otherwise [db] gives up, so that nothing comes in that is lost at
/// the next start, which uses the copy.
Future<void> _withSafetyCopy(
  MeshDatabase db,
  File file,
  Future<void> Function() change,
) async {
  final safety = dbSafetyCopy(file), unfinished = _unfinishedCopy(file);
  for (final old in [safety, unfinished]) {
    if (old.existsSync()) await old.delete();
  }
  try {
    await db.customStatement('VACUUM INTO ?', [unfinished.path]);
    await _checkCopy(db, unfinished);
  } on Object {
    if (unfinished.existsSync()) await unfinished.delete();
    throw const DbEncryptionException(DbEncryptionProblem.notChanged);
  }
  await unfinished.rename(safety.path);
  try {
    try {
      await change();
    } finally {
      // Read from the file again, not from what is still in memory.
      await db.customStatement('PRAGMA shrink_memory');
      await _quickCheck(db, 'main');
      // Under this name it is never used, even if it can't be deleted.
      await safety.rename(unfinished.path);
    }
  } finally {
    if (safety.existsSync()) await db.giveUp();
  }
  try {
    await unfinished.delete();
  } on FileSystemException {
    // It goes at the next start.
  }
}

/// Throws unless the database [name], open in [db], is whole.
Future<void> _quickCheck(MeshDatabase db, String name) async {
  final said = await db.customSelect('PRAGMA $name.quick_check(1)').get();
  if (said.singleOrNull?.data.values.single != 'ok') {
    throw StateError('$name is not whole');
  }
}

/// Throws unless [copy], made from [db] and with the same key, is whole. Also
/// has the system write it out, which making the copy doesn't wait for.
Future<void> _checkCopy(MeshDatabase db, File copy) async {
  final raf = await copy.open(mode: FileMode.append);
  try {
    await raf.flush();
  } finally {
    await raf.close();
  }
  await db.customStatement('ATTACH DATABASE ? AS safety_copy', [copy.path]);
  try {
    await _quickCheck(db, 'safety_copy');
  } finally {
    await db.customStatement('DETACH DATABASE safety_copy');
  }
}

/// Encrypts the open database [db], stored at [file], in place.
Future<void> encryptDatabase(
  MeshDatabase db,
  File file,
  DbKeyStore store,
) async {
  final key = generateDbKey();
  try {
    // One that is there may be that of a file set aside. While it can't be
    // read it isn't written over either.
    if (await store.read() != null) await _clearKey(file, store);
    await store.write(key);
    if (await store.read() != key) throw StateError('key did not read back');
  } on Object {
    throw const DbEncryptionException(DbEncryptionProblem.noSecureStorage);
  }
  await _withSafetyCopy(
    db,
    file,
    () => db.customStatement("PRAGMA rekey = '$key'"),
  );
  if (isPlainDatabase(file)) {
    await store.delete();
    throw const DbEncryptionException(DbEncryptionProblem.notChanged);
  }
}

/// Turns the open database [db] back into a plain file.
Future<void> decryptDatabase(
  MeshDatabase db,
  File file,
  DbKeyStore store,
) async {
  await _withSafetyCopy(
    db,
    file,
    () => db.customStatement("PRAGMA rekey = ''"),
  );
  if (!isPlainDatabase(file)) {
    throw const DbEncryptionException(DbEncryptionProblem.notChanged);
  }
  try {
    await store.delete();
  } on Object {
    // It is cleared the next time the app starts.
  }
}

/// The setting holding the person's own choice ('on' or 'off'), once they
/// have used the switch. Their choice always wins over the default.
const dbEncryptionChoiceSetting = 'db_encryption_choice_v1';

/// Set when encrypting by default failed, so it isn't retried every start.
/// Secure storage that didn't answer doesn't count: it may the next time.
const dbEncryptionDefaultFailedSetting = 'db_encryption_default_failed_v1';

/// Noted there before each try, so that the safety copy has it too. Should
/// the app be stopped again and again, or the database not survive, it isn't
/// tried for ever.
const _notedTries = ['begun', 'begun again'];

/// What version 0.1.0+59 and earlier noted there when secure storage didn't
/// answer, which they counted as well. Not for show, so never translated.
const _notedNoStorage =
    'This device’s secure storage isn’t available, so nothing changed.';

/// Whether this platform encrypts the database without being asked:
/// phones and Macs, whose keystores dependably keep the key. Elsewhere it
/// stays the person's choice.
bool encryptsByDefault([TargetPlatform? platform]) =>
    !kIsWeb &&
    switch (platform ?? defaultTargetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.macOS => true,
      _ => false,
    };

/// What [applyEncryptionDefault] did.
enum EncryptionDefault {
  encrypted,
  alreadyEncrypted,
  personChose,
  failedBefore,
  failed,
  notHere,
}

/// Encrypts the open database [db] at [file] in place, once, where that is
/// the default and the person hasn't chosen otherwise. Existing chats are
/// kept (a safety copy guards the change). A failure is remembered and the
/// database stays as it was.
Future<EncryptionDefault> applyEncryptionDefault(
  MeshDatabase db,
  File file,
  DbKeyStore keys, {
  bool? byDefault,
}) async {
  if (!(byDefault ?? encryptsByDefault())) return EncryptionDefault.notHere;
  final store = MeshStore(db);
  // Opens the database, so a new install has its file before the check.
  if (await store.setting(dbEncryptionChoiceSetting) != null) {
    return EncryptionDefault.personChose;
  }
  if (!file.existsSync()) return EncryptionDefault.notHere;
  if (!isPlainDatabase(file)) return EncryptionDefault.alreadyEncrypted;
  final before = await store.setting(dbEncryptionDefaultFailedSetting);
  if (before != null &&
      before != _notedNoStorage &&
      before != _notedTries.first) {
    return EncryptionDefault.failedBefore;
  }
  await store.saveSetting(
    dbEncryptionDefaultFailedSetting,
    _notedTries[before == _notedTries.first ? 1 : 0],
  );
  try {
    await encryptDatabase(db, file, keys);
    await store.removeSetting(dbEncryptionDefaultFailedSetting);
    return EncryptionDefault.encrypted;
  } on Object catch (e) {
    if (e case DbEncryptionException(
      problem: DbEncryptionProblem.noSecureStorage,
    )) {
      // That doesn't count as a try.
      await (before == null
          ? store.removeSetting(dbEncryptionDefaultFailedSetting)
          : store.saveSetting(dbEncryptionDefaultFailedSetting, before));
      return EncryptionDefault.failed;
    }
    if (!db.gaveUp) {
      await store.saveSetting(dbEncryptionDefaultFailedSetting, '$e');
    }
    return EncryptionDefault.failed;
  }
}
