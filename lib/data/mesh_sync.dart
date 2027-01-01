import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../app/calls_for_help.dart';
import '../app/channel_conflicts.dart';
import '../app/node_region.dart';
import '../app/secret_commands.dart';
import '../app/node_routes.dart';
import '../app/open_check_ins.dart';
import '../app/region_tag.dart';
import '../radio/protocol/airtime.dart';
import '../radio/protocol/colour_photo.dart';
import '../radio/protocol/mesh_photo.dart';
import '../radio/protocol/photo_sets.dart';
import '../radio/protocol/open_check_in.dart';
import '../radio/protocol/region_scope.dart';
import '../radio/protocol/signed_post.dart';
import '../radio/radio.dart';
import 'answer_times.dart';
import 'database.dart';
import 'mesh_store.dart';
import 'node_queries.dart';
import 'scan_leftovers.dart';

/// How hard to try before a direct message counts as failed.
final class RetryPolicy {
  const RetryPolicy({
    this.directAttempts = 4,
    this.floodAttempts = 4,
    this.minWait = const Duration(seconds: 5),
    this.extraWait = const Duration(seconds: 2),
  });

  /// Sends along the contact's known route before giving up on it.
  final int directAttempts;

  /// Sends by flood after the route is dropped (or when there is none).
  final int floodAttempts;

  /// Shortest wait for an ack, whatever the radio estimates.
  final Duration minWait;

  /// Added to the radio's own estimate, for slow repeaters.
  final Duration extraWait;

  /// The pause before the next try, after [tries] that nobody confirmed. It
  /// grows, so a busy mesh gets air and a late answer can still come in. A
  /// call for help never pauses.
  static Duration pauseAfter(int tries) =>
      Duration(seconds: 1 << (tries - 1).clamp(0, 3));

  /// This, but never fewer tries than the usual ones: for a call for help
  /// and all that belongs to it.
  RetryPolicy get forSafety {
    const usual = RetryPolicy();
    return RetryPolicy(
      directAttempts: math.max(directAttempts, usual.directAttempts),
      floodAttempts: math.max(floodAttempts, usual.floodAttempts),
      minWait: minWait,
      extraWait: extraWait,
    );
  }

  /// As many tries as this, with no more than [count] of them along the
  /// route.
  RetryPolicy withDirect(int count) {
    final direct = math.min(count, directAttempts);
    return RetryPolicy(
      directAttempts: direct,
      floodAttempts: floodAttempts + directAttempts - direct,
      minWait: minWait,
      extraWait: extraWait,
    );
  }

  /// This for a message with no room to number more than
  /// [longMessageTries] tries. Any after those would be copies of the first
  /// ones, which repeaters drop as heard before. So the tries are shared:
  /// some stay for the flood, whose numbers are then new to everyone.
  RetryPolicy get forLong {
    final floods = math.min(
      floodAttempts,
      math.max(longMessageTries ~/ 2, longMessageTries - directAttempts),
    );
    return RetryPolicy(
      directAttempts: math.min(directAttempts, longMessageTries - floods),
      floodAttempts: floods,
      minWait: minWait,
      extraWait: extraWait,
    );
  }
}

/// How many tries of a full length message can be told apart.
const longMessageTries = 4;

/// What a server lets you do after logging in (the firmware's ACL roles).
enum ServerRole {
  guest,
  readOnly,
  readWrite,
  admin;

  static ServerRole from(LoginSucceeded reply) {
    final acl = reply.aclPermissions;
    if (acl != null) return ServerRole.values[acl & 3];
    // Older servers only say whether you're an admin.
    return reply.isAdmin ? admin : readWrite;
  }

  String get label => switch (this) {
    guest => 'Guest',
    readOnly => 'Read only',
    readWrite => 'Member',
    admin => 'Admin',
  };
}

sealed class LoginResult {
  const LoginResult();
}

final class LoggedIn extends LoginResult {
  const LoggedIn(this.role, {this.serverTime});

  final ServerRole role;

  /// The server's clock when it answered, in seconds since 1970. Null from
  /// old firmware, which doesn't say.
  final int? serverTime;
}

/// The server answered that the login failed.
final class LoginRefused extends LoginResult {
  const LoginRefused();
}

/// No answer: usually a wrong password (servers stay silent then), or the
/// server is out of range.
final class LoginNoReply extends LoginResult {
  const LoginNoReply();
}

/// Every channel slot on the radio is in use.
final class ChannelsFull implements Exception {
  const ChannelsFull(this.slots);

  /// How many slots the radio has.
  final int slots;

  @override
  String toString() => 'All $slots channel slots on the radio are in use.';
}

/// Most text the firmware puts in one message, in UTF-8 bytes.
const maxTextBytes = 160;

/// Most text one direct message can hand to the radio, in UTF-8 bytes. The
/// command has 13 bytes in front of the text, and firmware before v1.16
/// quietly cuts every command at 172 bytes (`MAX_FRAME_SIZE` in its
/// src/helpers/BaseSerialInterface.h).
const maxDirectTextBytes = 159;

/// What the app knows once a radio is connected and synced.
typedef ConnectedRadio = ({String key, SelfInfo self, DeviceInfo device});

/// Why a photo doesn't go out, or not any further.
enum PhotoStop {
  /// This phone is calling for help, and the air belongs to that.
  calling,

  /// The chat was limited to an area, which photos can't keep to.
  limited,
}

/// Asked before each packet of a photo: a reason to stop, or null to go on.
typedef PhotoHold = PhotoStop? Function();

/// A photo was held up by its [PhotoHold].
final class PhotoStopped implements Exception {
  const PhotoStopped(this.why);

  final PhotoStop why;

  @override
  String toString() => 'PhotoStopped: ${why.name}';
}

/// How much of a photo is out: [done] packets, its caption first, of that
/// and [pieces] more. Each piece says there are [count] of them.
typedef _PhotoLeft = ({int done, int pieces, int count});

/// What a radio had kept when it connected, in the order it heard it.
/// [before] is when this phone was last connected to it, or null the first
/// time.
typedef Collected = ({List<Message> messages, DateTime? before});

/// A console command the radio sent to the node with the public key [server]
/// (hex), at [sentAt] in seconds since 1970.
typedef CommandSent = ({String server, String text, int sentAt});

/// Keeps the [MeshStore] in step with one connected radio. On [start] it
/// downloads contacts, channels and queued messages; afterwards it saves
/// incoming messages, applies contact pushes and records delivery acks.
/// Sending goes through here too, so every message is stored with its status.
class MeshSync {
  /// Regions of posts heard on air, by `slot:timestamp`.
  final _heardRegions = <String, String>{};

  MeshSync(
    this._session,
    this._store, {
    this.appName = 'NOTORYX Core',
    this.contactRefreshDelay = const Duration(seconds: 2),
    this.retry = const RetryPolicy(),
    this.readRetry,
    this.serverReplyFloor = const Duration(seconds: 10),
    this.serverReplyGrace = const Duration(seconds: 5),
    this.selfTelemetryWait = const Duration(seconds: 5),
    this.judge,
    this.isOwnPing,
    this.otherRoute,
  });

  final RadioSession _session;
  final MeshStore _store;
  final String appName;

  /// Adverts arrive in bursts; contact refreshes wait this long to batch them.
  final Duration contactRefreshDelay;

  final RetryPolicy retry;

  /// Reads how hard to try from the person's settings, once for each message
  /// that starts, so a change counts from the next one. Without it, [retry].
  final Future<RetryPolicy> Function()? readRetry;

  /// Shortest wait for a repeater or room server to answer.
  final Duration serverReplyFloor;

  /// Added to the radio's estimate for the server to do its part.
  final Duration serverReplyGrace;

  /// How long the connected radio gets to report its own readings.
  final Duration selfTelemetryWait;

  /// Decides whether a message that just arrived is hidden.
  final MessageJudge? judge;

  /// Whether a post is a ping that another of this person's radios sent.
  /// Those aren't kept in any chat.
  final Future<bool> Function(String radioKey, ChannelMessage post)? isOwnPing;

  /// Another route to a contact that is known to work, for when the one in
  /// use fails. Null when there is none worth a try.
  final Future<({Uint8List path, int hashBytes})?> Function(Contact contact)?
  otherRoute;

  /// Questions to other nodes: neighbours, access lists, regions, paths.
  late final nodes = NodeQueries(
    _session,
    _store,
    radioKey: _requireKey,
    firmwareLevel: () => _radio?.device.firmwareVersionCode ?? 0,
    wait: _replyWait,
    send: _toNode,
  );

  /// Check-ins from other apps, shown in the channel they came on.
  late final openCheckIns = OpenCheckIns(_store);

  /// Direct messages still being tried, by message id.
  final _outbox = <int, _DirectSend>{};

  /// The most direct messages on their way at once. The radio remembers only
  /// 8 confirmations it expects, and a ninth message pushes one out.
  static const mostOnTheWay = 6;

  /// Direct messages whose turn hasn't come, by message id. Each contact gets
  /// one at a time, in the order they were written. Nothing that belongs to
  /// anyone's safety is ever in here.
  final _queue = <int, _DirectSend>{};

  /// Runs while a message from the time without a radio has just gone out:
  /// the next of those waits until it ends.
  Timer? _storedRest;

  /// Every ack code handed out, to the message it belongs to. Each attempt
  /// has its own code and an ack for an earlier one can still arrive.
  final _ackOwner = <int, int>{};

  final _retryingChanges = StreamController<Set<int>>.broadcast();
  final _queuedChanges = StreamController<Set<int>>.broadcast();
  final _unreadSlotChanges = StreamController<Set<int>>.broadcast();
  final _contactsFullChanges = StreamController<bool>.broadcast();
  final _posted = StreamController<({int id, bool inArea})>.broadcast();
  final _incoming = StreamController<Message>.broadcast();
  final _commandsSent = StreamController<CommandSent>.broadcast();

  final _subscriptions = <StreamSubscription<Object?>>[];
  final _early = <Object>[];
  ConnectedRadio? _radio;
  Timer? _contactRefresh;
  bool _stopped = false;
  Future<void> _work = Future.value();

  final _errors = StreamController<Object>.broadcast();

  ConnectedRadio? get radio => _radio;

  /// Background sync work that failed, such as a contact refresh that timed
  /// out. Sending reports its own errors to the caller instead.
  Stream<Object> get errors => _errors.stream;

  /// The radio session, for one-off exchanges like discover pings.
  RadioSession get session => _session;

  /// Messages from other people, as each one is stored for the first time
  /// once [start] is done. What came before that is in [collected].
  Stream<Message> get incoming => _incoming.stream;

  /// Console commands, as each one leaves the radio. The text may hold a
  /// password, so it is for looking at and not for keeping.
  Stream<CommandSent> get commandsSent => _commandsSent.stream;

  /// What the radio had kept while no phone was there. It can be hours old
  /// and all comes at once, so it is never news one by one.
  Collected get collected =>
      (messages: List.unmodifiable(_collected), before: _before);
  final _collected = <Message>[];
  DateTime? _before;
  bool _started = false;

  void _stored(Message message) {
    if (!_started) {
      _collected.add(message);
    } else if (!_incoming.isClosed) {
      _incoming.add(message);
    }
  }

  /// Every packet the radio hears over the air, for the packet log.
  Stream<RxLog> get heard =>
      _session.pushes.where((p) => p is RxLog).cast<RxLog>();

  /// Ids of direct messages that are still being tried.
  Set<int> get retrying => Set.unmodifiable(_outbox.keys);

  /// How many tries message [id] will have had at most, when it is still
  /// being tried: those from before, and all of this round. Null otherwise.
  int? mostTries(int id) => _outbox[id]?.mostTries;

  /// Emits [retrying] whenever it changes.
  Stream<Set<int>> get retryingChanges => _retryingChanges.stream;

  /// Ids of direct messages that wait until those before them are through.
  Set<int> get queued => Set.unmodifiable(_queue.keys);

  /// Emits [queued] whenever it changes.
  Stream<Set<int>> get queuedChanges => _queuedChanges.stream;

  /// Channel slots the radio didn't answer about. What this device had saved
  /// for them still counts, and they are asked for again now and then.
  Set<int> get unreadSlots => Set.unmodifiable(_unreadSlots);
  Set<int> _unreadSlots = const {};

  /// Emits [unreadSlots] whenever it changes.
  Stream<Set<int>> get unreadSlotChanges => _unreadSlotChanges.stream;

  void _setUnreadSlots(Set<int> slots) {
    if (slots.isEmpty && _unreadSlots.isEmpty) return;
    _unreadSlots = slots;
    if (!_unreadSlotChanges.isClosed) _unreadSlotChanges.add(unreadSlots);
    _slotCheck?.cancel();
    _slotCheck = slots.isEmpty || _stopped
        ? null
        : Timer(slotCheckEvery, () => unawaited(_askUnreadSlots()));
  }

  Timer? _slotCheck;

  /// The pause before the slots in [unreadSlots] are asked for again.
  static const slotCheckEvery = Duration(seconds: 30);

  /// Whether the radio has said its contact list is full, so it can't add
  /// new nodes until one is removed.
  bool get contactsFull => _contactsFull;
  bool _contactsFull = false;

  /// [contactsFull] each time it changes.
  Stream<bool> get contactsFullChanges => _contactsFullChanges.stream;

  void _setContactsFull(bool full) {
    if (_contactsFull == full) return;
    _contactsFull = full;
    if (!_contactsFullChanges.isClosed) _contactsFullChanges.add(full);
  }

