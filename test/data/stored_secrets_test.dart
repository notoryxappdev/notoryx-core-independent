// Passwords and keys a console line held: never stored now, and taken out of
// what earlier versions stored.
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

final _radio = 'aa' * 32;
final _node = '02' * 32;
final _thread = Threads.direct(_node);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late MeshDatabase db;
  late MeshStore store;
  setUp(() {
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
  });
  tearDown(() => db.close());

  /// Everything the database says about messages.
  Future<String> all() async =>
      [for (final m in await db.select(db.messages).get()) '$m'].join('\n');

  Future<List<String>> bodies() async => [
    for (final m in await db.select(db.messages).get()) m.body,
  ];

  Future<void> ask(String command) => store.saveOutgoing(
    _radio,
    thread: _thread,
    body: command,
    sentAt: 1,
    textType: TextType.cliData.value,
  );

  Future<Message?> hear(String text, {int at = 5}) => store.saveIncoming(
    _radio,
    ContactMessage(
      senderPrefix: Uint8List.fromList(List.filled(6, 2)),
      pathLength: 0,
      type: TextType.cliData,
      timestamp: at,
      text: text,
    ),
  );

  setUp(() async {
    await db
        .into(db.radios)
        .insert(
          RadiosCompanion.insert(
            publicKey: _radio,
            name: 'Base',
            lastConnectedAt: 0,
          ),
        );
    await store.saveContact(
      _radio,
      RadioContact(
        publicKey: PublicKey.fromHex(_node),
        type: NodeType.repeater,
        flags: 0,
        outPathLength: pathUnknown,
        outPath: Uint8List(0),
        name: 'Ridge Relay',
        lastAdvert: 0,
        latitude: null,
        longitude: null,
        lastModified: 1,
      ),
    );
  });

  test('an answer that is a secret is never stored', () async {
    await ask('01|get guest.password');
    await ask('02|ver');
    await hear('02|v1.14');
    await hear('01|> hunter2', at: 6);
    expect(await hear('01|> hunter2', at: 6), isNull, reason: 'a repeat');
    await ask('get prv.key');
    await hear('00ff00ff', at: 7);
    expect(await hear('00ff00ff', at: 7), isNull, reason: 'a repeat');
    await ask('ver');
    await hear('v1.14', at: 8);
    expect(await bodies(), [
      '01|get guest.password',
      '02|ver',
      '02|v1.14',
      '01|> ••••••',
      'get prv.key',
      '••••••',
      'ver',
      'v1.14',
    ]);
    // Nor in what a repeat is known by.
    expect(await all(), isNot(contains('hunter2')));
    expect(await all(), isNot(contains('00ff00ff')));
  });

  group('lines of earlier versions', () {
    Future<void> old(String body, {bool out = false, int type = 1}) => db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            radioKey: _radio,
            thread: _thread,
            kind: MessageKind.direct,
            outgoing: out,
            body: body,
            sentAt: 1,
            storedAt: 1,
            status: MessageStatus.sent,
            textType: Value(type),
            dedupeKey: Value(out ? null : 'r:x:d:02:1:$body'),
          ),
        );

    setUp(() async {
      await old('password hunter2', out: true);
      await old('password now: hunter2');
      await old('01|get guest.password', out: true);
      await old('01|> hunter2');
      await old('ver', out: true);
      await old('v1.14');
      // Talk isn't a command.
      await old('password hunter3', out: true, type: 0);
    });
    const clean = [
      'password ••••••',
      'password now: ••••••',
      '01|get guest.password',
      '01|> ••••••',
      'ver',
      'v1.14',
      'password hunter3',
    ];

    test('lose their secrets once, however small the steps', () async {
      await store.maskStoredSecrets(step: 2);
      expect(await bodies(), clean);
      expect(await all(), isNot(contains('hunter2')));
      await old('password hunter2', out: true);
      await store.maskStoredSecrets();
      expect((await bodies()).last, 'password hunter2', reason: 'done once');
      await store.maskStoredSecrets(again: true);
      expect(await bodies(), [...clean, 'password ••••••']);
    });

    test('one stored twice is kept once', () async {
      await store.maskStoredSecrets();
      await old('password now: hunter2');
      await store.maskStoredSecrets(again: true);
      expect(await bodies(), clean);
    });
  });
}
