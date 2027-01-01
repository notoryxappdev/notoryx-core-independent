// What the person chose for one contact, as it reaches the radio: the way
// its messages travel, and the region of a repeater or room.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/channel_regions.dart';
import 'package:notoryx_core/app/node_region.dart';
import 'package:notoryx_core/app/node_routes.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/protocol/region_scope.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

final _alice = PublicKey(List.filled(32, 1));
final _tower = PublicKey(List.filled(32, 2));
final _room = PublicKey(List.filled(32, 3));
final _now = DateTime.utc(2026, 12, 31);

/// Fails on the settings whose key holds [trouble].
class _OddStore extends MeshStore {
  _OddStore(super.db);

  String? trouble;

  void _check(String key) {
    if (trouble case final odd? when key.contains(odd)) throw StateError(key);
  }

  @override
  Future<String?> setting(String key) async {
    _check(key);
    return super.setting(key);
  }

  @override
  Future<void> saveSetting(String key, String value) async {
    _check(key);
    return super.saveSetting(key, value);
  }
}

/// A radio that really keeps routes, and what went on the air from it.
class _Rig {
  _Rig({
    Future<({Uint8List path, int hashBytes})?> Function(Contact contact)?
    otherRoute,
    RetryPolicy retry = const RetryPolicy(),
    MeshDatabase? db,
  }) : db = db ?? MeshDatabase.inMemory() {
    radio.contacts
      ..add(
        contactFrame(
          'Tower',
          keyByte: 2,
          type: NodeType.repeater,
          lastModified: 20,
        ),
      )
      ..add(
        contactFrame('Den', keyByte: 3, type: NodeType.room, lastModified: 30),
      );
    radio.servers[2] = (password: 'pw', status: List.filled(56, 0));
    final answer = link.onSend!;
    link.onSend = (f) {
      if (f[0] == CommandCode.getContacts) return _changed(f);
      final to = switch (f[0]) {
        CommandCode.sendTextMessage => f[7],
        CommandCode.sendLogin ||
        CommandCode.sendStatusRequest ||
        CommandCode.sendBinaryRequest ||
        CommandCode.sendAnonRequest => f[1],
        CommandCode.sendTelemetryRequest => f.length > 4 ? f[4] : null,
        _ => null,
      };
      if (f[0] == CommandCode.resetPath) {
        routes.remove(f[1]);
      } else if (f[0] == CommandCode.addUpdateContact) {
        writes++;
        // Key, type and flags, then the length of the route and the route.
        f[35] == pathUnknown
            ? routes.remove(f[1])
            : routes[f[1]] = f.sublist(36, 36 + (f[35] & 0x3F));
      }
      if (to != null) {
        radio.routed = routes.containsKey(to);
        sent.add((to: to, route: routes[to], region: radio.floodScope));
        if (f[0] == CommandCode.sendTextMessage) {
          texts.add(utf8.decode(f.sublist(13), allowMalformed: true));
        } else {
          texts.add('');
        }
      }
      return answer(f);
    };
    sync = MeshSync(
      RadioSession(link),
      store,
      otherRoute: otherRoute,
      readRetry: () async => retry,
      serverReplyFloor: const Duration(milliseconds: 20),
      serverReplyGrace: Duration.zero,
    );
  }

  final link = FakeRadioLink();
  late final radio = ScriptedRadio(link);
  final MeshDatabase db;
  late final MeshStore store = _OddStore(db);
  late final MeshSync sync;

  /// The routes the radio knows, by first key byte.
  final routes = <int, List<int>>{};
  final sent = <({int to, List<int>? route, List<int>? region})>[];

  /// The contacts changed since the time asked about, as a real radio tells.
  /// It says nothing of a route that was reset.
  List<List<int>> _changed(List<int> frame) {
    int time(List<int> bytes) =>
        ByteData.sublistView(Uint8List.fromList(bytes))
            .getUint32(0, Endian.little);
    int modified(List<int> c) => time(c.sublist(c.length - 4));
    final since = frame.length >= 5 ? time(frame.sublist(1, 5)) : 0;
    final all = radio.contacts;
    final newest = all.map(modified).fold(0, math.max);
    return [
      [ResponseCode.contactsStart, ...u32(all.length)],
      for (final c in all)
        if (modified(c) > since) c,
      [ResponseCode.endOfContacts, ...u32(newest)],
    ];
  }

