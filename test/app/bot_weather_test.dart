import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/bot_commands.dart';
import 'package:notoryx_core/app/bot_weather.dart';
import 'package:notoryx_core/app/range_rings.dart' show DistanceUnit;

String _reply({
  num celsius = 11.6,
  num code = 61,
  num wind = 14.2,
  num humidity = 80,
}) => jsonEncode({
  'current': {
    'time': '2026-12-01T12:00',
    'temperature_2m': celsius,
    'relative_humidity_2m': humidity,
    'weather_code': code,
    'wind_speed_10m': wind,
  },
});

void main() {
  var now = DateTime(2026, 12, 1, 12);
  late List<http.Request> asked;
  late http.Response Function() answer;
  late BotWeatherSource source;

  setUp(() {
    now = DateTime(2026, 12, 1, 12);
    asked = [];
    answer = () => http.Response(_reply(), 200);
    source = BotWeatherSource(
      () => MockClient((r) async {
        asked.add(r);
        return answer();
      }),
      () => now,
    );
  });

  test(
    'sends a place rounded to about a kilometre and nothing personal',
    () async {
      await source.now(const LatLng(46.123456, 8.987654));
      final uri = asked.single.url;
      expect(uri.host, 'api.open-meteo.com');
      expect(uri.queryParameters['latitude'], '46.12');
      expect(uri.queryParameters['longitude'], '8.99');
      expect(uri.queryParameters, hasLength(3));
    },
  );

  test('uses one answer for half an hour, and says its age', () async {
    const at = LatLng(46, 8);
    final first = (await source.now(at))!;
    expect(
      weatherText(first, now, DistanceUnit.metric, englishTexts),
      'Weather here: 12 °C, rain, wind 14 km/h, humidity 80%.',
    );
    expect(
      weatherText(first, now, DistanceUnit.imperial, englishTexts),
      'Weather here: 53 °F, rain, wind 9 mph, humidity 80%.',
    );
    now = now.add(const Duration(minutes: 20));
    final again = (await source.now(at))!;
    expect(asked, hasLength(1));
    expect(
      weatherText(again, now, DistanceUnit.metric, englishTexts),
      endsWith('(20 min old)'),
    );
    now = now.add(const Duration(minutes: 10));
    await source.now(at);
    expect(asked, hasLength(2));
  });

  test('leaves the service alone after it failed', () async {
    answer = () => http.Response('', 503);
    const at = LatLng(46, 8);
    expect(await source.now(at), isNull);
    expect(await source.now(at), isNull);
    expect(asked, hasLength(1));
    now = now.add(const Duration(minutes: 5));
    answer = () => http.Response(_reply(), 200);
    expect(await source.now(at), isNotNull);
  });

  test('takes nothing that is too big or can’t be true', () async {
    answer = () => http.Response('${' ' * 20000}${_reply()}', 200);
    expect(await source.now(const LatLng(46, 8)), isNull);
    for (final bad in [
      'x',
      '[]',
      '{"current":{}}',
      _reply(celsius: 900),
      _reply(humidity: -1),
      _reply(code: 1000),
      _reply(wind: 1e9),
    ]) {
      expect(parseBotWeather(bad, now), isNull, reason: bad);
    }
  });
}
