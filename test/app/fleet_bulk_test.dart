import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/fleet.dart';
import 'package:notoryx_core/app/fleet_bulk.dart';
import 'package:notoryx_core/app/fleet_poll.dart';
import 'package:notoryx_core/app/fleet_radio.dart';

import '../support/fake_fleet_radio.dart';

void main() {
  final ridge = '01' * 32, creek = '02' * 32, barn = '03' * 32;
  final fleet = [
    FleetRepeater(key: ridge, name: 'Ridge Relay'),
    FleetRepeater(key: creek, name: 'Creek'),
    FleetRepeater(key: barn, name: 'Barn'),
  ];

  group('values', () {
    String? clean(FleetSetting s, String v) => s.clean(v);

    test('advert interval is 0 or 60 to 240', () {
      const s = FleetSetting.advertInterval;
      expect(clean(s, '0'), '0');
      expect(clean(s, ' 60 '), '60');
      expect(clean(s, '240'), '240');
      expect(clean(s, '59'), isNull);
      expect(clean(s, '241'), isNull);
      expect(clean(s, '1'), isNull);
      expect(clean(s, '90.5'), isNull);
      expect(clean(s, '-60'), isNull);
      expect(clean(s, ''), isNull);
      expect(clean(s, 'on'), isNull);
    });

    test('flood advert interval is 0 or 3 to 168', () {
      const s = FleetSetting.floodAdvertInterval;
      expect(clean(s, '0'), '0');
      expect(clean(s, '3'), '3');
      expect(clean(s, '168'), '168');
      expect(clean(s, '2'), isNull);
      expect(clean(s, '169'), isNull);
    });

    test('flood max is 0 to 64', () {
      const s = FleetSetting.floodMax;
      expect(clean(s, '0'), '0');
      expect(clean(s, '064'), '64');
      expect(clean(s, '65'), isNull);
    });

    test('delays and airtime factor are decimals in range', () {
      for (final s in [FleetSetting.txDelay, FleetSetting.directTxDelay]) {
        expect(clean(s, '0'), '0');
        expect(clean(s, '0.5'), '0.5');
        expect(clean(s, '0,75'), '0.75');
        expect(clean(s, '2'), '2');
        expect(clean(s, '2.001'), isNull);
        expect(clean(s, '-1'), isNull);
        expect(clean(s, 'abc'), isNull);
        expect(clean(s, '1.'), isNull);
      }
      expect(clean(FleetSetting.rxDelay, '12.5'), '12.5');
      expect(clean(FleetSetting.rxDelay, '-0.1'), isNull);
      expect(clean(FleetSetting.airtimeFactor, '1.5'), '1.5');
      expect(clean(FleetSetting.airtimeFactor, 'x'), isNull);
    });

    test('switches are on or off', () {
      for (final s in [FleetSetting.repeat, FleetSetting.allowReadOnly]) {
        expect(clean(s, 'ON'), 'on');
        expect(clean(s, 'off'), 'off');
        expect(clean(s, '1'), isNull);
        expect(s.isToggle, isTrue);
      }
    });

    test('commands use the name on the repeater', () {
      expect(
        FleetSetting.floodAdvertInterval.getCommand,
        'get flood.advert.interval',
      );
      expect(
        FleetSetting.allowReadOnly.setCommand('on'),
        'set allow.read.only on',
      );
      expect(
        {for (final s in FleetSetting.values) s.wire},
        {
          'advert.interval',
          'flood.advert.interval',
          'flood.max',
          'txdelay',
          'direct.txdelay',
          'rxdelay',
          'af',
          'repeat',
          'allow.read.only',
        },
      );
    });

    test('already set compares numbers and switches, not text', () {
      expect(FleetSetting.txDelay.same('0.50', '0.5'), isTrue);
      expect(FleetSetting.txDelay.same('0.5', '0.6'), isFalse);
      expect(FleetSetting.floodMax.same('8', '08'), isTrue);
      expect(FleetSetting.repeat.same('ON', 'on'), isTrue);
      expect(FleetSetting.repeat.same('1', 'on'), isTrue);
      expect(FleetSetting.repeat.same('off', 'on'), isFalse);
      expect(FleetSetting.repeat.same('maybe', 'on'), isFalse);
    });
  });

  group('answers', () {
    test('a get answers with > or -> and the value', () {
      expect(parseGetReply('> 120'), '120');
      expect(parseGetReply('-> on'), 'on');
      expect(parseGetReply('  >  Ridge Relay '), 'Ridge Relay');
      expect(parseGetReply('120'), isNull);
      expect(parseGetReply('Error: unknown'), isNull);
      expect(parseGetReply('>'), isNull);
    });

    test('a set went through when the answer starts with OK', () {
      expect(parseSetReply('OK'), (ok: true, reboot: false));
      expect(parseSetReply('ok - done'), (ok: true, reboot: false));
      expect(parseSetReply('[OK]'), (ok: true, reboot: false));
      expect(parseSetReply('(ok)'), (ok: true, reboot: false));
      expect(parseSetReply('OK - reboot to apply'), (ok: true, reboot: true));
      expect(parseSetReply('password now: hunter'), (ok: true, reboot: false));
      expect(parseSetReply('Error: out of range'), (ok: false, reboot: false));
      expect(parseSetReply('okay then'), (ok: false, reboot: false));
      expect(parseSetReply('Error, reboot'), (ok: false, reboot: false));
      expect(parseSetReply(''), (ok: false, reboot: false));
    });
  });

  group('the runner', () {
    late FakeFleetRadio radio;
    FakeFleetRadio? connected;
    late FakeTimers timers;
    late FleetBulkRunner runner;
    late FleetPacer pacer;
    var changes = 0;
    const setting = FleetSetting.advertInterval;
    const gap = Duration(seconds: 20);

    setUp(() {
      changes = 0;
      radio = FakeFleetRadio()..known.addAll([ridge, creek, barn]);
      for (final r in fleet) {
        radio.settings[r.key] = {'advert.interval': '120'};
      }
      connected = radio;
      timers = FakeTimers()..instant = true;
      pacer = FleetPacer(timers.start);
      runner = FleetBulkRunner(
        connected: () => connected,
        password: (key) async => 'pw-${key.substring(0, 2)}',
        pacer: pacer,
        gap: gap,
        onChange: () => changes++,
      );
    });
    tearDown(() => runner.dispose());

    Future<void> turn() =>
        Future<void>.delayed(const Duration(milliseconds: 20));
    FleetBulkRow row(String key) => runner.rows.firstWhere((r) => r.key == key);
    List<String> commands() => [
      for (final l in radio.log)
        if (l.startsWith('cmd')) l.substring(4),
    ];

    test('reads each in order, logged in, 20 s apart', () async {
      radio.settings[creek]!['advert.interval'] = '90';
      await runner.read(setting, fleet);
      expect(radio.log, [
        'login 01',
        'cmd 01 get advert.interval',
        'login 02',
        'cmd 02 get advert.interval',
        'login 03',
        'cmd 03 get advert.interval',
      ]);
      expect(radio.passwords[creek], 'pw-02');
      expect(timers.asked, [gap, gap]);
      expect([for (final r in runner.rows) r.oldValue], ['120', '90', '120']);
      expect(runner.rows.every((r) => r.wasRead), isTrue);
      expect(runner.running, isFalse);
      expect(changes, greaterThan(3));
    });

    test('says why one couldn\u2019t be read', () async {
      radio.known.remove(ridge);
      radio.logins[creek] = FleetLogin.guest;
      radio.onCommand = (key, command) =>
          key == barn ? 'Error: unknown' : FakeFleetRadio.usual;
      await runner.read(setting, fleet);
      expect(row(ridge).readProblem, FleetBulkProblem.notInContacts);
      expect(row(creek).readProblem, FleetBulkProblem.notAdmin);
      expect(row(barn).readProblem, FleetBulkProblem.refused);
      expect([for (final r in runner.rows) r.oldValue], everyElement(isNull));

      radio.known.add(ridge);
      radio.logins[ridge] = FleetLogin.refused;
      radio.logins[creek] = FleetLogin.noAnswer;
      radio.onCommand = (key, command) => null;
      await runner.read(setting, fleet);
      expect(row(ridge).readProblem, FleetBulkProblem.loginRefused);
      expect(row(creek).readProblem, FleetBulkProblem.noAnswer);
      expect(row(barn).readProblem, FleetBulkProblem.noAnswer);

      radio.logins.clear();
      radio.onCommand = (key, command) => throw StateError('gone');
      await runner.read(setting, fleet);
      expect(row(barn).readProblem, FleetBulkProblem.other);
    });

    test(
      'sends in order, skips those already set, still sends the unread',
      () async {
        radio.settings[creek]!['advert.interval'] = '180';
        radio.settings[barn]!.clear();
        await runner.read(setting, fleet);
        expect(row(barn).readProblem, FleetBulkProblem.noAnswer);
        radio.log.clear();
        timers.asked.clear();

        await runner.send('180');
        expect(radio.log, [
          'login 01',
          'cmd 01 set advert.interval 180',
          'cmd 01 get advert.interval',
          'login 03',
          'cmd 03 set advert.interval 180',
          'cmd 03 get advert.interval',
        ]);
        // One pause: between the two that used the radio.
        expect(timers.asked, [gap]);
        expect(row(ridge).outcome, FleetBulkOutcome.confirmed);
        expect(row(ridge).reply, 'OK');
        expect(row(creek).outcome, FleetBulkOutcome.alreadySet);
        expect(row(barn).outcome, FleetBulkOutcome.confirmed);
        expect(radio.settings[ridge]!['advert.interval'], '180');
      },
    );

    test(
      'a failure doesn\u2019t stop the run, and each says what happened',
      () async {
        await runner.read(setting, fleet);
        radio.onCommand = (key, command) {
          if (!command.startsWith('set')) return FakeFleetRadio.usual;
          if (key == ridge) return 'Error: out of range';
          if (key == creek) return null;
          return 'OK - reboot to apply';
        };
        await runner.send('90');
        expect(row(ridge).outcome, FleetBulkOutcome.failed);
        expect(row(ridge).problem, FleetBulkProblem.refused);
        expect(row(ridge).reply, 'Error: out of range');
        expect(row(creek).outcome, FleetBulkOutcome.failed);
        expect(row(creek).problem, FleetBulkProblem.noAnswer);
        // OK, but reading back still shows the old value until it restarts.
        expect(row(barn).outcome, FleetBulkOutcome.unconfirmed);
        expect(row(barn).reboot, isTrue);
        expect(row(barn).reply, 'OK - reboot to apply');
      },
    );

    test('a login that fails is a failed send', () async {
      await runner.read(setting, fleet);
      radio.logins[ridge] = FleetLogin.refused;
      radio.logins[creek] = FleetLogin.guest;
      radio.known.remove(barn);
      radio.log.clear();
      await runner.send('90');
      expect(commands(), isEmpty);
      expect(row(ridge).problem, FleetBulkProblem.loginRefused);
      expect(row(creek).problem, FleetBulkProblem.notAdmin);
      expect(row(barn).problem, FleetBulkProblem.notInContacts);
    });

    test('stop works between repeaters', () async {
      timers.instant = false;
      final reading = runner.read(setting, fleet);
      await turn();
      expect(row(ridge).wasRead, isTrue);
      expect(runner.running, isTrue);
      runner.stop();
      await reading;
      expect(runner.running, isFalse);
      expect(row(creek).wasRead, isFalse);

      timers.instant = true;
      await runner.read(setting, fleet);
      timers.instant = false;
      radio.log.clear();
      final sending = runner.send('90');
      await turn();
      expect(runner.current, isNull);
      runner.stop();
      expect(runner.stopping, isTrue);
      await sending;
      expect(row(ridge).outcome, FleetBulkOutcome.confirmed);
      expect(row(creek).outcome, isNull);
      expect(row(barn).outcome, isNull);
      expect(commands().where((c) => c.contains('set')), hasLength(1));
    });

    test('the failed ones can be tried again', () async {
      await runner.read(setting, fleet);
      radio.onCommand = (key, command) =>
          key != ridge && command.startsWith('set')
          ? null
          : FakeFleetRadio.usual;
      await runner.send('90');
      expect(row(creek).outcome, FleetBulkOutcome.failed);
      radio.onCommand = null;
      radio.log.clear();
      timers.asked.clear();
      await runner.retryFailed();
      expect(commands(), [
        '02 set advert.interval 90',
        '02 get advert.interval',
        '03 set advert.interval 90',
        '03 get advert.interval',
      ]);
      expect(timers.asked, [gap]);
      expect([
        for (final r in runner.rows) r.outcome,
      ], everyElement(FleetBulkOutcome.confirmed));
    });

    test(
      'undo puts the old value back where one was read and changed',
      () async {
        radio.settings[creek]!['advert.interval'] = '90';
        radio.settings[barn]!.clear();
        await runner.read(setting, fleet);
        await runner.send('90');
        expect(row(ridge).canUndo, isTrue);
        expect(row(creek).canUndo, isFalse, reason: 'already set');
        expect(row(barn).canUndo, isFalse, reason: 'old value unknown');
        radio.log.clear();
        await runner.undo();
        expect(commands(), ['01 set advert.interval 120']);
        expect(row(ridge).outcome, FleetBulkOutcome.undone);
        expect(row(barn).outcome, FleetBulkOutcome.confirmed);
        expect(radio.settings[ridge]!['advert.interval'], '120');

        // An undo that fails can be tried once more.
        await runner.read(setting, fleet);
        await runner.send('200');
        radio.onCommand = (key, command) => null;
        await runner.undo();
        expect(row(ridge).outcome, FleetBulkOutcome.undoFailed);
        expect(row(ridge).canUndo, isTrue);
      },
    );

    test('an answer that comes late still counts', () async {
      await runner.read(setting, fleet);
      radio.onCommand = (key, command) =>
          command.startsWith('set') ? null : FakeFleetRadio.usual;
      await runner.send('90');
      expect(row(ridge).problem, FleetBulkProblem.noAnswer);
      radio.lateReplies
        ..add((key: ridge, command: 'set advert.interval 90', reply: 'OK'))
        ..add((key: creek, command: 'set advert.interval 90', reply: 'Error'))
        ..add((key: barn, command: 'set advert.interval 77', reply: 'OK'));
      await turn();
      expect(row(ridge).outcome, FleetBulkOutcome.unconfirmed);
      expect(row(ridge).late, isTrue);
      expect(row(creek).outcome, FleetBulkOutcome.failed);
      expect(row(creek).problem, FleetBulkProblem.refused);
      expect(row(creek).late, isTrue);
      expect(row(barn).problem, FleetBulkProblem.noAnswer);
    });

    test('only one run at a time', () async {
      timers.instant = false;
      final reading = runner.read(setting, fleet);
      await turn();
      await runner.send('90');
      await runner.undo();
      expect(commands().where((c) => c.contains('set')), isEmpty);
      runner.stop();
      await reading;
      unawaited(Future<void>.value());
    });

    /// The same radio after a dropped connection, with the same repeaters.
    FakeFleetRadio again({String radioKey = 'radio'}) =>
        FakeFleetRadio(radioKey: radioKey)
          ..known.addAll(radio.known)
          ..settings.addAll(radio.settings);

    test('goes on through the new connection after a short drop', () async {
      await runner.read(setting, fleet);
      timers.instant = false;
      final sending = runner.send('90');
      await turn();
      expect(row(ridge).outcome, FleetBulkOutcome.confirmed);
      radio.log.clear();
      final next = connected = again();
      timers.instant = true;
      timers.fire();
      await sending;
      expect(radio.log, isEmpty);
      expect(next.log.where((l) => l.contains(' set ')), hasLength(2));
      expect([
        for (final r in runner.rows) r.outcome,
      ], everyElement(FleetBulkOutcome.confirmed));

      // Undo uses it too, and late answers are heard through it.
      final last = connected = again();
      next.log.clear();
      last.onCommand = (key, command) => null;
      await runner.undo();
      expect(next.log, isEmpty);
      expect(last.log.where((l) => l.contains(' set ')), hasLength(3));
    });

    test('late answers are heard through the new connection', () async {
      await runner.read(setting, fleet);
      final next = connected = again();
      next.onCommand = (key, command) =>
          command.startsWith('set') ? null : FakeFleetRadio.usual;
      await runner.send('90');
      expect(row(ridge).problem, FleetBulkProblem.noAnswer);
      next.lateReplies.add((
        key: ridge,
        command: 'set advert.interval 90',
        reply: 'OK',
      ));
      await turn();
      expect(row(ridge).outcome, FleetBulkOutcome.unconfirmed);
    });

    test('ends when the radio is gone, and the rest can be tried', () async {
      await runner.read(setting, fleet);
      timers.instant = false;
      final sending = runner.send('90');
      await turn();
      connected = null;
      timers.instant = true;
      timers.fire();
      timers.asked.clear();
      await sending;
      expect(timers.asked, isEmpty, reason: 'no waiting for nothing');
      expect(row(ridge).outcome, FleetBulkOutcome.confirmed);
      for (final key in [creek, barn]) {
        expect(row(key).outcome, FleetBulkOutcome.failed);
        expect(row(key).problem, FleetBulkProblem.noRadio);
      }
      connected = again();
      await runner.retryFailed();
      expect([
        for (final r in runner.rows) r.outcome,
      ], everyElement(FleetBulkOutcome.confirmed));
      await runner.undo();
      expect([
        for (final r in runner.rows) r.outcome,
      ], everyElement(FleetBulkOutcome.undone));
    });

    test('ends when another radio takes over during the run', () async {
      await runner.read(setting, fleet);
      timers.instant = false;
      final sending = runner.send('90');
      await turn();
      final other = connected = again(radioKey: 'other');
      timers.instant = true;
      timers.fire();
      await sending;
      expect(other.log, isEmpty);
      expect(row(creek).problem, FleetBulkProblem.noRadio);
    });

    test('a lost answer is settled by reading back', () async {
      await runner.read(setting, fleet);
      radio.onCommand = (key, command) {
        if (!command.startsWith('set')) {
          return key == creek ? null : FakeFleetRadio.usual;
        }
        // Ridge and Creek take it, Barn never hears it.
        if (key != barn) radio.settings[key]!['advert.interval'] = '90';
        return null;
      };
      radio.log.clear();
      await runner.send('90');
      // Read back once each, no more.
      expect(commands().where((c) => c.contains('get')), hasLength(3));
      expect(row(ridge).outcome, FleetBulkOutcome.confirmed);
      expect(row(creek).outcome, FleetBulkOutcome.unsure);
      expect(row(creek).canUndo, isTrue);
      expect(row(creek).canRetry, isTrue);
      expect(row(barn).outcome, FleetBulkOutcome.failed);
      expect(row(barn).canUndo, isFalse);

      // Trying again without getting in settles nothing.
      radio.onCommand = null;
      radio.logins[creek] = FleetLogin.noAnswer;
      await runner.retryFailed();
      expect(row(creek).outcome, FleetBulkOutcome.unsure);
      expect(row(creek).canUndo, isTrue);
      radio.logins.clear();

      await runner.undo();
      expect(radio.settings[creek]!['advert.interval'], '120');
      expect(row(creek).outcome, FleetBulkOutcome.undone);
    });

    test(
      'one that may have changed has no Undo without its old value',
      () async {
        radio.settings[creek]!.clear();
        await runner.read(setting, fleet);
        radio.onCommand = (key, command) => null;
        await runner.send('90');
        expect(row(creek).outcome, FleetBulkOutcome.unsure);
        expect(row(creek).canUndo, isFalse);
        expect(row(ridge).canUndo, isTrue);
      },
    );
  });
}