  /// Opens the session and brings the store up to date.
  ///
  /// [accept] hears which radio this is before anything is stored for it. By
  /// throwing it turns the radio down, with nothing changed here.
  Future<ConnectedRadio> start({
    DateTime? now,
    Future<void> Function(String radioKey)? accept,
  }) async {
    // Listen before anything is sent: the radio may push as soon as the
    // session opens. Events before the radio key is known are held.
    _subscriptions
      ..add(_session.messages.listen((m) => _handle(m)))
      ..add(_session.pushes.listen((p) => _handle(p)))
      ..add(_session.awayChanges.listen(_awayChanged));

    final started = await _session.start(appName: appName, now: now);
    final key = started.self.publicKey.hex;
    if (accept != null) await accept(key);
    if (await _store.radio(key) case final known?) {
      _before = DateTime.fromMillisecondsSinceEpoch(known.lastConnectedAt);
    }
    await _store.rememberRadio(started.self);
    await _store.failStalePending(key);
    // Before anything can go out.
    await _clearLeftRegion(key);
    _radio = (key: key, self: started.self, device: started.device);
    // Before anyone can send: a scan may have left the radio elsewhere.
    if (await radioMayBeAway(_store, key)) _session.away = AwayReason.notBack;

    await _loadAnswerTimes(key);

    final contactsRead = await _session.orWithout(_syncContacts);
    final slots = started.device.maxChannels ?? 8;
    final (fetched, unread) = await _readChannels(key, slots);
    await _noteChannelMismatches(key, fetched, slots);
    await _holdMovedPosts(key, fetched);
    await _dropLostPhotos(key, [for (final c in fetched) c.secret]);
    await _saveChannels(key, fetched);
    _setUnreadSlots(unread);

    for (final event in List.of(_early)) {
      _handle(event);
    }
    _early.clear();
    final collected = await _session.orWithout(_session.syncMessages);
    await _work;
    _started = true;
    // Nothing is lost: both are still on the radio.
    if (!contactsRead) _scheduleContactRefresh();
    if (!collected) _session.collectMessages();

    // Seed the telemetry cache on firmware that supports it.
    if (started.device.firmwareVersionCode >= 14) {
      unawaited(requestTelemetry());
    }

    return _radio!;
  }

  /// Changes the radio's LoRa settings, then reads them back so [radio]
  /// shows what the radio really uses. Throws if the radio refuses them.
  Future<ConnectedRadio> setRadioParams(SetRadioParams params) =>
      changeRadio([params]);

  /// Sends settings changes in order, then reads the radio's settings back
  /// so [radio] shows what it really uses. Throws if the radio refuses one;
  /// changes before it have still been made.
  Future<ConnectedRadio> changeRadio(List<RadioCommand> commands) async {
    final current = _radio;
    if (current == null) throw StateError('The sync has not started.');
    try {
      for (final command in commands) {
        await _session.run(command);
        if (RadioSession.isPassed || !command.changesRadio) continue;
        // The person chose this, so a scan mustn't put back what was there.
        await changeScanLeftovers(
          _store,
          current.key,
          (raw) => afterChoice(
            raw,
            command,
            manualNow: current.self.manualAddContacts,
          ),
        );
        if (_session.away == AwayReason.notBack &&
            !await radioMayBeAway(_store, current.key)) {
          _session.away = null;
        }
      }
    } finally {
      final self = await _session.request<SelfInfo>(AppStart(appName: appName));
      // Repeating and path size are reported with the device details.
      final device =
          commands.any((c) => c is SetPathHashSize || c is SetRadioParams)
          ? await _session.request<DeviceInfo>(const DeviceQuery())
          : current.device;
      _radio = (key: current.key, self: self, device: device);
      if (self.name != current.self.name) await _store.rememberRadio(self);
    }
    return _radio!;
  }

  /// Where the radio says it is now, as it was only told when connecting.
  /// This asks the radio itself and nothing goes on the air. Null when it
  /// has no position, or is on another network's settings for now.
  Future<({double lat, double lon})?> readPosition({Duration? timeout}) async {
    if (_session.away != null) return null;
    final self = await _session.request<SelfInfo>(
      AppStart(appName: appName),
      timeout: timeout,
    );
    return positionOf(self);
  }

  /// The position in [self], or null without a usable one.
  static ({double lat, double lon})? positionOf(SelfInfo self) =>
      switch ((self.latitude, self.longitude)) {
        (final double lat, final double lon) when lat != 0 || lon != 0 => (
          lat: lat,
          lon: lon,
        ),
        _ => null,
      };

  /// The settings only this board has, by name. Empty on firmware or boards
  /// without any.
  Future<Map<String, String>> customSettings() async {
    try {
      return (await _session.request<CustomSettings>(const GetCustomSettings()))
          .values;
    } on RadioRequestException {
      return const {};
    }
  }

  /// The frequencies the radio may repeat on, or null on firmware that
  /// doesn't say.
  Future<RepeatFrequencies?> repeatFrequencies() async {
    try {
      return await _session.request<RepeatFrequencies>(
        const GetRepeatFrequencies(),
      );
    } on RadioRequestException {
      return null;
    }
  }

  /// Passes a contact's own advert on to radios in direct range.
  Future<void> shareContact(PublicKey contact) =>
      _session.run(ShareContact(contact));

  /// A contact's signed advert packet, or this radio's own when [contact]
  /// is null. Null when the radio has none for that contact.
  Future<Uint8List?> exportAdvert([PublicKey? contact]) async {
    try {
      return (await _session.request<ExportedContact>(ExportContact(contact)))
          .advert;
    } on RadioRejected catch (e) {
      if (e.code == RadioErrorCode.notFound) return null;
      rethrow;
    }
  }

  /// The radio's identity private key, for a backup. Throws
  /// [RadioFeatureDisabled] when the firmware was built without it.
  Future<Uint8List> exportIdentityKey() async =>
      (await _session.request<PrivateKeyReply>(const ExportPrivateKey())).key;

  /// The radio's auto-add rules, or null on firmware without them.
  Future<AutoAddConfig?> autoAddConfig() async {
    try {
      final reply = await _session.request<AutoAddConfigReply>(
        const GetAutoAddConfig(),
      );
      return AutoAddConfig(flags: reply.flags, maxHops: reply.maxHops);
    } on RadioRequestException {
      return null;
    }
  }

  /// Reads the radio's receiver figures and stores them. Null on firmware
  /// without stats.
  Future<RadioStats?> sampleRadioStats() async {
    final RadioStats stats;
    try {
      stats = await _session.request<RadioStats>(const GetRadioStats());
    } on RadioRequestException {
      return null;
    }
    await _store.saveRadioStats(_radio!.key, stats);
    return stats;
  }

  Future<BatteryAndStorage> batteryAndStorage() =>
      _session.request<BatteryAndStorage>(const GetBatteryAndStorage());

  /// Restarts the radio. The link drops and reconnecting takes over.
  /// Adds a contact from a raw advert packet, as shared by other apps.
  Future<void> importAdvert(List<int> advert) async {
    await _session.run(ImportContact(advert));
    await _syncContacts();
  }

  /// Runs [command] on the connected radio's own command line and returns
  /// what it said. Needs firmware 14 or later.
  Future<String> runRadioCommand(String command) async =>
      (await _session.request<CliReply>(RunCliCommand(command))).text;

  Future<void> reboot() => _session.sendOnly(const Reboot());

  /// Sends a direct message and stores it. Returns the message id once the
  /// radio has accepted the first attempt; throws if it refuses.
  ///
  /// While another message to the same contact is on its way, or
  /// [mostOnTheWay] in all, it waits for its turn instead ([queued]), and
  /// this returns at once. What becomes of it shows on the message. One that
  /// belongs to someone's safety never waits.
  ///
  /// Until an ack arrives the message is resent: up to
  /// [RetryPolicy.directAttempts] times along the known route, then the route
  /// is dropped and it floods up to [RetryPolicy.floodAttempts] times. With
  /// no ack after that it is marked failed. [stopTrying] gives up early and
  /// [resend] starts again. The counts are those of [readRetry]; a message
  /// that belongs to someone's safety, by its words or because the caller
  /// says so with [safety], never gets fewer than usual.
  ///
  /// The person can choose for a contact to always flood, or to keep to one
  /// route, which then is never dropped and never followed by a flood. A
  /// message that belongs to someone's safety floods after its first try
  /// along a route, whatever was chosen, with all the tries that are left.
  ///
  /// If the link goes first it is marked failed too, or with [waitIfGone]
  /// waits for the radio to come back.
  ///
  /// [automatic] is for what nobody wrote, such as a bot's answer:
  /// [dropAutomatic] takes back those that wait for their turn. One whose
  /// turn hasn't come after [usefulFor] fails instead of going out late.
  /// Without [keepFailed] one that the radio refuses leaves nothing in the
  /// chat.
  Future<int> sendDirect(
    PublicKey to,
    String text, {
    DateTime? now,
    bool compress = true,
    bool waitIfGone = false,
    int? replyTo,
    bool safety = false,
    bool automatic = false,
    Duration? usefulFor,
    bool keepFailed = true,
  }) async {
    final key = _requireKey();
    _checkDirectText(text);
    final job = _DirectSend(
      safety: safety || await _isSafety(Threads.direct(to.hex), text),
      to: to,
      text: compress ? await _onAir(Threads.direct(to.hex), text) : text,
      sentAt: _seconds(now),
      waitIfGone: waitIfGone,
      automatic: automatic,
      usefulFor: usefulFor,
    );
    // Encode first so a message too long for the radio is refused before
    // anything is stored.
    job.command().encode();
    job.id = await _store.saveOutgoing(
      key,
      thread: Threads.direct(to.hex),
      body: text,
      sentAt: job.sentAt,
      replyTo: replyTo,
    );
    try {
      await _beginOrWait(job, markWaiting: () => _store.markWaiting(job.id));
    } on RadioRequestException {
      if (!keepFailed) await _store.deleteMessages([job.id]);
      rethrow;
    }
    return job.id;
  }

  /// Sends a failed message again: a direct message gets a fresh round of
  /// attempts, a channel message one more send. The receiver drops copies it
  /// already has, so a resend never shows up twice.
  ///
  /// A post that was limited to an area goes out inside the same circles or
  /// not at all: if they aren't known any more, or this radio can't keep to
  /// them, it stays failed and this throws [AreaLimitLost]. Any other channel
  /// post goes out in [region], or to the whole mesh when that is null.
  ///
  /// A photo goes on from the piece it stopped at, as [sendPhoto] does, with
  /// [hold] and [gap].
  Future<void> resend(
    int id, {
    String? region,
    PhotoHold? hold,
    Duration gap = photoGap,
  }) async {
    final key = _requireKey();
    final message = await _store.message(id);
    if (message == null ||
        !message.outgoing ||
        message.radioKey != key ||
        message.status != MessageStatus.failed) {
      return;
    }
    final target = message.thread.substring(2);
    if (message.kind == MessageKind.channel &&
        anyPhotoIdIn(message.body) != null) {
      final asked = hold ?? () => null;
      if (asked() case final why?) throw PhotoStopped(why);
      await _store.markPending(id);
      await _sendPhotoPost(id, region: region, hold: asked, gap: gap);
      return;
    }
    if (message.kind == MessageKind.channel) {
      final area = await _store.areaOf(id);
      if (area != null &&
          (area.isEmpty || await areaSupport() != AreaSupport.supported)) {
        throw const AreaLimitLost();
      }
      final text = await _onAir(message.thread, message.body);
      final slot = int.parse(target);
      // Refuse one that no longer fits while it still shows as failed.
      final room =
          maxChannelTextBytes - (area == null ? 0 : areaTextCost(area.length));
      if (utf8.encode(text).length > room) {
        throw ArgumentError.value(text, 'text', 'longer than $room bytes');
      }
      if (!isSafetyText(message.body)) await _slotRead(slot);
      await _store.markPending(id);
      try {
        if (area == null) {
          final plain = SendChannelText(
            channel: slot,
            text: text,
            timestamp: message.sentAt,
          );
          await _post(id, plain, message.body, region: region);
        } else {
          await _session.run(
            SendChannelTextInArea(
              channel: slot,
              text: text,
              timestamp: message.sentAt,
              circles: area,
            ),
          );
          await _store.markSent(id);
          _tellPosted(id, inArea: true);
          await _store.forgetAreas([id]);
        }
      } on RadioRequestException {
        await _store.markFailed(id);
        rethrow;
      }
      return;
    }
    final job = _DirectSend(
      safety: await _isSafety(message.thread, message.body, before: id),
      to: PublicKey.fromHex(target),
      text: await _onAir(message.thread, message.body),
      sentAt: message.sentAt,
      // Keep counting so each packet differs from earlier tries; repeaters
      // drop packets they have already passed on.
      attempt: message.attempts,
      waitIfGone: true,
    )..id = id;
    // Asked for twice, it still goes once.
    if (_outbox.containsKey(id) || _queue.containsKey(id)) return;
    await _beginOrWait(
      job,
      first: () => _store.markPending(id),
      markWaiting: () => _store.waitAgain(id),
    );
  }

  /// Sends a message stored while this radio was away, as if typed now. A
  /// refusal leaves it failed and throws; if the link goes first it waits
  /// again, which throws [RadioDisconnected]. One that no longer fits is held
  /// and throws an [ArgumentError].
  ///
  /// A direct message takes its turn, as in [sendDirect]. With [gap] it is
  /// one of many that go out by themselves, which start at least that far
  /// apart; [letGoOfStored] takes back the ones that haven't started.
  Future<void> sendStored(
    int id, {
    String? region,
    bool signed = false,
    Duration? gap,
  }) async {
    if (_stopped) throw const RadioDisconnected();
    final stored = await _store.message(id);
    if (stored != null && stored.kind == MessageKind.direct) {
      return _sendStoredDirect(stored, gap);
    }
    if (stored != null && !isSafetyText(stored.body)) {
      // While it is still waiting, so it is held if the channel has moved.
      await _slotRead(int.parse(stored.thread.substring(2)));
    }
    final message = await _store.takeWaiting(_requireKey(), id);
    if (message == null) return;
    final Message(:thread, :body, :sentAt) = message;
    final target = thread.substring(2);
    try {
      final wire = signed ? body : await _onAir(thread, body);
      if (utf8.encode(wire).length > maxChannelTextBytes) {
        // The radio's name got longer since, and takes up the room, or the
        // chat isn't compressed any more.
        await _store.hold(id);
        throw ArgumentError.value(
          body,
          'text',
          'longer than $maxChannelTextBytes bytes',
        );
      }
      await _post(
        id,
        SendChannelText(
          channel: int.parse(target),
          text: wire,
          timestamp: sentAt,
        ),
        body,
        region: region,
        signed: signed,
      );
    } on RadioRequestException catch (e) {
      await _notSent(id, waitIfGone: true, error: e);
      rethrow;
    }
  }

  Future<void> _sendStoredDirect(Message m, Duration? gap) async {
    final id = m.id;
    if (m.radioKey != _requireKey() || !_waits(m)) return;
    if (utf8.encode(m.body).length > maxDirectTextBytes) {
      await _store.hold(id);
      _checkDirectText(m.body);
    }
    final job = _DirectSend(
      safety: await _isSafety(m.thread, m.body, before: id),
      to: PublicKey.fromHex(m.thread.substring(2)),
      text: await _onAir(m.thread, m.body),
      sentAt: m.sentAt,
      attempt: m.attempts,
      waitIfGone: true,
      gap: gap,
    )..id = id;
    if (_outbox.containsKey(id) || _queue.containsKey(id)) return;
    var there = true;
    await _beginOrWait(
      job,
      first: () async => there = await _take(job),
      onlyIf: () => there,
      // One that was held back is to go now, and waits like one just written.
      markWaiting: m.status == MessageStatus.held
          ? () => _store.waitAgain(id)
          : null,
    );
  }