  /// What each of [sent] said, and how often a contact was written.
  final texts = <String>[];
  var writes = 0;

  String get key => sync.radio!.key;

  static String _way(List<int>? route) =>
      route == null ? 'flood' : 'route $route';

  List<String> get ways => [for (final s in sent) _way(s.route)];

  /// The ways of the tries that said [text].
  List<String> waysOf(String text) => [
    for (final (i, s) in sent.indexed)
      if (texts[i].startsWith(text)) _way(s.route),
  ];
}

void _onFakeClock(
  _Rig Function() make,
  void Function(
    _Rig rig,
    FakeAsync async,
    void Function(Future<void> work) settle,
  )
  body,
) => fakeAsync((async) {
  // Made in here, so that its timers and streams run on this clock.
  final rig = make();
  void settle(Future<void> work) {
    Object? error;
    var done = false;
    work.then<void>(
      (_) => done = true,
      onError: (Object e) {
        error = e;
      },
    );
    async.elapse(const Duration(milliseconds: 50));
    if (error != null) fail('$error');
    expect(done, isTrue);
  }

  settle(rig.sync.start(now: _now));
  body(rig, async, settle);
  rig.sync.stop();
  async.flushMicrotasks();
  rig.db.close();
  async.flushMicrotasks();
});

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Future<Message> only(_Rig rig, PublicKey to) async =>
      (await rig.store.threadSnapshot(rig.key, Threads.direct(to.hex))).single;

  group('the way messages travel', () {
    test('always flood drops a route before the first try', () {
      _Rig rig() => _Rig();
      _onFakeClock(rig, (rig, async, settle) {
        rig.routes[1] = [7];
        settle(
          setNodeRoute(rig.store, rig.key, _alice.hex, const NodeRoute.flood()),
        );
        settle(rig.sync.sendDirect(_alice, 'hello', now: _now));
        async.elapse(const Duration(minutes: 2));
        expect(rig.ways, ['flood', 'flood', 'flood', 'flood']);
      });
    });

    test('always flood still sends when the radio keeps its route', () {
      _onFakeClock(_Rig.new, (rig, async, settle) {
        final answer = rig.link.onSend!;
        rig.link.onSend = (f) => f[0] == CommandCode.resetPath
            ? [errorFrame(RadioErrorCode.notFound)]
            : answer(f);
        rig.routes[1] = [7];
        settle(
          setNodeRoute(rig.store, rig.key, _alice.hex, const NodeRoute.flood()),
        );
        settle(rig.sync.sendDirect(_alice, 'SOS', now: _now));
        async.elapse(const Duration(minutes: 5));
        // It ends, too.
        expect(rig.ways, List.filled(8, 'route [7]'));
        expect(rig.sync.retrying, isEmpty);
      });
    });

    test('a kept route is given back, and never followed by a flood', () {
      _Rig rig() =>
          _Rig(retry: const RetryPolicy(directAttempts: 3, floodAttempts: 2));
      _onFakeClock(rig, (rig, async, settle) {
        rig.routes[1] = [7];
        settle(
          setNodeRoute(
            rig.store,
            rig.key,
            _alice.hex,
            const NodeRoute.keep([9, 8], hashBytes: 1),
          ),
        );
        int? id;
        settle(
          rig.sync.sendDirect(_alice, 'hello', now: _now).then((v) => id = v),
        );
        expect(rig.sync.mostTries(id!), 3);
        // An answer teaches the radio another route between two tries.
        rig.link.onSend!(
          Uint8List.fromList([
            CommandCode.addUpdateContact,
            ...rig.radio.contacts.firstWhere((c) => c[1] == 1).sublist(1, 35),
            1,
            5,
            ...List.filled(63, 0),
            // All the rest but the time of the change, which is now.
            ...rig.radio.contacts
                .firstWhere((c) => c[1] == 1)
                .sublist(100, 144),
            ...u32(DateTime.now().millisecondsSinceEpoch ~/ 1000 + 5),
          ]),
        );
        expect(rig.routes[1], [5]);
        async.elapse(const Duration(minutes: 2));
        expect(rig.ways, List.filled(3, 'route [9, 8]'));
        Message? message;
        settle(only(rig, _alice).then((m) => message = m));
        expect(message!.status, MessageStatus.failed);
      });
    });

    for (final (name, route) in [
      ('automatic', const NodeRoute.automatic()),
      ('a kept route', const NodeRoute.keep([7], hashBytes: 1)),
    ]) {
      test('a call for help floods after its first try: $name', () {
        // Few tries were chosen. It never has fewer than usual.
        _Rig rig() =>
            _Rig(retry: const RetryPolicy(directAttempts: 1, floodAttempts: 1));
        _onFakeClock(rig, (rig, async, settle) {
          rig.routes[1] = [7];
          settle(setNodeRoute(rig.store, rig.key, _alice.hex, route));
          settle(rig.sync.sendDirect(_alice, 'SOS at the ford', now: _now));
          async.elapse(const Duration(minutes: 3));
          expect(rig.ways, ['route [7]', ...List.filled(7, 'flood')]);
        });
      });
    }

    test('an answer marked as safety floods after its first try', () {
      _Rig rig() =>
          _Rig(retry: const RetryPolicy(directAttempts: 2, floodAttempts: 4));
      _onFakeClock(rig, (rig, async, settle) {
        rig.routes[1] = [7];
        settle(
          setNodeRoute(
            rig.store,
            rig.key,
            _alice.hex,
            const NodeRoute.keep([7], hashBytes: 1),
          ),
        );
        settle(rig.sync.sendDirect(_alice, 'fine', now: _now, safety: true));
        async.elapse(const Duration(seconds: 8));
        expect(rig.ways, ['route [7]', 'flood']);
        // The next ordinary message is back on the route that was fixed.
        async.elapse(const Duration(minutes: 2));
        settle(rig.sync.sendDirect(_alice, 'hello', now: _now));
        expect(rig.ways.last, 'route [7]');
      });
    });

    for (final (name, route) in [
      ('a kept route', const NodeRoute.keep([7], hashBytes: 1)),
      ('another route to try', const NodeRoute.automatic()),
    ]) {
      test('nothing gives a call for help its route back: $name', () {
        _Rig rig() => _Rig(
          otherRoute: (_) async =>
              (path: Uint8List.fromList([4, 5]), hashBytes: 1),
        );
        _onFakeClock(rig, (rig, async, settle) {
          settle(rig.sync.setRoute(_alice, [7], hashBytes: 1));
          settle(setNodeRoute(rig.store, rig.key, _alice.hex, route));
          settle(rig.sync.sendDirect(_alice, 'SOS', now: _now));
          async.elapse(const Duration(seconds: 1));
          final before = rig.writes;
          settle(rig.sync.sendDirect(_alice, 'hello', now: _now));
          for (var i = 0; i < 40; i++) {
            async.elapse(const Duration(seconds: 1));
            // Answers to other things teach the radio a route meanwhile.
            rig.routes[1] = [7];
          }
          expect(rig.sync.retrying, isNotEmpty);
          expect(rig.writes, before, reason: 'the SOS is still on its way');
          async.elapse(const Duration(minutes: 3));
          expect(rig.waysOf('SOS'), ['route [7]', ...List.filled(7, 'flood')]);
        });
      });
    }

    test('a call for help floods whoever gives the radio a route', () {
      _onFakeClock(_Rig.new, (rig, async, settle) {
        settle(rig.sync.setRoute(_alice, [7], hashBytes: 1));
        settle(rig.sync.sendDirect(_alice, 'SOS', now: _now));
        for (var i = 0; i < 20; i++) {
          async.elapse(const Duration(seconds: 3));
          // As when an answer to something else teaches it one.
          rig.routes[1] = [5];
        }
        async.elapse(const Duration(minutes: 1));
        expect(rig.ways, ['route [7]', ...List.filled(7, 'flood')]);
      });
    });

    test('the bare answer HELP floods after its first try', () {
      _Rig rig() =>
          _Rig(retry: const RetryPolicy(directAttempts: 2, floodAttempts: 1));
      _onFakeClock(rig, (rig, async, settle) {
        settle(rig.sync.setRoute(_alice, [7], hashBytes: 1));
        settle(rig.sync.sendDirect(_alice, 'HELP', now: _now));
        async.elapse(const Duration(seconds: 8));
        expect(rig.ways, ['route [7]', 'flood']);
      });
    });

    test('a route let go stays so for a message on its way', () {
      _Rig rig() =>
          _Rig(retry: const RetryPolicy(directAttempts: 3, floodAttempts: 2));
      _onFakeClock(rig, (rig, async, settle) {
        settle(rig.sync.setRoute(_alice, [7], hashBytes: 1));
        settle(
          setNodeRoute(
            rig.store,
            rig.key,
            _alice.hex,
            const NodeRoute.keep([7], hashBytes: 1),
          ),
        );
        int? id;
        settle(
          rig.sync.sendDirect(_alice, 'hello', now: _now).then((v) => id = v),
        );
        settle(rig.sync.resetRoute(_alice, letGo: true));
        async.elapse(const Duration(seconds: 7));
        expect(rig.ways, ['route [7]', 'flood']);
        expect(rig.sync.mostTries(id!), greaterThan(2));
        async.elapse(const Duration(minutes: 2));
        expect(rig.ways.skip(1), everyElement('flood'));
        expect(rig.routes[1], isNull);
        expect(rig.sync.retrying, isEmpty);
      });
    });

    test('a message on its way follows each new choice', () {
      _Rig rig() =>
          _Rig(retry: const RetryPolicy(directAttempts: 3, floodAttempts: 2));
      _onFakeClock(rig, (rig, async, settle) {
        void choose(NodeRoute route) =>
            settle(setNodeRoute(rig.store, rig.key, _alice.hex, route));
        settle(rig.sync.setRoute(_alice, [7], hashBytes: 1));
        choose(const NodeRoute.keep([7], hashBytes: 1));
        settle(rig.sync.sendDirect(_alice, 'hello', now: _now));
        async.elapse(const Duration(seconds: 8)); // with a pause of 1 s
        expect(rig.ways, ['route [7]', 'route [7]']);
        choose(const NodeRoute.flood());
        async.elapse(const Duration(seconds: 7));
        expect(rig.ways.last, 'flood');
        choose(const NodeRoute.keep([9], hashBytes: 1));
        async.elapse(const Duration(seconds: 7));
        expect(rig.ways.last, 'route [9]');
        // Not being able to read the choice is no new choice.
        (rig.store as _OddStore).trouble = nodeRoutePrefix;
        async.elapse(const Duration(seconds: 8));
        expect(rig.ways.last, 'route [9]');
      });
    });

    test('a route let go while it is being given back is not', () {
      _onFakeClock(_Rig.new, (rig, async, settle) {
        settle(rig.sync.setRoute(_alice, [7], hashBytes: 1));
        settle(
          setNodeRoute(
            rig.store,
            rig.key,
            _alice.hex,
            const NodeRoute.keep([9], hashBytes: 1),
          ),
        );
        final writes = rig.writes;
        // Sending looks the contact up first, and the person is as quick.
        rig.sync.sendDirect(_alice, 'hello', now: _now).ignore();
        rig.sync.resetRoute(_alice, letGo: true).ignore();
        async.elapse(const Duration(seconds: 1));
        expect(rig.writes, writes);
        expect(rig.ways, ['flood']);
      });
    });

    test('contacts that cannot be read do not stop a route from being let '
        'go', () async {
      final rig = _Rig();
      await rig.sync.start(now: _now);
      await rig.sync.setRoute(_alice, [7], hashBytes: 1);
      await setNodeRoute(
        rig.store,
        rig.key,
        _alice.hex,
        const NodeRoute.keep([7], hashBytes: 1),
      );
      final answer = rig.link.onSend!;
      rig.link.onSend = (f) => f[0] == CommandCode.getContacts
          ? [errorFrame(RadioErrorCode.badState)]
          : answer(f);
      await rig.sync.resetRoute(_alice, letGo: true);
      expect(rig.routes[1], isNull);
      expect(
        await nodeRoute(rig.store, rig.key, _alice.hex),
        const NodeRoute.automatic(),
      );
      await rig.sync.stop();
      await rig.db.close();
    });

    test('a bare no floods after its first try only when it answers whether '
        'someone is OK', () {
      for (final (asked, ways) in [
        (['Are you OK? Reply OK or HELP.'], ['route [7]', 'flood']),
        (['Coffee?'], ['route [7]', 'route [7]']),
        (
          ['Are you OK? Reply OK or HELP.', 'Coffee?'],
          ['route [7]', 'route [7]'],
        ),
        (<String>[], ['route [7]', 'route [7]']),
      ]) {
        _onFakeClock(_Rig.new, (rig, async, settle) {
          settle(rig.sync.setRoute(_alice, [7], hashBytes: 1));
          for (final (i, text) in asked.indexed) {
            settle(
              rig.store.saveIncoming(
                rig.key,
                ContactMessage(
                  senderPrefix: Uint8List.fromList(_alice.bytes.sublist(0, 6)),
                  pathLength: 0,
                  type: TextType.plain,
                  timestamp: 100 + i,
                  text: text,
                ),
              ),
            );
          }
          int? id;
          settle(
            rig.sync.sendDirect(_alice, 'No', now: _now).then((v) => id = v),
          );
          async.elapse(const Duration(seconds: 8));
          expect(rig.ways, ways, reason: '$asked');
          // Sent again it still answers what it did then.
          settle(rig.sync.stopTrying(id!));
          settle(
            rig.store.saveIncoming(
              rig.key,
              ContactMessage(
                senderPrefix: Uint8List.fromList(_alice.bytes.sublist(0, 6)),
                pathLength: 0,
                type: TextType.plain,
                timestamp: 200,
                text: 'hm',
              ),
            ),
          );
          settle(rig.sync.setRoute(_alice, [7], hashBytes: 1));
          rig.sent.clear();
          settle(rig.sync.resend(id!));
          async.elapse(const Duration(seconds: 7));
          expect(rig.ways, ways, reason: '$asked, again');
        });
      }
    });

    group('after the route was dropped, a kept one is written again', () {
      late _Rig rig;
      const keep = NodeRoute.keep([7], hashBytes: 1);

      setUp(() async {
        rig = _Rig();
        await rig.sync.start(now: _now);
      });
      tearDown(() => rig.db.close());

      /// The same radio on a new connection, as after a restart of the app.
      Future<_Rig> reconnect() async {
        await rig.sync.stop();
        final next = _Rig(db: rig.db);
        next.routes.addAll(rig.routes);
        next.radio.contacts
          ..clear()
          ..addAll(rig.radio.contacts);
        await next.sync.start(now: _now);
        return next;
      }

      test('a login by flood, then the link lost', () async {
        await rig.sync.setRoute(_tower, [7], hashBytes: 1);
        await setNodeRoute(rig.store, rig.key, _tower.hex, keep);
        await rig.sync.resetRoute(_tower);
        await rig.sync.login(_tower, 'pw', asItIs: true);
        expect(rig.ways, ['flood']);
        final next = await reconnect();
        await next.sync.sendCommand(_tower, 'ver');
        expect(next.ways, ['route [7]']);
        await next.sync.stop();
      });

      test('always flood, a new connection, then keep', () async {
        await rig.sync.setRoute(_alice, [7], hashBytes: 1);
        await setNodeRoute(
          rig.store,
          rig.key,
          _alice.hex,
          const NodeRoute.flood(),
        );
        await rig.sync.sendDirect(_alice, 'hello', now: _now);
        expect(rig.ways, ['flood']);
        final next = await reconnect();
        await setNodeRoute(next.store, next.key, _alice.hex, keep);
        await next.sync.sendDirect(_alice, 'hello', now: _now);
        expect(next.ways, ['route [7]']);
        await next.sync.stop();
      });
    });

    test('a call for help, a restart, then the kept route again', () {
      _onFakeClock(_Rig.new, (rig, async, settle) {
        settle(rig.sync.setRoute(_alice, [7], hashBytes: 1));
        settle(
          setNodeRoute(
            rig.store,
            rig.key,
            _alice.hex,
            const NodeRoute.keep([7], hashBytes: 1),
          ),
        );
        settle(rig.sync.sendDirect(_alice, 'SOS', now: _now));
        async.elapse(const Duration(seconds: 8));
        expect(rig.ways, ['route [7]', 'flood']);
        // The app is gone without a word, and starts anew.
        final next = _Rig(db: rig.db);
        next.radio.contacts
          ..clear()
          ..addAll(rig.radio.contacts);
        settle(next.sync.start(now: _now));
        settle(next.sync.sendDirect(_alice, 'hello', now: _now));
        expect(next.ways, ['route [7]']);
        next.sync.stop();
        async.flushMicrotasks();
      });
    });

    test('trouble with the settings does not strand a message', () async {
      final rig = _Rig();
      await rig.sync.start(now: _now);
      await setNodeRegion(rig.store, rig.key, _room.hex, 'ny');
      await setNodeRegion(rig.store, rig.key, _tower.hex, 'ny');
      // Reading the region, then noting that one is in use.
      for (final trouble in [nodeRegionPrefix, 'region_left']) {
        rig.sent.clear();
        (rig.store as _OddStore).trouble = trouble;
        final id = await rig.sync.sendDirect(_room, 'hello all', now: _now);
        await rig.sync.sendCommand(_tower, 'ver');
        expect(rig.sent.map((s) => s.region), [null, null], reason: trouble);
        await rig.sync.stopTrying(id);
      }
      await rig.sync.stop();
      await rig.db.close();
    });

    test('the third try takes another route that is known to work', () {
      _Rig rig() => _Rig(
        otherRoute: (_) async =>
            (path: Uint8List.fromList([4, 5]), hashBytes: 1),
      );
      _onFakeClock(rig, (rig, async, settle) {
        rig.routes[1] = [7];
        settle(rig.sync.sendDirect(_alice, 'hello', now: _now));
        async.elapse(const Duration(seconds: 7 * 4 + 1 + 2 + 4 + 8 + 1));
        expect(rig.ways, [
          'route [7]',
          'route [7]',
          'route [4, 5]',
          'route [4, 5]',
          'flood',
        ]);
      });
    });

    test('logins and commands go the chosen way too', () async {
      final rig = _Rig();
      await rig.sync.start(now: _now);
      rig.routes[2] = [7];
      await setNodeRoute(
        rig.store,
        rig.key,
        _tower.hex,
        const NodeRoute.flood(),
      );
      await rig.sync.login(_tower, 'pw');
      expect(rig.ways, ['flood']);
      await setNodeRoute(
        rig.store,
        rig.key,
        _tower.hex,
        const NodeRoute.keep([9], hashBytes: 1),
      );
      await rig.sync.sendCommand(_tower, 'ver');
      expect(rig.ways.last, 'route [9]');
      await rig.sync.stop();
      await rig.db.close();
    });
  });

  group('the region of a repeater or room', () {
    late _Rig rig;
    final ny = regionKey('ny');

    setUp(() async {
      rig = _Rig();
      await rig.sync.start(now: _now);
      for (final node in [_alice, _tower, _room]) {
        await setNodeRegion(rig.store, rig.key, node.hex, 'ny');
      }
    });
    tearDown(() async {
      await rig.sync.stop();
      await rig.db.close();
    });

    test('goes with every question, and is put back after each', () async {
      final answers = <Future<void> Function()>[
        () => rig.sync.login(_tower, 'pw'),
        () => rig.sync.sendCommand(_tower, 'ver'),
        () => rig.sync.requestStatus(_tower),
        () => rig.sync.requestTelemetry(_tower),
        () => rig.sync.nodes.neighbours(_tower),
        () => rig.sync.nodes.regions(_tower, inRange: true),
      ];
      for (final ask in answers) {
        rig.sent.clear();
        await ask();
        expect(rig.sent.map((s) => s.region), everyElement(ny));
        expect(rig.sent, isNotEmpty);
        expect(rig.radio.floodScope, isNull);
      }
    });

    test('goes with a post in a room, but not with a call for help, a '
        'check-in or a message to a person', () async {
      await rig.sync.sendDirect(_room, 'hello all', now: _now);
      await rig.sync.sendDirect(_room, 'SOS at the ford', now: _now);
      await rig.sync.sendDirect(_room, 'Check-in: fine', now: _now);
      await rig.sync.sendDirect(_room, 'fine', now: _now, safety: true);
      await rig.sync.sendDirect(_alice, 'hello', now: _now);
      expect(rig.sent.map((s) => s.region), [ny, null, null, null, null]);
    });

    test('is never around for what is sent beside it', () async {
      await Future.wait([
        rig.sync.login(_tower, 'pw'),
        rig.sync.sendDirect(_alice, 'hello', now: _now),
        RadioSession.urgently(
          () => rig.sync.sendDirect(_alice, 'SOS', now: _now),
        ),
        rig.sync.sendCommand(_tower, 'ver'),
      ]);
      for (final s in rig.sent) {
        expect(s.region, s.to == 2 ? ny : isNull);
      }
      expect(rig.sent, hasLength(4));
    });

    test('is put back after the radio refused', () async {
      rig.radio.refuseLogin = true;
      await expectLater(
        rig.sync.login(_tower, 'pw'),
        throwsA(isA<RadioRejected>()),
      );
      expect(rig.sent.single.region, ny);
      expect(rig.radio.floodScope, isNull);
    });

    test('is cleared on the next connection after the link was lost', () async {
      final answer = rig.link.onSend!;
      rig.link.onSend = (f) {
        if (f[0] == CommandCode.sendLogin) {
          scheduleMicrotask(rig.link.drop);
          return [];
        }
        return answer(f);
      };
      await expectLater(
        rig.sync.login(_tower, 'pw'),
        throwsA(isA<RadioDisconnected>()),
      );
      expect(rig.radio.floodScope, ny);

      final link = FakeRadioLink();
      final radio = ScriptedRadio(link)..floodScope = ny;
      final again = MeshSync(RadioSession(link), rig.store);
      await again.start(now: _now);
      expect(radio.floodScope, isNull);
      await again.stop();
    });

    test('goes when the region is deleted from the list', () async {
      await addMyRegion(rig.store, 'ny');
      await setNodeRegion(rig.store, 'other radio', _tower.hex, 'ny');
      await setNodeRegion(rig.store, 'other radio', _room.hex, 'ct');
      expect(await nodesUsingRegion(rig.store, 'ny'), 4);
      await removeMyRegion(rig.store, 'ny');
      expect(await nodesUsingRegion(rig.store, 'ny'), 0);
      expect(await nodeRegion(rig.store, 'other radio', _room.hex), 'ct');
    });

    test('a radio without regions is told apart from a silent one', () async {
      expect(await rig.sync.knowsRegions(), isTrue);
      final link = FakeRadioLink();
      ScriptedRadio(link);
      final answer = link.onSend!;
      link.onSend = (f) => f[0] == CommandCode.setFloodScope
          ? [errorFrame(RadioErrorCode.unsupportedCommand)]
          : answer(f);
      final old = MeshSync(RadioSession(link), rig.store);
      await old.start(now: _now);
      expect(await old.knowsRegions(), isFalse);
      await old.stop();
    });
  });

  test('odd stored choices count as none', () async {
    for (final raw in [
      'x',
      '[]',
      '{"a":"b"}',
      '{"a":{"path":"abc","size":1}}',
      '{"a":{"path":"abcd","size":3}}',
      '{"a":{"path":"","size":0}}',
    ]) {
      expect(decodeNodeRoutes(raw), isEmpty, reason: raw);
    }
    expect(decodeNodeRegions('{"a":1,"b":"not ok!","c":"ny"}'), {'c': 'ny'});
    expect(decodeNodeRegions('nope'), isEmpty);
  });
}
