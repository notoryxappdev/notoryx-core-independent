/// Bot commands, such as `!ping` and `!sun`: which there are, and what each
/// answers. The words of a command are the same in every language. Only
/// `!weather` needs the internet, and it is handed the weather here.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart' show Locale, StringCharacters;
import 'package:latlong2/latlong.dart';

import '../l10n/l10n.dart';
import 'bot_weather.dart';
import 'compass.dart' show bearingDegrees, compassPointIndex;
import 'distance_text.dart';
import 'grid.dart' show decimalText;
import 'range_rings.dart' show DistanceUnit, metresBetween;

/// The most an answer to a command takes up, in bytes.
const maxBotAnswerBytes = 140;

/// Sunrise and sunset in UTC at [lat], [lon] on [day]'s date. Null for a
/// time that doesn't happen that day (polar day or night). The usual
/// almanac method, good to a few minutes.
({DateTime? rise, DateTime? set}) sunTimes(
  DateTime day,
  double lat,
  double lon,
) {
  final n = day.difference(DateTime.utc(day.year)).inDays + 1;
  double rad(double d) => d * math.pi / 180;
  double deg(double r) => r * 180 / math.pi;
  DateTime? at(bool rising) {
    final lngHour = lon / 15;
    final t = n + ((rising ? 6 : 18) - lngHour) / 24;
    final m = 0.9856 * t - 3.289;
    final l =
        (m +
            1.916 * math.sin(rad(m)) +
            0.020 * math.sin(rad(2 * m)) +
            282.634) %
        360;
    var ra = deg(math.atan(0.91764 * math.tan(rad(l)))) % 360;
    ra += (l / 90).floor() * 90 - (ra / 90).floor() * 90;
    ra /= 15;
    final sinDec = 0.39782 * math.sin(rad(l));
    final cosDec = math.cos(math.asin(sinDec));
    final cosH =
        (math.cos(rad(90.833)) - sinDec * math.sin(rad(lat))) /
        (cosDec * math.cos(rad(lat)));
    if (cosH > 1 || cosH < -1) return null;
    final h = (rising ? 360 - deg(math.acos(cosH)) : deg(math.acos(cosH))) / 15;
    final ut = (h + ra - 0.06571 * t - 6.622 - lngHour) % 24;
    final start = DateTime.utc(day.year, day.month, day.day);
    return start.add(Duration(seconds: (ut * 3600).round()));
  }

  return (rise: at(true), set: at(false));
}

/// How far through its cycle the moon is at [t]: 0 new, 0.5 full.
double moonPhase(DateTime t) {
  const synodic = 29.530588853;
  final known = DateTime.utc(2000, 1, 6, 18, 14); // a new moon
  final days = t.toUtc().difference(known).inSeconds / 86400;
  return (days / synodic) % 1;
}

String moonText(DateTime t, AppLocalizations l10n) {
  final p = moonPhase(t);
  final lit = ((1 - math.cos(2 * math.pi * p)) / 2 * 100).round();
  final phases = [
    ('🌑', l10n.gautMoonNew),
    ('🌒', l10n.gautMoonWaxingCrescent),
    ('🌓', l10n.gautMoonFirstQuarter),
    ('🌔', l10n.gautMoonWaxingGibbous),
    ('🌕', l10n.gautMoonFull),
    ('🌖', l10n.gautMoonWaningGibbous),
    ('🌗', l10n.gautMoonLastQuarter),
    ('🌘', l10n.gautMoonWaningCrescent),
  ];
  final (icon, name) = phases[((p * 8) + 0.5).floor() % 8];
  return '$icon $name, ${l10n.gautMoonLit(lit)}';
}

/// "3d6" style dice, at most 10 dice of up to 1000 sides. Null if [spec]
/// isn't dice.
String? diceText(String spec, math.Random rng) {
  final m = RegExp(r'^(\d{0,2})d(\d{1,4})$').firstMatch(spec.toLowerCase());
  final count = m == null ? 1 : int.parse(m[1]!.isEmpty ? '1' : m[1]!);
  final sides = m == null ? 6 : int.parse(m[2]!);
  if (spec.isNotEmpty && m == null) return null;
  if (count < 1 || count > 10 || sides < 2 || sides > 1000) return null;
  final rolls = [for (var i = 0; i < count; i++) rng.nextInt(sides) + 1];
  final total = rolls.fold(0, (a, b) => a + b);
  return count == 1
      ? '🎲 $total (d$sides)'
      : '🎲 $total (${rolls.join(' + ')})';
}

