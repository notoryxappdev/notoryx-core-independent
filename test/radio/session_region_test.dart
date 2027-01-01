// A post in a region is one unit: whatever else is sent, nothing but that
// post goes out while the region is set, and a call for help hardly waits.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';

final _region = Uint8List.fromList(List.filled(16, 7));

SendChannelText _text(String text) =>
    SendChannelText(channel: 0, text: text, timestamp: 1);

void main() {
  late FakeRadioLink link;
  late RadioSession session;

  setUp(() {
    link = FakeRadioLink();
    session = RadioSession(link, timeout: const Duration(milliseconds: 50));
  });
  tearDown(() => session.close());

  /// What went out: "+" sets the region, "-" clears it, else the text.
  List<String> log() => [
    for (final f in link.sent)
      f[0] == CommandCode.setFloodScope
          ? (f.length > 2 ? '+' : '-')
          : String.fromCharCodes(f.sublist(7)),
  ];

  Future<void> answer([List<int>? frame]) async {
    link.emit(frame ?? okFrame());
    await Future<void>.delayed(Duration.zero);
  }

  test('others wait until the region is cleared', () async {
    final post = session.runInRegion(_text('post'), _region);
    final direct = session.run(_text('direct'));
    for (var i = 0; i < 4; i++) {
      await answer();
    }
    expect(await post, isTrue);
    await direct;
    expect(log(), ['+', 'post', '-', 'direct']);
  });

  // The SOS comes while the radio is busy with step 0, 1 or 2 of the post.
  for (final (step, order) in [
    (0, ['+', '-', 'sos', '+', 'post', '-', 'later']),
    (1, ['+', 'post', '-', 'sos', 'later']),
    (2, ['+', 'post', '-', 'sos', 'later']),
  ]) {
    test('an SOS during step $step goes first, outside the region', () async {
      final post = session.runInRegion(_text('post'), _region);
      final later = session.run(_text('later'));
      for (var i = 0; i < step; i++) {
        await answer();
      }
      final sos = RadioSession.urgently(() => session.run(_text('sos')));
      while (log().length < order.length) {
        await answer();
      }
      await answer();
      await Future.wait([post, later, sos]);
      expect(log(), order);
    });
  }

  test('an SOS passes everything still waiting', () async {
    final all = [
      session.run(_text('one')),
      session.run(_text('two')),
      session.runInRegion(_text('post'), _region),
      RadioSession.urgently(() => session.run(_text('sos'))),
    ];
    for (var i = 0; i < 6; i++) {
      await answer();
    }
    await Future.wait(all);
    expect(log(), ['one', 'sos', 'two', '+', 'post', '-']);
  });

  test('a radio that knows no regions sends to all', () async {
    final post = session.runInRegion(_text('post'), _region);
    await answer(errorFrame(RadioErrorCode.unsupportedCommand));
    await answer();
    expect(await post, isFalse);
    expect(log(), ['+', 'post']);
  });

  test('a refused post still clears the region first', () async {
    final post = session.runInRegion(_text('post'), _region);
    final failed = expectLater(post, throwsA(isA<RadioRejected>()));
    final next = session.run(_text('next'));
    await answer();
    await answer(errorFrame(RadioErrorCode.tableFull));
    await answer();
    await answer();
    await failed;
    await next;
    expect(log(), ['+', 'post', '-', 'next']);
  });

  test('a clear without an answer is tried once more', () async {
    final post = session.runInRegion(_text('post'), _region);
    await answer();
    await answer();
    await Future<void>.delayed(const Duration(milliseconds: 70));
    expect(log(), ['+', 'post', '-', '-']);
    await answer();
    expect(await post, isTrue);
  });

  test('one that was out counts when the link goes before the clear', () async {
    final out = session.runInRegion(_text('post'), _region);
    await answer();
    await answer();
    final waiting = session.runInRegion(_text('second'), _region);
    final lost = expectLater(waiting, throwsA(isA<RadioDisconnected>()));
    link.drop();
    expect(await out, isTrue);
    await lost;
  });

  test('a radio that never said it left is asked again before anything else '
      'goes on the air, and a call for help still goes out', () async {
    final post = session.runInRegion(_text('post'), _region);
    await answer();
    await answer();
    // Two clears without an answer.
    await Future<void>.delayed(const Duration(milliseconds: 130));
    await post;
    expect(log(), ['+', 'post', '-', '-']);

    final sos = RadioSession.urgently(() => session.run(_text('sos')));
    await Future<void>.delayed(const Duration(milliseconds: 70));
    expect(log().skip(4), ['-', 'sos']);
    await answer();
    await sos;

    final next = session.run(_text('next'));
    await answer();
    await answer();
    await next;
    final last = session.run(_text('last'));
    await answer();
    await last;
    expect(log().skip(6), ['-', 'next', 'last']);
  });
}
