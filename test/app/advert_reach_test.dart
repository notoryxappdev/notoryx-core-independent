import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/advert_reach.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/radio_frames.dart';

void main() {
  /// The radio's clock when the advert was sent.
  const sentAt = 1767000000;
  late AdvertCopies copies;
  setUp(() => copies = AdvertCopies(ownKey: toHex(testKey), sentAt: sentAt));

  bool hear(List<int> frame) => copies.add(decodeFrame(frame) as RxLog);

  /// The paths found so far, each with its signal.
  List<String> found() => [
    for (final p in copies.paths) '${p.hops.join(' > ')} ${p.snr}',
  ];

  group('copies of your advert', () {
    test('straight back from one repeater', () {
      // The bytes exactly as they come from the radio.
      final frame = fromHex(
        '8816a6' // heard at 5.5 dB, -90 dBm
        '1101' // a flooded advert, with one ID of 1 byte in its path
        'c4'
        '0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20'
        'c0475269' // when it was sent
        '${'5a' * 64}'
        '81'
        '54657374204e6f6465', // "Test Node"
      );
      expect(hear(frame), isTrue);
      expect(found(), ['c4 5.5']);
    });

    test('by two repeaters, the last being the one heard', () {
      expect(
        hear(
          heardAdvertFrame(
            at: sentAt + 1,
            path: [
              [0xC4],
              [0x1F],
            ],
            snr: -7.25,
          ),
        ),
        isTrue,
      );
      expect(found(), ['c4 > 1f -7.25']);
    });

    test('with longer IDs in the path', () {
      hear(
        heardAdvertFrame(
          at: sentAt,
          path: [
            [0xC4, 0x01],
            [0x1F, 0x02],
          ],
        ),
      );
      expect(found(), ['c401 > 1f02 5.0']);

      copies = AdvertCopies(ownKey: toHex(testKey), sentAt: sentAt);
      hear(
        heardAdvertFrame(
          at: sentAt,
          path: [
            [0xC4, 0x01, 0xAA],
            [0x1F, 0x02, 0xBB],
            [0x1F, 0x03, 0xCC],
          ],
        ),
      );
      expect(found(), ['c401aa > 1f02bb > 1f03cc 5.0']);
    });

    test('kept to a region', () {
      final frame = heardAdvertFrame(
        at: sentAt,
        path: [
          [0xC4],
        ],
        header: 0x10,
      );
      expect(hear(frame), isTrue);
      expect(found(), ['c4 5.0']);
    });

    test('the same path once, at its best signal', () {
      List<int> by(List<int> ids, double snr) => heardAdvertFrame(
        at: sentAt,
        path: [
          for (final id in ids) [id],
        ],
        snr: snr,
      );
      expect(hear(by([0xC4], 2)), isTrue);
      expect(hear(by([0xC4], 2)), isFalse);
      expect(hear(by([0xC4], -3)), isFalse);
      expect(hear(by([0x1F, 0xC4], 1)), isTrue);
      expect(hear(by([0xC4], 6)), isTrue);
      expect(found(), ['c4 6.0', '1f > c4 1.0']);
    });
  });

  group('not counted', () {
    tearDown(() => expect(copies.paths, isEmpty));

    test('someone else’s advert, even with a key that is nearly yours', () {
      final path = [
        [0xC4],
      ];
      for (final key in [
        List.filled(32, 9),
        [...testKey]..last = 0,
      ]) {
        expect(
          hear(heardAdvertFrame(at: sentAt, key: key, path: path)),
          isFalse,
        );
      }
    });

    test('an older advert of yours that is still going round', () {
      expect(
        hear(
          heardAdvertFrame(
            at: sentAt - 1,
            path: [
              [0xC4],
            ],
          ),
        ),
        isFalse,
      );
    });

    test('a copy nobody passed on, or one sent on by hand', () {
      expect(hear(heardAdvertFrame(at: sentAt)), isFalse);
      // Direct, as when a contact is passed on to nearby radios.
      expect(hear(heardAdvertFrame(at: sentAt, header: 0x12)), isFalse);
      expect(
        hear(
          heardAdvertFrame(
            at: sentAt,
            header: 0x13,
            path: [
              [0xC4],
            ],
          ),
        ),
        isFalse,
      );
    });

    test('other packets, and ones cut short', () {
      final frame = heardAdvertFrame(
        at: sentAt,
        path: [
          [0xC4],
        ],
      );
      expect(hear([...frame]..[3] = 0x15), isFalse, reason: 'a channel post');
      for (final length in [4, 5, 20, 40, 100]) {
        expect(hear(frame.sublist(0, length)), isFalse);
      }
    });
  });

  test('an advert of yours sent after this one isn’t mixed in', () {
    List<int> at(int seconds, int id) => heardAdvertFrame(
      at: seconds,
      path: [
        [id],
      ],
    );
    expect(hear(at(sentAt, 0xC4)), isTrue);
    expect(hear(at(sentAt + 10, 0x1F)), isFalse);
    expect(hear(at(sentAt, 0x2E)), isTrue);
    expect(found(), ['c4 5.0', '2e 5.0']);
  });

  group('the repeaters', () {
    List<String> list(List<AdvertPath> paths) => [
      for (final r in relaysIn(paths))
        '${r.hash} ${r.snr} ${[for (final p in r.paths) p.join('>')]}',
    ];

    test('the ones heard first, by signal, then the ones before them', () {
      expect(
        list([
          (hops: ['c4'], snr: -2),
          (hops: ['aa', '1f'], snr: 7),
          (hops: ['aa', 'bb', 'c4'], snr: 3),
        ]),
        ['1f 7.0 [aa>1f]', 'c4 3.0 [c4, aa>bb>c4]', 'aa null []', 'bb null []'],
      );
    });

    test('one that is both heard and passed through is listed once', () {
      expect(
        list([
          (hops: ['c4', '1f'], snr: 1),
          (hops: ['c4'], snr: 0),
        ]),
        ['1f 1.0 [c4>1f]', 'c4 0.0 [c4]'],
      );
      expect(list([]), isEmpty);
    });
  });

  test('the seconds left are rounded up and never negative', () {
    final start = DateTime.utc(2026, 12, 30, 9);
    int left(int milliseconds) => secondsLeft(
      start,
      advertWaitTime,
      start.add(Duration(milliseconds: milliseconds)),
    );
    expect([left(0), left(1), left(1000)], [60, 60, 59]);
    expect([left(59001), left(60000), left(90000)], [1, 0, 0]);
    expect(left(-1), 0, reason: 'the clock was set back');
    expect(secondsLeft(null, advertWaitTime, start), 0);
  });
}
