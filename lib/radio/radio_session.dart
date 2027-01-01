import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'link/radio_link.dart';
import 'protocol/codes.dart';
import 'protocol/commands.dart';
import 'protocol/contact.dart';
import 'protocol/frames.dart';

/// Why a command didn't get the reply it wanted.
sealed class RadioRequestException implements Exception {
  const RadioRequestException();
}

/// The radio answered with an error frame.
final class RadioRejected extends RadioRequestException {
  const RadioRejected(this.code);

  final RadioErrorCode code;

  @override
  String toString() => 'RadioRejected: ${code.name}';
}

/// The radio firmware was built without this feature.
final class RadioFeatureDisabled extends RadioRequestException {
  const RadioFeatureDisabled();
}

/// No reply arrived in time.
final class RadioTimeout extends RadioRequestException {
  const RadioTimeout(this.command);

  final RadioCommand command;

  @override
  String toString() => 'RadioTimeout: ${command.runtimeType}';
}

/// The radio replied with a frame of the wrong type.
final class RadioUnexpectedReply extends RadioRequestException {
  const RadioUnexpectedReply(this.reply);

  final ReplyFrame reply;

  @override
  String toString() => 'RadioUnexpectedReply: ${reply.runtimeType}';
}

/// The link closed before the reply came.
base class RadioDisconnected extends RadioRequestException {
  const RadioDisconnected();
}

/// The radio hasn't said which channel is in [slot], not now either, so
/// nothing may be done with that slot.
final class RadioSlotUnread extends RadioRequestException {
  const RadioSlotUnread(this.slot);

  final int slot;

  @override
  String toString() => 'RadioSlotUnread: $slot';
}

/// The radio turns out to have another channel in [slot] than the one this
/// was meant for.
final class RadioChannelMoved extends RadioRequestException {
  const RadioChannelMoved(this.slot);

  final int slot;

  @override
  String toString() => 'RadioChannelMoved: $slot';
}

/// Why the radio isn't on its own network.
enum AwayReason {
  /// A network scan has it on other people's networks.
  scanning,

  /// A scan was cut short, and the radio isn't known to be back yet.
  notBack,
}

/// Nothing goes out, because the radio is on someone else's network. For a
/// message that is the same as having no radio: it can wait for it.
final class RadioAway extends RadioDisconnected {
  const RadioAway();

  @override
  String toString() => 'The radio is on another network for a scan.';
}

/// What the radio said about itself when the session started.
typedef SessionStart = ({SelfInfo self, DeviceInfo device});

/// The contact list and the value to pass as `since` next time.
typedef ContactSync = ({List<RadioContact> contacts, int newestModified});

/// One answer to a question for the contacts. `total` is how many the radio
/// has in all, and `cut` says that the newest one it sent didn't arrive.
typedef ContactList = ({
  List<RadioContact> contacts,
  int newestModified,
  int total,
  bool cut,
});

/// Talks to one radio over a [RadioLink]. Commands go out one at a time, as
/// the firmware expects, and each reply is matched to the command in flight.
/// Pushes the radio sends on its own arrive on [pushes].
///
/// When the radio says messages are waiting, the session fetches them and
/// emits them on [messages], unless [autoSyncMessages] is false.
class RadioSession {
  RadioSession(
    this._link, {
    this.timeout = const Duration(seconds: 5),
    this.autoSyncMessages = true,
  }) {
    _subscription = _link.frames.listen(
      _onFrame,
      onDone: _onLinkClosed,
      onError: (Object _) => _onLinkClosed(),
    );
  }

  final RadioLink _link;
  final Duration timeout;

  /// Whether waiting messages are fetched as soon as the radio says so.
  bool autoSyncMessages;

  late final StreamSubscription<Object> _subscription;
  final _queue = Queue<_Request>();

  /// Commands that go before all others: see [urgently].
  final _urgent = Queue<_Request>();
  _Request? _current;

  /// The command going out in a region now, from setting the region until
  /// it is cleared again.
  _Regional? _regional;

  /// The radio didn't say that it left the last region, so it may still be
  /// in it. It is asked again before anything else goes on the air.
  bool _regionStuck = false;
  bool _closed = false;
  bool _syncing = false;

