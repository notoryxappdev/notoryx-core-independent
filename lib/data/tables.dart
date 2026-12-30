import 'package:drift/drift.dart';

/// Radios this phone has connected to. Everything else is stored per radio,
/// because each radio has its own contacts, channels and message queue.
class Radios extends Table {
  /// The radio's public key, hex.
  TextColumn get publicKey => text()();
  TextColumn get name => text()();
  IntColumn get lastConnectedAt => integer()();

  /// Newest contact `lastModified` seen, so the next sync only fetches
  /// changes. Zero means fetch everything.
  IntColumn get contactsSince => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {publicKey};
}

/// A copy of each radio's contact table.
class Contacts extends Table {
  TextColumn get radioKey => text().references(Radios, #publicKey)();
  TextColumn get publicKey => text()();
  TextColumn get name => text()();

  /// `NodeType.value`: chat, repeater, room or sensor.
  IntColumn get type => integer()();
  IntColumn get flags => integer()();

  /// Encoded route length, 0xFF for none.
  IntColumn get outPathLength => integer()();
  BlobColumn get outPath => blob()();
  IntColumn get lastAdvert => integer()();
  RealColumn get latitude => real().nullable()();
  RealColumn get longitude => real().nullable()();
  IntColumn get lastModified => integer()();

  @override
  Set<Column> get primaryKey => {radioKey, publicKey};
}

/// A copy of each radio's channel slots. Empty slots aren't stored.
class Channels extends Table {
  TextColumn get radioKey => text().references(Radios, #publicKey)();
  IntColumn get slot => integer()();
  TextColumn get name => text()();
  BlobColumn get secret => blob()();

  @override
  Set<Column> get primaryKey => {radioKey, slot};
}

/// Where a message belongs.
enum MessageKind { direct, channel }

/// Where an outgoing message has got to. Incoming ones are [received].
/// Stored by position, so new ones only ever go at the end.
enum MessageStatus {
  pending,
  sent,
  delivered,
  failed,
  received,

  /// Written with no radio connected. Goes out when that radio is back.
  waiting,

  /// Was [waiting], but not sent by itself: it had waited too long, or its
  /// chat is no longer on the radio. The person decides.
  held,
}

/// Inferred reachability for a direct-message contact based on local history.
enum ContactReachability {
  /// They've sent us at least one direct message: bi-directional link confirmed.
  twoWay,

  /// At least one message we sent was delivered, but none received from them.
  theyHeardYou,

