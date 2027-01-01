/// The weather now at the radio, for the `!weather` answer. Asked from a
/// free weather service only while that command is on, with a place rounded
/// to about a kilometre, and remembered so that many askers make one
/// request.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../l10n/l10n.dart';
import 'capped_fetch.dart';
import 'range_rings.dart' show DistanceUnit, metresPerMile;
import 'safety.dart' show safetyClockProvider;

/// How long one answer is used again.
const botWeatherKept = Duration(minutes: 30);

/// From what age an answer says how old it is.
const botWeatherFresh = Duration(minutes: 5);

/// How long to leave the service alone after it gave nothing.
const botWeatherRest = Duration(minutes: 5);

/// How long the service gets.
const botWeatherTimeout = Duration(seconds: 8);

/// The most a reply may hold. A real one is under 1 KB.
const _maxReplyBytes = 16 * 1024;

/// The weather at one moment.
typedef BotWeather = ({
  double celsius,
  int code,
  double windKmh,
  int humidity,
  DateTime at,
});

/// Makes the client for a request. Tests and the demo replace it.
final botWeatherClientProvider = Provider<http.Client Function()>(
  (ref) => http.Client.new,
);

/// The question for the weather at [at], to about a kilometre.
Uri botWeatherUri(LatLng at) =>
    Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': at.latitude.toStringAsFixed(2),
      'longitude': at.longitude.toStringAsFixed(2),
      'current':
          'temperature_2m,relative_humidity_2m,weather_code,wind_speed_10m',
    });

/// The weather in a reply's [body], or null when it holds none that can be
/// true.
BotWeather? parseBotWeather(String body, DateTime at) {
  try {
    if (jsonDecode(body)
        case {
          'current': {
            'temperature_2m': final num celsius,
            'relative_humidity_2m': final num humidity,
            'weather_code': final num code,
            'wind_speed_10m': final num wind,
          },
        }
        when celsius.abs() <= 90 &&
            humidity >= 0 &&
            humidity <= 100 &&
            code >= 0 &&
            code <= 99 &&
            wind >= 0 &&
            wind <= 500) {
      return (
        celsius: celsius.toDouble(),
        code: code.toInt(),
        windKmh: wind.toDouble(),
        humidity: humidity.round(),
        at: at,
      );
    }
  } on FormatException {
    // Not what was asked for.
  }
  return null;
}

/// What the sky is doing, from the number for it in the world's weather
/// reports.
String skyText(int code, AppLocalizations l10n) => switch (code) {
  0 => l10n.gautSkyClear,
  1 || 2 => l10n.gautSkyPartly,
  45 || 48 => l10n.gautSkyFog,
  >= 51 && <= 55 => l10n.gautSkyDrizzle,
  56 || 57 || 66 || 67 => l10n.gautSkyFreezing,
  >= 61 && <= 65 || >= 80 && <= 82 => l10n.gautSkyRain,
  >= 71 && <= 77 || 85 || 86 => l10n.gautSkySnow,
  >= 95 => l10n.gautSkyThunder,
  _ => l10n.gautSkyCloudy,
};

/// [w] as the bot says it at [now].
String weatherText(
  BotWeather w,
  DateTime now,
  DistanceUnit unit,
  AppLocalizations l10n,
) {
  final imperial = unit == DistanceUnit.imperial;
  final degrees = imperial
      ? '${(w.celsius * 9 / 5 + 32).round()} °F'
      : '${w.celsius.round()} °C';
  final wind = imperial
      ? '${(w.windKmh * 1000 / metresPerMile).round()} mph'
      : '${w.windKmh.round()} km/h';
  final text = l10n.gautBotWeather(
    degrees,
    skyText(w.code, l10n),
    wind,
    w.humidity,
  );
  final age = now.difference(w.at);
  return age < botWeatherFresh
      ? text
      : '$text ${l10n.gautBotWeatherAge(age.inMinutes)}';
}

/// Asks for the weather, and remembers it.
class BotWeatherSource {
  BotWeatherSource(this._client, this._clock);

  final http.Client Function() _client;
  final DateTime Function() _clock;

  Uri? _place;
  BotWeather? _last;
  DateTime? _triedAt;
  Future<BotWeather?>? _asking;

  bool _within(DateTime? since, Duration time) =>
      since != null && _clock().difference(since).abs() < time;

  /// The weather at [at], or null when there is none to be had.
  Future<BotWeather?> now(LatLng at) async {
    final place = botWeatherUri(at);
    if (_place != place) {
      // The radio moved: what is known is about elsewhere.
      _place = place;
      _last = null;
    }
    if (_last case final last? when _within(last.at, botWeatherKept)) {
      return last;
    }
    if (_asking case final asking?) return asking;
    if (_within(_triedAt, botWeatherRest)) return null;
    _triedAt = _clock();
    try {
      return await (_asking = _ask(place));
    } finally {
      _asking = null;
    }
  }

  Future<BotWeather?> _ask(Uri place) async {
    final client = _client();
    try {
      final reply = await fetchCapped(
        client,
        http.Request('GET', place)
          ..followRedirects = false
          ..headers['User-Agent'] = 'NOTORYX Independent',
        maxBytes: _maxReplyBytes,
        timeout: botWeatherTimeout,
        cancel: CancelSwitch(),
      );
      if (reply.status != 200) return null;
      final found = parseBotWeather(
        utf8.decode(reply.bytes, allowMalformed: true),
        _clock(),
      );
      if (place == _place) _last = found;
      return found;
    } on FetchException {
      return null;
    } finally {
      client.close();
    }
  }
}

final botWeatherProvider = Provider<BotWeatherSource>(
  (ref) => BotWeatherSource(
    ref.watch(botWeatherClientProvider),
    ref.watch(safetyClockProvider),
  ),
);