  /// Whether an answer was ever missed. It can still come, in the middle of
  /// something else, so answers are looked at more closely from then on.
  bool _lateAnswers = false;
  bool _syncAgain = false;

  final _pushes = StreamController<PushFrame>.broadcast();
  final _messages = StreamController<ReplyFrame>.broadcast();
  final _unhandled = StreamController<RadioFrame>.broadcast();
  final _received = StreamController<void>.broadcast();

  /// Notifications the radio sends without being asked.
  Stream<PushFrame> get pushes => _pushes.stream;

  /// Incoming direct messages, channel messages and channel datagrams, as
  /// [ContactMessage], [ChannelMessage] and [ChannelData].
  Stream<ReplyFrame> get messages => _messages.stream;

  /// Frames that couldn't be decoded, or replies nobody was waiting for.
  Stream<RadioFrame> get unhandled => _unhandled.stream;

  /// Emits whenever a frame arrives, whatever it says: a sign that the radio
  /// is still there.
  Stream<void> get received => _received.stream;

  bool get isClosed => _closed;

  AwayReason? _away;
  final _awayChanges = StreamController<AwayReason?>.broadcast();

  /// Why the radio isn't on its own network, or null when it is. While it
  /// isn't, whatever would go on the air throws [RadioAway], and during a
  /// scan so do changes to the radio's settings. Only what runs inside
  /// [whileAway] gets through.
  AwayReason? get away => _away;

  set away(AwayReason? reason) {
    if (_away == reason) return;
    _away = reason;
    if (!_awayChanges.isClosed) _awayChanges.add(reason);
  }

  /// [away] each time it changes.
  Stream<AwayReason?> get awayChanges => _awayChanges.stream;

  /// Waits until the radio is on its own network, [limit] at most. Says
  /// whether it is.
  Future<bool> untilHome(Duration limit) async {
    if (_away == null) return true;
    try {
      await _awayChanges.stream.firstWhere((r) => r == null).timeout(limit);
      return true;
    } on Object {
      return false; // too long, or the link is gone
    }
  }

  static const _awayPass = #radioAwayPass;

  /// Whether this runs inside [whileAway].
  static bool get isPassed => Zone.current[_awayPass] == true;

  /// Runs [body], whose commands go to the radio even while it is on
  /// another network: the scan's own, and calls for help. Keep [body] to
  /// just those, since everything it starts may do the same.
  static T whileAway<T>(T Function() body) =>
      runZoned(body, zoneValues: {_awayPass: true});

  static const _urgentPass = #radioUrgentPass;

  /// Runs [body], whose commands go before everything still waiting for the
  /// radio: calls for help. They wait only for the command the radio is busy
  /// with and, when that one is part of a post in a region, for the region
  /// to be cleared. A post that hasn't gone out by then follows after them.
  static T urgently<T>(T Function() body) =>
      runZoned(body, zoneValues: {_urgentPass: true});

  /// Runs [body] as if it was started on its own, outside [whileAway] and
  /// [urgently]. For work that a call for help sets off on its way, but that
  /// isn't part of it.
  static T plainly<T>(T Function() body) =>
      runZoned(body, zoneValues: {_awayPass: false, _urgentPass: false});

  bool _held(RadioCommand command) =>
      _away != null &&
      !isPassed &&
      (command.goesOnAir ||
          (_away == AwayReason.scanning && command.changesRadio));

  /// Sends [command] and completes with its single reply, typed as [T].
  /// Throws a [RadioRequestException] for errors, timeouts and wrong replies.
  Future<T> request<T extends ReplyFrame>(
    RadioCommand command, {
    Duration? timeout,
  }) async {
    final reply = await _enqueue(command, timeout, (reply, _) => true);
    if (reply is! T) throw RadioUnexpectedReply(reply);
    return reply;
  }

  /// Sends a command that the radio answers with OK.
  Future<void> run(RadioCommand command, {Duration? timeout}) =>
      request<OkReply>(command, timeout: timeout);

