import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/data/secrets_file.dart';

/// Treats its file as the package does on Windows: one that can't be
/// decrypted is deleted, and one that can't be read counts as empty.
final class _Windows {
  _Windows(this.file);

  final File file;

  /// How many times decrypting fails from now on.
  int cannotDecrypt = 0;

  /// How many times reading the file fails from now on.
  int cannotRead = 0;

  /// What the change under way sees of the file.
  int cannotReadForChange = 0;

  Map<String, String> _load() {
    if (!file.existsSync()) return {};
    if (cannotRead > 0) {
      cannotRead--;
      return {};
    }
    try {
      if (cannotDecrypt > 0) {
        cannotDecrypt--;
        throw const FormatException('CryptUnprotectData');
      }
      return (jsonDecode(file.readAsStringSync()) as Map).cast();
    } on FormatException {
      file.deleteSync();
      rethrow;
    }
  }

  void _save(Map<String, String> all) =>
      file.writeAsStringSync(jsonEncode(all), flush: true);

  Map<String, String> _loadForChange() {
    if (cannotReadForChange > 0) {
      cannotReadForChange--;
      return {};
    }
    return _load();
  }

  Future<Object?> answer(MethodCall call) async {
    final args = call.arguments as Map;
    switch (call.method) {
      case 'readAll':
        return _load();
      case 'write':
        _save(
          _loadForChange()..[args['key'] as String] = args['value'] as String,
        );
      case 'delete':
        _save(_loadForChange()..remove(args['key']));
      case 'deleteAll':
        if (file.existsSync()) file.deleteSync();
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory folder;
  late File file, copy, found;
  late _Windows windows;
  late SecretsFile secrets;

  final saved = jsonEncode({'chats': 'key', 'pin': '1'});

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('nx_secrets');
    file = File('${folder.path}/${SecretsFile.fileName}');
    copy = File('${folder.path}/${SecretsFile.copyName}');
    found = File('${folder.path}/${SecretsFile.foundName}');
    windows = _Windows(file);
    messenger.setMockMethodCallHandler(channel, windows.answer);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    secrets = SecretsFile(const FlutterSecureStorage(), () async => folder);
    file.writeAsStringSync(saved);
  });

  tearDown(() => folder.delete(recursive: true));

  /// Nothing but the secrets themselves is left lying around.
  void tidy() => expect(folder.listSync().map((f) => f.path), [file.path]);

  test(
    'the first secret can be saved, and read, changed and deleted',
    () async {
      file.deleteSync();
      expect(await secrets.read('chats'), isNull);
      await secrets.write('chats', 'a');
      await secrets.write('pin', 'b');
      await secrets.write('chats', 'c');
      await secrets.delete('pin');
      expect(await secrets.readAll(), {'chats': 'c'});
      await secrets.delete('chats');
      expect(await secrets.readAll(), isEmpty);
      tidy();
    },
  );

  test('one failure to decrypt goes by unnoticed', () async {
    windows.cannotDecrypt = 1;
    expect(await secrets.read('chats'), 'key');
    tidy();
  });

  test('a lasting failure is an error and deletes nothing', () async {
    windows.cannotDecrypt = 1000;
    await expectLater(secrets.read('chats'), throwsA(anything));
    await expectLater(secrets.write('new', '2'), throwsA(anything));
    await expectLater(secrets.delete('pin'), throwsA(anything));
    expect(file.readAsStringSync(), saved);
    tidy();
    windows.cannotDecrypt = 0;
    expect(await secrets.readAll(), {'chats': 'key', 'pin': '1'});
  });

  test('a file that is not JSON is kept as it is', () async {
    file.writeAsStringSync('spoiled');
    await expectLater(secrets.readAll(), throwsA(anything));
    expect(file.readAsStringSync(), 'spoiled');
  });

  test('a file that can’t be read for a moment is not empty', () async {
    windows.cannotRead = 1;
    expect(await secrets.read('chats'), 'key');
  });

  test('a file that can’t be opened at all is an error', () async {
    await Process.run('chmod', ['000', file.path]);
    addTearDown(() => Process.run('chmod', ['600', file.path]));
    await expectLater(secrets.read('chats'), throwsA(isA<SecretsUnreadable>()));
    await expectLater(
      secrets.write('new', '2'),
      throwsA(isA<SecretsUnreadable>()),
    );
    await Process.run('chmod', ['600', file.path]);
    expect(file.readAsStringSync(), saved);
  }, skip: Platform.isWindows);

  test('a change never drops the rest', () async {
    windows.cannotReadForChange = 1;
    await expectLater(
      secrets.write('new', '2'),
      throwsA(isA<SecretsUnreadable>()),
    );
    expect(file.readAsStringSync(), saved);
    await secrets.write('new', '2');
    expect(await secrets.readAll(), {'chats': 'key', 'pin': '1', 'new': '2'});
    tidy();
  });

  group('after the app was stopped', () {
    test('once the package had deleted the file', () async {
      file.renameSync(copy.path);
      expect(await secrets.read('chats'), 'key');
      tidy();
    });

    test('in the middle of writing', () async {
      file.copySync(copy.path);
      file.writeAsStringSync(saved.substring(0, 9));
      expect(await secrets.read('chats'), 'key');
      tidy();
    });

    test('right after a change, which stands', () async {
      file.copySync(copy.path);
      file.writeAsStringSync(jsonEncode({'chats': 'key'}));
      // Also when Windows fails at first.
      windows.cannotDecrypt = 1;
      expect(await secrets.readAll(), {'chats': 'key'});
      tidy();
    });

    test('right after a change, with Windows failing for longer', () async {
      file.copySync(copy.path);
      file.writeAsStringSync(jsonEncode({'chats': 'key'}));
      windows.cannotDecrypt = 2;
      expect(await secrets.readAll(), {'chats': 'key'});
      tidy();

      file.copySync(copy.path);
      file.writeAsStringSync(jsonEncode({}));
      windows.cannotDecrypt = 1000;
      await expectLater(secrets.readAll(), throwsA(anything));
      windows.cannotDecrypt = 0;
      expect(await secrets.readAll(), isEmpty);
    });

    test('while the older copy was being tried', () async {
      file.renameSync(copy.path);
      file.writeAsStringSync(saved);
      found.writeAsStringSync(jsonEncode({'chats': 'newer'}));
      expect(await secrets.readAll(), {'chats': 'newer'});
      tidy();
    });
  });

  test('deleting everything leaves no copy to come back', () async {
    file.copySync(copy.path);
    file.copySync(found.path);
    windows.cannotDecrypt = 1000;
    await secrets.deleteAll();
    expect(folder.listSync(), isEmpty);
    windows.cannotDecrypt = 0;
    expect(await secrets.readAll(), isEmpty);
  });

  test('uses wait for each other', () async {
    await Future.wait([
      for (var i = 0; i < 10; i++) secrets.write('n$i', '$i'),
      secrets.read('chats'),
    ]);
    expect(await secrets.readAll(), hasLength(12));
  });
}
