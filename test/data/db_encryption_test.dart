import 'dart:io';

import 'package:drift/drift.dart'
    show ApplyInterceptor, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/data/backup.dart';
import 'package:notoryx_core/data/data.dart';

final class _Keys implements DbKeyStore {
  String? value;
  bool broken = false;

  @override
  Future<String?> read() async {
    if (broken) throw StateError('no storage');
    return value;
  }

  @override
  Future<void> write(String key) async {
    if (broken) throw StateError('no storage');
    value = key;
  }

  @override
  Future<void> delete() async => value = null;

  final aside = <String, String>{};

  @override
  Future<void> putAside(String at) async {
    if (await read() case final key?) aside[at] = key;
    value = null;
  }
}

/// Cuts the safety copy in half while it is written, as a stopped app or a
/// full disk would.
final class _HalfCopies extends QueryInterceptor {
  String? path;

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    await super.runCustom(executor, statement, args);
    if (!statement.startsWith('VACUUM INTO')) return;
    path = args.single! as String;
    final copy = File(path!);
    final bytes = await copy.readAsBytes();
    await copy.writeAsBytes(bytes.sublist(0, bytes.length ~/ 2));
  }
}

/// Lets encrypting fail, with [spoil] done to the file at that moment.
final class _FailedRekey extends QueryInterceptor {
  _FailedRekey([this.spoil]);

  final void Function()? spoil;

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (!statement.startsWith('PRAGMA rekey')) {
      return super.runCustom(executor, statement, args);
    }
    spoil?.call();
    throw StateError('disk I/O error');
  }
}

