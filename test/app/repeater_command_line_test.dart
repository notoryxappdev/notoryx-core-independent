import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/repeater_command_line.dart';
import 'package:notoryx_core/radio/radio.dart';

void main() {
  test('tags are two uppercase hex digits', () {
    expect(commandTag(0x4F), '4F');
    expect(commandTag(5), '05');
    expect(commandTag(256 + 0xAB), 'AB');
  });

  test('a tag is split off a reply', () {
    expect(splitTag('4F|> Ridge Relay'), (tag: '4F', text: '> Ridge Relay'));
    expect(splitTag('0A|line one\nline two').text, 'line one\nline two');
    expect(splitTag('> Ridge Relay'), (tag: null, text: '> Ridge Relay'));
    // Lowercase or longer prefixes are not tags.
    expect(splitTag('4f|OK').tag, isNull);
    expect(splitTag('OK|then').tag, isNull);
    expect(splitTag('Sam|Hill club').tag, isNull);
  });

  group('how long to wait', () {
    Duration wait(int ms, int hops, {bool flood = false}) => replyWait(
      airtime: Duration(milliseconds: ms),
      hops: hops,
      flood: flood,
    );

    test('at least 12 s on a route and 20 s flooding', () {
      expect(wait(100, 0), const Duration(seconds: 12));
      expect(wait(100, 0, flood: true), const Duration(seconds: 20));
    });

    test('grows with airtime and hops', () {
      expect(wait(1000, 3), const Duration(seconds: 20));
      expect(wait(1000, 5), greaterThan(wait(1000, 3)));
      expect(wait(1500, 3), greaterThan(wait(1000, 3)));
    });

    test('never over 45 s', () {
      expect(wait(3000, 10), const Duration(seconds: 45));
      expect(wait(3000, 0, flood: true), const Duration(seconds: 45));
    });
  });

  test('a typed command gets a tag, once, when there is room', () {
    expect(tagTyped('ver'), matches(RegExp(r'^[0-9A-F]{2}\|ver$')));
    expect(tagTyped('4F|ver'), '4F|ver');
    expect(tagTyped('x' * 156), hasLength(159));
    expect(tagTyped('x' * 157), 'x' * 157);
  });

  group('asking', () {
    late StreamController<String> replies;
    late List<String> sent;
    var now = DateTime.utc(2026, 12, 30);

    RepeaterCommandLine line({
      Duration wait = const Duration(milliseconds: 60),
      Future<void> Function(String)? send,
    }) => RepeaterCommandLine(
      send: send ?? (tagged) async => sent.add(tagged),
      replies: replies.stream,
      wait: () => wait,
      clock: () => now,
      firstTag: 0x4F,
    );

    setUp(() {
      replies = StreamController<String>();
      sent = [];
      now = DateTime.utc(2026, 12, 30);
    });

    test(
      'the command goes out tagged and its answer comes back bare',
      () async {
        final l = line();
        final asked = l.ask('get name');
        await pumpEventQueue();
        expect(sent, ['4F|get name']);
        replies.add('4F|> Ridge Relay');
        final reply = await asked;
        expect((reply as CommandAnswered).text, '> Ridge Relay');
        l.dispose();
      },
    );

    test('each command gets the next tag', () async {
      final l = line();
      final a = l.ask('get name');
      await pumpEventQueue();
      replies.add('4F|> a');
      await a;
      final b = l.ask('get tx');
      await pumpEventQueue();
      expect(sent.last, '50|get tx');
      replies.add('50|> 22');
      expect(((await b) as CommandAnswered).text, '> 22');
      l.dispose();
    });

    test('an answer under an unknown tag is ignored', () async {
      final l = line();
      final asked = l.ask('get name');
      await pumpEventQueue();
      replies.add('AA|> somebody else');
      expect(await asked, isA<CommandNoReply>());
      l.dispose();
    });

    test('an untagged answer goes to the oldest waiting command', () async {
      final l = line();
      final first = l.ask('get name');
      final second = l.ask('get tx');
      await pumpEventQueue();
      replies.add('> Ridge Relay');
      replies.add('> 22');
      expect(((await first) as CommandAnswered).text, '> Ridge Relay');
      expect(((await second) as CommandAnswered).text, '> 22');
      l.dispose();
    });

    test('an untagged answer is never for a question given up on', () async {
      final l = line();
      final late = <LateAnswer>[];
      l.late.listen(late.add);
      // The answer to this one is lost on the way.
      expect(await l.ask('get name'), isA<CommandNoReply>());
      final next = l.ask('get radio');
      await pumpEventQueue();
      replies.add('> 910.525,62.5,7,5');
      expect(
        (await next),
        isA<CommandAnswered>().having(
          (r) => r.text,
          'text',
          '> 910.525,62.5,7,5',
        ),
      );
      expect(late, isEmpty);
      // With nothing being asked, it belongs to nobody here.
      expect(await l.ask('get tx'), isA<CommandNoReply>());
      replies.add('v1.18.0');
      await pumpEventQueue();
      expect(late, isEmpty);
      l.dispose();
    });

    test('a line closed before it could listen does not hang', () async {
      final l = RepeaterCommandLine(
        send: (tagged) async => sent.add(tagged),
        replies: replies.stream,
        wait: () => const Duration(milliseconds: 60),
        ready: Completer<void>().future,
      );
      final asked = l.ask('get name');
      final only = l.sendOnly('reboot');
      l.dispose();
      expect(await asked, isA<CommandNotSent>());
      expect(await only, isFalse);
      expect(sent, isEmpty);
    });

    test('no answer in time', () async {
      final l = line();
      expect(await l.ask('get name'), isA<CommandNoReply>());
      l.dispose();
    });

    test('an answer to any attempt’s tag counts', () async {
      final l = line();
      final asked = l.ask('get name', attempts: 2);
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(sent, ['4F|get name', '50|get name']);
      // The answer to the first attempt arrives during the second.
      replies.add('4F|> Ridge Relay');
      expect(((await asked) as CommandAnswered).text, '> Ridge Relay');
      l.dispose();
    });

    test('a late answer is passed on as late, within two minutes', () async {
      final l = line();
      final late = <LateAnswer>[];
      l.late.listen(late.add);
      expect(await l.ask('get name'), isA<CommandNoReply>());
      now = now.add(const Duration(seconds: 100));
      replies.add('4F|> Ridge Relay');
      await pumpEventQueue();
      expect(late, [(command: 'get name', text: '> Ridge Relay')]);
      // Only once.
      replies.add('4F|> Ridge Relay');
      await pumpEventQueue();
      expect(late, hasLength(1));
      l.dispose();
    });

    test('after two minutes a late answer is no longer known', () async {
      final l = line();
      final late = <LateAnswer>[];
      l.late.listen(late.add);
      expect(await l.ask('get name'), isA<CommandNoReply>());
      now = now.add(const Duration(seconds: 121));
      replies.add('4F|> Ridge Relay');
      await pumpEventQueue();
      expect(late, isEmpty);
      l.dispose();
    });

    test('a command the radio cannot send', () async {
      final l = line(
        send: (_) async => throw const RadioRejected(RadioErrorCode.tableFull),
      );
      expect(await l.ask('get name'), isA<CommandNotSent>());
      expect(await l.sendOnly('reboot'), isFalse);
      l.dispose();
    });

    test('a command too long to send', () async {
      final l = line(send: (_) async => throw ArgumentError('too long'));
      expect(await l.ask('set name x'), isA<CommandNotSent>());
      l.dispose();
    });

    test('send only does not wait', () async {
      final l = line(wait: const Duration(minutes: 5));
      expect(await l.sendOnly('reboot'), isTrue);
      expect(sent, ['4F|reboot']);
      l.dispose();
    });

    test('nothing goes out before listening has started', () async {
      final ready = Completer<void>();
      final l = RepeaterCommandLine(
        send: (tagged) async => sent.add(tagged),
        replies: replies.stream,
        wait: () => const Duration(milliseconds: 60),
        ready: ready.future,
        firstTag: 1,
      );
      final asked = l.ask('get name');
      await pumpEventQueue();
      expect(sent, isEmpty);
      ready.complete();
      await pumpEventQueue();
      expect(sent, ['01|get name']);
      replies.add('01|> x');
      await asked;
      l.dispose();
    });
  });
}
