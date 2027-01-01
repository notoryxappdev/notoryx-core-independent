import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import '../app/calls_for_help.dart';
import '../app/text_folding.dart';
import '../app/secret_commands.dart';
import '../radio/protocol/colour_photo.dart';
import '../radio/protocol/mesh_photo.dart';
import '../radio/protocol/photo_sets.dart';
import '../radio/radio.dart';
import 'answer_times.dart';
import 'core_import.dart';
import 'database.dart';

/// The settings key that turns SMAZ compression on for [thread]'s sends. A
/// person is the same on every radio, but a channel slot is that radio's own.
String smazSetting(String radioKey, String thread) =>
    thread.startsWith('c:') ? 'smaz.$radioKey.$thread' : 'smaz.$thread';

/// The setting that says [MeshStore.maskStoredSecrets] is done. It speaks of
/// the lines on this phone, so a restored backup doesn't bring it along.
const secretsMaskedSetting = 'secrets_masked';

/// Thread ids group messages into conversations.
abstract final class Threads {
  /// A direct conversation, by the contact's full key or, when the sender
  /// isn't a known contact yet, the 6-byte prefix the radio reported.
  static String direct(String keyOrPrefixHex) => 'd:$keyOrPrefixHex';

  static String channel(int slot) => 'c:$slot';
}

/// Says why to hide a message that just arrived, or null to show it.
typedef MessageJudge = Future<String?> Function(Message message);

/// Which new messages in a chat notify.
enum ChatAlerts {
  all,

  /// Only ones that mention you.
  mentions,
  none,
}

