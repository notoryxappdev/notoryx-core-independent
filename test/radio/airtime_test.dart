import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/radio/protocol/airtime.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/radio_frames.dart';

SelfInfo _radio(int sf, {int bandwidthHz = 125000, int coding = 5}) =>
    decodeFrame(
      selfInfoFrame(
        spreadingFactor: sf,
        bandwidthHz: bandwidthHz,
        codingRate: coding,
      ),
    ) as SelfInfo;

void main() {
  // Published times for a lead-in of 8 symbols, plus the firmware's longer
  // one: 16 symbols, or 32 up to SF8.
  double published(int sf, double ms) {
    final symbol = (1 << sf) / 125;
    return ms + ((sf <= 8 ? 32 : 16) - 8) * symbol;
  }

  test('matches published times', () {
    for (final (sf, bytes, ms) in [
      (7, 235, 368.896),
      (10, 24, 370.688),
      (12, 64, 2793.472),
    ]) {
      expect(
        loraAirtime(bytes, _radio(sf)).inMicroseconds / 1000,
        closeTo(published(sf, ms), 0.01),
        reason: 'SF$sf, $bytes bytes',
      );
    }
  });

  test('a slower setting takes longer, and old code numbers read the same', () {
    final fast = loraAirtime(60, _radio(7, bandwidthHz: 62500));
    final slow = loraAirtime(60, _radio(10, bandwidthHz: 62500));
    expect(slow, greaterThan(fast * 5));
    expect(loraAirtime(60, _radio(9, coding: 1)), loraAirtime(60, _radio(9)));
  });

  test('a packet grows in whole blocks', () {
    // Header 2, channel 1, check 2, then time 4, kind 1, "Me: " and text.
    expect(channelPacketBytes(1, 2), 2 + 1 + 2 + 16);
    expect(channelPacketBytes(7, 2), 2 + 1 + 2 + 16);
    expect(channelPacketBytes(8, 2), 2 + 1 + 2 + 32);
    expect(channelPacketBytes(8, 2, region: true), 2 + 4 + 1 + 2 + 32);
    expect(directPacketBytes(11), 2 + 2 + 2 + 16);
    expect(directPacketBytes(12, routeBytes: 3), 2 + 2 + 2 + 32 + 3);
  });

  test('settings that make no sense cost nothing', () {
    expect(loraAirtime(60, _radio(0)), Duration.zero);
    expect(loraAirtime(60, _radio(9, bandwidthHz: 0)), Duration.zero);
  });
}