  static bool _waits(Message m) =>
      m.status == MessageStatus.waiting || m.status == MessageStatus.held;

  /// Takes the message of [job] out of the store to send it now. False when
  /// it is gone, stopped or through meanwhile.
  Future<bool> _take(_DirectSend job) async {
    final m = await _store.takeWaiting(
      _requireKey(),
      job.id,
      orPending: job.pending,
    );
    if (m == null) return false;
    job.sentAt = m.sentAt;
    return true;
  }

  // The order direct messages go out in

  /// Whether a message to [to] may go out now. During a scan, or without the
  /// radio, it "may": it then ends up waiting in its chat at once.
  bool _mayStart(PublicKey to) {
    if (_stopped || _session.isClosed || _session.away != null) return true;
    return _outbox.length < mostOnTheWay &&
        !_outbox.values.any((job) => job.to == to) &&
        !_queue.values.any((job) => job.to == to);
  }

  /// Sends [job] now, or has it wait for its turn. [first] runs before it is
  /// sent, and [markWaiting] stores that it waits.
  Future<void> _beginOrWait(
    _DirectSend job, {
    Future<void> Function()? first,
    bool Function()? onlyIf,
    Future<void> Function()? markWaiting,
  }) async {
    final rests = job.gap != null && _storedRest != null;
    if (job.safety || _mayStart(job.to) && !rests) {
      // The place is taken before anything is waited for.
      _outbox[job.id] = job;
      _noteStart(job);
      try {
        await first?.call();
      } on Object {
        _leave(job);
        rethrow;
      }
      if (onlyIf != null && !onlyIf()) return _leave(job);
      if (_outbox[job.id] != job) {
        // Given up on, or cut off, in that moment.
        if (_stopped) throw const RadioDisconnected();
        return;
      }
      return _begin(job);
    }
    job.pending = !job.waitIfGone;
    _queue[job.id] = job..settled = false;
    if (job.usefulFor case final time?) {
      job.timer = Timer(time, () => unawaited(_dropQueued([job])));
    }
    _notifyQueued();
    try {
      // While it waits it is stored like one without a radio, so it still
      // goes out when the app or the radio goes first.
      if (job.waitIfGone) await markWaiting?.call();
    } on Object catch (e) {
      job.pending = true; // it still says so in the store
      if (!_errors.isClosed) _errors.add(e);
    } finally {
      job.settled = true;
    }
    _sendNext();
  }

  /// Starts every message in [_queue] whose turn it is, the oldest first.
  void _sendNext() {
    if (_queue.isEmpty) return;
    if (_stopped || _session.isClosed || _session.away != null) return;
    final ids = _queue.keys.toList()..sort();
    final busy = {for (final job in _outbox.values) job.to};
    var started = false;
    for (final id in ids) {
      if (_outbox.length >= mostOnTheWay) break;
      final job = _queue[id]!;
      // Whatever keeps this one waiting, the next to them waits behind it.
      if (!busy.add(job.to)) continue;
      if (!job.settled || job.gap != null && _storedRest != null) continue;
      _unqueue(id);
      _outbox[id] = job;
      _noteStart(job);
      started = true;
      // This can run on behalf of a call for help, whose commands go first.
      unawaited(RadioSession.plainly(() => _startQueued(job)));
    }
    if (started) {
      _notifyQueued();
      _notifyRetrying();
    }
  }

  Future<void> _startQueued(_DirectSend job) async {
    try {
      if (!await _take(job)) return _leave(job);
      // Stopped, confirmed or cut off in that moment. Whatever ended it was
      // written after it was taken, so that stands.
      if (_outbox[job.id] != job) return;
      await _begin(job);
    } on Object catch (e) {
      // It shows on the message.
      _leave(job);
      if (!_errors.isClosed) _errors.add(e);
    }
  }

  /// Takes message [id] out of the queue, with what was to end its wait.
  _DirectSend? _unqueue(int id) => _queue.remove(id)?..timer?.cancel();

  /// Gives up on the messages sent as automatic that still wait for their
  /// turn.
  Future<void> dropAutomatic() => _dropQueued([
    for (final job in _queue.values)
      if (job.automatic) job,
  ]);

  Future<void> _dropQueued(List<_DirectSend> jobs) async {
    final gone = [
      for (final job in jobs)
        if (_queue[job.id] == job) _unqueue(job.id)!,
    ];
    if (gone.isEmpty) return;
    _notifyQueued();
    _sendNext();
    for (final job in gone) {
      try {
        await _store.markFailed(job.id);
      } on Object catch (e) {
        if (!_errors.isClosed) _errors.add(e);
      }
    }
  }

  void _noteStart(_DirectSend job) {
    final gap = job.gap;
    if (gap == null || gap == Duration.zero || job.safety) return;
    _storedRest?.cancel();
    _storedRest = Timer(gap, () {
      _storedRest = null;
      _sendNext();
    });
  }

  /// Ends the sending of [job], however it went, and gives its place to the
  /// next one.
  void _leave(_DirectSend job) {
    job.timer?.cancel();
    if (_outbox[job.id] != job) return;
    _outbox.remove(job.id);
    _notifyRetrying();
    _sendNext();
  }

  /// Takes back the messages that were to go out by themselves and haven't
  /// started. They wait in the store, as before.
  void letGoOfStored() => _letGo((job) => job.gap != null);

  void _letGo(bool Function(_DirectSend job) which) {
    final gone = [
      for (final job in _queue.values)
        if (!job.pending && which(job)) job.id,
    ];
    if (gone.isEmpty) return;
    gone.forEach(_unqueue);
    _notifyQueued();
  }

  /// During a scan nothing may go out. What can wait in the store does, where
  /// it joins all that is written meanwhile, in the right order.
  void _awayChanged(AwayReason? away) {
    if (away == null) {
      _sendNext();
    } else {
      _letGo((job) => true);
    }
  }

  void _notifyQueued() {
    if (!_queuedChanges.isClosed) _queuedChanges.add(queued);
  }

  Future<void> _notSent(
    int id, {
    required bool waitIfGone,
    required RadioRequestException error,
  }) => switch (error) {
    RadioDisconnected() when waitIfGone => _store.keepWaiting(id),
    RadioSlotUnread() when waitIfGone => _store.markWaiting(id),
    // Sending it again must be the person's own choice, as it would go to
    // other people.
    RadioChannelMoved() => _store.hold(id),
    _ => _store.markFailed(id),
  };

  /// Stops resending [id] and marks it failed. One that was still waiting for
  /// its turn never goes out; it is held, for the person to decide about, or
  /// failed if it was on the air before.
  Future<void> stopTrying(int id) async {
    if (_unqueue(id) case final waiting?) {
      _notifyQueued();
      _sendNext();
      await (waiting.attempt == 0 ? _store.hold(id) : _store.markFailed(id));
      return;
    }
    final job = _outbox[id];
    if (job == null) return;
    _leave(job);
    await _store.markFailed(id);
  }

  /// Whether [text] belongs to someone's safety when it goes out on [thread]:
  /// by its words, or as a bare "no" to the question whether they are OK.
  /// [before] is its id when it is stored already.
  Future<bool> _isSafety(String thread, String text, {int? before}) async {
    if (isSafetyText(text)) return true;
    if (!isBareNo(text)) return false;
    try {
      final asked = await _store.lastHeard(
        _requireKey(),
        thread,
        before: before,
      );
      return asked != null && asksIfOk(asked);
    } on Object catch (e) {
      if (!_errors.isClosed) _errors.add(e);
      // A flood too many costs less than a call for help that got lost.
      return true;
    }
  }

  Future<void> _begin(_DirectSend job) async {
    _outbox[job.id] = job;
    _notifyRetrying();
    try {
      job.plan(await _tries(), await _routeTo(job.to));
    } on Object {
      await _fail(job);
      rethrow;
    }
    if (_outbox[job.id] != job) {
      // The radio went meanwhile, and [stop] has said so on the message. It
      // never went out, so nobody may take it for sent.
      if (_stopped) throw const RadioDisconnected();
      // Or the person gave up on it.
      return;
    }
    try {
      if (_stopped) throw const RadioDisconnected();
      await _transmit(job);
    } on Object catch (e) {
      await _fail(job, gone: e is RadioDisconnected);
      rethrow;
    }
  }

  /// How hard to try now. Not being able to read the settings mustn't keep a
  /// message from going out.
  Future<RetryPolicy> _tries() async {
    try {
      return await readRetry?.call() ?? retry;
    } on Object catch (e) {
      _errors.add(e);
      return retry;
    }
  }

  /// What the person chose for messages to [to]. Not being able to read it
  /// mustn't keep a message from going out, so then it is [otherwise].
  Future<NodeRoute> _routeTo(
    PublicKey to, {
    NodeRoute otherwise = const NodeRoute.automatic(),
  }) async {
    try {
      return await nodeRoute(_store, _requireKey(), to.hex);
    } on Object catch (e) {
      if (!_errors.isClosed) _errors.add(e);
      return otherwise;
    }
  }

  /// Contacts whose route was dropped here. The radio doesn't tell of it, and
  /// a list it was sending just then may still bring the old one back.
  final _dropped = <String>{};

  Future<void> _dropRoute(PublicKey to) async {
    await _session.run(ResetPath(to));
    _dropped.add(to.hex);
    try {
      // The stored contact outlives this connection, and [_dropped] doesn't.
      await _store.forgetRoute(_requireKey(), to);
    } on Object catch (e) {
      if (!_errors.isClosed) _errors.add(e);
    }
  }

  /// Whether a message that belongs to someone's safety is on its way to
  /// [to]. Until it is over, nothing else gives the radio a route there: it
  /// has to flood.
  bool _callTo(PublicKey to) =>
      _outbox.values.any((job) => job.safety && job.to == to);

  /// Drops the route to [to] before something that should flood. If the
  /// radio won't, it goes out all the same.
  Future<void> _dropRouteFirst(PublicKey to) async {
    try {
      await _dropRoute(to);
    } on RadioDisconnected {
      rethrow;
    } on RadioRequestException catch (e) {
      if (!_errors.isClosed) _errors.add(e);
    }
  }

  /// Reads the contacts that changed, if the radio answers.
  Future<void> _trySyncContacts() async {
    try {
      await _syncContacts();
    } on RadioDisconnected {
      rethrow;
    } on RadioRequestException catch (e) {
      if (!_errors.isClosed) _errors.add(e);
    }
  }

  /// Contacts whose route the person is having forgotten just now.
  final _resetting = <String>{};

  /// Gives the radio the route the person fixed for [to], if it has another
  /// one now. Not while a call for help to them is on its way, and not when
  /// the person let go of it meanwhile.
  Future<void> _holdRoute(PublicKey to, NodeRoute route) async {
    if (_callTo(to)) return;
    final key = _requireKey();
    // An answer may just have taught the radio another route.
    await _trySyncContacts();
    final row = await _store.contact(key, to.hex);
    if (row == null) return;
    if (!_dropped.contains(to.hex) &&
        route.matches(row.outPathLength, row.outPath)) {
      return;
    }
    await _writeRoute(
      to,
      route.path,
      hashBytes: route.hashBytes,
      onlyIf: () async =>
          await _routeTo(to, otherwise: route) == route &&
          !_resetting.contains(to.hex) &&
          !_callTo(to),
    );
    await _trySyncContacts();
  }

  /// Gets the radio ready to send [job] the way the person chose. A call for
  /// help waits for nothing but dropping a route it shouldn't take, and does
  /// that before every try but the first: something else, or an answer, may
  /// have given the radio a route again.
  Future<void> _prepareRoute(_DirectSend job) async {
    final first = job.directs + job.floods == 0;
    if (job.safety && !first) return _dropRouteFirst(job.to);
    switch (job.route.mode) {
      case RouteMode.flood:
        if (!first) return; // [_onNoAck] sees to the tries after that.
        await _dropRouteFirst(job.to);
      case RouteMode.keep when !job.safety:
        try {
          await _holdRoute(job.to, job.route);
        } on RadioRequestException {
          rethrow;
        } on Object catch (e) {
          // The phone's own trouble mustn't keep a message from going out.
          if (!_errors.isClosed) _errors.add(e);
        }
      case RouteMode.automatic
          when !job.safety &&
              job.directs == 2 &&
              job.floods == 0 &&
              job.tries.directAttempts > 2:
        await _tryOtherRoute(job.to);
      case RouteMode.keep || RouteMode.automatic:
        break;
    }
  }

  /// Puts the radio on another route that is known to work, for the last
  /// tries before the flood.
  Future<void> _tryOtherRoute(PublicKey to) async {
    if (_callTo(to)) return;
    try {
      final row = await _store.contact(_requireKey(), to.hex);
      if (row == null) return;
      final other = await otherRoute?.call(row);
      if (other == null) return;
      await _writeRoute(
        to,
        other.path,
        hashBytes: other.hashBytes,
        onlyIf: () async => !_callTo(to),
      );
      await _syncContacts();
    } on Object catch (e) {
      // The old route is as good a try.
      if (!_errors.isClosed) _errors.add(e);
    }
  }

  /// The region questions to [node] flood in. Only a repeater or a room can
  /// have one. Not being able to read it mustn't keep anything from going
  /// out.
  Future<String?> _regionOf(PublicKey node) async {
    final key = _requireKey();
    try {
      final region = await nodeRegion(_store, key, node.hex);
      if (region == null) return null;
      final type = (await _store.contact(key, node.hex))?.type;
      return type == NodeType.repeater.value || type == NodeType.room.value
          ? region
          : null;
    } on Object catch (e) {
      if (!_errors.isClosed) _errors.add(e);
      return null;
    }
  }

  /// Sends [command] to the repeater or room [node], along the route and in
  /// the region the person chose for it.
  Future<SentReply> _toNode(
    PublicKey node,
    RadioCommand command, {
    bool asItIs = false,
  }) async {
    final route = asItIs ? const NodeRoute.automatic() : await _routeTo(node);
    switch (route.mode) {
      // Repeaters answer these only when they come along a route.
      case RouteMode.flood when command is SendAnonRequest:
        break;
      case RouteMode.flood:
        await _dropRouteFirst(node);
      case RouteMode.keep:
        await _holdRoute(node, route);
      case RouteMode.automatic:
        break;
    }
    return _sendIn(await _regionOf(node), command);
  }

