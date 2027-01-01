import 'dart:async';
import 'dart:math';

import '../radio/radio.dart';
import 'mesh_store.dart';

/// There's no known route to a node that only answers along one.
class NoRouteToNode implements Exception {
  const NoRouteToNode();

  @override
  String toString() => 'No route to that node is known yet.';
}

/// The nodes a repeater hears directly, newest first.
typedef NeighbourList = ({List<Neighbour> neighbours, int total});

/// Questions to other nodes, sent through the connected radio.
///
/// The radio remembers one question at a time, so they go out one after
/// another: each waits until the one before it is answered or given up on.
/// Every method returns null when no answer comes in time.
class NodeQueries {
  NodeQueries(
    this._session,
    this._store, {
    required this._radioKey,
    required this._firmwareLevel,
    required this._wait,
    this._send,
    Random? random,
  }) : _random = random ?? Random();

  final RadioSession _session;
  final MeshStore _store;
  final String Function() _radioKey;
  final int Function() _firmwareLevel;
  final Duration Function(SentReply sent) _wait;

  /// Sends a question to a node the way the person chose for it. Without
  /// it, as the radio is set up.
  final Future<SentReply> Function(PublicKey node, RadioCommand command)? _send;
  final Random _random;

  Future<void> _last = Future.value();

  /// A repeater can list at most this many neighbours, so asking stops
  /// there even if its count makes no sense.
  static const _maxPages = 12;

  /// Asks a repeater which nodes it hears directly. Any login is enough.
  /// [NeighbourList.total] is larger than the list when part of the answer
  /// didn't arrive.
  Future<NeighbourList?> neighbours(PublicKey repeater) async {
    final found = <String, Neighbour>{};
    var total = 0;
    var offset = 0;
    for (var page = 0; page < _maxPages; page++) {
      final data = await _request(
        repeater,
        neighboursRequest(
          offset: offset,
          nonce: [for (var i = 0; i < 4; i++) _random.nextInt(256)],
        ),
      );
      final answer = data == null ? null : NeighbourPage.parse(data);
      if (answer == null) {
        if (page == 0) return null;
        break;
      }
      total = answer.total;
      offset += answer.neighbours.length;
      for (final n in answer.neighbours) {
        found.putIfAbsent(n.prefix, () => n);
      }
      if (answer.neighbours.isEmpty || offset >= total) break;
    }
    return (neighbours: found.values.toList(), total: total);
  }

  /// Asks a repeater only how many nodes it hears directly, without the
  /// list. Any login is enough.
  Future<int?> neighbourCount(PublicKey repeater) async {
    final data = await _request(
      repeater,
      neighboursRequest(
        count: 0,
        nonce: [for (var i = 0; i < 4; i++) _random.nextInt(256)],
      ),
    );
    // The answer starts with how many there are in all.
    return data == null || data.length < 2 ? null : data[0] | data[1] << 8;
  }

  /// Asks a repeater or room server who may use it. Needs an admin login.
  Future<List<AccessEntry>?> accessList(PublicKey server) async {
    final data = await _request(server, accessListRequest());
    return data == null ? null : AccessEntry.parseAll(data);
  }

  /// Asks a repeater for its firmware version and owner note. Any login is
  /// enough.
  Future<OwnerInfo?> ownerInfo(PublicKey repeater) async {
    final data = await _request(repeater, ownerInfoRequest());
    return data == null ? null : OwnerInfo.parse(data);
  }

  /// Asks a repeater which regions it passes on. No login needed, but the
  /// question has to travel along a route: throws [NoRouteToNode] for a
  /// contact without one. Repeaters answer only a few of these in a row.
  ///
  /// With [inRange] the repeater was just heard directly, so a contact
  /// without a route is asked with no hops in between instead of throwing.
  Future<RepeaterRegions?> regions(
    PublicKey repeater, {
    bool inRange = false,
  }) async {
    final contact = await _store.contact(_radioKey(), repeater.hex);
    final int hashBytes;
    final List<int> route;
    if (contact == null) {
      // Firmware 13 asks a node that isn't a contact directly.
      if (_firmwareLevel() < 13) throw const NoRouteToNode();
      hashBytes = 1;
      route = const [];
    } else {
      final length = contact.outPathLength;
      if (length == pathUnknown && !inRange) throw const NoRouteToNode();
      hashBytes = length == pathUnknown ? 1 : (length >> 6) + 1;
      route = length == pathUnknown
          ? const []
          : contact.outPath.sublist(0, (length & 0x3F) * hashBytes);
    }
    final answer = await _ask<BinaryResponse>(
      repeater,
      SendAnonRequest(
        repeater,
        regionsRequest(
          replyPath: reverseRoute(route, hashBytes),
          hashBytes: hashBytes,
        ),
      ),
      (push, sent) => push.tag == sent.ackCode,
    );
    return answer == null ? null : RepeaterRegions.parse(answer.data);
  }

  /// Floods a question to [contact] to learn the way there and back. The
  /// contact has to share its battery reading with you, and a repeater or
  /// room server needs a login, or no answer comes.
  Future<PathDiscovered?> findPath(PublicKey contact) {
    final prefix = toHex(contact.prefix());
    return _ask<PathDiscovered>(
      contact,
      SendPathDiscovery(contact),
      (push, _) => toHex(push.contactPrefix) == prefix,
    );
  }

  /// Sends [data] to [node] as a request this class has no method of its
  /// own for, and returns the bytes of the answer, or null when none comes
  /// in time.
  Future<List<int>?> request(PublicKey node, List<int> data) =>
      _request(node, data);

  /// Everything nodes send with a tag: answers to requests, and updates a
  /// node sends by itself after it was asked to.
  Stream<BinaryResponse> get tagged =>
      _session.pushes.where((p) => p is BinaryResponse).cast<BinaryResponse>();

  Future<List<int>?> _request(PublicKey node, List<int> data) async =>
      (await _ask<BinaryResponse>(
        node,
        SendBinaryRequest(node, data),
        (push, sent) => push.tag == sent.ackCode,
      ))?.data;

  Future<T?> _ask<T extends PushFrame>(
    PublicKey node,
    RadioCommand command,
    bool Function(T push, SentReply sent) matches,
  ) {
    final turn = _last.then((_) => _askNow(node, command, matches));
    _last = turn.then<void>((_) {}, onError: (_) {});
    return turn;
  }

  Future<T?> _askNow<T extends PushFrame>(
    PublicKey node,
    RadioCommand command,
    bool Function(T push, SentReply sent) matches,
  ) async {
    // The answer can overtake the reply that says which tag to look for.
    final early = <T>[];
    final answer = Completer<T?>();
    SentReply? sent;
    void check(T push) {
      final reply = sent;
      if (reply == null) {
        early.add(push);
      } else if (!answer.isCompleted && matches(push, reply)) {
        answer.complete(push);
      }
    }

    final listening = _session.pushes.listen(
      (push) {
        if (push is T) check(push);
      },
      onDone: () {
        if (!answer.isCompleted) answer.complete(null);
      },
    );
    try {
      final reply = sent = await (_send == null
          ? _session.request<SentReply>(command)
          : _send(node, command));
      early.forEach(check);
      return await answer.future.timeout(_wait(reply), onTimeout: () => null);
    } finally {
      unawaited(listening.cancel());
    }
  }
}
