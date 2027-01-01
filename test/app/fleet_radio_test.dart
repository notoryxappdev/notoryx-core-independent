import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/fleet_radio.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/server_history.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_fleet_radio.dart';
import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

class _Shown extends ConnectionController {
  _Shown(this._first);

  final RadioConnectionState _first;

  @override
  RadioConnectionState build() => _first;

  void show(RadioConnectionState next) => state = next;
}

/// Always zero, so the first tag is 00.
class _Zero implements Random {
  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0;

  @override
  int nextInt(int max) => 0;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  var now = DateTime.utc(2026, 12, 30, 12);
  final ridge = '03' * 32, creek = '04' * 32;

  group('waiting for an answer', () {
    test('is at least 12 s direct and 20 s flooded, and at most 45 s', () {
      const quick = Duration(milliseconds: 100);
      expect(commandWait(airtime: quick, hops: 0), commandWaitDirect);
      expect(commandWait(airtime: quick, hops: null), commandWaitFlood);
      expect(
        commandWait(airtime: const Duration(seconds: 3), hops: 6),
        commandWaitMax,
      );
      final middle = commandWait(airtime: const Duration(seconds: 1), hops: 3);
      expect(middle, greaterThan(commandWaitDirect));
      expect(middle, lessThan(commandWaitMax));
    });
  });

  group('matching answers to commands', () {
    late CommandMatcher matcher;
    setUp(() => matcher = CommandMatcher());

    test('a command goes out with two hex digits and a bar', () {
      final a = matcher.open(ridge, 'get name');
      final b = matcher.open(ridge, 'ver');
      expect(a.line, matches(RegExp(r'^[0-9A-F]{2}\|get name$')));
      expect(b.line, endsWith('|ver'));
      expect(a.tags.single, isNot(b.tags.single));
    });

    test(
      'the answer with the same tag answers it, whatever the order',
      () async {
        final a = matcher.open(ridge, 'get name');
        final b = matcher.open(ridge, 'ver');
        matcher.heard(ridge.substring(0, 12), '${b.tags.single}|v1.18.0', now);
        matcher.heard(ridge, '${a.tags.single}|> Ridge Relay', now);
        expect(await a.reply, '> Ridge Relay');
        expect(await b.reply, 'v1.18.0');
      },
    );

    test('an answer to any attempt counts', () async {
      final a = matcher.open(ridge, 'ver');
      final first = a.tags.single;
      matcher.again(a);
      expect(a.tags, hasLength(2));
      expect(a.line, startsWith(a.tags.last));
      matcher.heard(ridge, '$first|v1.18.0', now);
      expect(await a.reply, 'v1.18.0');
    });

    test('unknown tags and other repeaters are ignored', () async {
      final a = matcher.open(ridge, 'ver');
      final tag = a.tags.single;
      final other = tag == 'ZZ' ? '00' : (tag == '00' ? '01' : '00');
      matcher.heard(ridge, '$other|nope', now);
      matcher.heard(creek, '$tag|wrong repeater', now);
      var done = false;
      unawaited(a.reply.then((_) => done = true));
      await Future<void>.delayed(Duration.zero);
      expect(done, isFalse);
      matcher.heard(ridge, '$tag|yes', now);
      expect(await a.reply, 'yes');
    });

    test('an answer without a tag goes to the oldest one waiting', () async {
      final a = matcher.open(ridge, 'get name');
      final b = matcher.open(ridge, 'ver');
      final c = matcher.open(creek, 'ver');
      matcher.heard(ridge, '> Ridge Relay', now);
      expect(await a.reply, '> Ridge Relay');
      matcher.heard(creek, 'v1.17.0', now);
      expect(await c.reply, 'v1.17.0');
      matcher.heard(ridge, 'v1.18.0', now);
      expect(await b.reply, 'v1.18.0');
      // Nobody is waiting now: nothing happens.
      matcher.heard(ridge, 'stray', now);
    });

    test('a late answer is recognised for two minutes', () async {
      final late = <FleetLateReply>[];
      matcher.late.listen(late.add);
      final a = matcher.open(ridge, 'set af 1');
      final b = matcher.open(ridge, 'set af 2');
      matcher.giveUp(a, now);
      matcher.giveUp(b, now);
      expect(await a.reply, isNull);
      matcher.heard(
        ridge,
        '${a.tags.single}|OK',
        now.add(const Duration(seconds: 119)),
      );
      matcher.heard(
        ridge,
        '${b.tags.single}|OK',
        now.add(const Duration(seconds: 121)),
      );
      await Future<void>.delayed(Duration.zero);
      expect(late, [(key: ridge, command: 'set af 1', reply: 'OK')]);
    });
  });

