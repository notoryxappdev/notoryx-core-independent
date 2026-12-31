import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/trip_ruok.dart';

void main() {
  group('reading a reply', () {
    test('starting with ok, okay, yes, fine, safe or a thumbs up is OK', () {
      for (final text in [
        'OK',
        'ok',
        'Okay, at the hut',
        'YES',
        'fine thanks',
        'Safe and dry',
        '👍',
        '👍 all good',
        '  ok  ',
        'Ok.',
        'OK, no help needed',
        'Yes, no problem',
      ]) {
        expect(classifyRuokReply(text), RuokReply.ok, reason: text);
      }
    });

    test('help, sos, no, injured or emergency means help', () {
      for (final text in [
        'HELP',
        'help me',
        'Need help at the gully',
        'SOS',
        'No',
        'no, twisted ankle',
        'Sam is injured',
        'Emergency',
      ]) {
        expect(classifyRuokReply(text), RuokReply.help, reason: text);
      }
    });

    test('a call for help wins over a friendly start', () {
      expect(classifyRuokReply('Yes I need help'), RuokReply.help);
      expect(classifyRuokReply('OK but Sam is injured'), RuokReply.help);
      expect(classifyRuokReply('ok... sos'), RuokReply.help);
    });

    test('only whole words count', () {
      // "know", "nothing", "okra" and "helper" are none of the words.
      expect(classifyRuokReply('I know'), RuokReply.other);
      expect(classifyRuokReply('nothing new'), RuokReply.other);
      expect(classifyRuokReply('okra soup tonight'), RuokReply.other);
      expect(classifyRuokReply('The helper left'), RuokReply.other);
    });

    test('the name a reply starts with is no part of the answer', () {
      expect(classifyRuokReply('@[Sam] OK'), RuokReply.ok);
      expect(classifyRuokReply('@[Sam] yes, at the hut'), RuokReply.ok);
      expect(classifyRuokReply('@[Sam] help'), RuokReply.help);
      expect(classifyRuokReply('@[Sam] on my way'), RuokReply.other);
      // The asker's own name can hold one of the words.
      expect(classifyRuokReply('@[Base No 2] OK'), RuokReply.ok);
      expect(classifyRuokReply('@[SOS Team] fine'), RuokReply.ok);
      expect(classifyRuokReply('@[Help Desk] back at 6'), RuokReply.other);
    });

    test('anything else is an answer to read', () {
      for (final text in ['On my way', 'Back at 6', '', '?', 'not ok']) {
        expect(classifyRuokReply(text), RuokReply.other, reason: text);
      }
    });
  });

  group('a round', () {
    final asked = DateTime(2026, 12, 30, 10);
    RuokRound round() => RuokRound(
      startedAt: asked,
      people: [
        RuokPerson(key: 'a1', askedAt: asked),
        RuokPerson(key: 'b2', askedAt: asked),
        RuokPerson(key: 'c3', askedAt: asked, sent: false),
      ],
    );

    test('waiting turns into no answer after 15 minutes', () {
      final person = round().people.first;
      expect(person.stateAt(asked), RuokState.waiting);
      expect(
        person.stateAt(asked.add(const Duration(minutes: 14, seconds: 59))),
        RuokState.waiting,
      );
      expect(
        person.stateAt(asked.add(const Duration(minutes: 15))),
        RuokState.noAnswer,
      );
      expect(round().people.last.stateAt(asked), RuokState.notSent);
    });

    test('the first message after the question is the answer', () {
      final after = asked.add(const Duration(minutes: 2));
      final answered = round().withAnswer('a1', 'OK here', after)!;
      expect(answered.people.first.reply, RuokReply.ok);
      expect(answered.people.first.text, 'OK here');
      expect(answered.people.first.answeredAt, after);
      expect(answered.people.first.stateAt(after), RuokState.ok);
      // A second message doesn't change the answer, unless it calls for
      // help.
      expect(
        answered.withAnswer(
          'a1',
          'Back at 6',
          after.add(const Duration(minutes: 1)),
        ),
        isNull,
      );
    });

    test('a later call for help changes an answer, once', () {
      final first = asked.add(const Duration(minutes: 2));
      final later = asked.add(const Duration(minutes: 5));
      for (final start in ['wait', 'OK']) {
        final answered = round().withAnswer('a1', start, first)!;
        final upgraded = answered.withAnswer('a1', 'HELP broken leg', later)!;
        expect(upgraded.people.first.reply, RuokReply.help, reason: start);
        expect(upgraded.people.first.text, 'HELP broken leg');
        expect(upgraded.people.first.answeredAt, later);
        // Asked when they were asked, so the two hours still count from it.
        expect(upgraded.people.first.askedAt, asked);
        // Nothing takes it back, and a second call changes nothing more.
        final after = later.add(const Duration(minutes: 1));
        expect(upgraded.withAnswer('a1', 'OK now', after), isNull);
        expect(upgraded.withAnswer('a1', 'help', after), isNull);
      }
    });

    test('a later call for help counts only within two hours', () {
      final answered = round().withAnswer('a1', 'OK', asked)!;
      expect(
        answered.withAnswer('a1', 'help', asked.add(const Duration(hours: 3))),
        isNull,
      );
    });

    test('what a phone sends by itself is no answer', () {
      final at = asked.add(const Duration(minutes: 1));
      const echo = '[auto] You wrote: Are you OK? Reply OK or HELP.';
      expect(round().withAnswer('a1', echo, at), isNull);
      expect(round().withAnswer('a1', '[bot] ok', at), isNull);
      final answered = round().withAnswer('a1', 'OK', at)!;
      expect(answered.withAnswer('a1', echo, at), isNull);
    });

    test('a reaction to a message does not use up the answer', () {
      final at = asked.add(const Duration(minutes: 1));
      const heart = '❤️ re "Are you OK? Reply OK or …"';
      const thumb = '👍 re "Are you OK? Reply OK or …"';
      expect(round().withAnswer('a1', heart, at), isNull);
      expect(round().withAnswer('a1', thumb, at), isNull);
      // What they write afterwards is still their answer.
      final answered = round().withAnswer(
        'a1',
        'HELP',
        at.add(const Duration(minutes: 1)),
      )!;
      expect(answered.people.first.reply, RuokReply.help);
    });

    test('something written before the question is not an answer', () {
      expect(
        round().withAnswer(
          'a1',
          'OK',
          asked.subtract(const Duration(seconds: 1)),
        ),
        isNull,
      );
    });

    test('a late reply still counts within two hours, not after', () {
      final late = asked.add(const Duration(minutes: 90));
      final answered = round().withAnswer('a1', 'help', late)!;
      expect(answered.people.first.stateAt(late), RuokState.help);
      expect(
        round().withAnswer('a1', 'help', asked.add(const Duration(hours: 3))),
        isNull,
      );
    });

    test('someone not asked, or not on the trip, changes nothing', () {
      expect(round().withAnswer('zz', 'OK', asked), isNull);
      expect(round().withAnswer('c3', 'OK', asked), isNull);
    });

    test('the tally counts each state', () {
      final now = asked.add(const Duration(minutes: 5));
      var r = round().withAnswer('a1', 'HELP', now)!;
      expect(r.tally(now), {
        RuokState.help: 1,
        RuokState.waiting: 1,
        RuokState.notSent: 1,
      });
      r = r.withAnswer('b2', 'On my way', now)!;
      expect(r.tally(now)[RuokState.answered], 1);
      expect(round().tally(asked.add(const Duration(minutes: 20))), {
        RuokState.noAnswer: 2,
        RuokState.notSent: 1,
      });
    });

    test('ask again goes to those waiting, silent or never reached', () {
      final now = asked.add(const Duration(minutes: 20));
      final r = round().withAnswer('a1', 'ok', asked)!;
      expect(r.toAskAgain(now), ['b2', 'c3']);
      expect(r.toAskAgain(asked), ['b2', 'c3']);
    });

    test('survives being stored', () {
      final answered = round().withAnswer(
        'a1',
        'Need help',
        asked.add(const Duration(minutes: 1)),
      )!;
      final again = RuokRound.decode(answered.encode())!;
      expect(again.startedAt, asked);
      expect(again.people.length, 3);
      expect(again.people.first.reply, RuokReply.help);
      expect(again.people.first.text, 'Need help');
      expect(again.people[1].reply, isNull);
      expect(again.people[1].sent, isTrue);
      expect(again.people.last.sent, isFalse);
      expect(RuokRound.decode(null), isNull);
      expect(RuokRound.decode('nope'), isNull);
      expect(RuokRound.decode('[]'), isNull);
    });
  });
}
