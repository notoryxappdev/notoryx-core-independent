import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/repeater_settings.dart';
import 'package:notoryx_core/app/repeater_settings_form.dart';

void main() {
  group('commands', () {
    test('read commands; passwords have none', () {
      expect(RepeaterSetting.name.readCommand, 'get name');
      expect(RepeaterSetting.txPower.readCommand, 'get tx');
      expect(RepeaterSetting.rxGain.readCommand, 'get radio.rxgain');
      expect(RepeaterSetting.pathHashMode.readCommand, 'get path.hash.mode');
      expect(RepeaterSetting.adminPassword.readCommand, isNull);
      expect(RepeaterSetting.guestPassword.readCommand, isNull);
      expect(RepeaterSetting.readOnlyPassword.readCommand, isNull);
    });

    test('set commands', () {
      expect(
        RepeaterSetting.name.setCommand(' Ridge Relay '),
        'set name Ridge Relay',
      );
      expect(
        RepeaterSetting.adminPassword.setCommand('s3cret'),
        'password s3cret',
      );
      expect(
        RepeaterSetting.guestPassword.setCommand('hello'),
        'set guest.password hello',
      );
      expect(
        RepeaterSetting.readOnlyPassword.setCommand('look'),
        'set ro.password look',
      );
      expect(
        RepeaterSetting.radio.setCommand('910.525, 62.5, 7, 5'),
        'set radio 910.525,62.5,7,5',
      );
      expect(RepeaterSetting.txPower.setCommand('20'), 'set tx 20');
      expect(RepeaterSetting.rxGain.setCommand('on'), 'set radio.rxgain on');
      expect(RepeaterSetting.repeat.setCommand('off'), 'set repeat off');
      expect(RepeaterSetting.multiAcks.setCommand('on'), 'set multi.acks 1');
      expect(RepeaterSetting.multiAcks.setCommand('off'), 'set multi.acks 0');
      expect(
        RepeaterSetting.loopDetect.setCommand('strict'),
        'set loop.detect strict',
      );
      expect(RepeaterSetting.dutyCycle.setCommand('25.0'), 'set dutycycle 25');
      expect(RepeaterSetting.latitude.setCommand('47,5'), 'set lat 47.5');
      expect(
        RepeaterSetting.ownerInfo.setCommand('Sam\nHill club\n'),
        'set owner.info Sam|Hill club',
      );
      expect(
        RepeaterSetting.agcResetInterval.setCommand('8'),
        'set agc.reset.interval 8',
      );
    });

    test('actions', () {
      expect(floodAdvertCommand, 'advert');
      expect(zeroHopAdvertCommand, 'advert.zerohop');
      expect(rebootCommand, 'reboot');
      expect(
        clockCommand(DateTime.fromMillisecondsSinceEpoch(1767000000123)),
        'time 1767000000',
      );
    });
  });

  group('reading a reply', () {
    String? got(RepeaterSetting s, String reply) => switch (s.parseGet(reply)) {
      GotValue(:final value) => value,
      GetFailed() => null,
    };

    test('both arrow forms', () {
      expect(got(RepeaterSetting.name, '> Ridge Relay'), 'Ridge Relay');
      expect(got(RepeaterSetting.name, '-> Ridge Relay'), 'Ridge Relay');
      expect(got(RepeaterSetting.name, '  >Ridge Relay\n'), 'Ridge Relay');
    });

    test('anything else is a failure that keeps the reply', () {
      final reply = RepeaterSetting.name.parseGet('unknown config');
      expect(reply, isA<GetFailed>());
      expect((reply as GetFailed).reply, 'unknown config');
      expect(RepeaterSetting.txPower.parseGet('> lots'), isA<GetFailed>());
      expect(RepeaterSetting.rxGain.parseGet('> maybe'), isA<GetFailed>());
      expect(RepeaterSetting.radio.parseGet('> 910.5,62.5'), isA<GetFailed>());
      expect(RepeaterSetting.floodMax.parseGet('> 1.5'), isA<GetFailed>());
    });

    test('numbers, with units dropped', () {
      expect(got(RepeaterSetting.txPower, '> 22'), '22');
      expect(got(RepeaterSetting.dutyCycle, '> 50.0%'), '50');
      expect(got(RepeaterSetting.dutyCycle, '> 12.5%'), '12.5');
      expect(got(RepeaterSetting.airtimeFactor, '> 1.0'), '1');
      expect(got(RepeaterSetting.latitude, '> -33.25'), '-33.25');
    });

    test('switches in any spelling', () {
      expect(got(RepeaterSetting.repeat, '> on'), 'on');
      expect(got(RepeaterSetting.repeat, '> OFF'), 'off');
      expect(got(RepeaterSetting.multiAcks, '> 1'), 'on');
      expect(got(RepeaterSetting.multiAcks, '> 0'), 'off');
      expect(got(RepeaterSetting.allowReadOnly, '> true'), 'on');
    });

    test('choices, radio and owner lines', () {
      expect(got(RepeaterSetting.loopDetect, '> Moderate'), 'moderate');
      expect(got(RepeaterSetting.loopDetect, '> sometimes'), isNull);
      expect(got(RepeaterSetting.pathHashMode, '> 2'), '2');
      expect(got(RepeaterSetting.advertInterval, '> 120'), '120');
      expect(
        got(RepeaterSetting.radio, '> 910.5250,62.50,7,5'),
        '910.525,62.5,7,5',
      );
      expect(
        got(RepeaterSetting.ownerInfo, '> Sam|Hill club'),
        'Sam\nHill club',
      );
    });
  });

  group('checking a value', () {
    SettingProblemKind? bad(RepeaterSetting s, String v, {String? read}) =>
        s.validate(v, read: read)?.kind;

    test('name and passwords must not be empty', () {
      expect(bad(RepeaterSetting.name, '  '), SettingProblemKind.empty);
      expect(bad(RepeaterSetting.name, 'Ridge Relay'), isNull);
      expect(bad(RepeaterSetting.adminPassword, ''), SettingProblemKind.empty);
      expect(bad(RepeaterSetting.adminPassword, 'pw'), isNull);
    });

    test('too long to send', () {
      expect(
        bad(RepeaterSetting.ownerInfo, 'x' * 150),
        SettingProblemKind.tooLong,
      );
      expect(bad(RepeaterSetting.ownerInfo, 'x' * 100), isNull);
    });

    test('transmit power 1 to 30, whole', () {
      expect(bad(RepeaterSetting.txPower, '1'), isNull);
      expect(bad(RepeaterSetting.txPower, '30'), isNull);
      expect(
        RepeaterSetting.txPower.validate('0'),
        const SettingProblem.outOfRange(1, 30),
      );
      expect(bad(RepeaterSetting.txPower, '31'), SettingProblemKind.outOfRange);
      expect(bad(RepeaterSetting.txPower, '2.5'), SettingProblemKind.notWhole);
      expect(bad(RepeaterSetting.txPower, 'abc'), SettingProblemKind.notNumber);
      expect(bad(RepeaterSetting.txPower, ''), SettingProblemKind.empty);
    });

    test('position limits', () {
      expect(bad(RepeaterSetting.latitude, '90'), isNull);
      expect(
        bad(RepeaterSetting.latitude, '-90.01'),
        SettingProblemKind.outOfRange,
      );
      expect(bad(RepeaterSetting.longitude, '-180'), isNull);
      expect(
        bad(RepeaterSetting.longitude, '180.5'),
        SettingProblemKind.outOfRange,
      );
    });

    test('duty cycle 1 to 100', () {
      expect(bad(RepeaterSetting.dutyCycle, '1'), isNull);
      expect(bad(RepeaterSetting.dutyCycle, '12.5'), isNull);
      expect(
        bad(RepeaterSetting.dutyCycle, '0.5'),
        SettingProblemKind.outOfRange,
      );
      expect(
        bad(RepeaterSetting.dutyCycle, '101'),
        SettingProblemKind.outOfRange,
      );
    });

    test('local advert interval: off, or 60 to 240 in tens', () {
      expect(bad(RepeaterSetting.advertInterval, '0'), isNull);
      expect(bad(RepeaterSetting.advertInterval, '60'), isNull);
      expect(bad(RepeaterSetting.advertInterval, '240'), isNull);
      expect(
        RepeaterSetting.advertInterval.validate('50'),
        const SettingProblem.outOfRange(60, 240, orOff: true),
      );
      expect(
        RepeaterSetting.advertInterval.validate('65'),
        const SettingProblem.notMultiple(10),
      );
      expect(
        bad(RepeaterSetting.advertInterval, '250'),
        SettingProblemKind.outOfRange,
      );
      // A value the repeater already has stays allowed.
      expect(bad(RepeaterSetting.advertInterval, '2', read: '2'), isNull);
      expect(RepeaterSetting.advertInterval.options('2'), contains('2'));
      expect(RepeaterSetting.advertInterval.options('120').length, 20);
    });

    test('flood advert interval: off, or 3 to 168', () {
      expect(bad(RepeaterSetting.floodAdvertInterval, '0'), isNull);
      expect(bad(RepeaterSetting.floodAdvertInterval, '3'), isNull);
      expect(bad(RepeaterSetting.floodAdvertInterval, '168'), isNull);
      expect(
        bad(RepeaterSetting.floodAdvertInterval, '2'),
        SettingProblemKind.outOfRange,
      );
      expect(
        bad(RepeaterSetting.floodAdvertInterval, '169'),
        SettingProblemKind.outOfRange,
      );
    });

    test('flood hops 0 to 64', () {
      expect(bad(RepeaterSetting.floodMax, '0'), isNull);
      expect(bad(RepeaterSetting.floodMax, '64'), isNull);
      expect(
        bad(RepeaterSetting.floodMax, '65'),
        SettingProblemKind.outOfRange,
      );
      expect(
        bad(RepeaterSetting.floodMax, '-1'),
        SettingProblemKind.outOfRange,
      );
    });

    test('advanced ranges', () {
      expect(bad(RepeaterSetting.txDelay, '2'), isNull);
      expect(
        bad(RepeaterSetting.txDelay, '2.1'),
        SettingProblemKind.outOfRange,
      );
      expect(
        bad(RepeaterSetting.directTxDelay, '-0.1'),
        SettingProblemKind.outOfRange,
      );
      expect(bad(RepeaterSetting.rxDelay, '12.5'), isNull);
      expect(
        RepeaterSetting.rxDelay.validate('-1'),
        const SettingProblem.tooLow(0),
      );
      expect(bad(RepeaterSetting.airtimeFactor, '1.5'), isNull);
      expect(bad(RepeaterSetting.interferenceThreshold, '0'), isNull);
      expect(bad(RepeaterSetting.interferenceThreshold, '14'), isNull);
      expect(
        bad(RepeaterSetting.interferenceThreshold, '1.5'),
        SettingProblemKind.notWhole,
      );
      expect(bad(RepeaterSetting.agcResetInterval, '0'), isNull);
      expect(bad(RepeaterSetting.agcResetInterval, '240'), isNull);
      expect(
        bad(RepeaterSetting.agcResetInterval, '6'),
        SettingProblemKind.notMultiple,
      );
      expect(
        bad(RepeaterSetting.agcResetInterval, '244'),
        SettingProblemKind.outOfRange,
      );
      expect(bad(RepeaterSetting.pathHashMode, '2'), isNull);
      expect(
        bad(RepeaterSetting.pathHashMode, '3'),
        SettingProblemKind.outOfRange,
      );
      expect(bad(RepeaterSetting.loopDetect, 'strict'), isNull);
      expect(bad(RepeaterSetting.loopDetect, 'sometimes'), isNotNull);
    });

    test('radio: all four, each in range', () {
      const radio = RepeaterSetting.radio;
      expect(bad(radio, '910.525,62.5,7,5'), isNull);
      expect(bad(radio, '300,7.8,5,5'), isNull);
      expect(bad(radio, '2500,500,12,8'), isNull);
      expect(bad(radio, '910.525,,7,5'), SettingProblemKind.radioIncomplete);
      expect(bad(radio, '910.525,62.5,7'), SettingProblemKind.radioIncomplete);
      expect(bad(radio, 'x,62.5,7,5'), SettingProblemKind.notNumber);
      expect(
        radio.validate('299,62.5,7,5'),
        const SettingProblem.outOfRange(300, 2500, part: RadioPart.freq),
      );
      expect(radio.validate('2501,62.5,7,5')?.part, RadioPart.freq);
      expect(bad(radio, '910,100,7,5'), SettingProblemKind.badBandwidth);
      // A bandwidth the repeater already uses stays allowed.
      expect(bad(radio, '910,100,7,5', read: '915,100,9,6'), isNull);
      expect(radio.validate('910,125,4,5')?.part, RadioPart.sf);
      expect(radio.validate('910,125,13,5')?.part, RadioPart.sf);
      expect(radio.validate('910,125,7,4')?.part, RadioPart.cr);
      expect(radio.validate('910,125,7,9')?.part, RadioPart.cr);
      expect(bad(radio, '910,125,7.5,5'), SettingProblemKind.notWhole);
    });

    test('every listed bandwidth is accepted', () {
      for (final bw in radioBandwidths) {
        expect(
          RepeaterSetting.radio.validate('915,$bw,9,5'),
          isNull,
          reason: '$bw',
        );
      }
      expect(radioBandwidths, [
        7.8,
        10.4,
        15.6,
        20.8,
        31.25,
        41.7,
        62.5,
        125,
        250,
        500,
      ]);
    });
  });

  group('comparing a value read back', () {
    test('numbers by value', () {
      expect(RepeaterSetting.txPower.sameValue('22', '22.0'), isTrue);
      expect(RepeaterSetting.dutyCycle.sameValue('50', '50.0'), isTrue);
      expect(RepeaterSetting.latitude.sameValue('47.50', '47.5'), isTrue);
      expect(RepeaterSetting.txPower.sameValue('22', '20'), isFalse);
      expect(RepeaterSetting.advertInterval.sameValue('120', '120.0'), isTrue);
    });

    test('positions to six decimals, and a little rounding when read back', () {
      const lat = RepeaterSetting.latitude;
      expect(lat.sameValue('40.12345', '40.12350'), isFalse);
      expect(lat.sameValue('40.123456', '40.123457'), isFalse);
      expect(lat.sameValue('40.12345', '40.1234500'), isTrue);
      expect(lat.confirms('40.12346', '40.123456'), isTrue);
      expect(lat.confirms('-120.12345', '-120.12346'), isTrue);
      expect(lat.confirms('40.12350', '40.12345'), isFalse);
      expect(RepeaterSetting.longitude.confirms('7.5', '7.50005'), isFalse);
      expect(RepeaterSetting.txPower.confirms('22', '20'), isFalse);
    });

    test('on, 1 and true are equal', () {
      expect(RepeaterSetting.repeat.sameValue('on', '1'), isTrue);
      expect(RepeaterSetting.repeat.sameValue('on', 'true'), isTrue);
      expect(RepeaterSetting.repeat.sameValue('off', '0'), isTrue);
      expect(RepeaterSetting.repeat.sameValue('on', 'off'), isFalse);
      expect(RepeaterSetting.repeat.sameValue('on', 'perhaps'), isFalse);
    });

    test('text, choices, radio and lines', () {
      expect(
        RepeaterSetting.name.sameValue('Ridge Relay ', 'Ridge Relay'),
        isTrue,
      );
      expect(RepeaterSetting.name.sameValue('Ridge', 'ridge'), isFalse);
      expect(RepeaterSetting.loopDetect.sameValue('Strict', 'strict'), isTrue);
      expect(
        RepeaterSetting.radio.sameValue(
          '910.5250,62.5,7,5',
          '910.525,62.50,7,5',
        ),
        isTrue,
      );
      expect(
        RepeaterSetting.radio.sameValue('910.525,62.5,7,5', '910.525,125,7,5'),
        isFalse,
      );
      expect(
        RepeaterSetting.ownerInfo.sameValue('Sam\nHill', 'Sam\nHill\n'),
        isTrue,
      );
    });

    test('which settings are read back', () {
      expect(RepeaterSetting.txPower.readBack, isTrue);
      expect(RepeaterSetting.name.readBack, isTrue);
      expect(RepeaterSetting.radio.readBack, isFalse);
      expect(RepeaterSetting.ownerInfo.readBack, isFalse);
      expect(RepeaterSetting.adminPassword.readBack, isFalse);
      expect(RepeaterSetting.guestPassword.readBack, isFalse);
    });
  });

  group('reading a set reply', () {
    test('OK in any case, also after a bracket', () {
      expect(parseSetReply('OK'), SetResult.saved);
      expect(parseSetReply('ok'), SetResult.saved);
      expect(parseSetReply(' Ok - done'), SetResult.saved);
      expect(parseSetReply('[OK]'), SetResult.saved);
      expect(parseSetReply('(ok) saved'), SetResult.saved);
    });

    test('the admin password reply', () {
      expect(parseSetReply('password now: s3cret'), SetResult.saved);
    });

    test('a good reply naming a reboot', () {
      expect(
        parseSetReply('OK - reboot to apply'),
        SetResult.savedRebootNeeded,
      );
      expect(parseSetReply('ok, Reboot needed'), SetResult.savedRebootNeeded);
    });

    test('anything else is a failure', () {
      expect(parseSetReply('Error: bad value'), SetResult.refused);
      expect(parseSetReply('unknown config'), SetResult.refused);
      expect(parseSetReply('okay then'), SetResult.refused);
      expect(parseSetReply('Error, reboot'), SetResult.refused);
      expect(parseSetReply(''), SetResult.refused);
    });
  });

  test('radio helpers', () {
    expect(radioParts('910.525,62.5,7,5'), (
      frequency: 910.525,
      bandwidth: 62.5,
      spreadingFactor: 7,
      codingRate: 5,
    ));
    expect(radioParts('910.525,62.5,7'), isNull);
    expect(radioParts(null), isNull);
    expect(inSharedBand(902), isTrue);
    expect(inSharedBand(915.5), isTrue);
    expect(inSharedBand(928), isTrue);
    expect(inSharedBand(869.5), isFalse);
    expect(trimNumber(125), '125');
    expect(trimNumber(31.25), '31.25');
  });
}
