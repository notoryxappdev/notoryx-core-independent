import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/bots.dart' show isSafetyTraffic;
import 'package:notoryx_core/app/calls_for_help.dart';
import 'package:notoryx_core/app/collected.dart';
import 'package:notoryx_core/app/message_filters.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/sos_relay.dart';
import 'package:notoryx_core/app/trip_ruok.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/protocol/emergency_text.dart';
import 'package:notoryx_core/radio/protocol/smaz.dart';

Message _post(String body, {int id = 1, int sentAt = 1700000000}) => Message(
  id: id,
  radioKey: 'r',
  kind: MessageKind.channel,
  thread: Threads.channel(1),
  outgoing: false,
  body: body,
  senderName: 'Sam',
  sentAt: sentAt,
  storedAt: sentAt * 1000,
  status: MessageStatus.received,
  attempts: 0,
  textType: 0,
);

void main() {
  test('a bare answer for help is safety text and raises no alarm', () {
    for (final said in [
      'HELP',
      'help!',
      ' Help. ',
      'HELP HELP',
      'Injured',
      '@[Sam] HELP',
    ]) {
      expect(isSafetyText(said), isTrue, reason: said);
      expect(classifyRuokReply(said), RuokReply.help, reason: said);
      expect(raisesSosAlarm(said), isFalse, reason: said);
      expect(isCallForHelp(said), isFalse, reason: said);
      expect(neverHidden(said), isFalse, reason: said);
    }
    for (final said in [
      'OK',
      'no help',
      'know',
      'help me carry this',
      'no thanks',
      '',
    ]) {
      expect(isSafetyText(said), isFalse, reason: said);
    }
  });

  test('a bare no is told apart, and so is the question it may answer', () {
    for (final said in ['no', 'No!', ' NO no ', '@[Sam] no']) {
      expect(isBareNo(said), isTrue, reason: said);
      expect(isSafetyText(said), isFalse, reason: said);
      expect(classifyRuokReply(said), RuokReply.help, reason: said);
    }
    for (final said in ['no thanks', 'know', 'help', '']) {
      expect(isBareNo(said), isFalse, reason: said);
    }
    for (final said in [ruokQuestion, 'Sam, are you ok?', 'are you okay']) {
      expect(asksIfOk(said), isTrue, reason: said);
    }
    for (final said in ['Are you OK with six?', 'We are OK', 'Coffee?']) {
      expect(asksIfOk(said), isFalse, reason: said);
    }
  });

  test('all the app says for safety is known by its words when sent again', () {
    for (final said in [
      sosText(null),
      sosText(null, send: 3),
      safeText(null),
      for (final kind in CheckInKind.values) checkInText(null, kind: kind),
      missedText(null),
      missedText(null, due: DateTime(2026)),
      ruokQuestion,
    ]) {
      expect(isSafetyText(said), isTrue, reason: said);
    }
  });

  test('reads the severity and the codes, and nothing more', () {
    final m = EmergencyText.parse('MECP/0/M01 P05 broken leg at A10 bridge')!;
    expect(m.severity, EmergencySeverity.mayday);
    expect(m.codes, ['M01', 'P05']);
    expect((m.isDrill, m.callsForHelp), (false, true));
    expect(EmergencyText.parse('MECP/1/M01')!.callsForHelp, isTrue);
    expect(EmergencyText.parse('MECP/2/M01')!.callsForHelp, isFalse);
    expect(
      EmergencyText.parse('MECP/3/M01')!.severity,
      EmergencySeverity.routine,
    );
  });

  test('takes what people and other apps may write a little differently', () {
    for (final text in [
      '  mecp/0/m01,p05 help',
      '\u200BMECP/0/M01P05 help',
      'MECP / 0 / M01/P05 help',
      'MECP/0/M01 P05',
    ]) {
      expect(EmergencyText.parse(text)?.codes, ['M01', 'P05'], reason: text);
    }
  });

  test('anything else is no emergency message', () {
    for (final text in [
      'Write MECP/0/M01 when you need help',
      '@[Sam] MECP/0/M01',
      '👍 re "MECP/0/M01 help"',
      'MECP/4/M01',
      'MECP/00/M01',
      'MECP/2/',
      'MECP/3/M1 fine',
      'XMECP/0/M01',
      '',
    ]) {
      expect(EmergencyText.parse(text), isNull, reason: text);
      expect(raisesSosAlarm(text), isFalse, reason: text);
    }
    // Long junk is read quickly and never without end.
    final clock = Stopwatch()..start();
    expect(
      EmergencyText.parse('MECP/0/${'M01 ' * 50000}')!.codes.length,
      lessThan(100),
    );
    EmergencyText.parse('${' ' * 100000}MECP/0/M01');
    EmergencyText.parse('MECP/0/${' ' * 100000}');
    expect(clock.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('a mayday or an urgent message is a call for help everywhere', () {
    final hide = FilterSetup(
      repeats: true,
      rules: [FilterRule(id: 1, words: 'mecp')],
      spam: ['MECP/0/M01 help me at the hut please'],
    );
    for (final text in ['MECP/0/M01 at the hut', 'MECP/1/P05 at the hut']) {
      expect(raisesSosAlarm(text), isTrue);
      expect(isCallForHelp(text), isTrue);
      expect(neverHidden(text), isTrue);
      expect(hide.verdictOn(text, sender: 'Sam', isRepeat: true), isNull);
      expect(canHide(_post(text)), isFalse);
      expect(isSafetyTraffic(text), isTrue);
      expect(isSosPost(text), isTrue);
      expect(classifyRuokReply(text), RuokReply.help);
    }
  });

  test('a drill, and the two lower kinds, raise nothing', () {
    for (final text in [
      'MECP/0/D01 M01 practice',
      'MECP/0/M01 D01 practice, say SOS',
      'MECP/2/W01 river is high',
      'MECP/3/R01 all well',
    ]) {
      expect(raisesSosAlarm(text), isFalse, reason: text);
      expect(isCallForHelp(text), isFalse, reason: text);
      expect(isSosPost(text), isFalse, reason: text);
      // No machine may answer one either.
      expect(isSafetyTraffic(text), isTrue, reason: text);
    }
    final hide = FilterSetup(rules: [FilterRule(id: 1, words: 'mecp')]);
    expect(hide.verdictOn('MECP/3/R01 all well'), isNotNull);
    // Words that mean trouble still count in the lower kinds.
    expect(raisesSosAlarm('MECP/2/W01 SOS'), isTrue);
  });

  test('a road or a place in the text makes no drill of it', () {
    for (final text in [
      'MECP/0/M01 D35 near the bridge',
      'MECP/1/D35 M01',
      'MECP/0/D10',
    ]) {
      expect(EmergencyText.parse(text)!.isDrill, isFalse, reason: text);
      expect(raisesSosAlarm(text), isTrue, reason: text);
    }
    for (var i = 0; i < 10; i++) {
      expect(EmergencyText.parse('MECP/0/M01 D0$i')!.isDrill, isTrue);
    }
  });

  test('not even a drill of the two serious kinds can be hidden', () {
    for (final text in ['MECP/0/D01 practice', 'MECP/1/M01 D05 bend']) {
      expect(raisesSosAlarm(text), isFalse, reason: text);
      expect(neverHidden(text), isTrue, reason: text);
      expect(canHide(_post(text)), isFalse, reason: text);
    }
    expect(neverHidden('MECP/2/D01 practice'), isFalse);
  });

  test('a mistyped mayday or urgent message is a call like any other', () {
    for (final text in [
      'MECP/0/ broken leg',
      'MECP/1/ broken leg',
      'MECP/0',
      'MECP/0/help',
      'MECP/0/M1 M',
      'MECP/0/M012',
      'MECP/0/M٠١',
    ]) {
      expect(EmergencyText.parse(text), isNull, reason: text);
      expect(raisesSosAlarm(text), isTrue, reason: text);
      expect(isCallForHelp(text), isTrue, reason: text);
      expect(neverHidden(text), isTrue, reason: text);
      expect(isSosPost(text), isTrue, reason: text);
      expect(classifyRuokReply(text), RuokReply.help, reason: text);
      expect(
        callsIn([
          _post("$text, Kim isn't here, I'm safe now"),
        ], now: DateTime.fromMillisecondsSinceEpoch(1700000600 * 1000)),
        hasLength(1),
        reason: text,
      );
    }
  });

  test('plain words are never hidden, but raise no alarm', () {
    for (final text in [
      'Mayday mayday',
      'MAYDAYMAYDAY',
      'This is an EMERGENCY!',
    ]) {
      expect(neverHidden(text), isTrue, reason: text);
      expect(isCallForHelp(text), isFalse, reason: text);
    }
    expect(neverHidden('Emergencyless fun on maydays'), isFalse);
  });

  test('a call that a radio had kept counts too', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1700000600 * 1000);
    final calls = callsIn(
      [
        _post('MECP/0/M01 at the hut'),
        _post('MECP/0/D01 practice', id: 2),
        _post('hello', id: 3),
      ],
      now: now,
      before: now.subtract(const Duration(hours: 5)),
    );
    expect([for (final m in calls) m.id], [1]);
    // Saying it is safe, in the same words, doesn't take it back.
    expect(
      callsIn([_post("MECP/0/M01 Kim isn't here, I'm safe now")], now: now),
      hasLength(1),
    );
  });

  test('what answers your own SOS stays the same', () {
    expect(answersSos(_post('MECP/0/M01 help'), myName: 'Kim'), isFalse);
    expect(answersSos(_post('SOS heard'), myName: 'Kim'), isTrue);
    expect(answersSos(_post('Coming, Kim'), myName: 'Kim'), isTrue);
  });

  test('expanding stops at the limit', () {
    final packed = smazCompress(utf8.encode('the ' * 200));
    expect(smazDecompress(packed), hasLength(800));
    expect(smazDecompress(packed, maxBytes: 800), hasLength(800));
    expect(smazDecompress(packed, maxBytes: 799), isNull);
    final text = 's:${base64Encode(Uint8List.fromList(packed))}';
    expect(smazUnwrap(text), 'the ' * 200);
    expect(smazUnwrap(text, maxBytes: 100), isNull);
  });
}