/// 🎯 direct, 1⃣–9⃣, 🔟 ten, 🦘 for eleven or more hops.
String hopEmoji(int? pathLength) {
  if (pathLength == null || pathLength == 0xFF) return '🎯';
  final hops = pathLength & 0x3F;
  if (hops == 0) return '🎯';
  if (hops > 10) return '🦘';
  const digits = ['1⃣', '2⃣', '3⃣', '4⃣', '5⃣', '6⃣', '7⃣', '8⃣', '9⃣', '🔟'];
  return digits[hops - 1];
}

/// How a message arrived, for `!trace`. [hops] are the short IDs of the
/// repeaters it came through, when they are known.
String routeText(
  AppLocalizations l10n, {
  required int? pathLength,
  required double? snr,
  List<String> hops = const [],
}) {
  final count = _hopCount(pathLength);
  final how = count == null
      ? l10n.gautBotCameDirect
      : count == 0
      ? l10n.gautBotCameStraight
      : l10n.gautBotCameHops(count);
  final by = hops.isEmpty ? '' : ' (${hops.join(', ').toUpperCase()})';
  final signal = snr == null
      ? ''
      : ', ${l10n.gautBotLastHop(snr.toStringAsFixed(1))}';
  return '$how$by$signal.';
}

int? _hopCount(int? pathLength) =>
    pathLength == null || pathLength == 0xFF ? null : pathLength & 0x3F;

/// What can be asked for. The name is the word after the `!`.
enum BotCommand {
  ping,
  trace,
  signal,
  battery,
  nodes,
  weather,
  sun,
  moon,
  dice,
  about,
  checkin,
  where,
  distance,
  help;

  /// Whether the answer says where the person is. Those answers go to one
  /// person only, never to a channel or a room.
  bool get tellsPlace => this == where || this == distance;

  /// What a name written earlier stands for, or null.
  static BotCommand? of(String name) => values.asNameMap()[name];
}

/// The commands that were there before each had its own switch.
const firstBotCommands = {
  BotCommand.ping,
  BotCommand.trace,
  BotCommand.sun,
  BotCommand.moon,
  BotCommand.dice,
  BotCommand.help,
};

/// The commands that are on to begin with: those that say nothing about the
/// person and use no internet. Sunrise is left out, because its time gives
/// away roughly where the radio is.
const usualBotCommands = {
  BotCommand.ping,
  BotCommand.trace,
  BotCommand.moon,
  BotCommand.dice,
  BotCommand.help,
};

/// The command in [body] and the word after it, or null if there is none.
({BotCommand command, String arg})? readBotCommand(String body) {
  final words = body.trim().split(RegExp(r'\s+'));
  if (!words.first.startsWith('!')) return null;
  final command = switch (words.first.substring(1).toLowerCase()) {
    'roll' => BotCommand.dice,
    'info' => BotCommand.about,
    final word => BotCommand.of(word),
  };
  if (command == null) return null;
  return (command: command, arg: words.length > 1 ? words[1] : '');
}

/// What the answers are made from.
final class BotFacts {
  const BotFacts({
    required this.now,
    this.pathLength,
    this.snr,
    this.hops = const [],
    this.position,
    this.askerPosition,
    this.batteryVolts,
    this.batteryPercent,
    this.people = 0,
    this.repeaters = 0,
    this.weather,
    this.about = '',
    this.checkIn = '',
    this.commands = const {},
    this.bothDegrees = false,
    this.random,
  });

  final DateTime now;
  final int? pathLength;
  final double? snr;

  /// The short IDs of the repeaters the question came through.
  final List<String> hops;