  /// Sends [command] in the region with [key]: sets it, sends, and clears it
  /// again, with nothing else in between, so that no other message picks the
  /// region up. Says whether the radio took the region; one that doesn't
  /// know regions sends to the whole mesh. Throws when [command] fails.
  Future<bool> runInRegion(RadioCommand command, Uint8List key) async {
    final (_, taken) = await requestInRegion<OkReply>(command, key);
    return taken;
  }

  /// As [runInRegion], for a command that the radio answers with a [T]
  /// rather than OK. Gives that answer, and whether the radio took the
  /// region.
  Future<(T, bool)> requestInRegion<T extends ReplyFrame>(
    RadioCommand command,
    Uint8List key,
  ) async {
    if (_closed) throw const RadioDisconnected();
    if (_held(command)) throw const RadioAway();
    final request = _Request(command, command.encode(), timeout, _anyReply);
    final job = request.regional = _Regional(request, key);
    (Zone.current[_urgentPass] == true ? _urgent : _queue).add(request);
    _pump();
    final reply = await request.completer.future;
    if (reply is! T) throw RadioUnexpectedReply(reply);
    return (reply, job.taken);
  }

  static bool _anyReply(ReplyFrame reply, _Request request) => true;

  /// Sends a command that gets no reply at all, such as [Reboot].
  Future<void> sendOnly(RadioCommand command) {
    if (_closed) return Future.error(const RadioDisconnected());
    if (_held(command)) return Future.error(const RadioAway());
    return _link.send(command.encode());
  }

  /// Opens the session: identifies the app, learns the firmware version, and
  /// sets the radio clock if it is behind [now].
  Future<SessionStart> start({
    String appName = 'NOTORYX Core',
    DateTime? now,
  }) async {
    final self = await request<SelfInfo>(AppStart(appName: appName));
    final device = await request<DeviceInfo>(const DeviceQuery());
    final seconds = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    await orWithout(() async {
      try {
        await run(SetDeviceTime(seconds));
      } on RadioRejected catch (e) {
        // The radio refuses to move its clock backwards; an ahead clock is
        // fine.
        if (e.code != RadioErrorCode.illegalArgument) rethrow;
      }
    });
    return (self: self, device: device);
  }

  /// How often something is asked before the answer counts as missed.
  static const _asks = 3;

  /// Runs [step], a part of setting up that the connection can do without.
  /// When the answer doesn't come it is asked for twice more, and then this
  /// gives false, as it does when the radio is too busy for it. A radio that answers nothing else either isn't there any
  /// more: then this throws [RadioTimeout] all the same.
  Future<bool> orWithout(Future<void> Function() step) async {
    for (var ask = 1; ; ask++) {
      try {
        await step();
        return true;
      } on RadioTimeout {
        if (ask < _asks) continue;
        await request<DeviceInfo>(const DeviceQuery());
        return false;
      } on RadioRejected catch (e) {
        // Busy with an older contact list, however long that was waited for.
        // It is there, so the rest goes on without this.
        if (e.code == RadioErrorCode.badState) return false;
        // It can be the answer to what was asked before.
        if (!_lateAnswers || ask >= _asks) rethrow;
      }
    }
  }

  /// Downloads the contact table, or only entries changed after [since].
  /// The timeout applies to each frame, so large tables don't time out.
  ///
  /// A radio that stalled can still be sending the list it was asked for
  /// before. What comes ahead of a list's own start is the rest of an older
  /// one and is left out, and while the radio says that it is still busy
  /// with that, it is asked again once it is through.
  Future<ContactList> fetchContacts({int? since}) async {
    for (var ask = 1; ; ask++) {
      int? total;
      final got = <String, RadioContact>{};
      try {
        final end = await _enqueue(GetContacts(since: since), null, (reply, _) {
          switch (reply) {
            case ContactsStart():
              total = reply.total;
              got.clear();
              return false;
            case ContactEntry(:final contact):
              if (total != null) got[contact.publicKey.hex] = contact;
              return false;
            case ContactsEnd():
              return total != null;
            default:
              return true;
          }
        });
        if (end is! ContactsEnd) throw RadioUnexpectedReply(end);
        final newest = got.values.fold(
          since ?? 0,
          (most, c) => c.lastModified > most ? c.lastModified : most,
        );
        return (
          contacts: got.values.toList(),
          newestModified: end.newestModified,
          total: total!,
          cut: end.newestModified > newest,
        );
      } on RadioRejected catch (e) {
        if (e.code != RadioErrorCode.badState || ask >= _asks) rethrow;
        _lateAnswers = true;
        await _oldListOver();
      }
    }
  }