  /// Sends [command] in [region], or as the radio is set up without one.
  Future<SentReply> _sendIn(String? region, RadioCommand command) async {
    if (region == null) return _session.request<SentReply>(command);
    try {
      await _noteRegionUse();
    } on Object catch (e) {
      // A region nobody would clear after a lost link is worse than none.
      if (!_errors.isClosed) _errors.add(e);
      return _session.request<SentReply>(command);
    }
    final (sent, _) = await _session.requestInRegion<SentReply>(
      command,
      regionKey(region),
    );
    return sent;
  }

  Future<void> _transmit(_DirectSend job) async {
    await _prepareRoute(job);
    // A post in a room may have a region. Nothing that belongs to anyone's
    // safety ever does, and neither does a message to a person.
    final region = job.safety ? null : await _regionOf(job.to);
    if (_outbox[job.id] != job) {
      if (_stopped) throw const RadioDisconnected();
      return; // The person gave up on it meanwhile.
    }
    final hops = job.safety ? null : await _hopsTo(job.to);
    if (_outbox[job.id] != job) {
      if (_stopped) throw const RadioDisconnected();
      return;
    }
    final sent = await _sendIn(region, job.command());
    _ackOwner[sent.ackCode] = job.id;
    job
      ..attempt += 1
      ..lastFlooded = sent.flooded;
    if (sent.flooded) {
      job.floods += 1;
    } else {
      job.directs += 1;
    }
    try {
      await _store.markSent(
        job.id,
        ackCode: sent.ackCode,
        flooded: sent.flooded,
        attempts: job.attempt,
      );
    } on Object catch (e) {
      // It is out, whatever the phone could write down about it.
      if (!_errors.isClosed) _errors.add(e);
    }
    if (_outbox[job.id] != job) return; // acked or stopped meanwhile
    final least =
        Duration(
          milliseconds: math.max(
            job.tries.minWait.inMilliseconds,
            sent.timeoutMs,
          ),
        ) +
        job.tries.extraWait;
    if (job.safety || !sent.flooded && hops == null) {
      job.way = null;
      return _wait(job, least);
    }
    final way = AnswerTimes.way(flooded: sent.flooded, hops: hops ?? 0);
    job.way = way;
    _wait(job, _answerTimes.waitFor(job.to.hex, way, least: least));
  }

  /// Looks after [job] again once [wait] is over. [rested] when that was the
  /// pause before the next try.
  void _wait(_DirectSend job, Duration wait, {bool rested = false}) {
    job.waited = wait;
    job.timer = Timer(wait, () {
      _work = _work
          .then((_) => _onNoAck(job, rested: rested))
          .catchError((Object e) => _gaveOut(job, e));
    });
  }

  /// Something other than the radio went wrong with [job]. It must not stay
  /// on its way for ever.
  Future<void> _gaveOut(_DirectSend job, Object error) async {
    if (!_errors.isClosed) _errors.add(error);
    try {
      if (_outbox[job.id] == job) await _fail(job);
    } on Object catch (e) {
      if (!_errors.isClosed) _errors.add(e);
    }
  }

  /// How many hops the route to [to] has, or null when there is none or it
  /// can't be told.
  Future<int?> _hopsTo(PublicKey to) async {
    try {
      final length = (await _store.contact(
        _requireKey(),
        to.hex,
      ))?.outPathLength;
      return length == null || length == pathUnknown ? null : length & 0x3F;
    } on Object catch (e) {
      if (!_errors.isClosed) _errors.add(e);
      return null;
    }
  }

  var _answerTimes = AnswerTimes();

  Future<void> _loadAnswerTimes(String key) async {
    try {
      _answerTimes = AnswerTimes.decode(
        await _store.setting(AnswerTimes.setting(key)),
      );
    } on Object catch (e) {
      if (!_errors.isClosed) _errors.add(e);
    }
  }

  Future<void> _saveAnswerTimes() async {
    try {
      await _store.saveSetting(
        AnswerTimes.setting(_requireKey()),
        _answerTimes.encode(),
      );
    } on Object catch (e) {
      if (!_errors.isClosed) _errors.add(e);
    }
  }

  Future<void> _onNoAck(_DirectSend job, {required bool rested}) async {
    if (_outbox[job.id] != job) return;
    if (!rested) {
      if (job.way case final way?) {
        final ms = job.waited.inMilliseconds;
        _answerTimes.unanswered(job.to.hex, way, ms);
        job.missed.add((way: way, ms: ms));
        await _saveAnswerTimes();
      }
    }
    if (!job.safety && await _choseAnew(job)) {
      if (_outbox[job.id] != job) return;
      return _tryAgain(job);
    }
    if (_outbox[job.id] != job) return;
    final directLeft =
        !job.lastFlooded && job.directs < job.tries.directAttempts;
    final floodLeft =
        job.floods < job.floodsAllowed &&
        // A radio that won't drop its route is not asked for ever.
        job.directs < job.tries.directAttempts + job.tries.floodAttempts;
    final triesLeft = job.keeps
        ? job.directs + job.floods < job.tries.directAttempts
        : directLeft || floodLeft;
    if (!triesLeft) return _fail(job);
    if (!rested && !job.safety) {
      return _wait(
        job,
        RetryPolicy.pauseAfter(job.directs + job.floods),
        rested: true,
      );
    }
    if (job.keeps) {
      // Only along the route that was fixed. If the radio had none, and
      // flooded, it gets it back for the next try.
      if (job.lastFlooded) _dropped.add(job.to.hex);
    } else if (!directLeft && !job.lastFlooded && !job.safety) {
      // The route isn't working; drop it so the radio floods instead. For
      // someone's safety [_prepareRoute] does that before every try.
      try {
        await _dropRoute(job.to);
      } on RadioRequestException catch (e) {
        _errors.add(e);
      }
    }
    await _tryAgain(job);
  }

  Future<void> _tryAgain(_DirectSend job) async {
    try {
      await _transmit(job);
    } on RadioRequestException catch (e) {
      await _fail(job, gone: e is RadioDisconnected);
    }
  }

  /// Whether the person chose another way for messages to this contact while
  /// [job] was on its way. Then it starts a new round that way.
  Future<bool> _choseAnew(_DirectSend job) async {
    final route = await _routeTo(job.to, otherwise: job.route);
    if (route == job.route) return false;
    job.planAgain(await _tries(), route);
    _notifyRetrying();
    return true;
  }

  /// Gives up on [job], or leaves it waiting when only the radio is [gone].
  Future<void> _fail(_DirectSend job, {bool gone = false}) async {
    // Stopped by the person, or confirmed, before it came to this. That
    // stands, or it would go out after all once the radio is back.
    if (_outbox[job.id] != job) return;
    _leave(job);
    await (gone && job.waitIfGone
        ? _store.keepWaiting(job.id)
        : _store.markFailed(job.id));
  }

  Future<void> _delivered(String key, int ackCode, int afterMs) async {
    final id = _ackOwner[ackCode];
    if (id == null) {
      await _store.markDelivered(key, ackCode);
      return;
    }
    final job = _outbox[id];
    if (job != null) _leave(job);
    // One that was to be sent again needn't be.
    if (_unqueue(id) != null) _notifyQueued();
    await _store.markDeliveredById(id);
    if (job != null && !job.safety) await _learn(job, afterMs);
  }

  /// Keeps in mind that [job] was confirmed, [afterMs] after the try that
  /// got through.
  Future<void> _learn(_DirectSend job, int afterMs) async {
    for (final try_ in job.missed) {
      _answerTimes.missed(try_.way, try_.ms);
    }
    // Which of the tries got through isn't known once the way has changed.
    if (job.way case final way? when job.missed.every((t) => t.way == way)) {
      _answerTimes.answered(job.to.hex, way, afterMs);
    }
    await _saveAnswerTimes();
  }

  void _notifyRetrying() {
    if (!_retryingChanges.isClosed) _retryingChanges.add(retrying);
  }

  static void _checkDirectText(String text) {
    if (utf8.encode(text).length > maxDirectTextBytes) {
      throw ArgumentError.value(
        text,
        'text',
        'longer than $maxDirectTextBytes bytes',
      );
    }
  }

  // Channels

  /// Longest channel post in UTF-8 bytes. The radio puts "`name`: " in front
  /// of the text and cuts anything past [maxTextBytes], so our name
  /// takes that much room away.
  int get maxChannelTextBytes => channelTextRoom(_radio?.self.name ?? '');

  /// [maxChannelTextBytes] for a radio called [name], connected or not.
  static int channelTextRoom(String name) =>
      (maxTextBytes - utf8.encode(name).length - 2).clamp(0, maxTextBytes);

  /// Number of channel slots on the radio, as it reported when connecting.
  /// Firmware too old to say gets the usual 8.
  int get channelSlots => _radio?.device.maxChannels ?? 8;

  /// Puts a channel in the first free slot and returns the slot. If a
  /// channel with the same key is already there, returns its slot instead.
  /// Throws [ChannelsFull] when every slot is taken.
  ///
  /// A slot the radio didn't answer about is never taken for free, as only
  /// the radio may know the key that is in it. Those are asked about first,
  /// so that a channel one of them holds isn't added twice. With no other
  /// room, and still no answer, this throws [RadioSlotUnread].
  Future<int> addChannel(String name, List<int> secret) async {
    final key = _requireKey();
    for (final slot in _unreadSlots.toList()..sort()) {
      // One that stays silent is enough: each costs a while.
      if (!await _askSlot(slot)) break;
    }
    final channels = await _store.channels(key);
    for (final c in channels) {
      if (_sameBytes(c.secret, secret)) return c.slot;
    }
    final used = {for (final c in channels) c.slot};
    final free = [
      for (var i = 0; i < channelSlots; i++)
        if (!used.contains(i) && !_unreadSlots.contains(i)) i,
    ];
    if (free.isEmpty) {
      if (_unreadSlots.isEmpty) throw ChannelsFull(channelSlots);
      for (final slot in _unreadSlots.toList()..sort()) {
        if (!await _askSlot(slot)) continue;
        return addChannel(name, secret);
      }
      throw RadioSlotUnread(_unreadSlots.first);
    }
    await _writeChannel(free.first, name, secret);
    return free.first;
  }

  /// Renames the channel in [slot], keeping its key.
  Future<void> renameChannel(int slot, String name) async {
    final key = _requireKey();
    final channel = (await _store.watchChannels(key).first)
        .where((c) => c.slot == slot)
        .firstOrNull;
    if (channel == null) return;
    await _slotRead(slot);
    await _writeChannel(slot, name, channel.secret);
  }

  /// Empties [slot]. Its messages stay on this device.
  Future<void> leaveChannel(int slot) async {
    await _slotRead(slot);
    await _writeChannel(slot, '', Uint8List(16));
  }

  /// Makes sure that the radio has said what is in [slot], before anything
  /// is done with the channel that was saved here for it. Throws
  /// [RadioSlotUnread] when it stays silent, and [RadioChannelMoved] when it
  /// has another channel there.
  Future<void> _slotRead(int slot) async {
    if (!_unreadSlots.contains(slot)) return;
    final key = _requireKey();
    final meant = await _channelSecret(key, slot);
    if (!await _askSlot(slot)) throw RadioSlotUnread(slot);
    final there = await _channelSecret(key, slot);
    if (meant == null || there == null || !_sameBytes(meant, there)) {
      throw RadioChannelMoved(slot);
    }
  }

  /// The slot a call for help goes to: where the radio has the channel with
  /// the key [meant], or without one what was in [slot] before the radio had
  /// something else there. It never waits for an answer about a slot. With
  /// that channel nowhere only strangers would hear it, so this throws
  /// [RadioChannelMoved].
  Future<int> _slotForCall(int slot, List<int>? meant) async {
    final secret =
        meant ??
        _mismatches.where((m) => m.mine.slot == slot).firstOrNull?.mine.secret;
    if (secret == null) return slot;
    final key = _requireKey();
    final held = _held;
    return slotHolding(
          secret,
          saved: held != null && held.key == key
              ? [
                  for (final MapEntry(key: slot, value: secret)
                      in held.slots.entries)
                    (slot: slot, secret: secret),
                ]
              : [
                  for (final c in await _store.channels(key))
                    (slot: c.slot, secret: c.secret),
                ],
          mismatches: _mismatches,
          first: slot,
        ) ??
        (throw RadioChannelMoved(slot));
  }

  /// The channels as last saved here, by slot. At hand for a call for help:
  /// reading the store takes its turn behind all the posts that wait.
  ({String key, Map<int, List<int>> slots})? _held;

  Future<void> _saveChannels(String key, List<ChannelInfo> channels) async {
    await _store.saveChannels(key, channels);
    _held = (
      key: key,
      slots: {
        for (final c in channels)
          if (!c.isEmpty) c.index: c.secret,
      },
    );
  }

  Future<void> _writeChannel(int slot, String name, List<int> secret) async {
    final key = _requireKey();
    await _session.run(SetChannel(index: slot, name: name, secret: secret));
    // A call for help can come before all is read again.
    if (_held case final held? when held.key == key) held.slots[slot] = secret;
    await _dropMismatch(key, slot);
    final (fetched, unread) = await _readChannels(
      key,
      channelSlots,
      written: ChannelInfo(index: slot, name: name, secret: secret),
    );
    await _dropLostPhotos(key, [for (final c in fetched) c.secret]);
    await _saveChannels(key, fetched);
    _setUnreadSlots(unread);
  }

  /// Reads the radio's channels. For a slot it doesn't answer about this
  /// gives what was just [written] there, or what is saved here, so that
  /// nothing of it is taken for gone. The slots are given too, to be
  /// [unreadSlots] once the channels are stored: until then nothing may be
  /// posted there.
  Future<(List<ChannelInfo>, Set<int>)> _readChannels(
    String key,
    int count, {
    ChannelInfo? written,
  }) async {
    final missed = <int>{};
    final read = await _session.fetchChannels(count, onMissed: missed.add);
    final known = {
      if (missed.isNotEmpty)
        for (final c in await _store.channels(key))
          if (missed.contains(c.slot))
            c.slot: ChannelInfo(index: c.slot, name: c.name, secret: c.secret),
      if (written != null && missed.contains(written.index))
        written.index: written,
    };
    return (
      [...read, ...known.values]..sort((a, b) => a.index.compareTo(b.index)),
      missed,
    );
  }

