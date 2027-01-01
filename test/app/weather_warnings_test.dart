import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/auto_send.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/mesh_links.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/region_tag.dart' show channelMark;
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/weather_warnings.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

class _Connection extends ConnectionController {
  _Connection(this._first);

  final RadioConnectionState _first;

  @override
  RadioConnectionState build() => _first;
}

final class _Shown implements MessageNotifier {
  final texts = <String>[];

  @override
  dynamic noSuchMethod(Invocation call) {
    if (call.memberName == #show) {
      expect(call.namedArguments[#kind], AlertKind.weather);
      texts.add('${call.namedArguments[#title]}|${call.namedArguments[#body]}');
    }
    return Future<void>.value();
  }
}

/// Noon, in the phone's time.
final _noon = DateTime(2026, 6, 1, 12);

Map<String, Object?> _warning(
  String event, {
  String severity = 'Severe',
  String status = 'Actual',
  String type = 'Alert',
  String area = 'Mill County; Lake County',
  DateTime? ends,
  DateTime? sent,
}) => {
  'type': 'Feature',
  'properties': {
    'event': event,
    'severity': severity,
    'status': status,
    'messageType': type,
    'areaDesc': area,
    'sent': (sent ?? _noon.subtract(const Duration(minutes: 20)))
        .toUtc()
        .toIso8601String(),
    'ends': null,
    'expires': (ends ?? _noon.add(const Duration(hours: 6, minutes: 30)))
        .toUtc()
        .toIso8601String(),
  },
};

String _answer(List<Object?> features) =>
    jsonEncode({'type': 'FeatureCollection', 'features': features});

void main() {
  group('an answer', () {
    List<String> events(List<Object?> features) => [
      for (final w in parseWeatherWarnings(_answer(features), _noon)!) w.event,
    ];

    test('holds the serious ones, worst first, and no tests', () {
      expect(
        events([
          _warning('Flood Warning'),
          _warning('Wind Advisory', severity: 'Moderate'),
          _warning('Tornado Warning', severity: 'Extreme'),
          _warning('Frost Advisory', severity: 'Minor'),
          _warning('Heat Warning', severity: 'Unknown'),
          _warning('Ice Storm Warning', status: 'Test'),
          _warning('Snow Warning', status: 'Exercise'),
          _warning('Required Weekly Test'),
          _warning('Dust Warning', type: 'Cancel'),
          _warning('Old Warning', ends: _noon),
          _warning('Odd Warning', ends: _noon.add(const Duration(days: 90))),
        ]),
        ['Tornado Warning', 'Flood Warning', 'Wind Advisory'],
      );
    });

    test('that is none of it, or odd, does no harm', () {
      for (final bad in ['', 'x', '[]', '{}', '{"features":3}']) {
        expect(parseWeatherWarnings(bad, _noon), isNull, reason: bad);
      }
      expect(
        events([
          null,
          3,
          {'properties': 1},
          {'properties': <String, Object?>{}},
          {
            'properties': {
              ...(_warning('x')['properties']! as Map<String, Object?>),
              'event': 7,
            },
          },
        ]),
        isEmpty,
      );
      expect(
        events(List.generate(500, (i) => _warning('Warning $i'))),
        hasLength(100),
      );
    });

    test('can’t carry marks, commands, links or hidden characters', () {
      final w = parseWeatherWarnings(
        _answer([
          _warning('!ping @[Sam]\u202e\nWarning', area: 'a🆘b https://x.y'),
        ]),
        _noon,
      )!.single;
      expect(w.event, 'ping Sam Warning');
      expect(w.area, 'a b https //x.y'.replaceAll('//', '//'));
    });
  });

  test('a post says what, until when and where, and fits', () {
    final w = parseWeatherWarnings(
      _answer([_warning('Flood Warning')]),
      _noon,
    )!.single;
    expect(
      warningPost(w, _noon),
      '[auto] Flood Warning until 6:30 PM: Mill County; Lake County',
    );
    expect(
      warningPost(w, _noon.subtract(const Duration(days: 1))),
      contains('until Jun 1, 6:30 PM'),
    );
    final long = parseWeatherWarnings(
      _answer([_warning('Flood Warning', area: 'Ümläut Çounty; ' * 30)]),
      _noon,
    )!.single;
    final text = warningPost(long, _noon);
    expect(utf8.encode(text).length, lessThanOrEqualTo(maxWarningBytes));
    expect(text, endsWith('…'));
  });

  test('asks only where the service has warnings', () {
    for (final us in const [
      LatLng(35.4, -83.4),
      LatLng(61.2, -149.9),
      LatLng(21.3, -157.9),
      LatLng(18.4, -66.1),
      LatLng(13.4, 144.8),
    ]) {
      expect(hasOfficialWarnings(us), isTrue, reason: '$us');
    }
    for (final elsewhere in const [
      LatLng(46, 8),
      LatLng(-33.9, 151.2),
      LatLng(51.5, -0.1),
    ]) {
      expect(hasOfficialWarnings(elsewhere), isFalse, reason: '$elsewhere');
    }
  });

  test('settings survive saving, and a damaged one is off', () {
    const s = WeatherWarningSettings(
      on: true,
      moderate: true,
      post: true,
      channels: {'r': (mark: 'aa', name: '#weather')},
    );
    expect(WeatherWarningSettings.fromJson(s.toJson()).toJson(), s.toJson());
    for (final raw in [null, 'x', '[]', '{"on":1,"channels":[]}']) {
      final read = WeatherWarningSettings.fromJson(raw);
      expect(
        (read.on, read.post, read.channels),
        (false, false, read.channels),
      );
      expect(read.channels, isEmpty);
    }
  });

  group('looking', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    late MeshDatabase db;
    late MeshStore store;
    late ScriptedRadio radio;
    late FakeRadioLink link;
    late MeshSync sync;
    late Connected connected;
    late ProviderContainer container;
    late _Shown shown;
    late DateTime now;
    late List<http.Request> asked;
    late List<Object?> features;
    late int status;
    late String trail;

    Future<void> settle() => pumpEventQueue(times: 300);

    ProviderContainer open() {
      final made = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          storeProvider.overrideWithValue(store),
          safetyClockProvider.overrideWithValue(() => now),
          messageNotifierProvider.overrideWithValue(shown),
          weatherCheckEveryProvider.overrideWithValue(const Duration(days: 1)),
          weatherWarningsClientProvider.overrideWithValue(
            () => MockClient((r) async {
              asked.add(r);
              return http.Response.bytes(
                utf8.encode(status == 200 ? _answer(features) : '{}'),
                status,
              );
            }),
          ),
          connectionProvider.overrideWith(() => _Connection(connected)),
        ],
      );
      addTearDown(made.dispose);
      return made;
    }

    setUp(() async {
      now = _noon;
      asked = [];
      features = [_warning('Flood Warning')];
      status = 200;
      shown = _Shown();
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      link = FakeRadioLink();
      radio = ScriptedRadio(link)
        ..latitude = 35.43217
        ..longitude = -83.45678;
      sync = MeshSync(RadioSession(link), store);
      connected = Connected(
        radio: await sync.start(now: now),
        sync: sync,
        target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
      );
      final channels = await store.channels(connected.radio.key);
      trail = channelMark(
        channels.firstWhere((c) => c.name == '#trail').secret,
      );
      container = open();
      addTearDown(() async {
        await sync.stop();
        await db.close();
      });
    });

    Future<void> start({
      bool post = false,
      bool moderate = false,
      String? mark,
    }) async {
      await changeWeatherWarnings(
        store,
        (_) => WeatherWarningSettings(
          on: true,
          post: post,
          moderate: moderate,
          channels: {
            if (post)
              connected.radio.key: (mark: mark ?? trail, name: '#trail'),
          },
        ),
      );
      container.listen(weatherWarningsProvider, (_, _) {});
      await container.read(safetyProvider.future);
      await settle();
    }

    Future<void> look([Duration later = weatherLookEvery]) async {
      now = now.add(later);
      await container.read(weatherWarningsProvider.notifier).check();
      await settle();
    }

    WarningStatus state() => container.read(weatherWarningsProvider);

    test('asks nobody until it is switched on', () async {
      container.listen(weatherWarningsProvider, (_, _) {});
      await settle();
      await look();
      expect(asked, isEmpty);
    });

    test('asks with a rounded place and a name, every 10 minutes', () async {
      await start();
      final r = asked.single;
      expect('${r.url}', startsWith('https://api.weather.gov/alerts/active?'));
      expect(r.url.queryParameters, {'point': '35.43,-83.46'});
      expect(r.headers['User-Agent'], startsWith('NOTORYX Independent ('));
      expect(r.headers['Accept'], 'application/geo+json');
      await look(const Duration(minutes: 9));
      expect(asked, hasLength(1));
      await look(const Duration(minutes: 1));
      expect(asked, hasLength(2));
    });

    test('tells this phone once, also after a restart, and sends '
        'nothing', () async {
      await start();
      expect(shown.texts, [
        'Flood Warning|Until 6:30 PM\nMill County; Lake County',
      ]);
      await look();
      container.dispose();
      container = open();
      await start();
      expect(asked, hasLength(3));
      expect(shown.texts, hasLength(1));
      expect(radio.sentTexts, isEmpty);
      // Made longer: that is news.
      features = [
        _warning('Flood Warning', ends: _noon.add(const Duration(hours: 9))),
      ];
      await look();
      expect(shown.texts, hasLength(2));
    });

    test('moderate ones only when wanted', () async {
      features = [_warning('Wind Advisory', severity: 'Moderate')];
      await start();
      expect(shown.texts, isEmpty);
      await start(moderate: true);
      await look();
      expect(shown.texts, hasLength(1));
    });

    test('posts each once, counted, three at a look', () async {
      features = [for (var i = 1; i <= 4; i++) _warning('Flood Warning $i')];
      await start(post: true);
      expect(radio.sentTexts, hasLength(3));
      expect(radio.sentTexts.first, startsWith('[auto] Flood Warning 1 until'));
      expect(
        container
            .read(autoSendBudgetProvider)
            .sentIn(const Duration(hours: 1), now),
        3,
      );
      await look();
      expect(radio.sentTexts, hasLength(4));
      await look();
      expect(radio.sentTexts, hasLength(4));
    });

    test('one that failed is not taken for posted', () async {
      radio.refuseText = true;
      await start(post: true);
      expect(state().problem, WarningPostProblem.notSent);
      expect(await store.threadSnapshot(connected.radio.key, 'c:1'), isEmpty);
      radio.refuseText = false;
      await look();
      expect(radio.sentTexts, hasLength(1));
      expect(state().problem, isNull);
    });

    test('fits beside a long radio name', () async {
      radio.name = 'N' * 31;
      await sync.start(now: now);
      features = [_warning('Flood Warning', area: 'Mill County; ' * 30)];
      await start(post: true);
      final text = radio.sentTexts.single;
      expect(
        utf8.encode(text).length,
        lessThanOrEqualTo(sync.maxChannelTextBytes),
      );
      expect(sync.maxChannelTextBytes, lessThan(maxWarningBytes));
      expect(text, startsWith('[auto] Flood Warning until 6:30 PM: Mill'));
      expect(text, endsWith('…'));
    });

    test('a refused one leaves room for the others, and waits longer each '
        'time', () async {
      int used() => container
          .read(autoSendBudgetProvider)
          .sentIn(const Duration(hours: 1), now);
      radio.refuseText = true;
      features = [for (var i = 1; i <= 4; i++) _warning('Flood Warning $i')];
      await start(post: true);
      expect(used(), 3, reason: 'not only the first is tried');
      features = [_warning('Flood Warning 1')];
      await look();
      expect(used(), 4);
      // Now it waits 20 minutes, and one that comes meanwhile goes out.
      radio.refuseText = false;
      features = [_warning('Flood Warning 1'), _warning('Tornado Warning')];
      await look();
      expect(radio.sentTexts.single, contains('Tornado Warning'));
      expect(used(), 5);
      expect(state().problem, WarningPostProblem.notSent);
      await look();
      expect(radio.sentTexts.last, contains('Flood Warning 1'));
      expect(state().problem, isNull);
    });

    test('waits when the hour is full', () async {
      final budget = container.read(autoSendBudgetProvider);
      for (var i = 0; i < autoSendHourlyLimit; i++) {
        budget.note(now);
      }
      await start(post: true);
      expect(radio.sentTexts, isEmpty);
      expect(state().problem, WarningPostProblem.hourFull);
      expect(shown.texts, hasLength(1));
      await look(const Duration(hours: 1));
      expect(radio.sentTexts, hasLength(1));
    });

    test('follows the channel, and never posts on another', () async {
      await start(post: true, mark: 'gone');
      expect(radio.sentTexts, isEmpty);
      expect(state().problem, WarningPostProblem.channelGone);
      // Not even when the file says so.
      await sync.addChannel('Everyone', publicChannelSecret);
      await start(post: true, mark: channelMark(publicChannelSecret));
      await look();
      expect(radio.sentTexts, isEmpty);
      expect(state().problem, WarningPostProblem.channelGone);
    });

    test('leaves out what somebody posted already', () async {
      // The store goes by the real clock.
      now = DateTime.now();
      final ends = now.add(const Duration(hours: 2));
      radio.queue.add(
        channelMessageFrame(
          'Sam: [auto] Flood Warning until ${warningTime(ends, now)}',
          channel: 1,
        )..replaceRange(7, 11, u32(now.millisecondsSinceEpoch ~/ 1000)),
      );
      features = [
        // Given out again after that post, with the same end.
        _warning(
          'Flood Warning',
          sent: now.add(const Duration(minutes: 1)),
          ends: ends,
        ),
        _warning(
          'Tornado Warning',
          sent: now.subtract(const Duration(hours: 1)),
          ends: now.add(const Duration(hours: 2)),
        ),
      ];
      link.emit([PushCode.messagesWaiting]);
      await settle();
      await start(post: true);
      expect(radio.sentTexts.single, contains('Tornado Warning'));
    });

    test('a warning with a longer name is another one', () {
      WeatherWarning named(String event) =>
          parseWeatherWarnings(_answer([_warning(event)]), _noon)!.single;
      bool tells(String body, String event) =>
          tellsOf(body, named(event), _noon);
      expect(tells('[auto] Flash Flood Warning', 'Flood Warning'), isFalse);
      expect(
        tells('[auto] Flash Flood Warning until 6:30 PM', 'Flood Warning'),
        isFalse,
      );
      expect(tells('[bot] Winter Storm Warning', 'Storm Warning'), isFalse);
      expect(tells('[bot] Flood Warnings', 'Flood Warning'), isFalse);
      expect(tells('[bot] NWS: Flood Warning', 'Flood Warning'), isTrue);
      expect(tells('[bot] New Flood Warning', 'Flood Warning'), isTrue);
      expect(
        tells('[bot] Flash Flood Warning, Flood Warning', 'Flood Warning'),
        isTrue,
      );
    });

    test('a time in a post must be the same', () {
      final w = parseWeatherWarnings(
        _answer([_warning('Flood Warning')]),
        _noon,
      )!.single;
      bool tells(String until, {DateTime? posted}) =>
          tellsOf('[auto] Flood Warning until $until', w, posted ?? _noon);
      expect(tells('6:30 PM: Mill County'), isTrue);
      expect(tells('18:30'), isTrue);
      expect(tells('Jun 1, 6:30 PM'), isTrue);
      expect(tells('3:15 PM'), isFalse);
      expect(tells('6:30 AM'), isFalse);
      expect(tells('Jun 2, 6:30 PM'), isFalse);
      // That was yesterday's.
      expect(
        tells('6:30 PM', posted: _noon.subtract(const Duration(hours: 30))),
        isFalse,
      );
      // Before the service gave it out again, with the same end.
      final earlier = w.sent.subtract(const Duration(hours: 2));
      expect(tells('6:30 PM', posted: earlier), isTrue);
      expect(tells('further notice', posted: earlier), isFalse);
      expect(tells('further notice'), isTrue);
    });

    test('people talking about it don’t stop it', () {
      final w = parseWeatherWarnings(
        _answer([_warning('Flood Warning')]),
        _noon,
      )!.single;
      expect(tellsOf('is there a flood warning?', w, _noon), isFalse);
      expect(tellsOf('[bot] FLOOD WARNING now', w, _noon), isTrue);
      expect(tellsOf('Flood Warning until 6:30 pm', w, _noon), isTrue);
    });

    test('waits under the cover, then makes good', () async {
      container.read(coverModeProvider.notifier).raise();
      await start(post: true);
      expect(asked, isEmpty);
      container.read(coverModeProvider.notifier).drop();
      await look(const Duration(minutes: 1));
      expect(asked, hasLength(1));
      expect(radio.sentTexts, hasLength(1));
    });

    test('waits during an SOS', () async {
      await container.read(safetyProvider.future);
      await container.read(safetyProvider.notifier).setTarget('c:1');
      await container.read(safetyProvider.notifier).sendSos();
      radio.sentTexts.clear();
      await start(post: true);
      await look();
      expect(asked, isEmpty);
      expect(radio.sentTexts, isEmpty);
    });

    test('says when there is no position, and elsewhere asks nobody', () async {
      radio
        ..latitude = 0
        ..longitude = 0;
      // Nor was there one when it connected.
      await sync.start(now: now);
      connected = Connected(
        radio: sync.radio!,
        sync: sync,
        target: connected.target,
      );
      container = open();
      await start();
      expect(state().look, WarningLook.noPosition);
      radio
        ..latitude = 46
        ..longitude = 8;
      await look();
      expect(state().look, WarningLook.noCoverage);
      expect(asked, isEmpty);
    });

    test(
      'counts failures after a good look, and keeps when that was',
      () async {
        await start();
        final good = now;
        status = 503;
        await look();
        await look();
        expect(state().look, WarningLook.unreachable);
        expect(state().failures, 2);
        expect(state().answeredAt, good);
        status = 200;
        await look();
        expect(state().failures, 0);
      },
    );
  });
}
