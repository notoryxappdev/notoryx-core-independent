import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/bot_commands.dart';
import 'package:notoryx_core/l10n/l10n.dart';

/// The answer to [body], in English.
String? _ask(String body, BotFacts facts) {
  final asked = readBotCommand(body);
  return asked == null
      ? null
      : botCommandAnswer(asked.command, asked.arg, facts, englishTexts);
}

void main() {
  test('sunrise and sunset match the almanac within ten minutes', () {
    // New York, 21 June 2026: about 09:25 and 00:31 (next day) UTC.
    final s = sunTimes(DateTime.utc(2026, 6, 21), 40.7128, -74.006);
    expect(
      s.rise!.difference(DateTime.utc(2026, 6, 21, 9, 25)).inMinutes.abs(),
      lessThan(10),
    );
    final set = s.set!;
    final setMinutes = set.hour * 60 + set.minute;
    expect((setMinutes - 31).abs(), lessThan(10));
  });

  test('polar night has no sunrise', () {
    final s = sunTimes(DateTime.utc(2026, 12, 21), 78.2, 15.6);
    expect(s.rise, isNull);
    expect(s.set, isNull);
  });

  test('moon phase: new and full', () {
    expect(moonPhase(DateTime.utc(2000, 1, 6, 18, 14)), closeTo(0, 0.01));
    expect(
      moonText(DateTime.utc(2000, 1, 21, 4, 40), englishTexts),
      startsWith('🌕'),
    );
  });

  test('dice: default, NdM, and refused sizes', () {
    final rng = Random(1);
    expect(diceText('', rng), matches(RegExp(r'^🎲 [1-6] \(d6\)$')));
    expect(
      diceText('3d6', rng),
      matches(RegExp(r'^🎲 \d+ \(\d \+ \d \+ \d\)$')),
    );
    expect(diceText('50d6', rng), isNull);
    expect(diceText('d1', rng), isNull);
    expect(diceText('hello', rng), isNull);
  });

  test('ping and trace describe how a message came', () {
    final now = DateTime(2026);
    expect(
      _ask('!ping', BotFacts(now: now, pathLength: 2, snr: 6.25)),
      '2⃣ Your message came through 2 repeaters, last hop 6.3 dB.',
    );
    expect(
      _ask('!trace', BotFacts(now: now, pathLength: 0)),
      'Your message came straight to my radio.',
    );
    expect(
      _ask(
        '!trace',
        BotFacts(now: now, pathLength: 2, snr: 1, hops: const ['a1', '3f']),
      ),
      'Your message came through 2 repeaters (A1, 3F), last hop 1.0 dB.',
    );
  });

  test('not a command, unknown command, and no position', () {
    final facts = BotFacts(
      now: DateTime(2026),
      commands: const {BotCommand.moon, BotCommand.help},
    );
    expect(_ask('ping', facts), isNull);
    expect(_ask('!nope', facts), isNull);
    expect(_ask('', facts), isNull);
    expect(_ask('!sun', facts), 'My radio has no position set.');
    expect(_ask('!HELP', facts), 'Commands: !moon !help');
  });

  test('battery, nodes and signal', () {
    final facts = BotFacts(
      now: DateTime(2026),
      pathLength: 1,
      snr: -3.5,
      batteryVolts: 3.95,
      batteryPercent: 80,
      people: 12,
      repeaters: 5,
    );
    expect(_ask('!battery', facts), 'Battery of my radio: 80%, 3.95 V.');
    expect(_ask('!nodes', facts), 'My radio knows 12 people and 5 repeaters.');
    expect(_ask('!signal', facts), 'Signal -3.5 dB at my radio, hops: 1.');
    expect(
      _ask('!battery', BotFacts(now: DateTime(2026))),
      contains('tell its battery level'),
    );
  });

  test('the person writes what about and checkin say', () {
    final empty = BotFacts(now: DateTime(2026));
    expect(_ask('!about', empty), isNull);
    expect(_ask('!checkin', empty), startsWith('Noted.'));
    final facts = BotFacts(
      now: DateTime(2026),
      about: '  Ridge walkers, every Sunday ',
      checkIn: 'Thanks',
    );
    expect(_ask('!info', facts), 'Ridge walkers, every Sunday');
    expect(_ask('!checkin', facts), 'Thanks');
  });

  test('where and how far, only with the positions for it', () {
    const here = LatLng(46, 8);
    final now = DateTime(2026);
    expect(
      _ask('!where', BotFacts(now: now, position: here)),
      'My radio is at 46.00000, 8.00000.',
    );
    expect(
      _ask('!distance', BotFacts(now: now, position: here)),
      contains('your position and mine'),
    );
    expect(
      _ask(
        '!distance',
        BotFacts(
          now: now,
          position: here,
          askerPosition: const LatLng(46.1, 8),
        ),
      ),
      'You are about 11.1 km from me, direction N.',
    );
  });

  test('an answer fits, and no character is cut in half', () {
    final text = _ask(
      '!about',
      BotFacts(now: DateTime(2026), about: '👩‍🌾' * 30),
    )!;
    expect(utf8.encode(text).length, lessThanOrEqualTo(maxBotAnswerBytes));
    expect(text, endsWith('👩‍🌾…'));
  });

  test('every language has answers short enough to send', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);
      final facts = BotFacts(
        now: DateTime.utc(2026, 12, 1, 12),
        pathLength: 3,
        snr: -12.5,
        position: const LatLng(46, 8),
        askerPosition: const LatLng(46.1, 8),
        batteryVolts: 3.95,
        batteryPercent: 80,
        people: 250,
        repeaters: 120,
        weather: (
          celsius: -12,
          code: 66,
          windKmh: 104,
          humidity: 100,
          at: DateTime.utc(2026, 12, 1, 11, 31),
        ),
        commands: BotCommand.values.toSet(),
      );
      for (final c in BotCommand.values) {
        final text = botCommandAnswer(c, '', facts, l10n);
        if (c == BotCommand.about) continue;
        expect(text, isNot(endsWith('…')), reason: '$locale $c $text');
      }
    }
  });
}