  /// Asks once more for each of [unreadSlots], and takes over what it says.
  Future<void> _askUnreadSlots() async {
    for (final slot in _unreadSlots.toList()) {
      if (_stopped || _session.isClosed) return;
      try {
        await _askSlot(slot);
      } on RadioRequestException {
        continue;
      } on Object catch (e) {
        if (!_errors.isClosed) _errors.add(e);
      }
    }
    if (!_stopped) _setUnreadSlots(_unreadSlots);
  }

  /// What the radio says is in [slot], or null when it stays silent.
  Future<ChannelInfo?> _slotNow(int slot) async {
    for (var refusals = 0; ;) {
      try {
        return await _session.request<ChannelInfo>(GetChannel(slot));
      } on RadioTimeout {
        return null;
      } on RadioRejected catch (e) {
        if (e.code != RadioErrorCode.notFound) return null;
        // No such slot, unless that was the answer to something else.
        if (++refusals == 2) {
          return ChannelInfo(index: slot, name: '', secret: Uint8List(16));
        }
      }
    }
  }

  final _slotAsks = <int, Future<bool>>{};

  /// Asks for one of [unreadSlots], and takes over what the radio says. False
  /// when it stays silent. Throws when there is no radio to ask.
  Future<bool> _askSlot(int slot) =>
      _slotAsks[slot] ??= _askSlotNow(slot).whenComplete(() {
        _slotAsks.remove(slot);
      });

  Future<bool> _askSlotNow(int slot) async {
    final key = _requireKey();
    if (!_unreadSlots.contains(slot)) return true;
    final now = await _slotNow(slot);
    if (now == null) return !_unreadSlots.contains(slot);
    // It can have been written or read meanwhile.
    if (_stopped) throw const RadioDisconnected();
    if (!_unreadSlots.contains(slot)) return true;
    final all = [
      for (final c in await _store.channels(key))
        if (c.slot != slot)
          ChannelInfo(index: c.slot, name: c.name, secret: c.secret),
      now,
    ]..sort((a, b) => a.index.compareTo(b.index));
    await _noteChannelMismatches(key, all, channelSlots);
    await _holdMovedPosts(key, all);
    await _dropLostPhotos(key, [for (final c in all) c.secret]);
    await _saveChannels(key, all);
    _setUnreadSlots({..._unreadSlots}..remove(slot));
    return true;
  }

  /// A photo belongs to its channel's key and goes with it: only those of
  /// [secrets], the channels there are now, stay. So do those of a channel
  /// this device still keeps to put it back, other than the one for [given].
  Future<void> _dropLostPhotos(
    String key,
    List<List<int>> secrets, {
    int? given,
  }) async {
    final kept = decodeMismatches(await _store.setting(mismatchKey(key)));
    await _store.keepPhotosOf(key, [
      ...secrets,
      for (final m in kept)
        if (m.mine.slot != given) m.mine.secret,
    ]);
  }

  /// Keeps aside every slot where the radio no longer holds what this
  /// device last saved, so the user can pick a side. Slots still waiting
  /// from an earlier connect are compared against the radio again.
  Future<void> _noteChannelMismatches(
    String key,
    List<ChannelInfo> fetched,
    int count,
  ) async {
    final saved = await _store.channels(key);
    final stored = await _store.setting(mismatchKey(key));
    final waiting = decodeMismatches(stored);
    final found = compareSlots(
      mine: [
        for (final c in saved)
          (slot: c.slot, name: c.name, secret: Uint8List.fromList(c.secret)),
      ],
      radio: [
        for (final f in fetched)
          (slot: f.index, name: f.name, secret: f.secret),
      ],
      count: count,
      waiting: [for (final w in waiting) w.mine],
    );
    _mismatches = found;
    if (found.isEmpty) {
      if (stored != null) await _store.removeSetting(mismatchKey(key));
      return;
    }
    final encoded = encodeMismatches(found);
    if (encoded != stored) await _store.saveSetting(mismatchKey(key), encoded);
  }

  /// Holds back waiting posts whose slot has another channel in it now, so
  /// they can't go out to people they weren't written for.
  Future<void> _holdMovedPosts(String key, List<ChannelInfo> fetched) async {
    final waiting = await _store.waitingMessages(key);
    if (waiting.isEmpty) return;
    final before = {
      for (final c in await _store.channels(key))
        Threads.channel(c.slot): c.secret,
    };
    final now = {
      for (final c in fetched)
        if (!c.isEmpty) Threads.channel(c.index): c.secret,
    };
    for (final m in waiting) {
      if (m.kind != MessageKind.channel) continue;
      final (old, current) = (before[m.thread], now[m.thread]);
      if (old == null || current == null || !_sameBytes(old, current)) {
        await _store.hold(m.id);
      }
    }
  }

  /// The slots in which the radio has something else than was saved here, for
  /// which the person hasn't said yet what to do. As stored, but at hand for
  /// a call for help, which doesn't wait for the store.
  List<SlotMismatch> _mismatches = const [];

  Future<void> _dropMismatch(String key, int slot) async {
    _mismatches = [
      for (final m in _mismatches)
        if (m.mine.slot != slot) m,
    ];
    final list = decodeMismatches(await _store.setting(mismatchKey(key)));
    final rest = [
      for (final m in list)
        if (m.mine.slot != slot) m,
    ];
    if (rest.length == list.length) return;
    if (rest.isEmpty) {
      await _store.removeSetting(mismatchKey(key));
    } else {
      await _store.saveSetting(mismatchKey(key), encodeMismatches(rest));
    }
  }

  /// Keeps what the radio has in [slot]; this device's old copy goes.
  Future<void> keepRadioChannel(int slot) async {
    final key = _requireKey();
    final now = [for (final c in await _store.channels(key)) c.secret];
    await _dropLostPhotos(key, now, given: slot);
    await _dropMismatch(key, slot);
  }

  /// Writes this device's saved copy of [slot] back to the radio.
  Future<void> restoreSavedChannel(int slot) async {
    final key = _requireKey();
    final list = decodeMismatches(await _store.setting(mismatchKey(key)));
    final m = list.where((m) => m.mine.slot == slot).firstOrNull;
    if (m == null) return;
    await _writeChannel(slot, m.mine.name, m.mine.secret);
  }

  // Contacts

  /// Adds a node to the radio's contacts, for example from a shared link or
  /// from "heard nearby".
  Future<void> addContact({
    required PublicKey publicKey,
    required String name,
    required NodeType type,
    double? latitude,
    double? longitude,
    int lastAdvert = 0,
  }) async {
    final key = _requireKey();
    await _session.run(
      AddOrUpdateContact(
        RadioContact(
          publicKey: publicKey,
          type: type,
          flags: 0,
          outPathLength: pathUnknown,
          outPath: const [],
          name: name,
          lastAdvert: lastAdvert,
          latitude: latitude,
          longitude: longitude,
          lastModified: _seconds(null),
        ),
      ),
    );
    await _store.removeDiscovered(key, publicKey.hex);
    await _syncContacts();
  }

  /// Takes a contact off the radio. Chats with them stay on this phone.
  Future<void> removeContact(PublicKey publicKey) async {
    final key = _requireKey();
    try {
      await _session.run(RemoveContact(publicKey));
    } on RadioRejected catch (e) {
      // Another app already took them off, which leaves only our copy.
      if (e.code != RadioErrorCode.notFound) rethrow;
    }
    _setContactsFull(false);
    await _store.removeContact(key, publicKey);
  }

  /// Marks a contact as a favourite (or not), on the radio.
  Future<void> setFavourite(PublicKey publicKey, bool favourite) async {
    final key = _requireKey();
    final row = await _store.contact(key, publicKey.hex);
    if (row == null) return;
    await _writeFlags(
      row,
      publicKey,
      favourite ? row.flags | 1 : row.flags & ~1,
    );
  }

  /// Sends [packet] again exactly as it was heard. Throws when the radio
  /// refuses, which older firmware does.
  Future<void> resendPacket(Uint8List packet) {
    if (_payload(packet) case final payload?) {
      _resent
        ..remove(payload)
        ..add(payload);
      if (_resent.length > 64) _resent.remove(_resent.first);
    }
    return _session.run(SendRawPacket(packet));
  }

  /// What [resendPacket] sent lately, without the way it took.
  final _resent = <String>{};

  static String? _payload(Uint8List packet) {
    final length = PacketHeader.parse(packet)?.payloadLength;
    return length == null
        ? null
        : toHex(packet.sublist(packet.length - length));
  }

  /// Whether [packet] is one that [resendPacket] sent lately, however it
  /// came back.
  bool wasResent(Uint8List packet) =>
      _resent.isNotEmpty && _resent.contains(_payload(packet));

  /// Lets [publicKey] run commands on this radio, or stops them.
  Future<void> setRemoteCommandsAllowed(
    PublicKey publicKey, {
    required bool allowed,
  }) async {
    final key = _requireKey();
    final row = await _store.contact(key, publicKey.hex);
    if (row == null) return;
    await _writeFlags(
      row,
      publicKey,
      allowed
          ? row.flags | contactFlagRemoteCommands
          : row.flags & ~contactFlagRemoteCommands,
    );
  }

  /// Chooses which readings [publicKey] may have, for the kinds this radio
  /// only shares with chosen contacts.
  Future<void> setReadingsAllowed(
    PublicKey publicKey, {
    required bool battery,
    required bool location,
    required bool sensors,
  }) async {
    final row = await _store.contact(_requireKey(), publicKey.hex);
    if (row == null) return;
    const all = contactFlagBattery | contactFlagLocation | contactFlagSensors;
    await _writeFlags(
      row,
      publicKey,
      row.flags & ~all |
          (battery ? contactFlagBattery : 0) |
          (location ? contactFlagLocation : 0) |
          (sensors ? contactFlagSensors : 0),
    );
  }

  Future<void> _writeFlags(Contact row, PublicKey publicKey, int flags) async {
    await _session.run(
      AddOrUpdateContact(
        RadioContact(
          publicKey: publicKey,
          type: NodeType.fromByte(row.type),
          flags: flags,
          outPathLength: row.outPathLength,
          outPath: row.outPath,
          name: row.name,
          lastAdvert: row.lastAdvert,
          latitude: row.latitude,
          longitude: row.longitude,
          // A fresh time, so the next contact sync picks the change up.
          lastModified: _seconds(null),
        ),
      ),
    );
    await _syncContacts();
  }

  /// Clears the time of [contact]'s last advert on the radio. The radio
  /// ignores adverts older than the last one it saw, so a node whose clock
  /// was reset stops updating until this is done.
  Future<void> forgetLastAdvert(PublicKey publicKey) async {
    final key = _requireKey();
    final row = await _store.contact(key, publicKey.hex);
    if (row == null) return;
    await _session.run(
      AddOrUpdateContact(
        RadioContact(
          publicKey: publicKey,
          type: NodeType.fromByte(row.type),
          flags: row.flags,
          outPathLength: row.outPathLength,
          outPath: row.outPath,
          name: row.name,
          lastAdvert: 0,
          latitude: row.latitude,
          longitude: row.longitude,
          lastModified: _seconds(null),
        ),
      ),
    );
    await _syncContacts();
  }

  /// Forgets the radio's route to [contact], so the next message floods and
  /// a fresh route is learned. With [letGo] a route the person kept for them
  /// is kept no more, or the next message would bring it right back.
  ///
  /// Throws only when the radio didn't forget it. Trouble with reading the
  /// contacts after that is no reason to say so.
  Future<void> resetRoute(PublicKey contact, {bool letGo = false}) async {
    final key = _requireKey();
    _resetting.add(contact.hex);
    try {
      await _dropRoute(contact);
      if (letGo) await releaseKeptRoute(_store, key, contact.hex);
    } finally {
      _resetting.remove(contact.hex);
    }
    try {
      await _syncContacts();
    } on RadioRequestException catch (e) {
      if (!_errors.isClosed) _errors.add(e);
    }
  }

  /// Forgets the routes of all contacts, as after the radio has moved. Those
  /// the person kept stay, unless [keptToo]. Returns how many were forgotten.
  /// When the radio stops answering halfway this throws, and [onDone] has
  /// told how many are done.
  Future<int> forgetAllRoutes({
    bool keptToo = false,
    void Function(int done)? onDone,
  }) async {
    final key = _requireKey();
    final chosen = decodeNodeRoutes(
      await _store.setting('$nodeRoutePrefix$key'),
    );
    var done = 0;
    for (final contact in await _store.contacts(key)) {
      final kept = chosen[contact.publicKey]?.mode == RouteMode.keep;
      if (kept && !keptToo) continue;
      if (contact.outPathLength == pathUnknown && !kept) continue;
      final to = PublicKey.fromHex(contact.publicKey);
      _resetting.add(to.hex);
      try {
        await _dropRoute(to);
        if (kept) await releaseKeptRoute(_store, key, to.hex);
      } on RadioRejected catch (e) {
        // Another app took them off the radio: nothing left to forget.
        if (e.code != RadioErrorCode.notFound) rethrow;
        continue;
      } finally {
        _resetting.remove(to.hex);
      }
      done++;
      onDone?.call(done);
    }
    if (done > 0) await _trySyncContacts();
    return done;
  }

  /// Sets the route the radio uses for direct messages to [contact]:
  /// [path] is the hop hashes, nearest repeater first, each [hashBytes]
  /// long (1 to 3). An empty [path] means a direct neighbour.
  Future<void> setRoute(
    PublicKey contact,
    List<int> path, {
    required int hashBytes,
  }) async {
    await _writeRoute(contact, path, hashBytes: hashBytes);
    await _syncContacts();
  }

  Future<void> _writeRoute(
    PublicKey contact,
    List<int> path, {
    required int hashBytes,
    Future<bool> Function()? onlyIf,
  }) async {
    if (hashBytes < 1 || hashBytes > 3 || path.length % hashBytes != 0) {
      throw ArgumentError.value(path, 'path');
    }
    final hops = path.length ~/ hashBytes;
    if (hops >= 64 || path.length > maxPathSize) {
      throw ArgumentError.value(path, 'path', 'too long');
    }
    final key = _requireKey();
    final row = await _store.contact(key, contact.hex);
    if (row == null) throw ArgumentError.value(contact.hex, 'contact');
    // Asked last: things may have changed while the above was looked up.
    if (onlyIf != null && !await onlyIf()) return;
    await _session.run(
      AddOrUpdateContact(
        RadioContact(
          publicKey: contact,
          type: NodeType.fromByte(row.type),
          flags: row.flags,
          outPathLength: ((hashBytes - 1) << 6) | hops,
          outPath: path,
          name: row.name,
          lastAdvert: row.lastAdvert,
          latitude: row.latitude,
          longitude: row.longitude,
          lastModified: _seconds(null),
        ),
      ),
    );
    _dropped.remove(contact.hex);
  }

