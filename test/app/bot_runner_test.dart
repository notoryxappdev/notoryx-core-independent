import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:notoryx_core/app/auto_send.dart';
import 'package:notoryx_core/app/bot_commands.dart';
import 'package:notoryx_core/app/bot_log.dart';
import 'package:notoryx_core/app/bot_weather.dart';
import 'package:notoryx_core/app/bots.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/outbox.dart';
import 'package:notoryx_core/app/distance_text.dart';
import 'package:notoryx_core/app/language.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/range_rings.dart' show DistanceUnit;
import 'package:notoryx_core/app/region_tag.dart' show channelMark;
import 'package:notoryx_core/app/safety.dart';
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

List<int> _from(int key, String text, DateTime at) => [
  ResponseCode.contactMessageV3,
  20,
  0,
  0,
  ...List.filled(6, key),
  2,
  TextType.plain.value,
  ...u32(at.millisecondsSinceEpoch ~/ 1000),
  ...text.codeUnits,
];

/// The bot on a pretend radio: what goes out, and what it looks up.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late MeshDatabase db;
  late MeshStore store;
  late ScriptedRadio radio;
  late FakeRadioLink link;
  late MeshSync sync;
  late ProviderContainer container;
  late int lookedUp;
  final now = DateTime(2026, 12, 1, 12);

  Future<void> settle() => pumpEventQueue(times: 300);

  setUp(() async {
    lookedUp = 0;
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
    link = FakeRadioLink();
    radio = ScriptedRadio(link)
      ..latitude = 46
      ..longitude = 8;
    sync = MeshSync(RadioSession(link), store);
    final connected = Connected(
      radio: await sync.start(now: now),
      sync: sync,
      target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
    );
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        safetyClockProvider.overrideWithValue(() => now),
        botWeatherClientProvider.overrideWithValue(
          () => MockClient((_) async {
            lookedUp++;
            return http.Response(
              '{"current":{"temperature_2m":3,"relative_humidity_2m":90,'
              '"weather_code":3,"wind_speed_10m":5}}',
              200,
            );
          }),
        ),
        // What goes out is metric all the same.
        distanceUnitProvider.overrideWithValue(DistanceUnit.imperial),
        connectionProvider.overrideWith(() => _Connection(connected)),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await sync.stop();
      await db.close();
    });
  });

  Future<void> start(BotSettings settings) async {
    await store.saveSetting(botSetting, settings.toJson());
    container.listen(botRunnerProvider, (_, _) {});
    await container.read(safetyProvider.future);
    await settle();
  }

  Future<void> direct(String text, {int second = 0}) async {
    radio.queue.add(_from(1, text, now.add(Duration(seconds: second))));
    link.emit([PushCode.messagesWaiting]);
    await settle();
  }

  /// A post in the channel in slot 1.
  Future<void> post(String text, {int second = 0}) async {
    radio.queue.add(
      channelMessageFrame('Sam: $text', channel: 1)
        ..replaceRange(7, 11, u32(now.millisecondsSinceEpoch ~/ 1000 + second)),
    );
    link.emit([PushCode.messagesWaiting]);
    await settle();
  }

  Future<List<BotOutcome>> log() async => [
    for (final e in decodeBotLog(await store.setting(botLogSetting))) e.outcome,
  ];

  const all = {
    BotCommand.weather,
    BotCommand.battery,
    BotCommand.where,
    BotCommand.nodes,
  };
  const on = BotSettings(enabled: true, commands: true, answered: all);

  test('answers from the radio itself, marked and counted', () async {
    await start(on);
    await direct('!battery');
    expect(radio.sentTexts.single, startsWith('[auto] Battery of my radio:'));
    expect(radio.sentTexts.single, contains('4.01 V'));
    expect(
      container
          .read(autoSendBudgetProvider)
          .sentIn(const Duration(hours: 1), now),
      1,
    );
    expect(await log(), [BotOutcome.sent]);
  });

  test('says where the radio is now, not where it was', () async {
    await start(on);
    radio.latitude = 46.5;
    await direct('!where');
    expect(radio.sentTexts.single, contains('46.50000, 8.00000'));
  });

  test('looks the weather up only for someone who gets an answer', () async {
    await start(on.copyWith(people: [(key: '77' * 32, name: 'Sam')]));
    await direct('!weather');
    expect(lookedUp, 0);
    expect(radio.sentTexts, isEmpty);
    expect(await log(), [BotOutcome.notAllowed]);
  });

  test('the weather goes out, and not again at once', () async {
    await start(on);
    await direct('!weather');
    await direct('!weather', second: 1);
    expect(lookedUp, 1);
    expect(radio.sentTexts, hasLength(1));
    expect(
      radio.sentTexts.single,
      contains('3 °C / 37 °F, cloudy, wind 5 km/h'),
    );
    expect(await log(), [BotOutcome.tooSoon, BotOutcome.sent]);
  });

  test('how far is told in kilometres whatever this phone shows', () async {
    radio.contacts
      ..clear()
      ..add(contactFrame('Sam', keyByte: 1, latitude: 46.1, longitude: 8));
    await sync.start(now: now);
    await start(on.copyWith(answered: {BotCommand.distance}));
    await direct('!distance');
    expect(radio.sentTexts.single, contains('about 11.1 km'));
  });

  test('leaves °F out when there is no room for both', () async {
    // Longer than a real one, as the answer is short.
    radio.name = 'N' * 60;
    await sync.start(now: now);
    await container.read(languageProvider.notifier).choose('bg');
    await start(
      on.copyWith(
        ownLanguage: true,
        commandChannels: {
          sync.radio!.key: {1},
        },
      ),
    );
    await post('!weather');
    expect(radio.sentTexts.single, contains('3 °C,'));
    expect(radio.sentTexts.single, isNot(contains('°F')));
    expect(radio.sentTexts.single, endsWith('%.'));
  });

  group('channels ticked before they were remembered', () {
    Future<BotSettings> bots() => container.read(botsProvider.future);
    BotSettings ticked(Set<int> slots) =>
        on.copyWith(commandChannels: {sync.radio!.key: slots});

    test('are tied to the channel there now, and no other', () async {
      await start(ticked({1, 2}));
      final s = await bots();
      final trail = channelMark(List.filled(16, 0x11));
      expect(s.commandChannels[sync.radio!.key], {1}, reason: '2 is empty');
      expect(s.channelMarks, {'${sync.radio!.key}:1': trail});
      await post('!nodes');
      expect(radio.sentTexts, hasLength(1));

      // Another channel takes the slot.
      await sync.leaveChannel(1);
      expect(await sync.addChannel('Other', List.filled(16, 0x77)), 1);
      await settle();
      await post('!nodes', second: 30);
      expect(radio.sentTexts, hasLength(1));
      // Connecting again doesn't tie it to that one.
      await container
          .read(botsProvider.notifier)
          .bindOldTicks(sync.radio!.key, await store.channels(sync.radio!.key));
      expect((await bots()).channelMarks.values, [trail]);
    });

    test('of another radio are left alone', () async {
      await start(
        on.copyWith(
          commandChannels: {
            'other': {1},
          },
        ),
      );
      expect((await bots()).commandChannels, {
        'other': {1},
      });
      expect((await bots()).channelMarks, isEmpty);
    });
  });

  test('a command that is off looks nothing up', () async {
    await start(on.copyWith(answered: const {BotCommand.moon}));
    await direct('!weather');
    expect(lookedUp, 0);
    expect(await log(), isEmpty);
  });

  test('sends, looks up and notes nothing under the cover', () async {
    await start(on);
    container.read(coverModeProvider.notifier).raise();
    await direct('!weather');
    expect(lookedUp, 0);
    expect(radio.sentTexts, isEmpty);
    expect(await log(), isEmpty);
  });

  test('an answer still in line does not go out under the cover', () async {
    await start(on);
    container.listen(outboxSenderProvider, (_, _) {});
    final mine = await sync.sendDirect(
      PublicKey(List.filled(32, 1)),
      'mine',
      now: now,
    );
    await direct('!nodes');
    expect(radio.sentTexts, ['mine']);
    final bot = sync.queued.single;
    container.read(coverModeProvider.notifier).raise();
    await settle();
    expect(sync.queued, isEmpty);
    expect((await store.message(bot))!.status, MessageStatus.failed);
    await sync.stopTrying(mine);
    await settle();
    expect(radio.sentTexts, ['mine']);
  });

  test('an answer waits for its turn only while it is of use', () async {
    final timers = <Duration>[];
    await runZoned(
      () async {
        await start(on);
        await sync.sendDirect(PublicKey(List.filled(32, 1)), 'mine', now: now);
        await direct('!nodes');
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, f) {
          timers.add(duration);
          return parent.createTimer(zone, duration, f);
        },
      ),
    );
    expect(sync.queued, hasLength(1));
    expect(timers, contains(botAnswerWait));
  });

  test('looks nothing up during an SOS', () async {
    await start(on);
    await container.read(safetyProvider.notifier).setTarget('c:1');
    await container.read(safetyProvider.notifier).sendSos();
    radio.sentTexts.clear();
    await direct('!weather');
    expect(lookedUp, 0);
    expect(radio.sentTexts, isEmpty);
    expect(await log(), [BotOutcome.sos]);
  });

  test('answers in the app’s language only when asked to', () async {
    await container.read(languageProvider.notifier).choose('de');
    await start(on.copyWith(ownLanguage: true));
    await direct('!nodes');
    expect(radio.sentTexts.single, contains('Mein Funkgerät kennt'));
  });

  test('a refused answer is in the list', () async {
    radio.refuseText = true;
    await start(on);
    await direct('!nodes');
    expect(await log(), [BotOutcome.failed]);
  });
}
