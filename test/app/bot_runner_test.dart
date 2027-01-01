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
import 'package:notoryx_core/app/distance_text.dart';
import 'package:notoryx_core/app/language.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/range_rings.dart' show DistanceUnit;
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
        distanceUnitProvider.overrideWithValue(DistanceUnit.metric),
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
    expect(radio.sentTexts.single, contains('3 °C, cloudy'));
    expect(await log(), [BotOutcome.tooSoon, BotOutcome.sent]);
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