  /// Sends this radio's advert so others can find it: to neighbours only,
  /// or flooded across the mesh.
  Future<void> sendAdvert({bool flood = false}) =>
      _session.run(SendSelfAdvert(flood: flood));

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  // Repeaters and room servers

  /// Logs in to a repeater or room server. A wrong password gets no reply
  /// at all from the firmware, so that shows up as [LoginNoReply].
  ///
  /// [extraWait] is added to the wait for the answer and [maxWait] caps it.
  /// [onSent] hears how the request left the radio, by flood or along a
  /// saved path. With [asItIs] the radio's route is left as it is, whatever
  /// was chosen for the server: for a caller that has just seen to it.
  Future<LoginResult> login(
    PublicKey server,
    String password, {
    bool asItIs = false,
    Duration extraWait = Duration.zero,
    Duration? maxWait,
    void Function(SentReply sent)? onSent,
  }) async {
    final prefix = server.prefix();
    final reply = _session.pushes
        .where(
          (p) => switch (p) {
            LoginSucceeded(:final serverPrefix) ||
            LoginFailed(
              :final serverPrefix,
            ) => _sameBytes(serverPrefix, prefix),
            _ => false,
          },
        )
        .first;
    // If sending fails or the link drops, nobody awaits this; don't let
    // its error go unhandled.
    reply.ignore();
    final sent = await _toNode(
      server,
      SendLogin(server: server, password: password),
      asItIs: asItIs,
    );
    onSent?.call(sent);
    var wait = _replyWait(sent) + extraWait;
    if (maxWait != null && wait > maxWait) wait = maxWait;
    try {
      final push = await reply.timeout(wait);
      return switch (push) {
        LoginSucceeded() => LoggedIn(
          ServerRole.from(push),
          serverTime: push.serverTime,
        ),
        _ => const LoginRefused(),
      };
    } on TimeoutException {
      return const LoginNoReply();
    }
  }

  /// Sends a trace along [hops] and waits for it to come back. Null if it
  /// doesn't return in time, which usually means a hop is out of reach.
  ///
  /// [acceptWithin] is how long the radio may take to say it sent it.
  Future<TraceData?> trace(
    List<List<int>> hops, {
    required int hashBytes,
    Duration? acceptWithin,
  }) async {
    final tag = math.Random().nextInt(0x7FFFFFFF) + 1;
    final reply = _session.pushes
        .where((p) => p is TraceData && p.tag == tag)
        .first;
    reply.ignore();
    final sent = await _session.request<SentReply>(
      SendTracePath(tag: tag, hops: hops, hashBytes: hashBytes),
      timeout: acceptWithin,
    );
    try {
      return await reply.timeout(_replyWait(sent)) as TraceData;
    } on TimeoutException {
      return null;
    }
  }

  Future<void> logout(PublicKey server) => _session.run(Logout(server));

  /// Asks a repeater or room server for its status. Null if it doesn't
  /// answer in time. [onSent] hears how the request left the radio and how
  /// long the answer is waited for.
  Future<ServerStatus?> requestStatus(
    PublicKey server, {
    void Function(SentReply sent, Duration wait)? onSent,
  }) async {
    final prefix = server.prefix();
    final reply = _session.pushes
        .where((p) => p is StatusResponse && _sameBytes(p.serverPrefix, prefix))
        .first;
    reply.ignore();
    final sent = await _toNode(server, SendStatusRequest(server));
    final wait = _replyWait(sent);
    onSent?.call(sent, wait);
    try {
      final push = await reply.timeout(wait) as StatusResponse;
      return ServerStatus.parse(push.data);
    } on TimeoutException {
      return null;
    }
  }

  Future<List<LppReading>?>? _pendingSelfTelemetry;

  /// Asks [node] for its sensor readings, or the connected radio itself
  /// when [node] is null, and stores the reply in the telemetry history.
  /// Null if nothing arrives in time. Repeaters and rooms only answer after
  /// a login.
  Future<List<LppReading>?> requestTelemetry([PublicKey? node]) async {
    if (node == null) {
      // Coalesce concurrent self-requests: the auto-call in start() and an
      // explicit call both subscribe to the same broadcast stream with .first
      // and would each capture the same push — share the in-flight future.
      return _pendingSelfTelemetry ??= _fetchSelfTelemetry().whenComplete(
        () => _pendingSelfTelemetry = null,
      );
    }
    final key = _requireKey();
    final prefix = node.prefix();
    final reply = _session.pushes
        .where(
          (p) => p is TelemetryResponse && _sameBytes(p.nodePrefix, prefix),
        )
        .first;
    reply.ignore();
    final sent = await _toNode(node, SendTelemetryRequest(node));
    try {
      final push = await reply.timeout(_replyWait(sent)) as TelemetryResponse;
      await _store.saveTelemetry(key, node.hex, push.data);
      return decodeLpp(push.data);
    } on TimeoutException {
      return null;
    }
  }

  Future<List<LppReading>?> _fetchSelfTelemetry() async {
    final key = _requireKey();
    final nodeKey = PublicKey.fromHex(key);
    final prefix = nodeKey.prefix();
    final reply = _session.pushes
        .where(
          (p) => p is TelemetryResponse && _sameBytes(p.nodePrefix, prefix),
        )
        .first;
    reply.ignore();
    // The radio answers itself with the push alone, no sent reply.
    await _session.sendOnly(const SendTelemetryRequest());
    try {
      final push = await reply.timeout(selfTelemetryWait) as TelemetryResponse;
      await _store.saveTelemetry(key, nodeKey.hex, push.data);
      return decodeLpp(push.data);
    } on TimeoutException {
      return null;
    }
  }

  /// Sends a console command to a server you're logged in to as admin. The
  /// reply arrives as console text in the same thread. Returns the stored
  /// command's id.
  Future<int> sendCommand(
    PublicKey server,
    String command, {
    DateTime? now,
    TextType type = TextType.cliData,
  }) async {
    final key = _requireKey();
    _checkDirectText(command);
    final sentAt = _seconds(now);
    final id = await _store.saveOutgoing(
      key,
      thread: Threads.direct(server.hex),
      // A password or key goes out, but is not kept.
      body: withoutSecret(command),
      sentAt: sentAt,
      textType: TextType.cliData.value,
    );
    try {
      final sent = await _toNode(
        server,
        SendTextMessage(
          recipient: server,
          text: command,
          timestamp: sentAt,
          type: type,
        ),
      );
      if (!_commandsSent.isClosed) {
        _commandsSent.add((server: server.hex, text: command, sentAt: sentAt));
      }
      await _store.markSent(id, flooded: sent.flooded);
    } on RadioRequestException {
      await _store.markFailed(id);
      rethrow;
    }
    return id;
  }

  /// How long to wait for a server's reply: the radio's own estimate plus
  /// time for the server to answer, within sensible bounds.
  Duration _replyWait(SentReply sent) => Duration(
    milliseconds: (sent.timeoutMs * 2 + serverReplyGrace.inMilliseconds).clamp(
      serverReplyFloor.inMilliseconds,
      60000,
    ),
  );

  /// Sends to a channel slot and stores it. Channel messages have no ack, so
  /// they end at sent.
  ///
  /// With [region] the post is scoped to it, and only repeaters allowing
  /// that region pass it on. If the radio can't scope, it still goes out,
  /// unscoped.
  ///
  /// With [area] (experimental) the post is limited to those circles. It
  /// never goes out any wider: firmware that can't do it refuses the post,
  /// and it is left failed. [region] and [signed] aren't used with an area,
  /// because a signature is a packet of its own that would go everywhere.
  ///
  /// If the link goes first it is marked failed, or with [waitIfGone] waits
  /// for the radio to come back. A post with an area never waits.
  ///
  /// Is [slot] one of [unreadSlots], the radio is asked about it first. While
  /// it stays silent the post waits in the chat with [waitIfGone], and this
  /// returns; else it fails with [RadioSlotUnread]. One whose channel isn't
  /// there any more is held, and this throws [RadioChannelMoved]. What
  /// belongs to someone's safety, by its words or with [safety], goes at
  /// once.
  ///
  /// With [safety], [channelKey] is the channel it is for. It goes to wherever
  /// the radio has that one now, whatever is in [slot]. Without [keepFailed]
  /// a post that the radio refuses leaves nothing in the chat.
  Future<int> sendChannel(
    int slot,
    String text, {
    DateTime? now,
    String? region,
    bool signed = false,
    List<AreaCircle>? area,
    bool compress = true,
    bool waitIfGone = false,
    int? replyTo,
    bool safety = false,
    List<int>? channelKey,
    bool keepFailed = true,
  }) async {
    final urgent = safety || isSafetyText(text);
    // What is typed into a chat is meant for the channel it shows.
    if (safety) slot = await _slotForCall(slot, channelKey);
    final sentAt = _seconds(now);
    final inArea = area != null;
    // Signed posts go out as written, so any app can check them.
    final wire = compress && (!signed || inArea)
        ? await _onAir(Threads.channel(slot), text)
        : text;
    // Circles go out with the text, so they take room from it.
    final room = maxChannelTextBytes - (inArea ? areaTextCost(area.length) : 0);
    if (utf8.encode(wire).length > room) {
      throw ArgumentError.value(text, 'text', 'longer than $room bytes');
    }
    final plain = SendChannelText(channel: slot, text: wire, timestamp: sentAt);
    final thread = Threads.channel(slot);
    if (inArea) {
      final limited = SendChannelTextInArea(
        channel: slot,
        text: wire,
        timestamp: sentAt,
        circles: area,
      );
      return _send(
        thread,
        text,
        sentAt,
        limited,
        false,
        area: area,
        replyTo: replyTo,
        (id) async {
          if (!urgent) await _slotRead(slot);
          await _sendInArea(limited);
          await _store.markSent(id);
          _tellPosted(id, inArea: true);
          await _store.forgetAreas([id]);
        },
      );
    }
    return _send(
      thread,
      text,
      sentAt,
      plain,
      waitIfGone,
      replyTo: replyTo,
      keepFailed: keepFailed,
      (id) async {
        if (!urgent) await _slotRead(slot);
        await _post(id, plain, text, region: region, signed: signed);
      },
    );
  }

  /// Posts [text] to channel [slot] without keeping it in the chat, for the
  /// many short pings of a wardrive. Returns the time it carries, by which
  /// its echoes are known. Throws when the radio doesn't take it.
  Future<int> postPing(
    int slot,
    String text, {
    String? region,
    DateTime? now,
  }) async {
    final sentAt = _seconds(now);
    await _slotRead(slot);
    await _runIn(
      region,
      SendChannelText(channel: slot, text: text, timestamp: sentAt),
    );
    return sentAt;
  }

  /// Puts channel message [id] on the air. [text] is it before compression.
  Future<void> _post(
    int id,
    SendChannelText command,
    String text, {
    String? region,
    bool signed = false,
  }) async {
    if (await _runIn(region, command)) {
      await _store.setMessageRegion(id, region!);
    }
    await _store.markSent(id);
    _tellPosted(id, inArea: false);
    // The post is out. Signing follows on its own, so it never holds up an
    // SOS, and a failed signature can't make the post look unsent.
    if (signed) _signLater(id, command.channel, command.timestamp, text);
  }

  /// Sends [command] in [region], or to the whole mesh without one. The
  /// session keeps everything else out of the region: direct messages and
  /// SOS must never pick it up. Says whether the radio took the region.
  Future<bool> _runIn(String? region, RadioCommand command) async {
    if (region == null) {
      await _session.run(command);
      return false;
    }
    await _noteRegionUse();
    return _session.runInRegion(command, regionKey(region));
  }

  /// The link or the app can go before a region is cleared, so the next
  /// connection clears it first.
  Future<void> _noteRegionUse() async {
    if (_regionNoted) return;
    await _store.saveSetting(_regionLeftKey(_requireKey()), 'on');
    _regionNoted = true;
  }

  /// Whether the radio can send in a region. Asked once for each connection,
  /// by telling it to be in none, as it always is between two messages. Null
  /// when it didn't say.
  Future<bool?> knowsRegions() async {
    if (_knowsRegions case final known?) return known;
    try {
      await _session.run(const SetFloodScope(null));
      return _knowsRegions = true;
    } on RadioRejected catch (e) {
      if (e.code != RadioErrorCode.unsupportedCommand) return null;
      return _knowsRegions = false;
    } on RadioRequestException {
      return null;
    }
  }

  bool? _knowsRegions;

  bool _regionNoted = false;

  static String _regionLeftKey(String key) => 'region_left:$key';

  /// Takes the radio out of a region an earlier connection may have left it
  /// in.
  Future<void> _clearLeftRegion(String key) async {
    if (await _store.setting(_regionLeftKey(key)) == null) return;
    try {
      await _session.run(const SetFloodScope(null));
    } on RadioRejected {
      // It doesn't know regions, so it is in none.
    } on RadioTimeout {
      return; // Tried again on the next connection.
    }
    await _store.removeSetting(_regionLeftKey(key));
  }

  void _signLater(int id, int slot, int sentAt, String text) => unawaited(
    _signPost(id, slot, sentAt, text).catchError((Object e) {
      if (!_errors.isClosed) _errors.add(e);
    }),
  );

  /// Sends an area-limited post, and remembers whether the firmware knows
  /// how.
  Future<void> _sendInArea(SendChannelTextInArea command) async {
    try {
      await _session.run(command);
      _areaSupport = AreaSupport.supported;
    } on RadioRejected catch (e) {
      if (e.code == RadioErrorCode.unsupportedCommand) {
        _areaSupport = AreaSupport.unsupported;
      }
      rethrow;
    }
  }

  void _tellPosted(int id, {required bool inArea}) {
    if (!_posted.isClosed) _posted.add((id: id, inArea: inArea));
  }

  /// Each channel post kept in the chat, at the moment it went out, and
  /// whether it was limited to an area. Photos aren't told of.
  Stream<({int id, bool inArea})> get posted => _posted.stream;

  AreaSupport? _areaSupport;