  /// Waits until the radio has sent the rest of a contact list nobody waits
  /// for any more, or has been silent about it for [timeout].
  Future<void> _oldListOver() async {
    final over = Completer<void>();
    void done() {
      if (!over.isCompleted) over.complete();
    }

    var silence = Timer(timeout, done);
    final sub = _unhandled.stream.listen((frame) {
      if (frame is ContactsEnd) done();
      if (frame is ContactsStart || frame is ContactEntry) {
        silence.cancel();
        silence = Timer(timeout, done);
      }
    }, onDone: done);
    await over.future;
    silence.cancel();
    unawaited(sub.cancel());
  }

  /// Reads channel slots 0 to [count] - 1. Empty slots are included so slot
  /// numbers line up with list positions.
  ///
  /// A slot the radio doesn't answer about is asked for twice more. Is there
  /// still no answer, [onMissed] hears of it, and the slot is left out of the
  /// list: nobody knows what is in it. Without [onMissed], and when the radio
  /// answers nothing at all any more, this throws [RadioTimeout].
  Future<List<ChannelInfo>> fetchChannels(
    int count, {
    void Function(int slot)? onMissed,
  }) async {
    final channels = <ChannelInfo>[];
    var missed = 0;
    for (var i = 0; i < count; i++) {
      // With many missing, each costs no more than it has to.
      final asks = missed < _asks ? _asks : 1;
      var refusals = 0;
      for (var ask = 1; ; ask++) {
        try {
          channels.add(await request<ChannelInfo>(GetChannel(i)));
          break;
        } on RadioTimeout {
          if (ask < asks) continue;
          if (onMissed == null) rethrow;
          // Is it there at all?
          await request<DeviceInfo>(const DeviceQuery());
          missed++;
          onMissed(i);
          break;
        } on RadioRejected catch (e) {
          if (e.code != RadioErrorCode.notFound) rethrow;
          // A late answer to something else must not cut the list short.
          if (_lateAnswers && ++refusals < 2) continue;
          return channels;
        }
      }
    }
    return channels;
  }

  /// Takes what waits on the radio off it in the background, as when the
  /// radio says that something does.
  void collectMessages() => unawaited(_autoSync());

  /// Takes every queued message off the radio and emits each on [messages].
  /// Returns how many there were.
  Future<int> syncMessages() async {
    var count = 0;
    while (!_closed) {
      final reply = await request<ReplyFrame>(const SyncNextMessage());
      if (reply is NoMoreMessages) break;
      if (reply is ContactMessage ||
          reply is ChannelMessage ||
          reply is ChannelData) {
        _messages.add(reply);
        count++;
      } else {
        _unhandled.add(reply);
      }
    }
    return count;
  }

  Future<void> close() async {
    await _link.close();
    _onLinkClosed();
  }

  Future<ReplyFrame> _enqueue(
    RadioCommand command,
    Duration? timeout,
    bool Function(ReplyFrame reply, _Request request) isFinal,
  ) {
    if (_closed) return Future.error(const RadioDisconnected());
    if (_held(command)) return Future.error(const RadioAway());
    // Encode now so an invalid command fails here instead of jamming the queue.
    final frame = command.encode();
    final request = _Request(command, frame, timeout ?? this.timeout, isFinal);
    (Zone.current[_urgentPass] == true ? _urgent : _queue).add(request);
    _pump();
    return request.completer.future;
  }

