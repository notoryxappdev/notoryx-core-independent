import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/fhss.dart';

void main() {
  group('FhssPlan text', () {
    test('prints the way the firmware does', () {
      expect(FhssPlan.us50.text, '50,1,902.000,928.000,125.000,7,5');
      expect(
        FhssPlan.firmwareDefault.setCommand,
        'set fhss 64,1,902.000,928.000,125.000,7,5',
      );
      expect(
        const FhssPlan(count: 50, orderSeed: 123, spacingSeed: 42).text,
        '50,123,42,902.000,928.000,125.000,7,5',
      );
      expect(
        const FhssPlan(bwHz: 62500, lowKhz: 902500).text,
        '64,1,902.500,928.000,62.500,7,5',
      );
    });

    test('reads all three firmware forms', () {
      expect(FhssPlan.tryParse('50,902,928,125,7,5'), FhssPlan.us50);
      expect(FhssPlan.tryParse('50,,902,928,125,7,5'), FhssPlan.us50);
      expect(FhssPlan.tryParse('50,default,902,928,125,7,5'), FhssPlan.us50);
      expect(
        FhssPlan.tryParse('50,123,42,902,928,125,7,5'),
        const FhssPlan(count: 50, orderSeed: 123, spacingSeed: 42),
      );
      expect(
        FhssPlan.tryParse('50,,42,902,928,125,7,5'),
        const FhssPlan(count: 50, spacingSeed: 42),
      );
      expect(
        FhssPlan.tryParse('64,1,902.500,928.000,62.500,7,5'),
        const FhssPlan(bwHz: 62500, lowKhz: 902500),
      );
    });

    test('round-trips its own text', () {
      for (final p in [
        FhssPlan.us50,
        FhssPlan.firmwareDefault,
        const FhssPlan(count: 25, bwHz: 250000, sf: 9, cr: 8, orderSeed: 0),
        const FhssPlan(count: 50, spacingSeed: 4294967295),
      ]) {
        expect(FhssPlan.tryParse(p.text), p);
      }
    });

    test('rejects text that is not a plan', () {
      for (final bad in [
        '',
        'off',
        '50,902,928,125,7',
        '50,1,2,3,902,928,125,7,5',
        '50,902.0000,928,125,7,5',
        '50,902,928,125,x,5',
        '-5,902,928,125,7,5',
      ]) {
        expect(FhssPlan.tryParse(bad), isNull, reason: bad);
      }
    });

    test('formats numbers for text fields', () {
      expect(FhssPlan.trimThousandths(902000), '902');
      expect(FhssPlan.trimThousandths(62500), '62.5');
      expect(FhssPlan.trimThousandths(902260), '902.26');
      expect(FhssPlan.parseThousandths('62.5'), 62500);
      expect(FhssPlan.parseThousandths('abc'), isNull);
    });
  });

  group('FhssPlan checks', () {
    test('the two presets are accepted', () {
      expect(FhssPlan.us50.error, isNull);
      expect(FhssPlan.firmwareDefault.error, isNull);
    });

    test('names the first thing the firmware would refuse', () {
      FhssPlanError? err(FhssPlan p) => p.error;
      expect(err(const FhssPlan(count: 1)), FhssPlanError.channelCount);
      expect(err(const FhssPlan(count: 129)), FhssPlanError.channelCount);
      expect(err(const FhssPlan(orderSeed: 4294967296)), FhssPlanError.seed);
      expect(
        err(const FhssPlan(lowKhz: 928000, highKhz: 902000)),
        FhssPlanError.range,
      );
      expect(err(const FhssPlan(lowKhz: 100000)), FhssPlanError.range);
      expect(err(const FhssPlan(bwHz: 0)), FhssPlanError.bandwidth);
      expect(
        err(const FhssPlan(count: 64, bwHz: 500000)),
        FhssPlanError.channelsDoNotFit,
      );
      expect(err(const FhssPlan(sf: 4)), FhssPlanError.spreadingFactor);
      expect(err(const FhssPlan(sf: 13)), FhssPlanError.spreadingFactor);
      expect(err(const FhssPlan(cr: 9)), FhssPlanError.codingRate);
      expect(
        err(const FhssPlan(count: 52, bwHz: 499500, spacingSeed: 1)),
        FhssPlanError.spacingSeedNeedsRoom,
      );
    });

    test('works out spacing, first centre and cycle', () {
      expect(FhssPlan.us50.spacingHz, 520000);
      expect(FhssPlan.us50.firstCenterHz, 902260000);
      expect(FhssPlan.us50.cycle, const Duration(seconds: 20));
      expect(FhssPlan.firmwareDefault.spacingHz, 406250);
      expect(FhssPlan.firmwareDefault.firstCenterHz, 902203125);
      expect(FhssPlan.firmwareDefault.cycle.inMilliseconds, 25600);
      // The firmware documents +/-197 kHz for 50 channels at 125 kHz.
      expect(FhssPlan.us50.maxOffsetKhz, 197);
    });

    test('airtime follows the LoRa formula with a 32-symbol preamble', () {
      // SF7 / 125 kHz / CR 4/5, 255 bytes: 414.25 symbols of 1.024 ms.
      expect(FhssPlan.us50.frameAirtimeMs(255), closeTo(424.19, 0.01));
      expect(FhssPlan.us50.maxBytesInSlot, 239);
      // The firmware's own long-frame test: 254 bytes at SF12 is 9806 ms.
      expect(const FhssPlan(sf: 12).frameAirtimeMs(254), closeTo(9806, 1));
      expect(const FhssPlan(sf: 12).maxBytesInSlot, 0);
      expect(
        const FhssPlan(count: 25, bwHz: 500000).maxBytesInSlot,
        FhssPlan.maxFrameBytes,
      );
    });
  });

  group('FhssPlan advisories', () {
    test('the 50-channel preset only flags long packets', () {
      expect(FhssPlan.us50.advisories, [FhssAdvisory.longPackets]);
    });

    test('flags plans outside the US hopping rules', () {
      expect(
        const FhssPlan(count: 40).advisories,
        contains(FhssAdvisory.tooFewChannels),
      );
      expect(
        const FhssPlan(count: 25, bwHz: 250000).advisories,
        isNot(contains(FhssAdvisory.tooFewChannels)),
      );
      expect(
        const FhssPlan(count: 24, bwHz: 250000).advisories,
        contains(FhssAdvisory.tooFewChannels),
      );
      expect(
        const FhssPlan(count: 50, lowKhz: 860000, highKhz: 930000).advisories,
        contains(FhssAdvisory.outsideUsBand),
      );
      expect(
        const FhssPlan(count: 30, bwHz: 812500).advisories,
        contains(FhssAdvisory.bandwidthTooWide),
      );
      expect(
        const FhssPlan(count: 50, spacingSeed: 42).advisories,
        contains(FhssAdvisory.tightSpacing),
      );
    });
  });

  group('FhssStatus', () {
    test('reads a hopping radio', () {
      final s = FhssStatus.tryParse(
        '> 50,1,902.000,928.000,125.000,7,5 auto locked slot=3 '
        'hz=912140000 radio2=off',
      )!;
      expect(s.plan, FhssPlan.us50);
      expect(s.mode, FhssMode.auto);
      expect(s.lock, FhssLock.locked);
      expect(s.lock.onSchedule, isTrue);
      expect(s.slot, 3);
      expect(s.frequencyHz, 912140000);
      expect(s.active, isTrue);
    });

    test('reads a radio with hopping off', () {
      final s = FhssStatus.tryParse('> 64,1,902.000,928.000,125.000,7,5 off')!;
      expect(s.plan, FhssPlan.firmwareDefault);
      expect(s.mode, FhssMode.off);
      expect(s.lock, FhssLock.off);
      expect(s.active, isFalse);
      expect(s.slot, isNull);
    });

    test('reads every lock state', () {
      for (final lock in FhssLock.values.where((l) => l != FhssLock.off)) {
        final s = FhssStatus.tryParse(
          '> 50,1,902.000,928.000,125.000,7,5 follow ${lock.keyword} '
          'slot=0 hz=902260000 radio2=off',
        );
        expect(s?.lock, lock);
      }
      expect(FhssLock.search.onSchedule, isFalse);
      expect(FhssLock.tentative.onSchedule, isFalse);
    });

    test('firmware without hopping gives no status', () {
      for (final reply in [
        'Unknown command',
        'get fhssUnknown command',
        'Err - FHSS unsupported',
        '',
        '> off',
        '> 50,1,902.000,928.000,125.000,7,5 auto',
      ]) {
        expect(FhssStatus.tryParse(reply), isNull, reason: reply);
      }
    });
  });

  test('set replies', () {
    expect(fhssReplyOk('OK - FHSS auto, radio2 suspended'), isTrue);
    expect(fhssReplyOk('OK - FHSS off'), isTrue);
    expect(fhssReplyOk('Err - unsupported radio plan'), isFalse);
    expect(FhssPlan.modeCommand(FhssMode.off), 'set fhss off');
    expect(FhssPlan.modeCommand(FhssMode.leader), 'set fhss leader');
  });
}