/// Reads and writes what the app keeps about each radio. Every method takes
/// the radio's key, because a phone can be paired with several radios.
class MeshStore {
  MeshStore(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final MeshDatabase _db;
  final DateTime Function() _clock;

  // Radios

  /// Records a connection to the radio described by [self].
  Future<void> rememberRadio(SelfInfo self) {
    return _db
        .into(_db.radios)
        .insert(
          RadiosCompanion.insert(
            publicKey: self.publicKey.hex,
            name: self.name,
            lastConnectedAt: _clock().millisecondsSinceEpoch,
          ),
          onConflict: DoUpdate(
            (_) => RadiosCompanion(
              name: Value(self.name),
              lastConnectedAt: Value(_clock().millisecondsSinceEpoch),
            ),
          ),
        );
  }

  Future<Radio?> radio(String radioKey) => (_db.select(
    _db.radios,
  )..where((r) => r.publicKey.equals(radioKey))).getSingleOrNull();

  /// Radios most recently used first, for reconnecting.
  Stream<List<Radio>> watchRadios() => (_db.select(
    _db.radios,
  )..orderBy([(r) => OrderingTerm.desc(r.lastConnectedAt)])).watch();

  // Settings

  Future<String?> setting(String key) async => (await (_db.select(
    _db.settings,
  )..where((s) => s.key.equals(key))).getSingleOrNull())?.value;

  Future<void> saveSetting(String key, String value) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));

  Future<void> removeSetting(String key) =>
      (_db.delete(_db.settings)..where((s) => s.key.equals(key))).go();

  /// Changes a setting from what it holds now, in one step, so that two
  /// changes made at the same moment both count. Null removes it.
  Future<void> changeSetting(
    String key,
    String? Function(String? now) change,
  ) => _db.transaction(() async {
    final next = change(await setting(key));
    await (next == null ? removeSetting(key) : saveSetting(key, next));
  });

  /// Like [changeSetting], for a change that also depends on what the
  /// settings [others] hold at that moment.
  Future<void> changeSettingBy(
    String key,
    List<String> others,
    String? Function(String? now, List<String?> others) change,
  ) => _db.transaction(() async {
    final known = [for (final other in others) await setting(other)];
    await changeSetting(key, (now) => change(now, known));
  });

  /// Settings whose key starts with [prefix], keyed by the rest of the key.
  Stream<Map<String, String>> watchSettingsWithPrefix(String prefix) =>
      (_db.select(_db.settings)
            ..where((s) => s.key.substr(1, prefix.length).equals(prefix)))
          .watch()
          .map(
            (rows) => {
              for (final r in rows) r.key.substring(prefix.length): r.value,
            },
          );

  // Drafts

  static String _draftPrefix(String radioKey) => 'draft:$radioKey:';

  /// Text typed in [thread] but not sent, or null.
  Future<String?> draft(String radioKey, String thread) =>
      setting('${_draftPrefix(radioKey)}$thread');

  /// Remembers unsent [text] for [thread]; blank text forgets it.
  Future<void> saveDraft(String radioKey, String thread, String text) {
    final key = '${_draftPrefix(radioKey)}$thread';
    return text.trim().isEmpty ? removeSetting(key) : saveSetting(key, text);
  }

  /// Unsent text of every chat, by thread.
  Stream<Map<String, String>> watchDrafts(String radioKey) =>
      watchSettingsWithPrefix(_draftPrefix(radioKey));

  // Contacts

  /// Saves a contact download. [since] is what was passed to the download:
  /// after a full one (0 or null), contacts the radio no longer has are
  /// removed here too. Not when it isn't [complete]: then nobody knows
  /// whether the missing ones are gone.
  Future<void> saveContacts(
    String radioKey,
    ContactSync sync, {
    int? since,
    bool complete = true,
  }) {
    return _db.transaction(() async {
      final full = complete && (since == null || since == 0);
      await _db.batch((batch) {
        for (final contact in sync.contacts) {
          batch.insert(
            _db.contacts,
            _contactRow(radioKey, contact),
            mode: InsertMode.insertOrReplace,
          );
        }
      });
      if (full) {
        final keep = [for (final c in sync.contacts) c.publicKey.hex];
        await (_db.delete(_db.contacts)..where(
              (c) => c.radioKey.equals(radioKey) & c.publicKey.isNotIn(keep),
            ))
            .go();
      }
      final newest = sync.newestModified;
      await (_db.update(_db.radios)..where(
            (r) =>
                r.publicKey.equals(radioKey) &
                r.contactsSince.isSmallerThanValue(newest),
          ))
          .write(RadiosCompanion(contactsSince: Value(newest)));
    });
  }

  /// Adds or refreshes one contact, such as from a new-advert push.
  Future<void> saveContact(String radioKey, RadioContact contact) => _db
      .into(_db.contacts)
      .insert(_contactRow(radioKey, contact), mode: InsertMode.insertOrReplace);

  /// Notes that the radio has no route to [key] any more. Touches nothing,
  /// and wakes nobody, when that is what the contact says already.
  Future<void> forgetRoute(String radioKey, PublicKey key) =>
      (_db.update(_db.contacts)..where(
            (c) =>
                c.radioKey.equals(radioKey) &
                c.publicKey.equals(key.hex) &
                c.outPathLength.equals(pathUnknown).not(),
          ))
          .write(
            ContactsCompanion(
              outPathLength: const Value(pathUnknown),
              outPath: Value(Uint8List(0)),
            ),
          );

  Future<void> removeContact(String radioKey, PublicKey key) =>
      (_db.delete(_db.contacts)..where(
            (c) => c.radioKey.equals(radioKey) & c.publicKey.equals(key.hex),
          ))
          .go();

  Stream<List<Contact>> watchContacts(String radioKey) =>
      _contactsOf(radioKey).watch();

  /// [watchContacts] as it is now.
  Future<List<Contact>> contacts(String radioKey) =>
      _contactsOf(radioKey).get();

  SimpleSelectStatement<$ContactsTable, Contact> _contactsOf(String radioKey) =>
      _db.select(_db.contacts)
        ..where((c) => c.radioKey.equals(radioKey))
        ..orderBy([(c) => OrderingTerm.asc(c.name)]);

  /// Those of the contacts [keys] that the person has something to do with:
  /// a direct chat, a saved message, their own notes in the journal, readings
  /// they asked for, a radio of their own, or a setting that names them, such
  /// as a group or a trip contact. Which radio that was with makes no
  /// difference. Settings that start with one of [except] don't count.
  Future<Set<String>> inUse(
    Iterable<String> keys, {
    List<String> except = const [],
  }) async {
    if (keys.isEmpty) return const {};
    // Compares six bytes: all a radio tells about a sender it doesn't know.
    final rows = await _db
        .customSelect(
          '''
WITH asked(k, short) AS (
  SELECT column1, substr(column1, 1, 12)
  FROM (VALUES ${List.filled(keys.length, '(?)').join(', ')})
)
SELECT k FROM asked WHERE short IN (
  SELECT substr(thread, 3, 12) FROM messages WHERE thread LIKE 'd:%'
  UNION
  SELECT substr(thread, 3, 12) FROM thread_states WHERE thread LIKE 'd:%'
  UNION
  SELECT substr(thread, 3, 12) FROM bookmarks WHERE thread LIKE 'd:%'
  UNION
  SELECT substr(node_key, 1, 12) FROM journal_nodes
  WHERE tags != '' OR note != ''
  UNION
  SELECT substr(node_key, 1, 12) FROM telemetry_samples
  UNION
  SELECT substr(public_key, 1, 12) FROM radios
) OR EXISTS (
  SELECT 1 FROM settings
  WHERE ${except.map((_) => 'instr("key", ?) != 1 AND ').join()}
    (instr("key", short) > 0 OR instr(value, short) > 0)
)''',
          variables: [
            for (final text in [...keys, ...except]) Variable.withString(text),
          ],
        )
        .get();
    return {for (final row in rows) row.read<String>('k')};
  }

  /// When each node was last heard through [radioKey], by key and by this
  /// phone's clock.
  Stream<Map<String, DateTime>> watchHeardTimes(String radioKey) {
    final nodes = _db.journalNodes;
    final query = _db.selectOnly(nodes)
      ..addColumns([nodes.nodeKey, nodes.lastHeard])
      ..where(nodes.radioKey.equals(radioKey));
    return query.watch().map(
      (rows) => {
        for (final row in rows)
          row.read(nodes.nodeKey)!: DateTime.fromMillisecondsSinceEpoch(
            row.read(nodes.lastHeard)!,
          ),
      },
    );
  }

  /// The contact whose key starts with [prefix], if exactly one does.
  Future<Contact?> contactByPrefix(String radioKey, List<int> prefix) async {
    final matches =
        await (_db.select(_db.contacts)
              ..where(
                (c) =>
                    c.radioKey.equals(radioKey) &
                    c.publicKey.like('${toHex(prefix)}%'),
              )
              ..limit(2))
            .get();
    return matches.length == 1 ? matches.single : null;
  }

  ContactsCompanion _contactRow(String radioKey, RadioContact c) =>
      ContactsCompanion.insert(
        radioKey: radioKey,
        publicKey: c.publicKey.hex,
        name: c.name,
        type: c.type.value,
        flags: c.flags,
        outPathLength: c.outPathLength,
        outPath: c.route,
        lastAdvert: c.lastAdvert,
        latitude: Value(c.latitude),
        longitude: Value(c.longitude),
        lastModified: c.lastModified,
      );

  // Heard nearby

  /// Records a node the radio heard but didn't add.
  Future<void> saveDiscovered(String radioKey, RadioContact node) => _db
      .into(_db.discovered)
      .insertOnConflictUpdate(
        DiscoveredCompanion.insert(
          radioKey: radioKey,
          publicKey: node.publicKey.hex,
          name: node.name,
          type: node.type.value,
          latitude: Value(node.latitude),
          longitude: Value(node.longitude),
          lastAdvert: node.lastAdvert,
          heardAt: _clock().millisecondsSinceEpoch,
        ),
      );

  /// Does all of [work], or none of it when it throws, with nothing else
  /// writing in between.
  Future<T> inOneStep<T>(Future<T> Function() work) => _db.transaction(work);

  /// Every node in the list of ones heard, also those that are contacts now.
  Future<List<DiscoveredData>> discoveredNow(String radioKey) => (_db.select(
    _db.discovered,
  )..where((d) => d.radioKey.equals(radioKey))).get();

  /// Writes [rows] into the list of nodes heard but not added, and drops the
  /// ones not heard for longest when it holds more than [keep], as
  /// [trimDiscovered] does.
  Future<void> mergeDiscovered(
    String radioKey,
    List<DiscoveredData> rows, {
    required int keep,
  }) => _db.transaction(() async {
    await _db.batch((batch) {
      for (final row in rows) {
        batch.insert(_db.discovered, row, mode: InsertMode.insertOrReplace);
      }
    });
    await _trimHeard(radioKey, keep);
  });

  /// Drops the nodes not heard for longest from the list of every radio that
  /// holds more than [keep]. Those the person has something to do with
  /// ([inUse]) stay, however long ago it was, and so do favourites and those
  /// whose name is on a call for help.
  Future<void> trimDiscovered({required int keep}) async {
    final count = _db.discovered.publicKey.count();
    final full =
        await (_db.selectOnly(_db.discovered)
              ..addColumns([_db.discovered.radioKey])
              ..groupBy([
                _db.discovered.radioKey,
              ], having: count.isBiggerThanValue(keep)))
            .map((row) => row.read(_db.discovered.radioKey)!)
            .get();
    for (final radioKey in full) {
      await _trimHeard(radioKey, keep);
    }
  }

  /// Settings that hold what the app worked out by itself, and so don't make
  /// a node one the person has something to do with.
  static const _workedOut = [
    'hop_names',
    'node_cleanup:',
    'unproven_nodes:',
    AnswerTimes.settings,
  ];

  Future<void> _trimHeard(String radioKey, int keep) async {
    final surplus =
        await (_db.select(_db.discovered)
              ..where((d) => d.radioKey.equals(radioKey))
              ..orderBy([
                (d) => OrderingTerm.desc(d.heardAt),
                (d) => OrderingTerm.asc(d.publicKey),
              ])
              ..limit(-1, offset: keep))
            .get();
    if (surplus.isEmpty) return;
    final called = await _whoCalled({for (final row in surplus) row.name});
    for (final some in _slices(surplus)) {
      final keys = [for (final row in some) row.publicKey];
      final stay = {
        ...await inUse(keys, except: _workedOut),
        ...await (_db.select(_db.contacts)
              ..where((c) => c.publicKey.isIn(keys) & c.flags.equals(0).not()))
            .map((c) => c.publicKey)
            .get(),
      };
      final gone = [
        for (final row in some)
          if (!stay.contains(row.publicKey) && !called.contains(row.name))
            row.publicKey,
      ];
      await (_db.delete(_db.discovered)..where(
            // Not one that was heard again meanwhile.
            (d) =>
                d.radioKey.equals(radioKey) &
                d.publicKey.isIn(gone) &
                d.heardAt.isSmallerOrEqualValue(surplus.first.heardAt),
          ))
          .go();
    }
  }

  /// [all] in pieces that fit in one question to the database.
  static Iterable<List<T>> _slices<T>(List<T> all) sync* {
    for (var i = 0; i < all.length; i += 200) {
      yield all.sublist(i, math.min(i + 200, all.length));
    }
  }

  /// Those of [names] that wrote something on a channel that no filter may
  /// hide, such as a call for help.
  Future<Set<String>> _whoCalled(Set<String> names) async {
    final found = <String>{};
    for (final some in _slices(names.toList())) {
      final posts =
          await (_db.selectOnly(_db.messages)
                ..addColumns([_db.messages.senderName, _db.messages.body])
                ..where(
                  _db.messages.outgoing.equals(false) &
                      _db.messages.senderName.isIn(some),
                ))
              .get();
      for (final post in posts) {
        final name = post.read(_db.messages.senderName)!;
        if (!found.contains(name) &&
            neverHidden(post.read(_db.messages.body)!)) {
          found.add(name);
        }
      }
    }
    return found;
  }

  Future<void> removeDiscovered(String radioKey, String publicKeyHex) =>
      (_db.delete(_db.discovered)..where(
            (d) =>
                d.radioKey.equals(radioKey) & d.publicKey.equals(publicKeyHex),
          ))
          .go();

  /// Nodes heard but not added, most recently heard first. Anything that is
  /// already a contact is left out.
  Stream<List<DiscoveredData>> watchDiscovered(String radioKey) {
    final known = _db.selectOnly(_db.contacts)
      ..addColumns([_db.contacts.publicKey])
      ..where(_db.contacts.radioKey.equals(radioKey));
    return (_db.select(_db.discovered)
          ..where(
            (d) =>
                d.radioKey.equals(radioKey) & d.publicKey.isNotInQuery(known),
          )
          ..orderBy([(d) => OrderingTerm.desc(d.heardAt)]))
        .watch();
  }

  Future<Contact?> contact(String radioKey, String publicKeyHex) =>
      (_db.select(_db.contacts)..where(
            (c) =>
                c.radioKey.equals(radioKey) & c.publicKey.equals(publicKeyHex),
          ))
          .getSingleOrNull();

  /// Whether a node is a contact, or was heard without being added.
  Future<bool> knowsNode(String radioKey, String publicKeyHex) async {
    final rows = await Future.wait([
      contact(radioKey, publicKeyHex),
      (_db.select(_db.discovered)..where(
            (d) =>
                d.radioKey.equals(radioKey) & d.publicKey.equals(publicKeyHex),
          ))
          .getSingleOrNull(),
    ]);
    return rows.any((row) => row != null);
  }

  // Channels

  /// Replaces the stored slots with what the radio reported. Empty slots are
  /// dropped.
  Future<void> saveChannels(String radioKey, List<ChannelInfo> slots) {
    return _db.transaction(() async {
      await (_db.delete(
        _db.channels,
      )..where((c) => c.radioKey.equals(radioKey))).go();
      await _db.batch((batch) {
        for (final slot in slots.where((s) => !s.isEmpty)) {
          batch.insert(
            _db.channels,
            ChannelsCompanion.insert(
              radioKey: radioKey,
              slot: slot.index,
              name: slot.name,
              secret: slot.secret,
            ),
          );
        }
      });
    });
  }

  /// [radioKey]'s saved channel slots, in slot order, read once.
  Future<List<Channel>> channels(String radioKey) =>
      (_db.select(_db.channels)
            ..where((c) => c.radioKey.equals(radioKey))
            ..orderBy([(c) => OrderingTerm.asc(c.slot)]))
          .get();

  Stream<List<Channel>> watchChannels(String radioKey) =>
      (_db.select(_db.channels)
            ..where((c) => c.radioKey.equals(radioKey))
            ..orderBy([(c) => OrderingTerm.asc(c.slot)]))
          .watch();

  // Messages

  /// What the newest message that came in on [thread] said, or the newest one
  /// stored [before] another.
  Future<String?> lastHeard(String radioKey, String thread, {int? before}) =>
      (_db.select(_db.messages)
            ..where(
              (m) =>
                  m.radioKey.equals(radioKey) &
                  m.thread.equals(thread) &
                  m.outgoing.equals(false) &
                  (before == null
                      ? const Constant(true)
                      : m.id.isSmallerThanValue(before)),
            )
            ..orderBy([(m) => OrderingTerm.desc(m.id)])
            ..limit(1))
          .map((m) => m.body)
          .getSingleOrNull();

  /// Stores a message from the radio. Returns the new row, or null when the
  /// same message was already stored, since radios can deliver one twice, or
  /// was deleted here. [judge] decides whether it's hidden before anything
  /// shows it.
  Future<Message?> saveIncoming(
    String radioKey,
    ReplyFrame frame, {
    String? region,
    MessageJudge? judge,
  }) async {
    final MessagesCompanion row;
    // What tells this message from every other one this radio delivers.
    final String identity;
    switch (frame) {
      case ContactMessage():
        final contact = await contactByPrefix(radioKey, frame.senderPrefix);
        final prefix = toHex(frame.senderPrefix);
        final signer = frame.signerPrefix;
        final author = signer == null ? null : toHex(signer);
        // Room posts from different members can share a time and text.
        final thread = Threads.direct(contact?.publicKey ?? prefix);
        String as(String text) =>
            'd:$prefix:${author ?? ''}:${frame.timestamp}:$text';
        var said = frame.text;
        if (frame.type == TextType.cliData) {
          // A repeater spells out a password when it takes or tells it.
          said = (await _secretsIn(
            radioKey,
            thread,
          )).received(frame.text, storedAt: _clock().millisecondsSinceEpoch);
          // The same answer once more, after its question was settled.
          if (said == frame.text &&
              await _alreadyHad(
                radioKey,
                _dedupeKey(radioKey, as(maskedAnswer(frame.text))),
              )) {
            return null;
          }
        }
        // Nor may what it is known by hold the password.
        identity = as(said);
        row = _incoming(
          radioKey,
          kind: MessageKind.direct,
          thread: thread,
          body: frame.type == TextType.cliData
              ? said
              : smazUnwrap(frame.text) ?? frame.text,
          sentAt: frame.timestamp,
          pathLength: frame.pathLength,
          snr: frame.snr,
          textType: frame.type.value,
          authorPrefix: author,
          dedupeKey: _dedupeKey(radioKey, identity),
        );
      case ChannelMessage():
        final parts = frame.senderAndBody;
        identity = 'c:${frame.channel}:${frame.timestamp}:${frame.text}';
        row = _incoming(
          radioKey,
          kind: MessageKind.channel,
          thread: Threads.channel(frame.channel),
          body: smazUnwrap(parts.body) ?? parts.body,
          senderName: parts.sender,
          sentAt: frame.timestamp,
          pathLength: frame.pathLength,
          snr: frame.snr,
          dedupeKey: _dedupeKey(radioKey, identity),
          region: region,
        );
      default:
        return null;
    }
    return _db.transaction(() async {
      if (await _alreadyHad(radioKey, identity)) return null;
      final stored = await _db
          .into(_db.messages)
          .insertReturningOrNull(row, mode: InsertMode.insertOrIgnore);
      final reason = stored == null ? null : await judge?.call(stored);
      if (stored == null || reason == null) return stored;
      await setHiddenBy({stored.id: reason});
      return stored.copyWith(hiddenBy: Value(reason));
    });
  }

  /// What was asked lately at the command line in [thread].
  Future<SecretAnswers> _secretsIn(String radioKey, String thread) async {
    final lines =
        await (_db.select(_db.messages)
              ..where(
                (m) =>
                    m.radioKey.equals(radioKey) &
                    m.thread.equals(thread) &
                    m.textType.equals(TextType.cliData.value),
              )
              ..orderBy([(m) => OrderingTerm.desc(m.id)])
              ..limit(60))
            .get();
    final secrets = SecretAnswers();
    for (final m in lines.reversed) {
      m.outgoing
          ? secrets.sent(m.body, storedAt: m.storedAt, sentAt: m.sentAt)
          : secrets.received(m.body, storedAt: m.storedAt);
    }
    return secrets;
  }

  /// Puts dots over the passwords and keys that earlier versions kept in
  /// console lines. Done once, a few lines at a time, so that nothing else
  /// waits long; when it is cut short it starts over the next time. [again]
  /// does it even if it was done before. It never runs while a backup is
  /// being restored.
  Future<void> maskStoredSecrets({bool again = false, int step = 200}) =>
      _db.alone(() => _maskStoredSecrets(again: again, step: step));

  Future<void> _maskStoredSecrets({
    required bool again,
    required int step,
  }) async {
    if (!again && await setting(secretsMaskedSetting) != null) return;
    final chats = <(String, String), SecretAnswers>{};
    var after = 0;
    while (true) {
      final lines =
          await (_db.select(_db.messages)
                ..where(
                  (m) =>
                      m.textType.equals(TextType.cliData.value) &
                      m.id.isBiggerThanValue(after),
                )
                ..orderBy([(m) => OrderingTerm.asc(m.id)])
                ..limit(step))
              .get();
      if (lines.isEmpty) break;
      after = lines.last.id;
      final changed = <(Message, String)>[];
      for (final m in lines) {
        final secrets = chats.putIfAbsent((
          m.radioKey,
          m.thread,
        ), SecretAnswers.new);
        final String body;
        if (m.outgoing) {
          body = withoutSecret(m.body);
          secrets.sent(body, storedAt: m.storedAt, sentAt: m.sentAt);
        } else {
          body = secrets.received(m.body, storedAt: m.storedAt);
        }
        if (body != m.body) changed.add((m, body));
      }
      if (changed.isEmpty) continue;
      await _db.transaction(() async {
        for (final (m, body) in changed) {
          await _maskLine(m, body);
        }
      });
    }
    await saveSetting(secretsMaskedSetting, '1');
  }

  /// Puts [body] in place of what [m] said, if it is still the line that was
  /// read: its number may belong to another one by now.
  Future<void> _maskLine(Message m, String body) async {
    Expression<bool> same($MessagesTable o) =>
        o.id.equals(m.id) &
        o.radioKey.equals(m.radioKey) &
        o.thread.equals(m.thread) &
        o.body.equals(m.body);
    // The mark a repeat is known by ends in what was said.
    final was = m.dedupeKey;
    final mark = was != null && was.endsWith(m.body)
        ? was.substring(0, was.length - m.body.length) + body
        : was;
    if (mark != was) {
      final twin = await (_db.select(
        _db.messages,
      )..where((o) => o.dedupeKey.equals(mark!))).getSingleOrNull();
      if (twin != null) {
        // The same line, already stored without it.
        await (_db.delete(_db.messages)..where(same)).go();
        return;
      }
    }
    await (_db.update(_db.messages)..where(same)).write(
      MessagesCompanion(body: Value(body), dedupeKey: Value(mark)),
    );
  }

  /// Names the radio too: two radios can both hand over the same post, and
  /// each keeps its own chats.
  static String _dedupeKey(String radioKey, String identity) =>
      'r:${radioKey.substring(0, 12)}:$identity';

  /// Whether this radio's message was stored before the keys named their
  /// radio, or was deleted here.
  Future<bool> _alreadyHad(String radioKey, String identity) async {
    final stored =
        await (_db.select(_db.messages)..where(
              (m) => m.radioKey.equals(radioKey) & m.dedupeKey.equals(identity),
            ))
            .getSingleOrNull();
    return stored != null || await _wasRemoved(radioKey, identity);
  }

  /// Whether the message with this key was deleted here.
  Future<bool> _wasRemoved(String radioKey, String key) async =>
      await (_db.select(_db.removedMessages)
            ..where((r) => r.fingerprint.equals(_removedMark(radioKey, key))))
          .getSingleOrNull() !=
      null;

  /// What is kept of a deleted message: enough to know it again, and
  /// nothing of what it said.
  static String _removedMark(String radioKey, String key) => sha256
      .convert(
        utf8.encode(key.startsWith('r:') ? key : _dedupeKey(radioKey, key)),
      )
      .toString()
      .substring(0, 32);

  /// How many deleted messages are remembered.
  static const _removedKept = 2000;

  /// Deletes messages from this phone for good. Nobody else's copy goes.
  Future<void> deleteMessages(Iterable<int> ids) => _db.transaction(() async {
    final rows = await (_db.select(
      _db.messages,
    )..where((m) => m.id.isIn(ids))).get();
    for (final m in rows) {
      if (m.dedupeKey case final key?) {
        await _db
            .into(_db.removedMessages)
            .insertOnConflictUpdate(
              RemovedMessagesCompanion.insert(
                fingerprint: _removedMark(m.radioKey, key),
                at: _clock().millisecondsSinceEpoch,
              ),
            );
      }
    }
    await _deletePhotosIn(rows);
    await (_db.delete(_db.messages)..where((m) => m.id.isIn(ids))).go();
    if (await setting(_areaPosts) != null) await forgetAreas(ids);
    await _db.customStatement(
      'DELETE FROM removed_messages WHERE fingerprint NOT IN (SELECT '
      'fingerprint FROM removed_messages ORDER BY at DESC, rowid DESC LIMIT ?)',
      [_removedKept],
    );
  });

  // Bookmarks

  /// Keeps a copy of [m], which [author] wrote in the chat called [title].
  /// Without an author it's your own.
  Future<void> saveBookmark(
    Message m, {
    required String title,
    String? author,
  }) => _db
      .into(_db.bookmarks)
      .insert(
        BookmarksCompanion.insert(
          radioKey: m.radioKey,
          thread: m.thread,
          title: title,
          author: Value(author),
          body: m.body,
          sentAt: m.sentAt,
          savedAt: _clock().millisecondsSinceEpoch,
        ),
        mode: InsertMode.insertOrIgnore,
      );

  Future<void> removeBookmark(int id) =>
      (_db.delete(_db.bookmarks)..where((b) => b.id.equals(id))).go();

  /// Puts [b] back as it was before it was removed.
  Future<void> restoreBookmark(Bookmark b) =>
      _db.into(_db.bookmarks).insert(b, mode: InsertMode.insertOrIgnore);

  /// Every bookmark made with this radio, the newest first.
  Stream<List<Bookmark>> watchBookmarks(String radioKey) =>
      (_db.select(_db.bookmarks)
            ..where((b) => b.radioKey.equals(radioKey))
            ..orderBy([(b) => OrderingTerm.desc(b.id)]))
          .watch();

  // Filters

  /// Saves why each message is hidden, by id. Null shows one again, and an
  /// empty reason shows it whatever the filters say. A message whose reason
  /// now is one of [keep] stays as it is.
  Future<void> setHiddenBy(
    Map<int, String?> reasons, {
    Set<String> keep = const {},
  }) => _db.batch((batch) {
    for (final MapEntry(key: id, value: reason) in reasons.entries) {
      batch.update(
        _db.messages,
        MessagesCompanion(hiddenBy: Value(reason)),
        where: (m) =>
            m.id.equals(id) & (m.hiddenBy.isNull() | m.hiddenBy.isNotIn(keep)),
      );
    }
  });

  /// Drops [reason] from every message hidden for it.
  Future<void> clearHiddenBy(String reason) =>
      (_db.update(_db.messages)..where((m) => m.hiddenBy.equals(reason))).write(
        const MessagesCompanion(hiddenBy: Value(null)),
      );

  /// Channel posts from other people, oldest first: everything, or only in
  /// [thread], from [since] on, or stored [after] the message with that id.
  Future<List<Message>> channelPosts({
    required String radioKey,
    String? thread,
    DateTime? since,
    int? after,
    int? limit,
  }) {
    final posts = _db.select(_db.messages)
      ..where(
        (m) =>
            m.radioKey.equals(radioKey) &
            m.kind.equalsValue(MessageKind.channel) &
            m.outgoing.equals(false) &
            (thread == null ? const Constant(true) : m.thread.equals(thread)) &
            m.storedAt.isBiggerOrEqualValue(
              since?.millisecondsSinceEpoch ?? 0,
            ) &
            m.id.isBiggerThanValue(after ?? 0),
      )
      ..orderBy([(m) => OrderingTerm.asc(m.id)]);
    if (limit != null) posts.limit(limit);
    return posts.get();
  }

  /// The newest channel posts on any radio from other people who aren't
  /// blocked, newest first.
  Future<List<Message>> newestChannelPosts(int limit) =>
      (_db.select(_db.messages)
            ..where(
              (m) =>
                  m.kind.equalsValue(MessageKind.channel) &
                  m.outgoing.equals(false) &
                  CustomExpression<bool>(notBlockedSql('')),
            )
            ..orderBy([(m) => OrderingTerm.desc(m.id)])
            ..limit(limit))
          .get();

  /// What the filters hid, newest first: everything, or only in [thread].
  /// Leaves out people who are blocked, whose posts can't be shown anyway.
  Stream<List<Message>> watchHidden(
    String radioKey, {
    String? thread,
    int limit = 500,
  }) =>
      (_db.select(_db.messages)
            ..where(
              (m) =>
                  m.radioKey.equals(radioKey) &
                  (thread == null
                      ? const Constant(true)
                      : m.thread.equals(thread)) &
                  m.hiddenBy.isNotNull() &
                  m.hiddenBy.equals('').not() &
                  CustomExpression<bool>(
                    notBlockedSql(''),
                    watchedTables: [_db.settings],
                  ),
            )
            ..orderBy([(m) => OrderingTerm.desc(m.id)])
            ..limit(limit))
          .watch();

  /// Adds [messages] from a NOTORYX Core backup, skipping ones already
  /// here and ones for radios this app hasn't connected to yet. Returns how
  /// many were added and how many radios were skipped.
  Future<({int added, int skippedRadios})> importCoreMessages(
    List<CoreMessage> messages,
  ) async {
    final known = {
      for (final r in await _db.select(_db.radios).get()) r.publicKey,
    };
    final skipped = <String>{};
    var added = 0;
    final storedAt = DateTime.now().millisecondsSinceEpoch;
    await _db.transaction(() async {
      for (final m in messages) {
        if (!known.contains(m.radioKey)) {
          skipped.add(m.radioKey);
          continue;
        }
        if (await _wasRemoved(m.radioKey, m.dedupeKey)) continue;
        final id = await _db
            .into(_db.messages)
            .insertReturningOrNull(
              MessagesCompanion.insert(
                radioKey: m.radioKey,
                kind: m.kind,
                thread: m.thread,
                outgoing: m.outgoing,
                body: m.body,
                senderName: Value(m.senderName),
                sentAt: m.sentAt,
                storedAt: storedAt,
                status: m.status,
                pathLength: Value(m.pathLength),
                textType: Value(m.textType),
                authorPrefix: Value(m.authorPrefix),
                region: Value(m.region),
                dedupeKey: Value(m.dedupeKey),
              ),
              mode: InsertMode.insertOrIgnore,
            );
        if (id != null) added++;
      }
    });
    // They come with whatever was typed there.
    if (messages.any((m) => m.textType == TextType.cliData.value)) {
      await maskStoredSecrets(again: true);
    }
    return (added: added, skippedRadios: skipped.length);
  }

  MessagesCompanion _incoming(
    String radioKey, {
    required MessageKind kind,
    required String thread,
    required String body,
    required int sentAt,
    required int pathLength,
    required double? snr,
    required String dedupeKey,
    String? senderName,
    int textType = 0,
    String? authorPrefix,
    String? region,
  }) => MessagesCompanion.insert(
    region: Value(region),
    radioKey: radioKey,
    kind: kind,
    thread: thread,
    outgoing: false,
    body: body,
    senderName: Value(senderName),
    sentAt: sentAt,
    storedAt: _clock().millisecondsSinceEpoch,
    status: MessageStatus.received,
    pathLength: Value(pathLength),
    snr: Value(snr),
    dedupeKey: Value(dedupeKey),
    textType: Value(textType),
    authorPrefix: Value(authorPrefix),
  );

  /// Stores a message about to be sent, as pending. Returns its id. The
  /// circles in [area], if it is limited to any, are kept until it is sent
  /// ([areaOf]). [replyTo] is the message it answers, if one was picked; it
  /// stays on this phone ([watchReplyLinks]).
  Future<int> saveOutgoing(
    String radioKey, {
    required String thread,
    required String body,
    required int sentAt,
    int textType = 0,
    MessageStatus status = MessageStatus.pending,
    List<AreaCircle>? area,
    int? replyTo,
  }) => _db.transaction(() async {
    final id = await _insertOutgoing(
      radioKey,
      thread: thread,
      body: body,
      sentAt: sentAt,
      textType: textType,
      status: status,
    );
    if (area != null) await _rememberArea(id, area);
    if (replyTo != null) await _rememberReply(id, replyTo);
    return id;
  });

  /// Which message each reply written here answers, by message id. On the
  /// air a reply only names a person.
  static const _replyLinks = 'reply_links';

  /// How many replies keep it. Older ones are a best guess, like the replies
  /// of others.
  static const _replyLinksKept = 1000;

  static Map<int, int> _readReplyLinks(String? raw) {
    if (raw == null) return {};
    try {
      return {
        if (jsonDecode(raw) case final Map<String, Object?> all)
          for (final MapEntry(:key, :value) in all.entries)
            if ((int.tryParse(key), value) case (final id?, final int to))
              id: to,
      };
    } on FormatException {
      return {};
    }
  }

  Future<void> _rememberReply(int id, int replyTo) =>
      changeSetting(_replyLinks, (now) {
        final all = _readReplyLinks(now)..[id] = replyTo;
        final over = all.length - _replyLinksKept;
        if (over > 0) all.keys.take(over).toList().forEach(all.remove);
        return jsonEncode({
          for (final MapEntry(:key, :value) in all.entries) '$key': value,
        });
      });

  /// The message picked for each reply written on this phone: the reply's id
  /// and the id of what it answers, which may be deleted since.
  Stream<Map<int, int>> watchReplyLinks() =>
      watchSettingsWithPrefix(_replyLinks)
          .map((s) => s[''])
          .distinct()
          .map(_readReplyLinks);

  /// How many of [thread]'s messages are as new as message [id], or newer:
  /// what has to be loaded for it to be there. 0 when it isn't in there.
  Future<int> countSince(String radioKey, String thread, int id) async {
    if ((await messagesIn(radioKey, thread, [id])).isEmpty) return 0;
    final count = _db.messages.id.count();
    final row =
        await (_db.selectOnly(_db.messages)
              ..addColumns([count])
              ..where(
                _db.messages.radioKey.equals(radioKey) &
                    _db.messages.thread.equals(thread) &
                    _db.messages.textType.equals(TextType.cliData.value).not() &
                    _db.messages.id.isBiggerOrEqualValue(id),
              ))
            .getSingle();
    return row.read(count) ?? 0;
  }

  Future<int> _insertOutgoing(
    String radioKey, {
    required String thread,
    required String body,
    required int sentAt,
    required int textType,
    required MessageStatus status,
  }) => _db
      .into(_db.messages)
      .insert(
        MessagesCompanion.insert(
          textType: Value(textType),
          radioKey: radioKey,
          kind: thread.startsWith('c:')
              ? MessageKind.channel
              : MessageKind.direct,
          thread: thread,
          outgoing: true,
          body: body,
          sentAt: sentAt,
          storedAt: _clock().millisecondsSinceEpoch,
          status: status,
        ),
      );

  /// The circles that posts not sent yet are limited to, by message id.
  static const _areaPosts = 'area_posts';

  /// How many posts keep their circles, and how many more are at least known
  /// to have had a limit.
  static const _areasKept = 200;
  static const _areaIdsKept = 5000;

  static Map<String, Object?>? _readAreas(String? raw) {
    if (raw == null) return {};
    try {
      return switch (jsonDecode(raw)) {
        final Map<String, Object?> map => map,
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  Future<void> _rememberArea(int id, List<AreaCircle> area) =>
      changeSetting(_areaPosts, (now) {
        final all = _readAreas(now) ?? {};
        all['$id'] = [for (final c in area) c.encode()];
        final ids = all.keys.toList();
        for (final (i, old) in ids.reversed.indexed) {
          if (i >= _areaIdsKept) {
            all.remove(old);
          } else if (i >= _areasKept) {
            all[old] = const <int>[];
          }
        }
        return jsonEncode(all);
      });

  /// The circles message [id] was limited to when it was written. Null when
  /// it had no limit, and empty when it had one that isn't known any more.
  Future<List<AreaCircle>?> areaOf(int id) async {
    final all = _readAreas(await setting(_areaPosts));
    if (all == null) return const [];
    if (!all.containsKey('$id')) return null;
    final words = all['$id'];
    if (words is! List || words.length > maxAreaCircles) return const [];
    final circles = <AreaCircle>[];
    for (final word in words) {
      if (word is! int || word < 0 || word > 0xFFFFFFFF) return const [];
      circles.add(AreaCircle.decode(word));
    }
    return circles;
  }

  /// Forgets the circles of messages that are sent or gone.
  Future<void> forgetAreas(Iterable<int> ids) =>
      changeSetting(_areaPosts, (now) {
        final all = _readAreas(now);
        if (all == null) return now;
        for (final id in ids) {
          all.remove('$id');
        }
        return all.isEmpty ? null : jsonEncode(all);
      });

  // Written while the radio is away

  /// Stores [body] to go out from [radioKey] once that radio is back.
  Future<int> saveWaiting(
    String radioKey, {
    required String thread,
    required String body,
    int? replyTo,
  }) => saveOutgoing(
    radioKey,
    thread: thread,
    body: body,
    sentAt: _clock().millisecondsSinceEpoch ~/ 1000,
    status: MessageStatus.waiting,
    replyTo: replyTo,
  );

  /// Stores [body] in [thread] without sending it, for the person to decide
  /// about.
  Future<int> saveHeld(
    String radioKey, {
    required String thread,
    required String body,
    int? replyTo,
  }) => saveOutgoing(
    radioKey,
    thread: thread,
    body: body,
    sentAt: _clock().millisecondsSinceEpoch ~/ 1000,
    status: MessageStatus.held,
    replyTo: replyTo,
  );

  /// What's waiting to go out from [radioKey], oldest first.
  Stream<List<Message>> watchWaiting(String radioKey) =>
      _withStatus(radioKey, MessageStatus.waiting).watch();

  /// [watchWaiting] as it is now.
  Future<List<Message>> waitingMessages(String radioKey) =>
      _withStatus(radioKey, MessageStatus.waiting).get();

  /// What was held back for the person to decide about, oldest first.
  Stream<List<Message>> watchHeld(String radioKey) =>
      _withStatus(radioKey, MessageStatus.held).watch();

  SimpleSelectStatement<$MessagesTable, Message> _withStatus(
    String radioKey,
    MessageStatus status,
  ) => _db.select(_db.messages)
    ..where((m) => m.radioKey.equals(radioKey) & m.status.equalsValue(status))
    ..orderBy([(m) => OrderingTerm.asc(m.id)]);

  /// Takes a waiting or held message of [radioKey] to send it now, or null
  /// when it's no longer one. It goes out with the time it is taken, unless
  /// it was once before: the same time lets everyone who got that copy drop
  /// this one. With [orPending] it may also be one that is pending.
  Future<Message?> takeWaiting(
    String radioKey,
    int id, {
    bool orPending = false,
  }) => _db.transaction(() async {
    final m = await message(id);
    if (m == null || m.radioKey != radioKey) return null;
    if (m.status != MessageStatus.waiting &&
        m.status != MessageStatus.held &&
        !(orPending && m.status == MessageStatus.pending)) {
      return null;
    }
    // Written and stored can fall on either side of a second.
    final untouched =
        m.attempts == 0 && (m.sentAt - m.storedAt ~/ 1000).abs() <= 1;
    await (_db.update(_db.messages)..where((r) => r.id.equals(id))).write(
      MessagesCompanion(
        status: const Value(MessageStatus.pending),
        sentAt: untouched
            ? Value(_clock().millisecondsSinceEpoch ~/ 1000)
            : const Value.absent(),
      ),
    );
    return message(id);
  });

  /// Puts a message back to waiting, when the radio went while it was being
  /// sent. It may have gone out, so it counts as one try, which keeps its
  /// time the same from then on.
  Future<void> keepWaiting(int id) =>
      (_db.update(_db.messages)..where((m) => m.id.equals(id))).write(
        RawValuesInsertable({
          'status': Constant(MessageStatus.waiting.index),
          'attempts': const CustomExpression<int>('MAX(attempts, 1)'),
        }),
      );

  /// Has a message that never went out wait, with nothing else about it
  /// changed.
  Future<void> markWaiting(int id) => _setStatus(id, MessageStatus.waiting);

  /// Stops a waiting message from going out by itself.
  Future<void> hold(int id) => _setStatus(id, MessageStatus.held);

  /// Lets a held message wait again, as if written now. One that may have
  /// gone out before keeps its time, so nobody gets it twice.
  Future<void> waitAgain(int id) {
    final now = _clock().millisecondsSinceEpoch;
    return (_db.update(_db.messages)..where((m) => m.id.equals(id))).write(
      RawValuesInsertable({
        'status': Constant(MessageStatus.waiting.index),
        'sent_at': CustomExpression<int>(
          'CASE WHEN attempts = 0 THEN ${now ~/ 1000} ELSE sent_at END',
        ),
        'stored_at': Constant(now),
      }),
    );
  }

  Future<void> _setStatus(int id, MessageStatus status) =>
      (_db.update(_db.messages)..where((m) => m.id.equals(id))).write(
        MessagesCompanion(status: Value(status)),
      );

  /// The messages with these [ids], as they change (for delivery status).
  Stream<List<Message>> watchMessagesById(List<int> ids) => ids.isEmpty
      ? Stream.value(const [])
      : (_db.select(_db.messages)..where((m) => m.id.isIn(ids))).watch();

  /// Direct messages sent from [radioKey] and stored at or after [since]
  /// (milliseconds), as they change. The mesh health score counts how many
  /// were delivered.
  Stream<List<Message>> watchOutgoingDirectSince(String radioKey, int since) =>
      (_db.select(_db.messages)..where(
            (m) =>
                m.radioKey.equals(radioKey) &
                m.outgoing.equals(true) &
                m.kind.equalsValue(MessageKind.direct) &
                m.storedAt.isBiggerOrEqualValue(since),
          ))
          .watch();

  /// When the newest message from the other side of [thread] was stored,
  /// or null if none ever arrived.
  Future<DateTime?> lastIncomingAt(String radioKey, String thread) async {
    final m = await lastIncoming(radioKey, thread);
    return m == null ? null : DateTime.fromMillisecondsSinceEpoch(m.storedAt);
  }

  /// The newest message from the other side of [thread], or the newest that
  /// [where] says yes to. It looks through the last 500 of them at most.
  Future<Message?> lastIncoming(
    String radioKey,
    String thread, {
    bool Function(Message m)? where,
  }) async {
    const page = 50, pages = 10;
    for (var i = 0; i < pages; i++) {
      final rows =
          await (_db.select(_db.messages)
                ..where(
                  (m) =>
                      m.radioKey.equals(radioKey) &
                      m.thread.equals(thread) &
                      m.outgoing.equals(false),
                )
                ..orderBy([(m) => OrderingTerm.desc(m.id)])
                ..limit(where == null ? 1 : page, offset: i * page))
              .get();
      for (final m in rows) {
        if (where == null || where(m)) return m;
      }
      if (where == null || rows.length < page) return null;
    }
    return null;
  }

  /// Photos kept for each channel of a radio. Anyone on a channel can send
  /// pieces, so the oldest photos there make room for new ones, the person's
  /// own last of all.
  static const photosKept = 200;

  /// Of those, how many may be without the post that goes with them: it can
  /// still come, but nobody sees the photo until then.
  static const photosWithoutPost = 20;

  /// Pieces kept of one photo, counting ones that don't fit with the rest.
  static const piecesKept = 64;

  /// Stores one piece of a mesh photo, filed under [photoId] (see
  /// [photoFileKey]). A repeat is ignored. One that differs from what is
  /// here under its number is kept beside it (see photo_sets.dart).
  Future<void> savePhotoChunk(
    String radioKey,
    int photoId,
    int index,
    int count,
    List<int> data,
  ) => _db.transaction(() async {
    final here =
        await (_db.select(_db.photoChunks)..where(
              (c) => c.radioKey.equals(radioKey) & c.photoId.equals(photoId),
            ))
            .get();
    if (here.length >= piecesKept) return;
    var variant = 0;
    for (final c in here) {
      final old = storedPiece(c.idx, c.count, c.data);
      if (old.index != index || old.count != count) continue;
      if (_sameData(old.data, data)) return;
      variant++;
    }
    if (variant >= maxPieceVariants) return;
    await _db
        .into(_db.photoChunks)
        .insert(
          PhotoChunksCompanion.insert(
            radioKey: radioKey,
            photoId: photoId,
            idx: storedPieceSlot(index, count, variant),
            count: count,
            data: Uint8List.fromList(data),
          ),
          mode: InsertMode.insertOrIgnore,
        );
    if (here.isEmpty) await _makeRoomForPhotos(radioKey, photoId);
  });

  static bool _sameData(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Deletes what is too much in the channel of [newest], the photo that
  /// just began: first photos without a post, then other people's, then the
  /// person's own, always the oldest first.
  Future<void> _makeRoomForPhotos(String radioKey, int newest) async {
    final channel = photoFileChannel(newest);
    final rows = await _db
        .customSelect(
          'SELECT photo_id FROM photo_chunks WHERE radio_key = ?1 '
          'AND ((photo_id >> 32) & 0x3FFFFFFF) = ?2 '
          'GROUP BY photo_id ORDER BY MAX(rowid) DESC',
          variables: [Variable(radioKey), Variable(channel)],
          readsFrom: {_db.photoChunks},
        )
        .get();
    final files = [for (final row in rows) row.read<int>('photo_id')];
    if (files.length <= photosWithoutPost) return;
    final secrets = {
      for (final c in await channels(radioKey))
        if (photoFileChannel(photoFileKey(c.secret, 0, colour: true)) ==
            channel)
          Threads.channel(c.slot): c.secret,
    };
    final posts =
        await (_db.selectOnly(_db.messages)
              ..addColumns([
                _db.messages.thread,
                _db.messages.body,
                _db.messages.outgoing,
              ])
              ..where(
                _db.messages.radioKey.equals(radioKey) &
                    _db.messages.thread.isIn(secrets.keys) &
                    _db.messages.body.like('📷 %'),
              ))
            .get();
    final own = <int>{}, others = <int>{};
    for (final post in posts) {
      final body = post.read(_db.messages.body)!;
      final id = anyPhotoIdIn(body);
      if (id == null) continue;
      (post.read(_db.messages.outgoing)! ? own : others).add(
        photoFileKey(
          secrets[post.read(_db.messages.thread)]!,
          id,
          colour: colourPhotoIdIn(body) != null,
        ),
      );
    }
    final drop = [
      for (final f in files)
        if (!own.contains(f) && !others.contains(f)) f,
    ].skip(photosWithoutPost).toSet();
    final oldestFirst = [
      for (final f in files.reversed)
        if (!drop.contains(f)) f,
    ];
    var tooMany = oldestFirst.length - photosKept;
    if (tooMany > 0) {
      for (final f in [
        ...oldestFirst.where((f) => !own.contains(f) && !others.contains(f)),
        ...oldestFirst.where((f) => !own.contains(f) && others.contains(f)),
        ...oldestFirst.where(own.contains),
      ]) {
        if (tooMany-- == 0) break;
        drop.add(f);
      }
    }
    if (drop.isEmpty) return;
    await (_db.delete(
      _db.photoChunks,
    )..where((c) => c.radioKey.equals(radioKey) & c.photoId.isIn(drop))).go();
  }

  /// The pieces here of the photo filed under [photoId].
  Stream<List<PhotoChunk>> watchPhoto(String radioKey, int photoId) =>
      (_db.select(_db.photoChunks)..where(
            (c) => c.radioKey.equals(radioKey) & c.photoId.equals(photoId),
          ))
          .watch();

  /// The pieces here of the photo filed under [photoId], read once.
  Future<List<PhotoChunk>> photoChunks(String radioKey, int photoId) =>
      (_db.select(_db.photoChunks)..where(
            (c) => c.radioKey.equals(radioKey) & c.photoId.equals(photoId),
          ))
          .get();

  /// Deletes the photos whose captions are in [rows].
  Future<void> _deletePhotosIn(Iterable<Message> rows) async {
    final secrets = <String, Map<String, List<int>>>{};
    for (final m in rows) {
      final colour = colourPhotoIdIn(m.body);
      final id = colour ?? photoIdIn(m.body);
      if (id == null) continue;
      final onRadio = secrets[m.radioKey] ??= {
        for (final c in await channels(m.radioKey))
          Threads.channel(c.slot): c.secret,
      };
      final secret = onRadio[m.thread];
      await (_db.delete(_db.photoChunks)..where(
            (c) =>
                c.radioKey.equals(m.radioKey) &
                c.photoId.isIn([
                  if (secret != null)
                    photoFileKey(secret, id, colour: colour != null),
                  // Grey photos used to be filed under their id alone.
                  if (colour == null) id,
                ]),
          ))
          .go();
    }
  }

  /// Deletes the photos of every channel [radioKey] had but whose key isn't
  /// one of [secrets] now. Photos from before they were filed by channel
  /// stay.
  Future<void> keepPhotosOf(
    String radioKey,
    Iterable<List<int>> secrets,
  ) async {
    final kept = {
      for (final s in secrets)
        photoFileChannel(photoFileKey(s, 0, colour: true)),
    };
    final ids = _db.photoChunks.photoId;
    final rows =
        await (_db.selectOnly(_db.photoChunks, distinct: true)
              ..addColumns([ids])
              ..where(_db.photoChunks.radioKey.equals(radioKey)))
            .get();
    final gone = [
      for (final row in rows)
        if (row.read(ids) case final id?
            when photoFileChannel(id) != 0 &&
                !kept.contains(photoFileChannel(id)))
          id,
    ];
    if (gone.isEmpty) return;
    await (_db.delete(
      _db.photoChunks,
    )..where((c) => c.radioKey.equals(radioKey) & c.photoId.isIn(gone))).go();
  }

  /// The channel post in [slot] sent at [sentAt], if stored.
  Future<Message?> channelPostAt(String radioKey, int slot, int sentAt) =>
      (_db.select(_db.messages)
            ..where(
              (m) =>
                  m.radioKey.equals(radioKey) &
                  m.thread.equals(Threads.channel(slot)) &
                  m.sentAt.equals(sentAt),
            )
            ..limit(1))
          .getSingleOrNull();

  /// The posts of your own in [slot] that carry the time [sentAt].
  Future<List<Message>> ownPostsAt(String radioKey, int slot, int sentAt) =>
      (_db.select(_db.messages)..where(
            (m) =>
                m.radioKey.equals(radioKey) &
                m.thread.equals(Threads.channel(slot)) &
                m.sentAt.equals(sentAt) &
                m.outgoing.equals(true),
          ))
          .get();

  /// Records who signed message [id], and whether it checked out.
  Future<void> setSignature(int id, String signer, {required bool valid}) =>
      (_db.update(_db.messages)..where((m) => m.id.equals(id))).write(
        MessagesCompanion(signer: Value(signer), signatureValid: Value(valid)),
      );

  /// Replaces the text of message [id]. Only for adding what a second copy
  /// of the same message carried.
  Future<void> setBody(int id, String body) => (_db.update(
    _db.messages,
  )..where((m) => m.id.equals(id))).write(MessagesCompanion(body: Value(body)));

  /// Records the region outgoing message [id] was scoped to.
  Future<void> setMessageRegion(int id, String region) =>
      (_db.update(_db.messages)..where((m) => m.id.equals(id))).write(
        MessagesCompanion(region: Value(region)),
      );

  /// The radio accepted the message. Direct messages carry the [ackCode]
  /// their delivery confirmation will match, and how many [attempts] have
  /// been sent so far.
  Future<void> markSent(
    int id, {
    int? ackCode,
    bool? flooded,
    int attempts = 1,
  }) =>
      (_db.update(_db.messages)..where(
            // An ack can land before this write; never undo a delivery.
            (m) =>
                m.id.equals(id) &
                m.status.equalsValue(MessageStatus.delivered).not(),
          ))
          .write(
            MessagesCompanion(
              status: const Value(MessageStatus.sent),
              ackCode: Value(ackCode),
              flooded: Value(flooded),
              attempts: Value(attempts),
            ),
          );

  /// Marks message [id] delivered, if it was still waiting.
  Future<void> markDeliveredById(int id) =>
      (_db.update(_db.messages)..where(
            (m) =>
                m.id.equals(id) &
                m.status.isIn([
                  MessageStatus.pending.index,
                  MessageStatus.sent.index,
                  MessageStatus.failed.index,
                  // Put back to wait when the link went as they confirmed it.
                  MessageStatus.waiting.index,
                  MessageStatus.held.index,
                ]),
          ))
          .write(
            const MessagesCompanion(status: Value(MessageStatus.delivered)),
          );

  /// Puts a failed message back to pending for a resend.
  Future<void> markPending(int id) => _setStatus(id, MessageStatus.pending);

  Future<Message?> message(int id) => (_db.select(
    _db.messages,
  )..where((m) => m.id.equals(id))).getSingleOrNull();

  /// Outgoing messages still pending from an earlier run (the app closed
  /// mid-send) become failed, so they can be resent.
  Future<void> failStalePending(String radioKey) =>
      (_db.update(_db.messages)..where(
            (m) =>
                m.radioKey.equals(radioKey) &
                m.outgoing.equals(true) &
                m.status.equalsValue(MessageStatus.pending),
          ))
          .write(const MessagesCompanion(status: Value(MessageStatus.failed)));

  /// Marks the sent message with [ackCode] as delivered. Returns whether one
  /// matched; acks can arrive more than once.
  Future<bool> markDelivered(String radioKey, int ackCode) async {
    final changed =
        await (_db.update(_db.messages)..where(
              (m) =>
                  m.radioKey.equals(radioKey) &
                  m.ackCode.equals(ackCode) &
                  m.status.equalsValue(MessageStatus.sent),
            ))
            .write(
              const MessagesCompanion(status: Value(MessageStatus.delivered)),
            );
    return changed > 0;
  }

  Future<void> markFailed(int id) => _setStatus(id, MessageStatus.failed);

  /// Whether [radioKey] has sent a chat message, to a person or a channel.
  Stream<bool> watchHasSent(String radioKey) =>
      (_db.select(_db.messages)
            ..where(
              (m) =>
                  m.radioKey.equals(radioKey) &
                  m.outgoing.equals(true) &
                  m.textType.equals(TextType.plain.value) &
                  m.status.isInValues(const [
                    MessageStatus.sent,
                    MessageStatus.delivered,
                  ]),
            )
            ..limit(1))
          .watch()
          .map((rows) => rows.isNotEmpty)
          .distinct();

  /// The newest message in each conversation, newest conversation first.
  Stream<List<Message>> watchConversations(String radioKey) {
    final latest = _db.messages.id.max();
    final newestIds = _db.selectOnly(_db.messages)
      ..addColumns([latest])
      ..where(
        _db.messages.radioKey.equals(radioKey) &
            _db.messages.textType.equals(TextType.cliData.value).not() &
            CustomExpression<bool>(shownSql('')),
      )
      ..groupBy([_db.messages.thread]);
    return (_db.select(_db.messages)
          ..where((m) => m.id.isInQuery(newestIds))
          ..orderBy([(m) => OrderingTerm.desc(m.id)]))
        .watch();
  }

  // Blocking

  /// Setting keys holding blocked senders as JSON lists: channel senders by
  /// the name they post under, direct senders by public key (hex).
  static const blockedNamesSetting = 'blocked_names';
  static const blockedKeysSetting = 'blocked_keys';

  /// SQL that is true unless the message (columns prefixed with [p], such
  /// as `m.`) came from a blocked sender.
  static String notBlockedSql(String p) =>
      'NOT (${p}outgoing = 0 AND ('
      '(${p}kind = ${MessageKind.channel.index} AND ${p}sender_name IN '
      '(SELECT value FROM json_each(COALESCE((SELECT value FROM settings '
      "WHERE key = '$blockedNamesSetting'), '[]')))) OR "
      '(${p}kind = ${MessageKind.direct.index} AND substr(${p}thread, 3) IN '
      '(SELECT value FROM json_each(COALESCE((SELECT value FROM settings '
      "WHERE key = '$blockedKeysSetting'), '[]'))))))";

  /// SQL that is true for a message chats show: not from a blocked sender,
  /// and not hidden by a filter.
  static String shownSql(String p) =>
      "(${notBlockedSql(p)} AND COALESCE(${p}hidden_by, '') = '')";

  // Unread and muting

  /// Unread incoming messages per thread; threads with none are left out.
  Stream<Map<String, int>> watchUnreadCounts(String radioKey) => _db
      .customSelect(
        'SELECT m.thread AS thread, COUNT(*) AS unread FROM messages m '
        'LEFT JOIN thread_states t '
        'ON t.radio_key = m.radio_key AND t.thread = m.thread '
        'WHERE m.radio_key = ? AND m.outgoing = 0 AND m.text_type != 1 '
        'AND m.id > COALESCE(t.last_read_id, 0) '
        'AND ${shownSql('m.')} '
        'GROUP BY m.thread',
        variables: [Variable.withString(radioKey)],
        readsFrom: {_db.messages, _db.threadStates, _db.settings},
      )
      .watch()
      .map(
        (rows) => {
          for (final row in rows)
            row.read<String>('thread'): row.read<int>('unread'),
        },
      );

  /// The messages among [ids] that chats still show as unread, oldest first.
  Future<List<Message>> stillUnread(Iterable<int> ids) => _db
      .customSelect(
        'SELECT m.* FROM messages m '
        'LEFT JOIN thread_states t '
        'ON t.radio_key = m.radio_key AND t.thread = m.thread '
        'WHERE m.id IN (SELECT value FROM json_each(?)) '
        'AND m.id > COALESCE(t.last_read_id, 0) '
        'AND ${shownSql('m.')} '
        'ORDER BY m.id',
        variables: [
          Variable.withString(jsonEncode([...ids])),
        ],
        readsFrom: {_db.messages, _db.threadStates, _db.settings},
      )
      .asyncMap(_db.messages.mapFromRow)
      .get();

  /// Marks everything in [thread] up to now as read.
  Future<void> markRead(String radioKey, String thread) async {
    final newest = _db.messages.id.max();
    final row =
        await (_db.selectOnly(_db.messages)
              ..addColumns([newest])
              ..where(
                _db.messages.radioKey.equals(radioKey) &
                    _db.messages.thread.equals(thread),
              ))
            .getSingle();
    final id = row.read(newest);
    if (id == null) return;
    await _db
        .into(_db.threadStates)
        .insert(
          ThreadStatesCompanion.insert(
            radioKey: radioKey,
            thread: thread,
            lastReadId: Value(id),
          ),
          onConflict: DoUpdate(
            (old) => ThreadStatesCompanion.custom(lastReadId: Constant(id)),
            where: (old) => old.lastReadId.isSmallerThanValue(id),
          ),
        );
  }

  /// The oldest unread message in [thread], or null when all are read.
  Future<int?> firstUnread(String radioKey, String thread) async {
    final row = await _db
        .customSelect(
          'SELECT MIN(m.id) AS first FROM messages m '
          'LEFT JOIN thread_states t '
          'ON t.radio_key = m.radio_key AND t.thread = m.thread '
          'WHERE m.radio_key = ? AND m.thread = ? '
          'AND m.outgoing = 0 AND m.text_type != 1 '
          'AND m.id > COALESCE(t.last_read_id, 0) '
          'AND ${shownSql('m.')}',
          variables: [
            Variable.withString(radioKey),
            Variable.withString(thread),
          ],
          readsFrom: {_db.messages, _db.threadStates, _db.settings},
        )
        .getSingle();
    return row.read<int?>('first');
  }

  /// Which of [ids] are messages in [thread].
  Future<Set<int>> messagesIn(
    String radioKey,
    String thread,
    Iterable<int> ids,
  ) async {
    final id = _db.messages.id;
    final rows =
        await (_db.selectOnly(_db.messages)
              ..addColumns([id])
              ..where(
                _db.messages.radioKey.equals(radioKey) &
                    _db.messages.thread.equals(thread) &
                    id.isIn(ids),
              ))
            .get();
    return {for (final row in rows) row.read(id)!};
  }

  /// Deletes every message in [thread] from this phone. Bookmarks stay.
  Future<void> clearThread(String radioKey, String thread) async {
    final id = _db.messages.id;
    final rows =
        await (_db.selectOnly(_db.messages)
              ..addColumns([id])
              ..where(
                _db.messages.radioKey.equals(radioKey) &
                    _db.messages.thread.equals(thread),
              ))
            .get();
    final ids = [for (final row in rows) row.read(id)!];
    // The database takes only so many values at a time.
    for (var i = 0; i < ids.length; i += 500) {
      await deleteMessages(ids.skip(i).take(500));
    }
  }

  /// Makes [from] and everything after it in [thread] unread. Without one,
  /// the newest message from someone else. Does nothing when there is none.
  Future<void> markUnread(String radioKey, String thread, {int? from}) async {
    final first =
        from ??
        (await (_db.select(_db.messages)
                  ..where(
                    (m) =>
                        m.radioKey.equals(radioKey) &
                        m.thread.equals(thread) &
                        m.outgoing.equals(false) &
                        m.textType.equals(TextType.cliData.value).not() &
                        CustomExpression<bool>(shownSql('')),
                  )
                  ..orderBy([(m) => OrderingTerm.desc(m.id)])
                  ..limit(1))
                .getSingleOrNull())
            ?.id;
    if (first == null) return;
    await _db
        .into(_db.threadStates)
        .insert(
          ThreadStatesCompanion.insert(
            radioKey: radioKey,
            thread: thread,
            lastReadId: Value(first - 1),
          ),
          onConflict: DoUpdate(
            (_) => ThreadStatesCompanion(lastReadId: Value(first - 1)),
          ),
        );
  }

  Future<void> setAlerts(String radioKey, String thread, ChatAlerts alerts) {
    final muted = Value(alerts != ChatAlerts.all);
    final silent = Value(alerts == ChatAlerts.none);
    return _db
        .into(_db.threadStates)
        .insert(
          ThreadStatesCompanion.insert(
            radioKey: radioKey,
            thread: thread,
            muted: muted,
            silent: silent,
          ),
          onConflict: DoUpdate(
            (_) => ThreadStatesCompanion(muted: muted, silent: silent),
          ),
        );
  }

  static ChatAlerts _alerts(ThreadState? s) => s == null || !s.muted
      ? ChatAlerts.all
      : s.silent
      ? ChatAlerts.none
      : ChatAlerts.mentions;

  /// Which messages in [thread] notify.
  Future<ChatAlerts> alertsFor(String radioKey, String thread) async => _alerts(
    await (_db.select(_db.threadStates)
          ..where((t) => t.radioKey.equals(radioKey) & t.thread.equals(thread)))
        .getSingleOrNull(),
  );

  /// Every chat's [ChatAlerts] that isn't [ChatAlerts.all].
  Stream<Map<String, ChatAlerts>> watchAlerts(String radioKey) =>
      (_db.select(_db.threadStates)
            ..where((t) => t.radioKey.equals(radioKey) & t.muted.equals(true)))
          .watch()
          .map((rows) => {for (final r in rows) r.thread: _alerts(r)});

  /// Chat messages containing [query] (case-insensitive), newest first.
  /// Console text is left out. A query in another alphabet also finds words
  /// whose letters were swapped for Latin ones that look the same. That
  /// takes a while in a long history, so it ends early once [stillWanted]
  /// says no.
  Future<List<Message>> searchMessages(
    String radioKey,
    String query, {
    int limit = 100,
    bool Function()? stillWanted,
  }) async {
    final words = query.trim();
    if (words.isEmpty) return const [];
    // SQLite only knows capitals of plain letters, and no look-alikes. So
    // letters can be anything at first, and are compared here after that.
    final folds = _otherLetter.hasMatch(words);
    // Escape LIKE wildcards so "50%" matches literally.
    final pattern = folds
        ? '%${words.replaceAll(_anyLetter, '_')}%'
        : '%${words.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
    Future<List<Message>> page(int most, {int? before}) =>
        (_db.select(_db.messages)
              ..where(
                (m) =>
                    m.radioKey.equals(radioKey) &
                    m.textType.equals(TextType.cliData.value).not() &
                    CustomExpression<bool>(shownSql('')) &
                    (before == null
                        ? const Constant(true)
                        : m.id.isSmallerThanValue(before)) &
                    (m.body.like(pattern, escapeChar: r'\') |
                        m.senderName.like(pattern, escapeChar: r'\')),
              )
              ..orderBy([(m) => OrderingTerm.desc(m.id)])
              ..limit(most))
            .get();
    if (!folds) return page(limit);
    final wanted = foldText(words);
    final found = <Message>[];
    int? before;
    while (stillWanted?.call() ?? true) {
      final some = await page(_searchedAtOnce, before: before);
      for (final m in some) {
        if (foldText(m.body).contains(wanted) ||
            foldText(m.senderName ?? '').contains(wanted)) {
          found.add(m);
          if (found.length == limit) return found;
        }
      }
      if (some.length < _searchedAtOnce) break;
      before = some.last.id;
      // Let the screen draw in between.
      await Future<void>.delayed(Duration.zero);
    }
    return found;
  }

  static final _otherLetter = RegExp(r'[^\x00-\x7F]');
  static final _anyLetter = RegExp(r'[^0-9\s]', unicode: true);

  /// How many messages a search in another alphabet compares in one go.
  static const _searchedAtOnce = 500;

  /// Every chat message since [since], newest first, leaving out blocked
  /// senders and command-line traffic. Capped at [limit].
  Future<List<Message>> fieldLog(
    String radioKey, {
    DateTime? since,
    int limit = 2000,
  }) {
    final from = since?.millisecondsSinceEpoch ?? 0;
    return (_db.select(_db.messages)
          ..where(
            (m) =>
                m.radioKey.equals(radioKey) &
                m.storedAt.isBiggerOrEqualValue(from) &
                m.textType.equals(TextType.cliData.value).not() &
                CustomExpression<bool>(shownSql('')),
          )
          ..orderBy([(m) => OrderingTerm.desc(m.storedAt)])
          ..limit(limit))
        .get();
  }

  /// A conversation as it is now, oldest first.
  Future<List<Message>> threadSnapshot(
    String radioKey,
    String thread, {
    bool console = false,
  }) => _thread(radioKey, thread, console).get();

  /// A conversation, oldest first. With [console], the command text
  /// exchanged with a server instead of chat. With [newest], only that many
  /// of the latest messages, so a long chat doesn't load all its history
  /// on every new message.
  Stream<List<Message>> watchThread(
    String radioKey,
    String thread, {
    bool console = false,
    int? newest,
  }) {
    if (newest == null) return _thread(radioKey, thread, console).watch();
    final latest = _thread(radioKey, thread, console)
      ..orderBy([(m) => OrderingTerm.desc(m.id)])
      ..limit(newest);
    return latest.watch().map((m) => m.reversed.toList());
  }

  SimpleSelectStatement<$MessagesTable, Message> _thread(
    String radioKey,
    String thread,
    bool console,
  ) {
    final cli = _db.messages.textType.equals(TextType.cliData.value);
    return _db.select(_db.messages)
      ..where(
        (m) =>
            m.radioKey.equals(radioKey) &
            m.thread.equals(thread) &
            (console ? cli : cli.not()),
      )
      ..orderBy([(m) => OrderingTerm.asc(m.id)]);
  }

  /// Whether bi-directional communication has been established with [publicKey].
  Stream<ContactReachability> watchReachability(
    String radioKey,
    String publicKey,
  ) {
    final thread = Threads.direct(publicKey);
    return (_db.select(_db.messages)..where(
          (m) =>
              m.radioKey.equals(radioKey) &
              m.thread.equals(thread) &
              _db.messages.textType.equals(TextType.cliData.value).not(),
        ))
        .watch()
        .map((msgs) {
          if (msgs.any((m) => !m.outgoing)) {
            return ContactReachability.twoWay;
          }
          if (msgs.any(
            (m) => m.outgoing && m.status == MessageStatus.delivered,
          )) {
            return ContactReachability.theyHeardYou;
          }
          return ContactReachability.noAnswerYet;
        });
  }

  // Telemetry

  /// How many readings are kept per node. Older ones are dropped.
  static const telemetryKept = 1000;

  /// Stores a telemetry reply from [nodeKey] (hex) and drops the oldest
  /// beyond [telemetryKept].
  Future<void> saveTelemetry(String radioKey, String nodeKey, List<int> data) =>
      _db.transaction(() async {
        await _db
            .into(_db.telemetrySamples)
            .insert(
              TelemetrySamplesCompanion.insert(
                radioKey: radioKey,
                nodeKey: nodeKey,
                at: _clock().millisecondsSinceEpoch,
                data: Uint8List.fromList(data),
              ),
            );
        await _db.customStatement(
          'DELETE FROM telemetry_samples WHERE radio_key = ? AND node_key = ? '
          'AND id NOT IN (SELECT id FROM telemetry_samples '
          'WHERE radio_key = ? AND node_key = ? ORDER BY id DESC LIMIT ?)',
          [radioKey, nodeKey, radioKey, nodeKey, telemetryKept],
        );
      });

  /// The newest telemetry reply saved for any node, as replies arrive.
  Stream<TelemetrySample?> watchNewestTelemetry() =>
      (_db.select(_db.telemetrySamples)
            ..orderBy([(t) => OrderingTerm.desc(t.id)])
            ..limit(1))
          .watchSingleOrNull();

  /// A node's telemetry history, oldest first.
  Stream<List<TelemetrySample>> watchTelemetry(
    String radioKey,
    String nodeKey,
  ) =>
      (_db.select(_db.telemetrySamples)
            ..where(
              (t) => t.radioKey.equals(radioKey) & t.nodeKey.equals(nodeKey),
            )
            ..orderBy([(t) => OrderingTerm.asc(t.id)]))
          .watch();

  /// When the newest reading from [nodeKey] arrived, or null if none.
  Future<DateTime?> lastTelemetryAt(String radioKey, String nodeKey) async {
    final row =
        await (_db.select(_db.telemetrySamples)
              ..where(
                (t) => t.radioKey.equals(radioKey) & t.nodeKey.equals(nodeKey),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.id)])
              ..limit(1))
            .getSingleOrNull();
    return row == null ? null : DateTime.fromMillisecondsSinceEpoch(row.at);
  }

  /// Forgets a node's telemetry history.
  Future<void> clearTelemetry(String radioKey, String nodeKey) =>
      (_db.delete(_db.telemetrySamples)..where(
            (t) => t.radioKey.equals(radioKey) & t.nodeKey.equals(nodeKey),
          ))
          .go();

  /// The newest telemetry reply from each node, by node key.
  Stream<Map<String, TelemetrySample>> watchLatestTelemetry(String radioKey) =>
      (_db.select(_db.telemetrySamples)..where(
            (t) => t.id.isInQuery(
              _db.selectOnly(_db.telemetrySamples)
                ..addColumns([_db.telemetrySamples.id.max()])
                ..where(_db.telemetrySamples.radioKey.equals(radioKey))
                ..groupBy([_db.telemetrySamples.nodeKey]),
            ),
          ))
          .watch()
          .map((rows) => {for (final r in rows) r.nodeKey: r});

  /// Deletes channel messages stored more than [age] ago, on every radio,
  /// and returns how many went. Direct messages are never touched.
  Future<int> deleteOldChannelMessages(Duration age) =>
      _db.transaction(() async {
        Expression<bool> old($MessagesTable m) =>
            m.thread.like('c:%') &
            m.storedAt.isSmallerThanValue(
              _clock().subtract(age).millisecondsSinceEpoch,
            );
        await _deletePhotosIn(
          await (_db.select(
            _db.messages,
          )..where((m) => old(m) & m.body.like('📷 %'))).get(),
        );
        return (_db.delete(_db.messages)..where(old)).go();
      });

  // Track log

  /// Starts a new track and returns its id.
  Future<int> startTrack(String name) => _db
      .into(_db.tracks)
      .insert(
        TracksCompanion.insert(
          name: name,
          startedAt: _clock().millisecondsSinceEpoch,
        ),
      );

  /// Adds one fix to track [id].
  Future<void> addTrackPoint(
    int id, {
    required double latitude,
    required double longitude,
    double? altitude,
  }) => _db
      .into(_db.trackPoints)
      .insert(
        TrackPointsCompanion.insert(
          track: id,
          at: _clock().millisecondsSinceEpoch,
          latitude: latitude,
          longitude: longitude,
          altitude: Value(altitude),
        ),
      );

  /// Ends every track still open, including one left by a closed app.
  Future<void> endOpenTracks() =>
      (_db.update(_db.tracks)..where((t) => t.endedAt.isNull())).write(
        TracksCompanion(endedAt: Value(_clock().millisecondsSinceEpoch)),
      );

  /// All tracks, newest first.
  Stream<List<Track>> watchTracks() => (_db.select(
    _db.tracks,
  )..orderBy([(t) => OrderingTerm.desc(t.id)])).watch();

  /// A track's fixes, oldest first.
  Stream<List<TrackPoint>> watchTrackPoints(int id) =>
      (_db.select(_db.trackPoints)
            ..where((t) => t.track.equals(id))
            ..orderBy([(t) => OrderingTerm.asc(t.id)]))
          .watch();

  /// Deletes a track and its fixes.
  Future<void> deleteTrack(int id) => _db.transaction(() async {
    await (_db.delete(_db.trackPoints)..where((t) => t.track.equals(id))).go();
    await (_db.delete(_db.tracks)..where((t) => t.id.equals(id))).go();
  });

  // Radio stats

  /// How many receiver samples are kept per radio: about two weeks at one
  /// every 10 minutes.
  static const radioStatsKept = 2000;

  /// Stores one reading of the radio's receiver figures.
  Future<void> saveRadioStats(String radioKey, RadioStats stats) =>
      _db.transaction(() async {
        await _db
            .into(_db.radioStatsSamples)
            .insert(
              RadioStatsSamplesCompanion.insert(
                radioKey: radioKey,
                at: _clock().millisecondsSinceEpoch,
                noiseFloor: stats.noiseFloor,
                lastRssi: stats.lastRssi,
                lastSnr: stats.lastSnr,
                txAirSeconds: stats.txAirSeconds,
                rxAirSeconds: stats.rxAirSeconds,
              ),
            );
        await _db.customStatement(
          'DELETE FROM radio_stats_samples WHERE radio_key = ? '
          'AND id NOT IN (SELECT id FROM radio_stats_samples '
          'WHERE radio_key = ? ORDER BY id DESC LIMIT ?)',
          [radioKey, radioKey, radioStatsKept],
        );
      });

  /// A radio's receiver history, oldest first.
  Stream<List<RadioStatsSample>> watchRadioStats(String radioKey) =>
      (_db.select(_db.radioStatsSamples)
            ..where((t) => t.radioKey.equals(radioKey))
            ..orderBy([(t) => OrderingTerm.asc(t.id)]))
          .watch();

  /// When the newest receiver sample was taken, or null if none.
  Future<DateTime?> lastRadioStatsAt(String radioKey) async {
    final row =
        await (_db.select(_db.radioStatsSamples)
              ..where((t) => t.radioKey.equals(radioKey))
              ..orderBy([(t) => OrderingTerm.desc(t.id)])
              ..limit(1))
            .getSingleOrNull();
    return row == null ? null : DateTime.fromMillisecondsSinceEpoch(row.at);
  }

  /// Forgets a radio's receiver history.
  Future<void> clearRadioStats(String radioKey) => (_db.delete(
    _db.radioStatsSamples,
  )..where((t) => t.radioKey.equals(radioKey))).go();
}
