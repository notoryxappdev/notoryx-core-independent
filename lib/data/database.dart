import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'db_encryption.dart';
import 'tables.dart';

export 'tables.dart';

part 'database.g.dart';

/// Where the app's database lives.
Future<File> meshDatabaseFile() async {
  final dir = await getApplicationSupportDirectory();
  return File(p.join(dir.path, 'notoryx.sqlite'));
}

/// Whether the person started over since the app was opened, because the key
/// to the encrypted database didn't come, or the PIN of the lock. The old
/// one is set aside.
bool databaseSetAside = false;

/// Whether the person ever started over on this device, by the files that
/// were set aside. Known once the database was opened.
bool startedOverBefore = false;

/// Whether chats were ever set aside on this device, also by an earlier
/// version, which didn't ask. Known once the database was opened.
bool chatsAsideBefore = false;

/// The app's on-device database.
@DriftDatabase(
  tables: [
    Radios,
    Contacts,
    Channels,
    Messages,
    Settings,
    ThreadStates,
    Discovered,
    TelemetrySamples,
    RadioStatsSamples,
    Tracks,
    TrackPoints,
    Wardrives,
    WardrivePings,
    WardriveHits,
    HeardPaths,
    PhotoChunks,
    JournalNodes,
    JournalSightings,
    RemovedMessages,
    Bookmarks,
  ],
)
class MeshDatabase extends _$MeshDatabase {
  MeshDatabase(super.executor);

  /// Opens the database in the app's support folder, on a background isolate.
  factory MeshDatabase.open({DbKeyStore keys = const SecureDbKeyStore()}) =>
      MeshDatabase(
        LazyDatabase(() async {
          final file = await meshDatabaseFile();
          startedOverBefore = personStartedOver(file);
          chatsAsideBefore = chatsWereSetAside(file);
          final key = await prepareDatabase(file, keys);
          return NativeDatabase.createInBackground(
            file,
            setup: key == null
                ? null
                : (raw) => raw.execute("PRAGMA key = '$key'"),
          );
        }),
      );

  /// An empty database in memory, for tests.
  factory MeshDatabase.inMemory() => MeshDatabase(NativeDatabase.memory());

  final _gaveUp = Completer<void>();

  /// Whether this was closed because its file was spoiled. See [givenUp].
  bool get gaveUp => _gaveUp.isCompleted;

  /// Done when [giveUp] was called. The app then has to open it anew, which
  /// repairs the file.
  Future<void> get givenUp => _gaveUp.future;

  /// Closes this, so that nothing more is written to a spoiled file.
  Future<void> giveUp() async {
    try {
      await close();
    } finally {
      if (!gaveUp) _gaveUp.complete();
    }
  }

  Future<void>? _last;

  /// Runs [work] after all other work given to this is over. For what reads
  /// many rows and changes them later, and what replaces them all.
  Future<T> alone<T>(Future<T> Function() work) async {
    final before = _last;
    final done = Completer<void>();
    _last = done.future;
    try {
      await before;
      return await work();
    } finally {
      done.complete();
    }
  }

  @override
  int get schemaVersion => 16;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      // 2: messages remember how many times they were sent.
      if (from < 2) await m.addColumn(messages, messages.attempts);
      // 3: settings, starting with the last radio for reconnecting.
      if (from < 3) await m.createTable(settings);
      // 4: unread tracking and muting. Everything already stored counts as
      // read, so an upgrade doesn't light up every chat.
      if (from < 4) {
        await m.createTable(threadStates);
        await customStatement(
          'INSERT INTO thread_states (radio_key, thread, last_read_id, muted) '
          'SELECT radio_key, thread, MAX(id), 0 FROM messages '
          'GROUP BY radio_key, thread',
        );
      }
      // 5: nodes heard but not added get their own table. Earlier builds
      // stored them as contacts, so the next connect re-downloads the whole
      // contact list, which drops them again.
      if (from < 5) {
        await m.createTable(discovered);
        await customStatement('UPDATE radios SET contacts_since = 0');
      }
      // 6: room post authors, and console text kept apart from chat.
      if (from < 6) {
        await m.addColumn(messages, messages.textType);
        await m.addColumn(messages, messages.authorPrefix);
      }
      // 7: telemetry history.
      if (from < 7) await m.createTable(telemetrySamples);
      if (from < 8) {
        await m.createTable(radioStatsSamples);
        await m.createIndex(radioStatsByRadio);
      }
      // 9: track log.
      if (from < 9) {
        await m.createTable(tracks);
        await m.createTable(trackPoints);
        await m.createIndex(trackPointsByTrack);
      }
      // 10: the region a channel post was scoped to.
      if (from < 10) await m.addColumn(messages, messages.region);
      // 11: signatures on channel posts.
      if (from < 11) {
        await m.addColumn(messages, messages.signer);
        await m.addColumn(messages, messages.signatureValid);
      }
      // 12: wardrives.
      if (from < 12) {
        await m.createTable(wardrives);
        await m.createTable(wardrivePings);
        await m.createTable(wardriveHits);
        await m.createIndex(wardrivePingsByDrive);
        await m.createIndex(wardriveHitsByPing);
      }
      // 13: repeater paths heard.
      if (from < 13) await m.createTable(heardPaths);
      // 14: pieces of mesh photos.
      if (from < 14) await m.createTable(photoChunks);
      // 15: node journal.
      if (from < 15) {
        await m.createTable(journalNodes);
        await m.createTable(journalSightings);
        await m.createIndex(journalSightingsByNode);
      }
      // 16: filters, deleting, bookmarks, and chats that never notify.
      if (from < 16) {
        await m.addColumn(messages, messages.hiddenBy);
        if (from >= 4) await m.addColumn(threadStates, threadStates.silent);
        await m.createTable(removedMessages);
        await m.createTable(bookmarks);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