  /// Where the radio is, and where the one who asks said to be.
  final LatLng? position, askerPosition;
  final double? batteryVolts;
  final int? batteryPercent;
  final int people, repeaters;
  final BotWeather? weather;

  /// The person's own texts for `!about` and `!checkin`.
  final String about, checkIn;

  /// What `!help` lists.
  final Set<BotCommand> commands;

  /// Whether the message has room for the temperature in °F as well.
  final bool bothDegrees;
  final math.Random? random;
}

/// The answer to [command], in the language of [l10n], or null for none.
String? botCommandAnswer(
  BotCommand command,
  String arg,
  BotFacts f,
  AppLocalizations l10n,
) {
  String two(int v) => v.toString().padLeft(2, '0');
  String clock(DateTime? t) {
    if (t == null) return '-';
    final l = t.toLocal();
    return '${two(l.hour)}:${two(l.minute)}';
  }

  String route([List<String> hops = const []]) =>
      routeText(l10n, pathLength: f.pathLength, snr: f.snr, hops: hops);
  final at = f.position;
  final answer = switch (command) {
    BotCommand.ping => '${hopEmoji(f.pathLength)} ${route()}',
    BotCommand.trace => route(f.hops),
    BotCommand.signal => l10n.gautBotSignal(
      f.snr?.toStringAsFixed(1) ?? '?',
      _hopCount(f.pathLength) ?? 0,
    ),
    BotCommand.battery => switch ((f.batteryVolts, f.batteryPercent)) {
      (null, _) => l10n.gautBotNoBattery,
      (final v?, null) => l10n.gautBotBattery('${v.toStringAsFixed(2)} V'),
      (final v?, final p?) => l10n.gautBotBattery(
        '$p%, ${v.toStringAsFixed(2)} V',
      ),
    },
    BotCommand.nodes => l10n.gautBotNodes(f.people, f.repeaters),
    BotCommand.weather =>
      at == null
          ? l10n.gautBotNoPosition
          : f.weather == null
          ? l10n.gautBotNoWeather
          : weatherText(f.weather!, f.now, l10n, both: f.bothDegrees),
    BotCommand.sun =>
      at == null
          ? l10n.gautBotNoPosition
          : switch (sunTimes(f.now.toUtc(), at.latitude, at.longitude)) {
              final s => l10n.gautBotSun(clock(s.rise), clock(s.set)),
            },
    BotCommand.moon => moonText(f.now, l10n),
    BotCommand.dice => diceText(arg, f.random ?? math.Random()),
    BotCommand.about => f.about.trim().isEmpty ? null : f.about.trim(),
    BotCommand.checkin =>
      f.checkIn.trim().isEmpty ? l10n.gautBotCheckIn : f.checkIn.trim(),
    BotCommand.where =>
      at == null ? l10n.gautBotNoPosition : l10n.gautBotWhere(decimalText(at)),
    BotCommand.distance => switch (f.askerPosition) {
      final there? when at != null => l10n.gautBotDistance(
        // What goes over the air is metric, whatever this phone shows.
        shownDistance(metresBetween(at, there), DistanceUnit.metric),
        l10n.compassPoints.split(',')[compassPointIndex(
          bearingDegrees(at, there),
        )],
      ),
      _ => l10n.gautBotNoDistance,
    },
    BotCommand.help => l10n.gautBotHelp(
      [
        for (final c in BotCommand.values)
          if (f.commands.contains(c)) '!${c.name}',
      ].join(' '),
    ),
  };
  return answer == null ? null : cutToBytes(answer, maxBotAnswerBytes);
}

/// [text] in at most [bytes] bytes, cut between whole characters.
String cutToBytes(String text, int bytes) {
  if (utf8.encode(text).length <= bytes) return text;
  const mark = '…';
  final room = bytes - utf8.encode(mark).length;
  final out = StringBuffer();
  var used = 0;
  for (final c in text.characters) {
    used += utf8.encode(c).length;
    if (used > room) break;
    out.write(c);
  }
  return '${out.toString().trimRight()}$mark';
}

/// The texts for answers that go out in English.
final AppLocalizations englishTexts = lookupAppLocalizations(
  const Locale('en'),
);