  /// No confirmed delivery yet in either direction.
  noAnswerYet,
}

/// Direct and channel messages, both directions.
@TableIndex(name: 'messages_by_thread', columns: {#radioKey, #thread, #id})
@TableIndex(name: 'messages_by_ack', columns: {#radioKey, #ackCode})
class Messages extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get radioKey => text().references(Radios, #publicKey)();
  IntColumn get kind => intEnum<MessageKind>()();

  /// The conversation, built by `Threads`: `d:` plus the contact key (or key
  /// prefix) in hex, or `c:` plus the channel slot.
  TextColumn get thread => text()();

  BoolColumn get outgoing => boolean()();
  TextColumn get body => text()();

  /// Channel messages: the name the sender put before the text.
  TextColumn get senderName => text().nullable()();

  /// Sender's clock, Unix seconds.
  IntColumn get sentAt => integer()();

  /// This phone's clock when stored, Unix milliseconds.
  IntColumn get storedAt => integer()();

  IntColumn get status => intEnum<MessageStatus>()();

  /// Outgoing direct messages: how many times it has been sent so far.
  IntColumn get attempts => integer().withDefault(const Constant(0))();

  /// Outgoing direct messages: the code the delivery ack will carry.
  IntColumn get ackCode => integer().nullable()();
  BoolColumn get flooded => boolean().nullable()();
  IntColumn get pathLength => integer().nullable()();
  RealColumn get snr => real().nullable()();

  /// `TextType.value`: plain chat, or command text exchanged with a
  /// repeater or room server's console.
  IntColumn get textType => integer().withDefault(const Constant(0))();

  /// Room posts: the first 4 bytes of the writer's key, in hex.
  TextColumn get authorPrefix => text().nullable()();

  /// Channel posts: the region it was scoped to, when known.
  TextColumn get region => text().nullable()();

  /// Channel posts with a signature: the signer's public key, in hex.
  TextColumn get signer => text().nullable()();

  /// Whether that signature checked out.
  BoolColumn get signatureValid => boolean().nullable()();

  /// Incoming only: identifies a message so a repeat delivery is dropped.
  TextColumn get dedupeKey => text().nullable().unique()();

  /// Incoming channel posts: why the filters hid it. Null when they didn't,
  /// empty when the person said to show it all the same.
  TextColumn get hiddenBy => text().nullable()();
}

/// Messages the person deleted. Only a fingerprint is kept, so the radio
/// handing one over again doesn't bring it back.
class RemovedMessages extends Table {
  TextColumn get fingerprint => text()();

  /// Unix milliseconds.
  IntColumn get at => integer()();

  @override
  Set<Column> get primaryKey => {fingerprint};
}

/// Messages the person saved. Each is a copy, so it outlives its chat.
class Bookmarks extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get radioKey => text()();
  TextColumn get thread => text()();

  /// The chat's name when it was saved.
  TextColumn get title => text()();

  /// Who wrote it, or null for your own.
  TextColumn get author => text().nullable()();
  TextColumn get body => text()();

  /// Sender's clock, Unix seconds.
  IntColumn get sentAt => integer()();

  /// Unix milliseconds.
  IntColumn get savedAt => integer()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {radioKey, thread, sentAt, body},
  ];
}

/// Small app settings, one value per key, such as the last radio used.
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// Per-conversation state the person controls: what they have read, and
/// whether new messages there notify.
class ThreadStates extends Table {
  TextColumn get radioKey => text().references(Radios, #publicKey)();
  TextColumn get thread => text()();

  /// Newest message id seen; incoming messages above it are unread.
  IntColumn get lastReadId => integer().withDefault(const Constant(0))();

  /// Only messages that mention you notify.
  BoolColumn get muted => boolean().withDefault(const Constant(false))();

  /// With [muted]: not even those do.
  BoolColumn get silent => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {radioKey, thread};
}

/// Nodes the radio heard advertising but did not add as contacts (manual
/// add is on, the node was too many hops away, or the contact table is
/// full). They can be added from the Contacts tab.
class Discovered extends Table {
  TextColumn get radioKey => text().references(Radios, #publicKey)();
  TextColumn get publicKey => text()();
  TextColumn get name => text()();
  IntColumn get type => integer()();
  RealColumn get latitude => real().nullable()();
  RealColumn get longitude => real().nullable()();

  /// When the node last advertised, by its own clock.
  IntColumn get lastAdvert => integer()();

  /// When this phone heard it, Unix milliseconds.
  IntColumn get heardAt => integer()();

  @override
  Set<Column> get primaryKey => {radioKey, publicKey};
}

/// Sensor readings received from nodes, and from the connected radio
/// itself (whose node key is the radio's own key). [data] is the raw
/// Cayenne LPP block, decoded when shown, so readings a later version
/// understands better aren't lost.
@TableIndex(name: 'telemetry_by_node', columns: {#radioKey, #nodeKey, #at})
class TelemetrySamples extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get radioKey => text().references(Radios, #publicKey)();

  /// The node's public key, hex.
  TextColumn get nodeKey => text()();

  /// When it arrived, Unix milliseconds.
  IntColumn get at => integer()();
  BlobColumn get data => blob()();
}

/// The connected radio's receiver figures over time, sampled while
/// connected. A rising noise floor means something nearby is drowning out
/// weak signals.
@TableIndex(name: 'radio_stats_by_radio', columns: {#radioKey, #at})
class RadioStatsSamples extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get radioKey => text().references(Radios, #publicKey)();

  /// When it was read, Unix milliseconds.
  IntColumn get at => integer()();

  /// dBm.
  IntColumn get noiseFloor => integer()();
  IntColumn get lastRssi => integer()();
  RealColumn get lastSnr => real()();
  IntColumn get txAirSeconds => integer()();
  IntColumn get rxAirSeconds => integer()();
}

/// A walk recorded from the phone's GPS. [endedAt] is null while recording.
class Tracks extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();

  /// Unix milliseconds.
  IntColumn get startedAt => integer()();
  IntColumn get endedAt => integer().nullable()();
}

/// One GPS fix on a [Tracks] row.
@TableIndex(name: 'track_points_by_track', columns: {#track, #id})
class TrackPoints extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get track => integer().references(Tracks, #id)();

  /// Unix milliseconds.
  IntColumn get at => integer()();
  RealColumn get latitude => real()();
  RealColumn get longitude => real()();

  /// Metres above sea level, when the phone knows.
  RealColumn get altitude => real().nullable()();
}

/// A wardrive: pings sent while moving.
@DataClassName('WardriveRow')
class Wardrives extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();

  /// Unix milliseconds.
  IntColumn get startedAt => integer()();
  IntColumn get endedAt => integer().nullable()();
}

/// One ping on a [Wardrives] row, where the phone was.
@TableIndex(name: 'wardrive_pings_by_drive', columns: {#drive, #id})
class WardrivePings extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get drive => integer().references(Wardrives, #id)();

  /// Unix milliseconds.
  IntColumn get at => integer()();
  RealColumn get latitude => real()();
  RealColumn get longitude => real()();
}

/// A repeater that answered a [WardrivePings] row.
@TableIndex(name: 'wardrive_hits_by_ping', columns: {#ping})
class WardriveHits extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get ping => integer().references(WardrivePings, #id)();
  TextColumn get repeaterKey => text()();

  /// dB: how well the repeater heard us, and we heard it.
  RealColumn get heardUs => real()();
  RealColumn get weHeard => real()();
  IntColumn get rssi => integer()();
}

/// A distinct repeater path heard on flooded packets.
@DataClassName('HeardPathRow')
class HeardPaths extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get radioKey => text()();

  /// Hop hashes in hex, oldest first, joined by '>'.
  TextColumn get hops => text()();
  IntColumn get hashBytes => integer()();
  IntColumn get count => integer()();

  /// The last hop's SNR the last time it was heard, in dB.
  RealColumn get lastSnr => real().nullable()();

  /// Unix milliseconds.
  IntColumn get lastAt => integer()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {radioKey, hops},
  ];
}

/// One received piece of a mesh photo.
class PhotoChunks extends Table {
  TextColumn get radioKey => text()();
  IntColumn get photoId => integer()();
  IntColumn get idx => integer()();
  IntColumn get count => integer()();
  BlobColumn get data => blob()();

  @override
  Set<Column> get primaryKey => {radioKey, photoId, idx};
}

/// The node journal: every node this radio has heard, kept even after it
/// leaves the contact list. Tags and a note are the user's own.
@DataClassName('JournalNode')
class JournalNodes extends Table {
  TextColumn get radioKey => text()();

  /// The node's public key, hex.
  TextColumn get nodeKey => text()();
  TextColumn get name => text()();

  /// `NodeType.value`.
  IntColumn get type => integer()();

  /// Unix milliseconds.
  IntColumn get firstHeard => integer()();
  IntColumn get lastHeard => integer()();
  IntColumn get heardCount => integer()();

  /// The user's tags, joined by newlines.
  TextColumn get tags => text().withDefault(const Constant(''))();
  TextColumn get note => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {radioKey, nodeKey};
}

/// One time a journal node was heard: when, how well, how many hops away
/// and where it said it was. The newest few hundred per node are kept.
@TableIndex(name: 'journal_sightings_by_node', columns: {#radioKey, #nodeKey})
@DataClassName('JournalSighting')
class JournalSightings extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get radioKey => text()();
  TextColumn get nodeKey => text()();

  /// Unix milliseconds.
  IntColumn get at => integer()();
  RealColumn get snr => real().nullable()();

  /// Repeaters between it and this radio; 0 for heard directly.
  IntColumn get hops => integer().nullable()();
  RealColumn get latitude => real().nullable()();
  RealColumn get longitude => real().nullable()();
}
