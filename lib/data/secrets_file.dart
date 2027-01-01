/// Guarding the file that holds the app's secrets on Windows.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;

/// The secrets file is there but can't be read now. Nothing was changed.
final class SecretsUnreadable implements Exception {
  const SecretsUnreadable(this.reason);

  final String reason;

  @override
  String toString() => 'The saved secrets can’t be read: $reason';
}

/// Uses [_plugin], which on Windows keeps everything in one encrypted file,
/// without ever losing that file.
///
/// The package deletes the file when Windows fails to decrypt it once, takes
/// a file it can't read for an empty one and then writes over it, and writes
/// in place. So each use goes through here, one at a time: the file is copied
/// first, what comes out is checked, and the copy is put back when something
/// went wrong. A copy still there at the next use tells that the app was
/// stopped in between. What was deleted on purpose stays deleted, because the
/// file as it is now always comes before the copy.
final class SecretsFile {
  SecretsFile(this._plugin, this._folder);

  final FlutterSecureStorage _plugin;
  final Future<Directory> Function() _folder;

  /// The package's name for the file.
  static const fileName = 'flutter_secure_storage.dat';

  /// The file as it was before the use that is going on.
  static const copyName = '$fileName.copy';

  /// The file as it was found, while an older copy is being tried in its
  /// place.
  static const foundName = '$fileName.found';

  Future<void> _last = Future.value();

  Future<T> _alone<T>(Future<T> Function(_Files files) work) {
    final done = _last.then((_) async => work(_Files((await _folder()).path)));
    _last = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  Future<String?> read(String key) =>
      _alone((files) async => (await _load(files))[key]);

  Future<Map<String, String>> readAll() => _alone(_load);

  Future<void> write(String key, String value) => _alone(
    (files) => _change(
      files,
      (all) => all[key] = value,
      () => _plugin.write(key: key, value: value),
    ),
  );

  Future<void> delete(String key) => _alone(
    (files) => _change(
      files,
      (all) => all.remove(key),
      () => _plugin.delete(key: key),
    ),
  );

  /// Deletes everything on purpose. The copies go first, so nothing can
  /// bring it back.
  Future<void> deleteAll() => _alone((files) async {
    for (final copy in [files.found, files.copy]) {
      if (copy.existsSync()) await copy.delete();
    }
    await _plugin.deleteAll();
    if (files.file.existsSync()) {
      throw const SecretsUnreadable('the file could not be deleted');
    }
  });

  /// Everything in the file, after repairing what a use that was cut short
  /// left behind.
  Future<Map<String, String>> _load(_Files files) async {
    final _Files(:file, :copy, :found) = files;
    if (found.existsSync()) await found.rename(file.path);
    if (!file.existsSync()) {
      // Nothing was ever saved, or the app was stopped after the package
      // deleted the file.
      if (!copy.existsSync()) return _plugin.readAll();
      await copy.rename(file.path);
    }
    final now = await _bytes(file);
    final older = copy.existsSync() ? await _bytes(copy) : null;
    if (older == null || listEquals(older, now)) {
      try {
        if (older == null) await _put(copy, now);
      } on FileSystemException {
        // A full disk mustn't shut the person out: [now] is held here too.
      }
      try {
        return await _twice(file, now);
      } finally {
        if (copy.existsSync() && file.existsSync()) await copy.delete();
      }
    }
    // Stopped in the middle of a change. The file may hold it, or only half.
    await _put(found, now);
    Map<String, String> all;
    try {
      all = await _twice(file, now);
    } on Object {
      try {
        all = await _twice(file, older);
        // Windows may just have come round. What was deleted on purpose
        // must not come back from the copy then.
        try {
          all = await _twice(file, now);
        } on Object {
          await _put(file, older);
        }
      } on Object {
        // Neither can be read now, so both stay for the next time.
        await found.rename(file.path);
        rethrow;
      }
    }
    await found.delete();
    await copy.delete();
    return all;
  }

  Future<void> _change(
    _Files files,
    void Function(Map<String, String> all) edit,
    Future<void> Function() change,
  ) async {
    final wanted = {...await _load(files)};
    edit(wanted);
    final _Files(:file, :copy) = files;
    final before = file.existsSync() ? await _bytes(file) : null;
    if (before != null) await _put(copy, before);
    var settled = true;
    try {
      await change();
      // Had the package found the file unreadable for a moment, it would
      // have dropped everything else.
      final Map<String, String> after;
      if (file.existsSync()) {
        after = await _twice(file, await _bytes(file));
      } else {
        after = await _plugin.readAll();
      }
      if (!mapEquals(after, wanted)) {
        throw const SecretsUnreadable('the change did not read back');
      }
    } on Object {
      // The copy stays should putting it back fail.
      settled = false;
      if (before != null) {
        await _put(file, before);
      } else if (file.existsSync()) {
        await file.delete();
      }
      settled = true;
      rethrow;
    } finally {
      if (settled && copy.existsSync()) await copy.delete();
    }
  }

  /// What the package reads from [file] with [content] in it, which is put
  /// back each time it fails. Windows can fail once and not the next time.
  Future<Map<String, String>> _twice(File file, Uint8List content) async {
    for (var last = false; ; last = true) {
      try {
        if (!file.existsSync() || !listEquals(await _bytes(file), content)) {
          await _put(file, content);
        }
        return await _contents(file);
      } on Object {
        if (!file.existsSync()) await _put(file, content);
        if (last) rethrow;
      }
    }
  }

  /// What the package reads from [file]. It says "empty" as well when the
  /// file can't be read at that moment, so that is asked again.
  Future<Map<String, String>> _contents(File file) async {
    for (var tries = 1; ; tries++) {
      final all = await _plugin.readAll();
      if (!file.existsSync()) {
        throw const SecretsUnreadable('the file was gone');
      }
      if (all.isNotEmpty || tries == 3) return all;
      await _bytes(file);
    }
  }

  static Future<Uint8List> _bytes(File file) async {
    try {
      return await file.readAsBytes();
    } on FileSystemException catch (e) {
      throw SecretsUnreadable('$e');
    }
  }

  /// Writes [bytes] to [to], which has them all or is left as it was.
  static Future<void> _put(File to, Uint8List bytes) async {
    final part = File('${to.path}.part');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(to.path);
  }
}

/// Where the secrets and their copies are, in the folder [path].
final class _Files {
  _Files(String path)
    : file = File(p.join(path, SecretsFile.fileName)),
      copy = File(p.join(path, SecretsFile.copyName)),
      found = File(p.join(path, SecretsFile.foundName));

  final File file;
  final File copy;
  final File found;
}