  /// Whether the radio's firmware can limit posts to an area. Asked once
  /// per connection; [AreaSupport.unknown] if the radio didn't answer.
  Future<AreaSupport> areaSupport() async {
    if (_areaSupport case final known?) return known;
    try {
      await _session.request<AreaRegionReply>(const GetAreaRegion());
      return _areaSupport = AreaSupport.supported;
    } on RadioRejected catch (e) {
      if (e.code == RadioErrorCode.unsupportedCommand) {
        return _areaSupport = AreaSupport.unsupported;
      }
      return AreaSupport.unknown;
    } on RadioRequestException {
      return AreaSupport.unknown;
    }
  }

  /// The region name area-limited messages go out in: empty for the
  /// firmware's own, null on firmware without area limits.
  Future<String?> areaRegion() async {
    try {
      return (await _session.request<AreaRegionReply>(const GetAreaRegion()))
          .name;
    } on RadioRequestException {
      return null;
    }
  }

  Future<void> setAreaRegion(String name) => _session.run(SetAreaRegion(name));

  /// The circles that lead from this radio to a place, as the radio plans
  /// them. Nothing goes on the air. Null when it can't: the firmware doesn't
  /// know how, or didn't answer.
  Future<AreaRoute?> planCorridor({
    required double latitude,
    required double longitude,
    bool wide = false,
  }) async {
    try {
      return await _session.request<AreaRoute>(
        PlanAreaRoute(latitude: latitude, longitude: longitude, wide: wide),
      );
    } on RadioRequestException {
      return null;
    }
  }

  /// Circles that lead from this radio to a place, or null when the radio
  /// can't plan them.
  Future<List<AreaCircle>?> planAreaRoute({
    required double latitude,
    required double longitude,
    bool wide = false,
  }) async {
    final route = await planCorridor(
      latitude: latitude,
      longitude: longitude,
      wide: wide,
    );
    return route == null || route.circles.isEmpty ? null : route.circles;
  }

  /// Stops syncing. No ack can arrive without the radio, so direct messages
  /// still without one are given up on, or wait for the radio if they were
  /// sent to.
  Future<void> stop() async {
    _stopped = true;
    // The rest goes out with the next connection, or says it didn't go.
    final left = _queue.values.where((job) => job.pending).toList();
    _queue.keys.toList().forEach(_unqueue);
    _storedRest?.cancel();
    _slotCheck?.cancel();
    _contactRefresh?.cancel();
    for (final s in _subscriptions) {
      await s.cancel();
    }
    _subscriptions.clear();
    await _work;
    final unconfirmed = _outbox.values.toList();
    for (final job in unconfirmed) {
      await _fail(job, gone: true);
    }
    for (final job in left) {
      await (job.waitIfGone
          ? _store.markWaiting(job.id)
          : _store.markFailed(job.id));
    }
    // Not waited for: a screen that is out of sight pauses its listening, and
    // closing would only be done once it is back.
    unawaited(_retryingChanges.close());
    unawaited(_queuedChanges.close());
    unawaited(_unreadSlotChanges.close());
    unawaited(_contactsFullChanges.close());
    await _posted.close();
    await _incoming.close();
    await _commandsSent.close();
    await _errors.close();
  }

  /// [text] as it goes on the air in [thread]: SMAZ-compressed when the
  /// chat has compression on and that makes it shorter.
  Future<String> _onAir(String thread, String text) async =>
      await _store.setting(smazSetting(_requireKey(), thread)) == 'on'
      ? smazWrap(text)
      : text;

  Future<int> _send(
    String thread,
    String text,
    int sentAt,
    RadioCommand command,
    bool waitIfGone,
    Future<void> Function(int id) transmit, {
    List<AreaCircle>? area,
    int? replyTo,
    bool keepFailed = true,
  }) async {
    final key = _requireKey();
    // Encode first so a message too long for the radio is refused before
    // anything is stored.
    command.encode();
    final id = await _store.saveOutgoing(
      key,
      thread: thread,
      body: text,
      sentAt: sentAt,
      area: area,
      replyTo: replyTo,
    );
    try {
      await transmit(id);
    } on RadioRequestException catch (e) {
      if (!keepFailed) {
        await _store.deleteMessages([id]);
        rethrow;
      }
      await _notSent(id, waitIfGone: waitIfGone, error: e);
      // The chat says that it waits, and the outbox sends it.
      if (waitIfGone && e is RadioSlotUnread) return id;
      rethrow;
    }
    return id;
  }

  /// Sends the grey photo [jpeg] to channel [slot], in [region] if one is
  /// given: a caption post first, then the pieces, at least [gap] apart so
  /// they don't crowd the channel. The photo is stored here too, so it
  /// shows in this chat, as going out until the last piece is.
  ///
  /// [hold] is asked before every packet; once it gives a reason the photo
  /// stops and this throws [PhotoStopped]. One that stops partway, for that
  /// or anything else, is marked failed, and [resend] sends the rest. A
  /// network scan is waited out.
  Future<void> sendPhoto(
    int slot,
    Uint8List jpeg, {
    required PhotoHold hold,
    String? region,
    Duration gap = photoGap,
  }) {
    final id = newPhotoId();
    return _sendNewPhoto(
      slot,
      id: id,
      caption: photoCaption(id),
      colour: false,
      pieces: photoChunks(id, jpeg),
      region: region,
      hold: hold,
      gap: gap,
    );
  }

  /// Like [sendPhoto] for a colour photo from `encodeColourPhoto`, with a
  /// piece more that makes up for a lost one when [recovery] is set.
  Future<void> sendColourPhoto(
    int slot,
    Uint8List stream, {
    required PhotoHold hold,
    bool recovery = true,
    String? region,
    Duration gap = photoGap,
  }) {
    final id = newPhotoId();
    return _sendNewPhoto(
      slot,
      id: id,
      caption: colourCaption(id),
      colour: true,
      pieces: colourPieces(id, stream, recovery: recovery),
      region: region,
      hold: hold,
      gap: gap,
    );
  }

  /// The least time between two pieces of a photo.
  static const photoGap = Duration(milliseconds: 1500);

  /// How long a photo waits for the radio to come back from a scan.
  static const photoScanWait = Duration(minutes: 30);

  Future<List<int>?> _channelSecret(String key, int slot) async =>
      (await _store.channels(key))
          .where((c) => c.slot == slot)
          .firstOrNull
          ?.secret;

  Future<void> _sendNewPhoto(
    int slot, {
    required int id,
    required String caption,
    required bool colour,
    required List<Uint8List> pieces,
    required String? region,
    required PhotoHold hold,
    required Duration gap,
  }) async {
    final key = _requireKey();
    final secret = await _channelSecret(key, slot);
    if (secret == null) throw ArgumentError.value(slot, 'slot', 'no channel');
    if (hold() case final why?) throw PhotoStopped(why);
    final message = await _store.saveOutgoing(
      key,
      thread: Threads.channel(slot),
      body: caption,
      sentAt: _seconds(null),
    );
    final file = photoFileKey(secret, id, colour: colour);
    for (final piece in pieces) {
      final p = (colour ? parseColourPiece : parsePhotoChunk)(piece)!;
      await _store.savePhotoChunk(key, file, p.index, p.count, p.data);
    }
    await _setPhotoLeft(key, message, (
      done: 0,
      pieces: pieces.length,
      count: pieces.last[pieceCountAt],
    ));
    await _sendPhotoPost(message, region: region, hold: hold, gap: gap);
  }

  Future<void> _photoTurn = Future.value();

  /// Sends what is left of the photo whose caption is message [id], one
  /// photo at a time. The message is sent once all of it is out, and failed
  /// when it stops before that.
  Future<void> _sendPhotoPost(
    int id, {
    required String? region,
    required PhotoHold hold,
    required Duration gap,
  }) async {
    final before = _photoTurn;
    final turn = Completer<void>();
    _photoTurn = turn.future;
    await before;
    try {
      await _sendPhotoRest(id, region: region, hold: hold, gap: gap);
    } on Object {
      await _store.markFailed(id);
      rethrow;
    } finally {
      turn.complete();
    }
  }

  Future<void> _sendPhotoRest(
    int id, {
    required String? region,
    required PhotoHold hold,
    required Duration gap,
  }) async {
    final key = _requireKey();
    final message = await _store.message(id);
    if (message == null) return; // Deleted while it waited.
    final slot = int.parse(message.thread.substring(2));
    final secret = await _channelSecret(key, slot);
    if (secret == null) throw StateError('the channel is gone');
    final colour = colourPhotoIdIn(message.body) != null;
    final photo = anyPhotoIdIn(message.body)!;
    // What was made here was stored first.
    final stored = [
      for (final c in await _store.photoChunks(
        key,
        photoFileKey(secret, photo, colour: colour),
      ))
        if (storedPiece(c.idx, c.count, c.data) case final p
            when p.variant == 0)
          p,
    ];
    var left = (await _photosLeft(key))[id];
    if (left == null) {
      // One that failed before there was a note of how far it came.
      final count = stored.firstOrNull?.count ?? 0;
      left = (
        done: 0,
        pieces: stored.where((p) => p.count == count).length,
        count: count,
      );
    }
    final (:done, :pieces, :count) = left;
    final data = {
      for (final p in stored)
        if (p.count == count) p.index: p.data,
    };
    if (pieces < 1 ||
        Iterable<int>.generate(pieces).any((i) => data[i] == null)) {
      throw StateError('the photo is no longer here');
    }

    // Runs [send] once the radio is there and nothing holds the photo up.
    // False when it was deleted meanwhile.
    Future<bool> next(RadioCommand command) async {
      while (true) {
        await _untilPhotoMayGo(hold);
        try {
          await _slotRead(slot);
        } on RadioAway {
          continue;
        }
        // Someone may have put another channel there in the meantime.
        final now = await _channelSecret(key, slot);
        if (now == null || !_sameBytes(now, secret)) {
          throw StateError('the channel is gone');
        }
        if (await _store.message(id) == null) return false;
        if (hold() case final why?) throw PhotoStopped(why);
        try {
          if (await _runIn(region, command) && command is SendChannelText) {
            await _store.setMessageRegion(id, region!);
          }
          return true;
        } on RadioAway {
          continue; // A scan began just now.
        }
      }
    }

    // [done] counts the caption too.
    if (done == 0) {
      final post = SendChannelText(
        channel: slot,
        text: await _onAir(message.thread, message.body),
        timestamp: message.sentAt,
      );
      if (!await next(post)) return _setPhotoLeft(key, id, null);
      await _setPhotoLeft(key, id, (done: 1, pieces: pieces, count: count));
    }
    for (var i = math.max(done - 1, 0); i < pieces; i++) {
      final piece = photoPiece(photo, i, count, data[i]!, colour: colour);
      // Some radios keep still after a packet for as long as it took. Going
      // any faster would fill up the radio's own queue, and whatever is
      // sent next, an SOS too, would wait behind that.
      final airtime = loraAirtime(
        channelDataPacketBytes(piece.length, region: region != null),
        _radio!.self,
      );
      final wait = gap == Duration.zero
          ? gap
          : airtime * 2 + const Duration(milliseconds: 500);
      await Future<void>.delayed(wait > gap ? wait : gap);
      final sent = await next(
        SendChannelData(
          channel: slot,
          dataType: signedPostDataType,
          payload: piece,
        ),
      );
      if (!sent) return _setPhotoLeft(key, id, null);
      await _setPhotoLeft(
        key,
        id,
        i + 1 == pieces ? null : (done: i + 2, pieces: pieces, count: count),
      );
    }
    await _store.markSent(id);
  }

  /// Waits until the radio is back from a scan, or throws when [hold] stops
  /// the photo or it takes too long.
  Future<void> _untilPhotoMayGo(PhotoHold hold) async {
    const step = Duration(seconds: 5);
    for (var waited = Duration.zero; ; waited += step) {
      if (hold() case final why?) throw PhotoStopped(why);
      if (_stopped || _session.isClosed) throw const RadioDisconnected();
      if (_session.away == null) return;
      if (waited >= photoScanWait) throw const RadioAway();
      await _session.untilHome(step);
    }
  }

  static String _photosLeftKey(String key) => 'photos_left:$key';

  /// How far the photos went that aren't all out, by message id.
  Future<Map<int, _PhotoLeft>> _photosLeft(String key) async =>
      _decodePhotosLeft(await _store.setting(_photosLeftKey(key)));

  static Map<int, _PhotoLeft> _decodePhotosLeft(String? raw) {
    if (raw == null) return {};
    try {
      return {
        for (final e in (jsonDecode(raw) as Map<String, Object?>).entries)
          if (e.value case [final int done, final int pieces, final int count])
            int.parse(e.key): (done: done, pieces: pieces, count: count),
      };
    } on Object {
      return {};
    }
  }

  /// Unfinished photos remembered; of older ones, all of it goes again.
  static const _photosLeftKept = 50;

  Future<void> _setPhotoLeft(String key, int id, _PhotoLeft? left) =>
      _store.changeSetting(_photosLeftKey(key), (raw) {
        final all = _decodePhotosLeft(raw)..remove(id);
        if (left != null) all[id] = left;
        final kept = all.entries.skip(
          math.max(all.length - _photosLeftKept, 0),
        );
        return kept.isEmpty
            ? null
            : jsonEncode({
                for (final MapEntry(:key, value: l) in kept)
                  '$key': [l.done, l.pieces, l.count],
              });
      });

  /// Has the radio sign [data] with its own key.
  Future<Uint8List> sign(List<int> data) async {
    final start = await _session.request<SignStartReply>(const SignStart());
    if (data.length > start.maxLength) {
      throw ArgumentError.value(
        data.length,
        'data',
        'longer than the ${start.maxLength} bytes the radio signs',
      );
    }
    for (var i = 0; i < data.length; i += 128) {
      final end = math.min(i + 128, data.length);
      await _session.run(SignData(data.sublist(i, end)));
    }
    return (await _session.request<SignatureReply>(const SignFinish()))
        .signature;
  }

  Future<void> _signPost(int id, int slot, int sentAt, String text) async {
    final radio = _radio;
    if (radio == null) return;
    final channel = [
      for (final c in await _store.watchChannels(radio.key).first)
        if (c.slot == slot) c,
    ].firstOrNull;
    if (channel == null) return;
    final signature = await sign(
      signedBytes(
        channelSecret: channel.secret,
        sentAt: sentAt,
        post: '${radio.self.name}: $text',
      ),
    );
    await _session.run(
      SendChannelData(
        channel: slot,
        dataType: signedPostDataType,
        payload: encodePostSignature((
          sentAt: sentAt,
          signer: radio.self.publicKey.bytes,
          signature: signature,
        )),
      ),
    );
    await _store.setSignature(id, radio.self.publicKey.hex, valid: true);
  }