  void _pump() {
    if (_current != null || _closed) return;
    if (_regional case final job?) {
      _nextOf(job);
    } else if (_urgent.isNotEmpty || _queue.isNotEmpty) {
      final waiting = _urgent.isNotEmpty ? _urgent : _queue;
      final next = waiting.first;
      if (_regionStuck &&
          next.command.goesOnAir &&
          next.regional == null &&
          !next.askedToLeave) {
        // Asked once for each, so a radio that stays silent about it can't
        // keep a call for help from going out.
        next.askedToLeave = true;
        _put(
          _Request.step(const SetFloodScope(null), timeout, (_, error) {
            _regionStuck = error is RadioTimeout;
          }),
        );
        return;
      }
      final request = waiting.removeFirst();
      if (request.regional case final job?) {
        _regional = job;
        _nextOf(job);
      } else {
        _put(request);
      }
    }
  }

  /// Sends the next command of [job], or goes on without it once it is done.
  void _nextOf(_Regional job) {
    switch (job.step) {
      case _RegionStep.set:
        _put(
          _Request.step(SetFloodScope(job.key), timeout, (reply, error) {
            job.taken = reply is OkReply;
            // Without a clear no, it may have been set all the same.
            job.mayBeSet = error is! RadioRejected;
            job.step = _RegionStep.send;
          }),
        );
      case _RegionStep.send when _urgent.isNotEmpty:
        // A call for help came: out of the region first, this one later.
        job.step = _RegionStep.clear;
        job.putBack = true;
        _nextOf(job);
      case _RegionStep.send:
        _put(job.request);
      case _RegionStep.clear when job.mayBeSet:
        _put(
          _Request.step(const SetFloodScope(null), timeout, (_, error) {
            // One more try when no answer came.
            _regionStuck = error is RadioTimeout;
            job.mayBeSet = _regionStuck && !job.clearedTwice;
            job.clearedTwice = true;
          }),
        );
      case _RegionStep.clear:
        _regional = null;
        if (job.putBack) {
          job.startOver();
          _queue.addFirst(job.request);
        } else {
          job.finish();
        }
        _pump();
    }
  }

  void _put(_Request request) {
    _current = request;
    request.restartTimer(() => _finish(error: RadioTimeout(request.command)));
    _link.send(request.frame).catchError((Object _) {
      if (_current == request) _finish(error: const RadioDisconnected());
    });
  }

  void _onFrame(List<int> bytes) {
    _received.add(null);
    final frame = decodeFrame(bytes);
    switch (frame) {
      case PushFrame():
        _pushes.add(frame);
        if (frame is MessagesWaiting && autoSyncMessages) _autoSync();
      case ReplyFrame():
        final request = _current;
        // Replies don't say what they answer, so a clock reading that comes
        // too late mustn't pass for the answer to the next command.
        final overdue =
            frame is CurrentTime && request?.command is! GetDeviceTime ||
            request != null && _lateAnswers && !_fits(frame, request.command);
        final message =
            frame is ContactMessage ||
            frame is ChannelMessage ||
            frame is ChannelData;
        if (message && request?.command is! SyncNextMessage) {
          // The radio has let go of it, so it is taken whenever it comes.
          _messages.add(frame);
        } else if (request == null || overdue) {
          _unhandled.add(frame);
        } else if (frame is ErrorReply) {
          _finish(error: RadioRejected(frame.code));
        } else if (frame is DisabledReply) {
          _finish(error: const RadioFeatureDisabled());
        } else if (request.isFinal(frame, request)) {
          _finish(reply: frame);
        } else {
          request.restartTimer(
            () => _finish(error: RadioTimeout(request.command)),
          );
        }
      case UnknownFrame() || MalformedFrame():
        _unhandled.add(frame);
    }
  }

  /// Whether [frame] can be the answer to [command], for the ones whose
  /// answer is easily known.
  static bool _fits(ReplyFrame frame, RadioCommand command) =>
      frame is ErrorReply ||
      frame is DisabledReply ||
      switch (command) {
        GetChannel(:final index) =>
          frame is ChannelInfo && frame.index == index,
        GetContacts() =>
          frame is ContactsStart ||
              frame is ContactEntry ||
              frame is ContactsEnd,
        SyncNextMessage() =>
          frame is NoMoreMessages ||
              frame is ContactMessage ||
              frame is ChannelMessage ||
              frame is ChannelData,
        DeviceQuery() => frame is DeviceInfo,
        _ =>
          frame is! ChannelInfo &&
              frame is! DeviceInfo &&
              frame is! ContactsStart &&
              frame is! ContactEntry &&
              frame is! ContactsEnd,
      };

