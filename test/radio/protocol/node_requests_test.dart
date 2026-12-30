import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../../support/radio_frames.dart';

void main() {
  final key = PublicKey(List.generate(32, (i) => i + 1));
  final keyHex = key.hex;
  String hex(RadioCommand command) => toHex(command.encode());

  group('commands', () {
    test('share and export a contact', () {
      expect(hex(ShareContact(key)), '10$keyHex');
      expect(hex(ExportContact(key)), '11$keyHex');
      expect(hex(const ExportContact()), '11', reason: 'the radio itself');
    });

    test('custom settings go out as name:value', () {
      expect(hex(const GetCustomSettings()), '28');
      expect(
        hex(const SetCustomSetting('gps', '1')),
        '29${toHex(ascii.encode('gps:1'))}',
      );
    });

    test('requests carry the key, then the question', () {
      expect(hex(SendBinaryRequest(key, const [5, 0, 0])), '32${keyHex}050000');
      expect(hex(SendAnonRequest(key, const [1, 0])), '39${keyHex}0100');
      expect(hex(SendPathDiscovery(key)), '3400$keyHex');
      expect(() => SendBinaryRequest(key, const []), throwsArgumentError);
      expect(() => SendAnonRequest(key, const []), throwsArgumentError);
    });

    test('path size is sent as a mode one less than the bytes', () {
      expect(hex(SetPathHashSize(1)), '3d0000');
      expect(hex(SetPathHashSize(3)), '3d0002');
      expect(() => SetPathHashSize(0), throwsArgumentError);
      expect(() => SetPathHashSize(4), throwsArgumentError);
    });

    test('repeat frequencies', () {
      expect(hex(const GetRepeatFrequencies()), '3c');
    });

    test('area route and region', () {
      expect(
        hex(const PlanAreaRoute(latitude: 1, longitude: -1)),
        '43'
        '40420f00'
        'c0bdf0ff'
        '00',
      );
      expect(
        hex(const PlanAreaRoute(latitude: 0, longitude: 0, wide: true)),
        '43000000000000000002',
      );
      expect(hex(SetAreaRegion('#nc')), '446e63', reason: 'no leading #');
      expect(hex(SetAreaRegion('')), '44');
      expect(() => SetAreaRegion('x' * 32), throwsArgumentError);
    });
  });

  group('replies', () {
    test('exported contact', () {
      final frame = decodeFrame([11, 1, 2, 3]) as ExportedContact;
      expect(frame.advert, [1, 2, 3]);
    });

    test('custom settings, including none and broken ones', () {
      Map<String, String> read(String text) =>
          (decodeFrame([21, ...ascii.encode(text)]) as CustomSettings).values;
      expect(read('gps:1,mode:a:b'), {'gps': '1', 'mode': 'a:b'});
      expect(read(''), isEmpty);
      expect(read(':1,noise'), isEmpty);
    });

    test('repeat frequencies are ranges in kHz', () {
      final frame = decodeFrame([
        26,
        ...u32(433000),
        ...u32(433000),
        ...u32(863000),
        ...u32(870000),
      ]) as RepeatFrequencies;
      expect(frame.ranges, [
        (lowMhz: 433.0, highMhz: 433.0),
        (lowMhz: 863.0, highMhz: 870.0),
      ]);
      expect(frame.allows(433), isTrue);
      expect(frame.allows(869.525), isTrue);
      expect(frame.allows(910.525), isFalse);
      expect((decodeFrame([26]) as RepeatFrequencies).ranges, isEmpty);
    });

    test('area route', () {
      final circle = const AreaCircle(latitude: 35.3, longitude: -83.8);
      final frame =
          decodeFrame([30, 0, 1, ...u32(circle.encode())]) as AreaRoute;
      expect(frame.circles.single.latitude, closeTo(35.3, 0.02));
      expect(frame.circles.single.longitude, closeTo(-83.8, 0.03));
      expect((decodeFrame([30, 4, 0]) as AreaRoute).circles, isEmpty);
      expect(decodeFrame([30, 0, 2, 1]), isA<MalformedFrame>());
    });

    test('a node answered a request', () {
      final frame =
          decodeFrame([0x8C, 0, ...u32(0xD1), 9, 8]) as BinaryResponse;
      expect(frame.tag, 0xD1);
      expect(frame.data, [9, 8]);
      expect(decodeFrame([0x8C, 0, 1]), isA<MalformedFrame>());
    });

    test('a path there and back, with hops of different sizes', () {
      final frame = decodeFrame([
        0x8D,
        0,
        ...[1, 2, 3, 4, 5, 6],
        0x02, 0xAA, 0xBB, // two 1-byte hops
        0x41, 0xCC, 0xDD, // one 2-byte hop
      ]) as PathDiscovered;
      expect(frame.contactPrefix, [1, 2, 3, 4, 5, 6]);
      expect(frame.out, [0xAA, 0xBB]);
      expect(frame.outHashBytes, 1);
      expect(frame.back, [0xCC, 0xDD]);
      expect(frame.backHashBytes, 2);
      expect(
        decodeFrame([0x8D, 0, 1, 2, 3, 4, 5, 6, 0x05, 1]),
        isA<MalformedFrame>(),
        reason: 'cut short',
      );
    });
  });

  group('questions for nodes', () {
    test('neighbours: version, count, offset, order, key size, nonce', () {
      expect(
        toHex(
          neighboursRequest(
            nonce: const [1, 2, 3, 4],
            offset: 0x0102,
            count: 20,
            order: NeighbourOrder.strongest,
          ),
        ),
        '06'
        '00'
        '14'
        '0201'
        '02'
        '06'
        '01020304',
      );
      expect(() => neighboursRequest(nonce: const [1]), throwsArgumentError);
    });

    test('regions carry the way back', () {
      expect(regionsRequest(), [1, 0]);
      expect(regionsRequest(replyPath: const [0xAA, 0xBB]), [1, 2, 0xAA, 0xBB]);
      expect(regionsRequest(replyPath: const [1, 2, 3, 4], hashBytes: 2), [
        1,
        0x42,
        1,
        2,
        3,
        4,
      ]);
      expect(
        () => regionsRequest(replyPath: const [1], hashBytes: 2),
        throwsArgumentError,
      );
    });

    test('a route turns round hop by hop, not byte by byte', () {
      expect(reverseRoute(const [1, 2, 3], 1), [3, 2, 1]);
      expect(reverseRoute(const [1, 2, 3, 4], 2), [3, 4, 1, 2]);
      expect(reverseRoute(const [], 1), isEmpty);
    });
  });

  group('answers', () {
    test('neighbours, with padding after the list', () {
      final page = NeighbourPage.parse([
        ...u16(3),
        ...u16(1),
        ...[0xA1, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6],
        ...u32(90),
        (-10) & 0xFF,
        0,
        0,
      ])!;
      expect(page.total, 3);
      expect(page.neighbours.single.prefix, 'a1a2a3a4a5a6');
      expect(page.neighbours.single.secondsAgo, 90);
      expect(page.neighbours.single.snr, -2.5);
      expect(NeighbourPage.parse([...u16(3), ...u16(2), 1]), isNull);
      expect(NeighbourPage.parse(const []), isNull);
    });

    test('access list stops at the padding', () {
      final list = AccessEntry.parseAll([
        ...List.filled(6, 0x11), 3, //
        ...List.filled(6, 0x22), 2,
        0, 0, 0, 0, 0, 0, 0, 0,
      ]);
      expect(list.map((e) => (e.prefix, e.role)), [
        ('111111111111', 3),
        ('222222222222', 2),
      ]);
      expect(AccessEntry.parseAll(const []), isEmpty);
    });

    test('owner info', () {
      final info = OwnerInfo.parse(
        utf8.encode('v1.18.0\nHill\nCall me\nany time\u0000\u0000'),
      );
      expect(info.firmware, 'v1.18.0');
      expect(info.name, 'Hill');
      expect(info.note, 'Call me\nany time');
      expect(OwnerInfo.parse(utf8.encode('v1')).name, '');
    });

    test('regions, with and without posts that carry none', () {
      final open = RepeaterRegions.parse([
        ...u32(1700000000),
        ...utf8.encode('*,nc,tn\u0000'),
      ])!;
      expect(open.names, ['nc', 'tn']);
      expect(open.anyRegion, isTrue);
      final closed = RepeaterRegions.parse([...u32(1), ...utf8.encode('nc')])!;
      expect(closed.anyRegion, isFalse);
      expect(RepeaterRegions.parse(u32(1))!.names, isEmpty);
      expect(RepeaterRegions.parse(const [1]), isNull);
    });
  });
}