  /// Signatures that arrived before their post, by `slot:sentAt`.
  final _pendingSignatures = <String, PostSignature>{};

  /// How many regions and signatures are kept for posts still to come.
  /// Only tests ask.
  int get keptForPosts => _heardRegions.length + _pendingSignatures.length;

  Future<void> _checkSignature(String key, int slot, PostSignature s) async {
    final post = await _store.channelPostAt(key, slot, s.sentAt);
    if (post == null) {
      _pendingSignatures['$slot:${s.sentAt}'] = s;
      if (_pendingSignatures.length > 64) {
        _pendingSignatures.remove(_pendingSignatures.keys.first);
      }
      return;
    }
    final channel = [
      for (final c in await _store.watchChannels(key).first)
        if (c.slot == slot) c,
    ].firstOrNull;
    if (channel == null) return;
    final text = post.senderName == null
        ? post.body
        : '${post.senderName}: ${post.body}';
    final valid = verifyPostSignature(
      s,
      signedBytes(channelSecret: channel.secret, sentAt: s.sentAt, post: text),
    );
    await _store.setSignature(post.id, toHex(s.signer), valid: valid);
  }

  /// Remembers which region a heard post was in, so the message can be
  /// tagged when the radio hands it over.
  Future<void> _noteRegion(String key, RxLog log) async {
    final named = scopedPost(log.packet, await recognisedRegions(_store));
    // A region nobody here has a name for is still shown as regional.
    final post = named == null
        ? regionalPost(log.packet)
        : (channelHash: named.channelHash, payload: named.payload);
    if (post == null) return;
    for (final channel in await _store.watchChannels(key).first) {
      if (sha256.convert(channel.secret).bytes.first != post.channelHash) {
        continue;
      }
      final time = channelPostTime(post.payload, channel.secret);
      if (time == null) continue;
      _heardRegions['${channel.slot}:$time'] =
          named?.region ?? unknownRegionMark;
      if (_heardRegions.length > 64) {
        _heardRegions.remove(_heardRegions.keys.first);
      }
    }
  }

  void _handle(Object event) {
    final key = _radio?.key;
    if (key == null) {
      _early.add(event);
      return;
    }
    // Store writes run one after another so acks never overtake the message
    // they confirm.
    _work = _work.then((_) => _apply(key, event)).catchError(_errors.add);
  }

  Future<void> _apply(String key, Object event) async {
    switch (event) {
      // Ordinary posts are told apart without waiting for anything.
      case ChannelMessage()
          when openCheckInTextId(event.senderAndBody.body) != null &&
              await openCheckIns.alreadyShown(key, event):
        // The text twin of a check-in that is already in the chat. What
        // was kept for it must not wait for a message that never comes.
        _heardRegions.remove('${event.channel}:${event.timestamp}');
        _pendingSignatures.remove('${event.channel}:${event.timestamp}');
      case ChannelMessage()
          when isOwnPing != null && await isOwnPing!(key, event):
        _heardRegions.remove('${event.channel}:${event.timestamp}');
      case ContactMessage() || ChannelMessage():
        final stored = await _store.saveIncoming(
          key,
          event as ReplyFrame,
          region: event is ChannelMessage
              ? _heardRegions.remove('${event.channel}:${event.timestamp}')
              : null,
          judge: judge,
        );
        if (stored != null) _stored(stored);
        if (event is ChannelMessage) {
          final waiting = _pendingSignatures.remove(
            '${event.channel}:${event.timestamp}',
          );
          if (waiting != null) {
            await _checkSignature(key, event.channel, waiting);
          }
        }
      case ChannelData(:final channel, :final dataType, :final payload)
          when dataType == signedPostDataType &&
              (parsePhotoChunk(payload) ?? parseColourPiece(payload)) != null:
        final grey = parsePhotoChunk(payload);
        final c = grey ?? parseColourPiece(payload)!;
        final secret = await _channelSecret(key, channel);
        if (secret == null) break;
        final file = photoFileKey(secret, c.id, colour: grey == null);
        await _store.savePhotoChunk(key, file, c.index, c.count, c.data);
      case ChannelData(:final channel, :final dataType, :final payload)
          when dataType == signedPostDataType:
        final s = decodePostSignature(payload);
        if (s != null) await _checkSignature(key, channel, s);
      case ChannelData(:final dataType) when dataType == openCheckInDataType:
        final stored = await openCheckIns.heard(key, event, judge: judge);
        if (stored != null) _stored(stored);
      case final RxLog log:
        await _noteRegion(key, log);
      case NewAdvert(:final contact):
        // The radio only sends this for nodes it did NOT add, so it belongs
        // in "heard nearby", not in the contact list.
        await _store.saveDiscovered(key, contact);
      case ContactsFull():
        _setContactsFull(true);
      case ContactDeleted(:final publicKey):
        _setContactsFull(false);
        await _store.removeContact(key, publicKey);
      case SendConfirmed(:final ackCode, :final roundTripMs):
        await _delivered(key, ackCode, roundTripMs);
      case TelemetryResponse():
        break; // Saved by requestTelemetry(); nothing to do here.
      case AdvertHeard() || PathUpdated():
        _scheduleContactRefresh();
    }
  }

  void _scheduleContactRefresh() {
    _contactRefresh?.cancel();
    _contactRefresh = Timer(contactRefreshDelay, () {
      _work = _work.then((_) => _syncContacts()).catchError(_errors.add);
    });
  }

  /// Reads every contact from the radio again. What changed is found by the
  /// radio's own clock, so after that was wrong, changes can be missing here.
  Future<void> readAllContacts() {
    final read = _work.then((_) => _readContacts());
    _work = read.onError((_, _) {});
    return read;
  }

  /// Reads the channels from the radio again, with the same care as on
  /// connecting: a channel that changed there is asked about.
  Future<void> readAllChannels() {
    final read = _work.then((_) async {
      final key = _requireKey();
      final (fetched, unread) = await _readChannels(key, channelSlots);
      await _noteChannelMismatches(key, fetched, channelSlots);
      await _holdMovedPosts(key, fetched);
      await _dropLostPhotos(key, [for (final c in fetched) c.secret]);
      await _saveChannels(key, fetched);
      _setUnreadSlots(unread);
    });
    _work = read.onError((_, _) {});
    return read;
  }

  Future<void> _syncContacts() async {
    final key = _requireKey();
    final since = (await _store.radio(key))?.contactsSince ?? 0;
    if (since == 0) return _readContacts();
    final list = await _session.fetchContacts(since: since);
    final known = {
      for (final c in await _store.contacts(key)) c.publicKey,
      for (final c in list.contacts) c.publicKey.hex,
    };
    final lost =
        list.cut || known.length < list.total - await _contactsShortBy();
    await _store.saveContacts(key, _upTo(list, sure: !lost), since: since);
    // Only the whole list shows what is missing.
    if (lost) await _readContacts();
  }

  /// Reads the whole contact list. One that is shorter than the radio says
  /// removes nobody here, and is asked for once more. Is the second the same,
  /// then nothing was lost on the way, and the radio just counts otherwise.
  Future<void> _readContacts() async {
    final key = _requireKey();
    bool whole(ContactList l) => !l.cut && l.contacts.length >= l.total;
    final list = await _session.fetchContacts();
    if (whole(list)) {
      await _store.saveContacts(key, _upTo(list, sure: true));
      await _noteShortBy(0);
      return;
    }
    if (!list.cut &&
        list.contacts.length == list.total - await _contactsShortBy()) {
      // As short as it always is, so nothing was lost on the way.
      await _store.saveContacts(key, _upTo(list, sure: true), complete: false);
      return;
    }
    await _store.saveContacts(key, _upTo(list, sure: false), complete: false);
    final again = await _session.fetchContacts();
    final first = {for (final c in list.contacts) c.publicKey.hex};
    final same =
        !list.cut &&
        !again.cut &&
        first.length == again.contacts.length &&
        again.contacts.every((c) => first.contains(c.publicKey.hex));
    await _store.saveContacts(
      key,
      _upTo(again, sure: same || whole(again)),
      complete: whole(again),
    );
    if (same || whole(again)) {
      await _noteShortBy(math.max(0, again.total - again.contacts.length));
    }
  }

  /// How many contacts the radio counts that it never sends. Kept, or every
  /// connection would read them all again to find out.
  Future<int> _contactsShortBy() async => _shortBy ??=
      int.tryParse(await _store.setting(_shortByKey(_requireKey())) ?? '') ?? 0;

  int? _shortBy;

  static String _shortByKey(String key) => 'contacts_short:$key';

  Future<void> _noteShortBy(int count) async {
    if (await _contactsShortBy() == count) return;
    final key = _shortByKey(_requireKey());
    await (count == 0
        ? _store.removeSetting(key)
        : _store.saveSetting(key, '$count'));
    _shortBy = count;
  }

  /// [list] to be stored. Unless it is [sure] that nothing of it was lost,
  /// the same is asked for again next time.
  static ContactSync _upTo(ContactList list, {required bool sure}) =>
      (contacts: list.contacts, newestModified: sure ? list.newestModified : 0);

  String _requireKey() {
    final key = _radio?.key;
    if (key == null) throw StateError('MeshSync.start() has not finished');
    return key;
  }

  static int _seconds(DateTime? now) =>
      (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
}

/// A direct message on its way: what was sent, and how often.
final class _DirectSend {
  _DirectSend({
    required this.to,
    required this.text,
    required this.sentAt,
    required this.safety,
    this.attempt = 0,
    this.waitIfGone = false,
    this.gap,
    this.automatic = false,
    this.usefulFor,
  }) : before = attempt;

  final PublicKey to;
  final String text;

  /// The time it carries: when its turn came, if it had to wait for one.
  int sentAt;

  /// Set for one that was written without a radio and goes out by itself:
  /// the least time until the next of those.
  final Duration? gap;

  /// Whether nobody wrote it, and how long it may wait for its turn.
  final bool automatic;
  final Duration? usefulFor;

  /// While it waits for its turn: whether that can be read from the store,
  /// and whether it says "pending" there, as one does that won't wait for
  /// the radio.
  bool settled = true;
  bool pending = false;

  /// The way the last try went, for [AnswerTimes], and how long it had. Null
  /// when nothing is to be learned from it.
  String? way;
  Duration waited = Duration.zero;

  /// The tries nobody confirmed.
  final missed = <({String way, int ms})>[];

  /// Whether to wait for the radio, rather than fail, when the link goes.
  final bool waitIfGone;
  late int id;

  /// Whether it belongs to someone's safety, and is tried at least as often
  /// as usual.
  final bool safety;

  /// Attempts sent in earlier rounds.
  int before;

  /// What the person chose for this contact.
  NodeRoute route = const NodeRoute.automatic();

  /// Whether it only goes along the route the person fixed.
  bool get keeps => route.mode == RouteMode.keep && !safety;

  /// How often this round tries.
  RetryPolicy tries = const RetryPolicy();

  /// The firmware carries attempts above 3 in two extra payload bytes, which
  /// a message near the length limit doesn't have room for.
  late final bool _long = utf8.encode(text).length > maxTextBytes - 2;

  /// The floods for a message that never had a route.
  late int _floodsAlone;

  /// Settles how often to try and which way, by [policy] and [chosen] as
  /// they are now.
  void plan(RetryPolicy policy, NodeRoute chosen) {
    route = chosen;
    final wanted = safety ? policy.forSafety : policy;
    // A call for help keeps all its tries. A copy still gets through where
    // nobody heard the first one.
    tries = _long && !safety ? wanted.forLong : wanted;
    _floodsAlone = _long && !safety
        ? math.min(wanted.floodAttempts, longMessageTries)
        : wanted.floodAttempts;
    if (safety) {
      // One try along a route, if there is one. All the others flood.
      tries = tries.withDirect(1);
    } else if (chosen.mode == RouteMode.keep) {
      tries = RetryPolicy(
        directAttempts: _long
            ? math.min(wanted.directAttempts, longMessageTries)
            : wanted.directAttempts,
        floodAttempts: 0,
        minWait: wanted.minWait,
        extraWait: wanted.extraWait,
      );
      _floodsAlone = 0;
    } else if (chosen.mode == RouteMode.flood) {
      // Should the radio take a route all the same, it is dropped again
      // after one try.
      tries = RetryPolicy(
        directAttempts: 1,
        floodAttempts: _floodsAlone,
        minWait: wanted.minWait,
        extraWait: wanted.extraWait,
      );
    }
  }

  /// Starts a new round, because the person chose another way meanwhile.
  void planAgain(RetryPolicy policy, NodeRoute chosen) {
    before = attempt;
    directs = 0;
    floods = 0;
    lastFlooded = false;
    plan(policy, chosen);
  }

  /// How many floods this round has: all of its tries, if there never was a
  /// route to spend some on.
  int get floodsAllowed => directs == 0 ? _floodsAlone : tries.floodAttempts;

  /// The most attempts this can come to, as it looks now.
  int get mostTries {
    if (keeps) return before + tries.directAttempts;
    if (directs + floods == 0) {
      return before +
          (route.mode == RouteMode.flood ? 0 : tries.directAttempts) +
          tries.floodAttempts;
    }
    if (!lastFlooded) {
      return before +
          math.max<int>(directs, tries.directAttempts) +
          tries.floodAttempts;
    }
    return before + directs + math.max<int>(floods, floodsAllowed);
  }

  /// Attempts sent so far, counting earlier rounds for a resend.
  int attempt;
  int directs = 0;
  int floods = 0;
  bool lastFlooded = false;
  Timer? timer;

  SendTextMessage command() => SendTextMessage(
    recipient: to,
    text: text,
    timestamp: sentAt,
    attempt: _attemptByte(),
  );

  int _attemptByte() {
    if (!_long) return attempt % 256;
    // With more tries than numbers, the ones along the route repeat among
    // themselves, so that the floods still have numbers nobody has heard.
    if (tries.directAttempts + tries.floodAttempts > longMessageTries &&
        directs > 0) {
      final half = math.min(tries.directAttempts, longMessageTries ~/ 2);
      final flooding = lastFlooded || directs >= tries.directAttempts;
      return flooding
          ? half + floods % (longMessageTries - half)
          : directs % half;
    }
    return attempt % longMessageTries;
  }
}

/// A post that was limited to an area can't go out again inside it, so it
/// didn't go out at all.
final class AreaLimitLost implements Exception {
  const AreaLimitLost();
}

/// Whether a radio's firmware supports area-limited posts.
enum AreaSupport { supported, unsupported, unknown }