  void _finish({ReplyFrame? reply, RadioRequestException? error}) {
    final request = _current;
    if (request == null) return;
    if (error is RadioTimeout) _lateAnswers = true;
    _current = null;
    request.cancelTimer();
    if (request.onDone case final onDone?) {
      onDone(reply, error);
    } else if (request.regional case final job?) {
      job
        ..reply = reply
        ..error = error
        ..step = _RegionStep.clear;
    } else {
      request.answer(reply, error);
    }
    _pump();
  }

  Future<void> _autoSync() async {
    if (_syncing) {
      // The sync under way may already have passed the new message, so go
      // round once more when it ends.
      _syncAgain = true;
      return;
    }
    _syncing = true;
    var failures = 0;
    try {
      do {
        _syncAgain = false;
        try {
          await syncMessages();
          failures = 0;
        } on RadioRequestException {
          if (_closed || ++failures > _maxSyncRetries) break;
          // Messages are still waiting on the radio; try again shortly
          // rather than leaving them there until the next push.
          _syncAgain = true;
          await Future<void>.delayed(_syncRetryDelay * failures);
        }
      } while (_syncAgain && !_closed);
    } finally {
      _syncing = false;
    }
  }

  static const _maxSyncRetries = 3;
  static const _syncRetryDelay = Duration(seconds: 2);

  void _onLinkClosed() {
    if (_closed) return;
    _closed = true;
    unawaited(_subscription.cancel());
    final current = _current, job = _regional;
    final waiting = [
      if (current?.regional == null && current?.onDone == null) ?current,
      ..._urgent,
      ..._queue,
    ];
    current?.cancelTimer();
    _current = null;
    _regional = null;
    _urgent.clear();
    _queue.clear();
    // One that was out already counts, even with its region not cleared.
    job?.finish();
    for (final request in waiting) {
      request.answer(null, const RadioDisconnected());
    }
    unawaited(_pushes.close());
    unawaited(_messages.close());
    unawaited(_unhandled.close());
    unawaited(_received.close());
    unawaited(_awayChanges.close());
  }
}

enum _RegionStep { set, send, clear }

/// A command that goes out in a region, and how far it is.
class _Regional {
  _Regional(this.request, this.key);

  final _Request request;
  final Uint8List key;

  _RegionStep step = _RegionStep.set;

  /// Whether the radio said yes to the region, and whether it may still be
  /// in it.
  bool taken = false;
  bool mayBeSet = false;
  bool clearedTwice = false;

  /// It has to wait for a call for help, and starts again after that.
  bool putBack = false;

  ReplyFrame? reply;
  RadioRequestException? error;

  void startOver() {
    step = _RegionStep.set;
    taken = mayBeSet = clearedTwice = putBack = false;
  }

  void finish() => request.answer(
    reply,
    error ?? (reply == null ? const RadioDisconnected() : null),
  );
}

typedef _OnDone = void Function(ReplyFrame? reply, RadioRequestException? e);

class _Request {
  _Request(this.command, this.frame, this.timeout, this.isFinal)
    : onDone = null;

  /// One the session sends for itself, on the way to something else.
  _Request.step(this.command, this.timeout, this.onDone)
    : frame = command.encode(),
      isFinal = RadioSession._anyReply;

  final RadioCommand command;
  final Uint8List frame;
  final Duration timeout;
  final bool Function(ReplyFrame reply, _Request request) isFinal;
  final _OnDone? onDone;
  _Regional? regional;

  /// Whether the radio was asked to leave a region just before this one.
  bool askedToLeave = false;
  final completer = Completer<ReplyFrame>();
  Timer? _timer;

  void answer(ReplyFrame? reply, RadioRequestException? error) => error == null
      ? completer.complete(reply)
      : completer.completeError(error);

  void restartTimer(void Function() onTimeout) {
    _timer?.cancel();
    _timer = Timer(timeout, onTimeout);
  }

  void cancelTimer() => _timer?.cancel();
}