  group('over the connected radio', () {
    late FakeRadioLink link;
    late ScriptedRadio radio;
    late MeshDatabase db;
    late MeshSync sync;
    late SyncFleetRadio fleet;
    late FakeTimers timers;

    setUp(() async {
      link = FakeRadioLink();
      radio = ScriptedRadio(link)
        ..contacts.add(
          contactFrame('Ridge Relay', keyByte: 3, type: NodeType.repeater),
        )
        ..servers[3] = (password: 'secret', status: List.filled(56, 0));
      db = MeshDatabase.inMemory();
      final store = MeshStore(db);
      sync = MeshSync(
        RadioSession(link),
        store,
        serverReplyFloor: const Duration(milliseconds: 60),
        serverReplyGrace: Duration.zero,
      );
      await sync.start(now: now);
      timers = FakeTimers();
      fleet = SyncFleetRadio(
        sync,
        store,
        clock: () => now,
        timer: timers.start,
        random: _Zero(),
      );
    });

    tearDown(() async {
      fleet.dispose();
      await sync.stop();
      await db.close();
    });

    test('knows contacts, logs in and reads the status', () async {
      expect(await fleet.knows(ridge), isTrue);
      expect(await fleet.knows(creek), isFalse);
      expect(await fleet.login(ridge, 'secret'), FleetLogin.admin);
      expect(await fleet.login(ridge, 'wrong'), FleetLogin.noAnswer);
      expect((await fleet.status(ridge))?.batteryMillivolts, 0);
    });

    test('a status goes into the history other pages show', () async {
      await fleet.login(ridge, 'secret');
      await fleet.status(ridge);
      final kept = await loadServerChecks(
        MeshStore(db),
        sync.radio!.key,
        ridge,
      );
      expect(kept.single.at.isAtSameMomentAs(now), isTrue);
      // Checking again adds to it.
      final before = now;
      addTearDown(() => now = before);
      now = now.add(const Duration(hours: 1));
      await fleet.status(ridge);
      expect(
        await loadServerChecks(MeshStore(db), sync.radio!.key, ridge),
        hasLength(2),
      );
    });

    test('a silent repeater is asked for its status once', () async {
      radio.servers.remove(3);
      expect(await fleet.status(ridge), isNull);
      expect(
        link.sent.where((f) => f[0] == CommandCode.sendStatusRequest),
        hasLength(1),
      );
    });

    test('a command is tagged and gets the console answer', () async {
      radio.consoleReply = 'v1.18.0 (Build: 1 Dec 2026)';
      expect(await fleet.command(ridge, 'ver'), 'v1.18.0 (Build: 1 Dec 2026)');
      // Flooded, as the contact has no route: wait at least 20 s.
      expect(timers.asked.single, commandWaitFlood);
      expect(timers.waiting, isEmpty);
    });

    test('no answer in time gives null, and a late one is passed on', () async {
      // The first tag is 00, so this answer is for nobody.
      radio.consoleReply = '7F|stray';
      final late = <FleetLateReply>[];
      fleet.late.listen(late.add);
      final answer = fleet.command(ridge, 'set af 1');
      while (timers.waiting.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      timers.fire();
      expect(await answer, isNull);

      // The next command's answer carries the first one's tag: late.
      radio.consoleReply = '00|OK';
      final second = fleet.command(ridge, 'ver');
      while (late.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(late.single, (key: ridge, command: 'set af 1', reply: 'OK'));
      timers.fire();
      expect(await second, isNull);
    });

    test('stays the same when only the settings of the radio change', () async {
      // A new object each time, as after saving the radio's settings.
      Connected connected() => Connected(
        radio: sync.radio!,
        sync: sync,
        target: const BleTarget(deviceId: 'aa', label: 'Test', rssi: -60),
      );
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(() => _Shown(connected())),
        ],
      );
      addTearDown(container.dispose);
      container.listen(fleetRadioProvider, (_, _) {});
      final before = container.read(fleetRadioProvider)!;
      final shown = container.read(connectionProvider.notifier) as _Shown;
      shown.show(connected());
      expect(container.read(fleetRadioProvider), same(before));
      radio.consoleReply = 'v1.18.0';
      expect(await before.command(ridge, 'ver'), 'v1.18.0');
      shown.show(const Disconnected());
      expect(container.read(fleetRadioProvider), isNull);
    });

    test('counts neighbours without asking for the list', () async {
      radio.answers[(3, NodeRequestType.neighbours)] = (request) {
        expect(request[2], 0, reason: 'asks for no entries');
        expect(request[6], 6);
        return [7, 0, 0, 0];
      };
      expect(await fleet.neighbourCount(ridge), 7);
      radio.answers.clear();
      expect(await fleet.neighbourCount(ridge), isNull);
    });
  });
}