void main() {
  late Directory dir;
  late File file;
  late _Keys keys;

  MeshDatabase open(String? key) => MeshDatabase(
    NativeDatabase(
      file,
      setup: key == null ? null : (raw) => raw.execute("PRAGMA key = '$key'"),
    ),
  );

  Future<String?> saved(MeshDatabase db) => MeshStore(db).setting('marker');

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('nx_enc');
    file = File('${dir.path}/notoryx.sqlite');
    keys = _Keys();
    final db = open(null);
    await MeshStore(db).saveSetting('marker', 'kept');
    await db.close();
  });

  tearDown(() => dir.delete(recursive: true));

  test('encrypts in place, keeps data, and needs the key', () async {
    expect(isPlainDatabase(file), isTrue);
    final db = open(null);
    await encryptDatabase(db, file, keys);
    expect(await saved(db), 'kept', reason: 'still works while open');
    await db.close();

    expect(isPlainDatabase(file), isFalse);
    expect(dbSafetyCopy(file).existsSync(), isFalse);
    final key = await prepareDatabase(file, keys);
    expect(key, isNotNull);

    final reopened = open(key);
    expect(await saved(reopened), 'kept');
    await reopened.close();

    final noKey = open(null);
    await expectLater(saved(noKey), throwsA(anything));
    await noKey.close();
  });

  test('turns back off with data intact', () async {
    var db = open(null);
    await encryptDatabase(db, file, keys);
    await decryptDatabase(db, file, keys);
    await db.close();
    expect(isPlainDatabase(file), isTrue);
    expect(keys.value, isNull);
    db = open(null);
    expect(await saved(db), 'kept');
    await db.close();
  });

  test('broken secure storage changes nothing', () async {
    keys.broken = true;
    final db = open(null);
    await expectLater(
      encryptDatabase(db, file, keys),
      throwsA(isA<DbEncryptionException>()),
    );
    await db.close();
    expect(isPlainDatabase(file), isTrue);
  });

  test('a read failure at launch leaves the file alone', () async {
    final db = open(null);
    await encryptDatabase(db, file, keys);
    await db.close();
    keys.broken = true;
    await expectLater(
      prepareDatabase(file, keys),
      throwsA(isA<DbKeyUnavailable>()),
    );
    expect(file.existsSync(), isTrue);
  });

  test('a missing or spoiled key is no reason to begin anew', () async {
    final db = open(null);
    await encryptDatabase(db, file, keys);
    await db.close();
    final bytes = await file.readAsBytes();
    for (final said in [null, 'Data has been reset']) {
      keys.value = said;
      await expectLater(
        prepareDatabase(file, keys),
        throwsA(isA<DbKeyUnavailable>()),
      );
      expect(keys.value, said);
    }
    expect(await file.readAsBytes(), bytes);
    expect(dir.listSync(), hasLength(1));
  });

  test('a database that needs no key opens without secure storage', () async {
    keys.broken = true;
    expect(await prepareDatabase(file, keys), isNull);
    await file.delete();
    expect(await prepareDatabase(file, keys), isNull);
  });

  test(
    'starting over keeps the old file and, once it is read, its key',
    () async {
      var db = open(null);
      await encryptDatabase(db, file, keys);
      await db.close();
      final old = keys.value!;
      await File('${file.path}-journal').writeAsString('old');
      for (final end in ['.converting', '.converting-part']) {
        await File('${file.path}$end').writeAsString('old');
      }
      expect(
        await setAsideDatabase(file, keys),
        isNull,
        reason: 'it can be opened after all',
      );
      expect(file.existsSync(), isTrue);

      keys.broken = true;
      final aside = (await setAsideDatabase(
        file,
        keys,
        clock: () => DateTime.fromMillisecondsSinceEpoch(77),
      ))!;
      expect(aside.path, endsWith('.set-aside-77'));
      expect(File('${aside.path}-journal').existsSync(), isTrue);
      expect(File('${file.path}-journal').existsSync(), isFalse);
      for (final end in ['.converting', '.converting-part']) {
        expect(File('${file.path}$end').existsSync(), isFalse);
        expect(File('${aside.path}$end').existsSync(), isTrue);
      }

      // The new one isn't encrypted while the old key can't be moved away.
      expect(await prepareDatabase(file, keys), isNull);
      db = open(null);
      await expectLater(
        encryptDatabase(db, file, keys),
        throwsA(isA<DbEncryptionException>()),
      );
      expect(keys.value, old);

      keys.broken = false;
      await encryptDatabase(db, file, keys);
      await db.close();
      expect(keys.aside, {'77': old});
      expect(keys.value, isNot(old));
      final again = open(await prepareDatabase(file, keys));
      expect(await saved(again), isNull);
      await again.close();
      await aside.rename(file.path);
      final before = open(old);
      expect(await saved(before), 'kept');
      await before.close();
    },
  );

  test('a backup without the key is refused, not made unreadable', () async {
    final db = open(null);
    await encryptDatabase(db, file, keys);
    await expectLater(
      backupPayload(db, temp: dir, appVersion: 'test'),
      throwsA(isA<DbKeyUnavailable>()),
    );
    await db.close();
  });

  test('an interrupted conversion goes back to the safety copy', () async {
    await file.copy(dbSafetyCopy(file).path);
    await file.writeAsBytes(List.filled(4096, 7));
    expect(await prepareDatabase(file, keys), isNull);
    expect(dbSafetyCopy(file).existsSync(), isFalse);
    final db = open(null);
    expect(await saved(db), 'kept');
    await db.close();
  });

  test('what comes in after encrypting failed is there next time', () async {
    final db = MeshDatabase(NativeDatabase(file).interceptWith(_FailedRekey()));
    expect(
      await applyEncryptionDefault(db, file, keys, byDefault: true),
      EncryptionDefault.failed,
    );
    expect(db.gaveUp, isFalse);
    expect(dbSafetyCopy(file).existsSync(), isFalse);
    await MeshStore(db).saveSetting('marker', 'later');
    await db.close();

    expect(await prepareDatabase(file, keys), isNull);
    expect(dir.listSync(), hasLength(1));
    final again = open(null);
    expect(await saved(again), 'later');
    expect(
      await applyEncryptionDefault(again, file, keys, byDefault: true),
      EncryptionDefault.failedBefore,
    );
    await again.close();
  });

  test('a database that was spoiled takes nothing more, and comes back from '
      'the copy', () async {
    void spoil() =>
        file.writeAsBytesSync(List.filled(file.lengthSync(), 7), flush: true);
    // It is tried once more, not at every start.
    for (var i = 0; i < 2; i++) {
      final db = MeshDatabase(
        NativeDatabase(file).interceptWith(_FailedRekey(spoil)),
      );
      expect(
        await applyEncryptionDefault(db, file, keys, byDefault: true),
        EncryptionDefault.failed,
      );
      expect(db.gaveUp, isTrue);
      await expectLater(
        MeshStore(db).saveSetting('marker', 'lost'),
        throwsA(anything),
      );
      expect(dbSafetyCopy(file).existsSync(), isTrue);
      expect(await prepareDatabase(file, keys), isNull);
    }
    final again = open(null);
    expect(await saved(again), 'kept');
    expect(
      await applyEncryptionDefault(again, file, keys, byDefault: true),
      EncryptionDefault.failedBefore,
    );
    await again.close();
  });

  test('what a stopped conversion left isn’t played into the copy', () async {
    final journal = File('${file.path}-journal');
    final db = open(null);
    // The copy is laid out anew, so the old pages belong elsewhere in it.
    await db.customStatement('CREATE TABLE filler (id INTEGER, t TEXT)');
    await db.customStatement(
      'WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n '
      'WHERE i < 2000) INSERT INTO filler SELECT i, hex(randomblob(200)) '
      'FROM n',
    );
    await db.customStatement('DELETE FROM filler WHERE id % 3 = 0');
    await db.customStatement('CREATE INDEX by_text ON filler (t)');
    await db.customStatement('VACUUM INTO ?', [dbSafetyCopy(file).path]);
    await db.customStatement('PRAGMA cache_size = 5');
    final half = File('${dir.path}/half'), hot = File('${dir.path}/hot');
    await db.transaction(() async {
      await db.customStatement('UPDATE filler SET t = hex(randomblob(200))');
      await file.copy(half.path);
      await journal.copy(hot.path);
    });
    await db.close();
    await half.rename(file.path);
    await hot.rename(journal.path);
    for (final end in ['-wal', '-shm']) {
      await File('${file.path}$end').writeAsString('old');
    }

    expect(await prepareDatabase(file, keys), isNull);
    final again = open(null);
    final said = await again.customSelect('PRAGMA integrity_check').get();
    expect([for (final row in said) row.data.values.single], ['ok']);
    expect(await saved(again), 'kept');
    await again.close();
    expect(dir.listSync(), hasLength(1));
  });

  test('chats an earlier version set aside are no start over', () async {
    // As version 0.1.0+59 named them, without asking anyone.
    await File('${file.path}.unreadable-3').writeAsBytes(List.filled(4096, 7));
    expect(chatsWereSetAside(file), isTrue);
    expect(encryptedChatsWereSetAside(file), isTrue);
    expect(personStartedOver(file), isFalse);
    await setAsideDatabase(file, keys, evenIfOpen: true);
    expect(personStartedOver(file), isTrue);
  });

  test('half a safety copy never takes the place of the database', () async {
    final half = _HalfCopies();
    final db = MeshDatabase(NativeDatabase(file).interceptWith(half));
    await expectLater(
      encryptDatabase(db, file, keys),
      throwsA(isA<DbEncryptionException>()),
    );
    // Had the app been stopped while it was written, this is what is there.
    expect(half.path, isNot(dbSafetyCopy(file).path));
    expect(dbSafetyCopy(file).existsSync(), isFalse);
    expect(File(half.path!).existsSync(), isFalse);
    await db.close();
    await File(half.path!).writeAsBytes(List.filled(4096, 7));
    expect(await prepareDatabase(file, keys), isNull);
    expect(File(half.path!).existsSync(), isFalse);
    final again = open(null);
    expect(await saved(again), 'kept');
    await again.close();
  });

  test('chats that were encrypted are remembered by their file', () async {
    expect(chatsWereSetAside(file), isFalse);
    await setAsideDatabase(
      file,
      keys,
      evenIfOpen: true,
      clock: () => DateTime.fromMillisecondsSinceEpoch(5),
    );
    expect(file.existsSync(), isFalse);
    expect(chatsWereSetAside(file), isTrue);
    expect(encryptedChatsWereSetAside(file), isFalse);

    var db = open(null);
    await MeshStore(db).saveSetting('marker', 'second');
    await encryptDatabase(db, file, keys);
    await db.close();
    final second = keys.value!;
    await setAsideDatabase(
      file,
      keys,
      evenIfOpen: true,
      clock: () => DateTime.fromMillisecondsSinceEpoch(4),
    );
    expect(encryptedChatsWereSetAside(file), isTrue);
    // Its key goes with it, not with the newer one that never had any.
    expect(await prepareDatabase(file, keys), isNull);
    expect(keys.aside, {'4': second});

    // There is none to set aside now, which is no error.
    expect(await setAsideDatabase(file, keys, evenIfOpen: true), isNull);
  });

  test('a leftover key with a plain file is cleared', () async {
    keys.value = 'stale';
    expect(await prepareDatabase(file, keys), isNull);
    expect(keys.value, isNull);
  });

  test('a backup from an encrypted phone restores on a plain one', () async {
    final db = open(null);
    await encryptDatabase(db, file, keys);
    final payload = await backupPayload(
      db,
      temp: dir,
      appVersion: 'test',
      key: keys.value,
    );
    await db.close();

    final other = MeshDatabase.inMemory();
    final read = readPayload(payload, currentSchema: other.schemaVersion);
    await restoreDatabase(other, read.sqlite, temp: dir);
    expect(await saved(other), 'kept');
    await other.close();
  });

  test('a plain backup restores into an encrypted database', () async {
    final source = MeshDatabase.inMemory();
    await MeshStore(source).saveSetting('marker', 'from backup');
    final payload = await backupPayload(source, temp: dir, appVersion: 'test');
    await source.close();

    final db = open(null);
    await encryptDatabase(db, file, keys);
    final read = readPayload(payload, currentSchema: db.schemaVersion);
    await restoreDatabase(db, read.sqlite, temp: dir);
    expect(await saved(db), 'from backup');
    await db.close();
  });

  test('phones and Macs encrypt by default; others leave it to the person', () {
    expect(encryptsByDefault(TargetPlatform.android), isTrue);
    expect(encryptsByDefault(TargetPlatform.iOS), isTrue);
    expect(encryptsByDefault(TargetPlatform.macOS), isTrue);
    expect(encryptsByDefault(TargetPlatform.linux), isFalse);
    expect(encryptsByDefault(TargetPlatform.windows), isFalse);
  });

  test(
    'by default a plain database is encrypted once, keeping its data',
    () async {
      final db = open(null);
      expect(
        await applyEncryptionDefault(db, file, keys, byDefault: true),
        EncryptionDefault.encrypted,
      );
      expect(await saved(db), 'kept');
      expect(
        await applyEncryptionDefault(db, file, keys, byDefault: true),
        EncryptionDefault.alreadyEncrypted,
      );
      await db.close();
      expect(isPlainDatabase(file), isFalse);
      final again = open(keys.value);
      expect(await saved(again), 'kept');
      await again.close();
    },
  );

  test('the person turning it off, or a failure, is respected', () async {
    final db = open(null);
    expect(
      await applyEncryptionDefault(db, file, keys, byDefault: false),
      EncryptionDefault.notHere,
    );
    await MeshStore(db).saveSetting(dbEncryptionChoiceSetting, 'off');
    expect(
      await applyEncryptionDefault(db, file, keys, byDefault: true),
      EncryptionDefault.personChose,
    );
    await MeshStore(db).removeSetting(dbEncryptionChoiceSetting);

    keys.broken = true;
    expect(
      await applyEncryptionDefault(db, file, keys, byDefault: true),
      EncryptionDefault.failed,
    );
    expect(isPlainDatabase(file), isTrue);

    // Any other failure isn't tried again each time.
    await MeshStore(db).saveSetting(dbEncryptionDefaultFailedSetting, 'no');
    keys.broken = false;
    expect(
      await applyEncryptionDefault(db, file, keys, byDefault: true),
      EncryptionDefault.failedBefore,
    );
    expect(isPlainDatabase(file), isTrue);
    expect(await saved(db), 'kept');
    await db.close();
  });

  test('secure storage that answers again encrypts after all', () async {
    final db = open(null);
    // Word for word what version 0.1.0+59 noted.
    await MeshStore(db).saveSetting(
      dbEncryptionDefaultFailedSetting,
      'This device’s secure storage isn’t available, so nothing changed.',
    );
    expect(
      await applyEncryptionDefault(db, file, keys, byDefault: true),
      EncryptionDefault.encrypted,
    );
    expect(await MeshStore(db).setting(dbEncryptionDefaultFailedSetting), null);
    await db.close();
  });
}
