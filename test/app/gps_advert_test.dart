// The advert sent when the radio's GPS has moved it: only when asked for,
// only far enough, and never in the way of something that matters.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/auto_send.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/demo_mode.dart';
import 'package:notoryx_core/app/gps_advert.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/scripted_radio.dart';

class _Connection extends ConnectionController {
  _Connection(this._first);

  final RadioConnectionState _first;

  @override
  RadioConnectionState build() => _first;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late MeshDatabase db;
  late MeshStore store;
  late ScriptedRadio radio;
  late Connected connected;
  late ProviderContainer container;
  late DateTime now;
  var demo = false;

  Future<void> settle() => pumpEventQueue(times: 300);

  Future<void> open({bool on = true}) async {
    if (on) await setGpsAdvert(store, connected.radio.key, on: true);
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        safetyClockProvider.overrideWithValue(() => now),
        demoModeProvider.overrideWithValue(demo),
        gpsAdvertCheckEveryProvider.overrideWithValue(const Duration(days: 1)),
        connectionProvider.overrideWith(() => _Connection(connected)),
      ],
    );
    addTearDown(container.dispose);
    container.listen(gpsAdvertRunnerProvider, (_, _) {});
    await container.read(safetyProvider.future);
    await settle();
  }

  setUp(() async {
    demo = false;
    now = DateTime(2026, 6, 1, 12);
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
    final link = FakeRadioLink();
    radio = ScriptedRadio(link)
      ..latitude = 35
      ..longitude = -83
      ..locationPolicy = 1
      ..customSettings['gps'] = '1';
    final sync = MeshSync(RadioSession(link), store);
    connected = Connected(
      radio: await sync.start(now: now),
      sync: sync,
      target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
    );
    addTearDown(() async {
      await sync.stop();
      await db.close();
    });
  });

  /// Moves the radio north by [metres], lets [later] pass and looks.
  Future<void> move(
    double metres, [
    Duration later = const Duration(minutes: 1),
  ]) async {
    radio.latitude = radio.latitude! + metres / 111195;
    now = now.add(later);
    await container.read(gpsAdvertRunnerProvider)();
    await settle();
  }

  test('off until asked for', () async {
    await open(on: false);
    await move(500);
    expect(radio.adverts, isEmpty);
  });

  test('tells the neighbours only after 100 m, counted from the last '
      'advert', () async {
    await open();
    await move(0);
    await move(60);
    expect(radio.adverts, isEmpty);
    await move(60);
    expect(radio.adverts, [false], reason: 'nearby only, not the whole mesh');
    await move(60);
    expect(radio.adverts, hasLength(1));
    await move(60);
    expect(radio.adverts, hasLength(2));
  });

  test('not more often than once a minute or the GPS is read', () async {
    await open();
    await move(200);
    await move(200, const Duration(seconds: 50));
    expect(radio.adverts, hasLength(1));
    await move(0, const Duration(seconds: 10));
    expect(radio.adverts, hasLength(2));

    await store.saveSetting(gpsIntervalSetting(connected.radio.key), '300');
    await move(200, const Duration(minutes: 4));
    expect(radio.adverts, hasLength(2));
    await move(0);
    expect(radio.adverts, hasLength(3));
  });

  test('needs position sharing, the GPS and a position', () async {
    await open();
    for (final policy in [0, 2]) {
      radio.locationPolicy = policy;
      await move(200);
    }
    radio
      ..locationPolicy = 1
      ..customSettings['gps'] = '0';
    await move(200);
    radio.customSettings.remove('gps');
    await move(200);
    expect(radio.adverts, isEmpty);
    radio.customSettings['gps'] = '1';
    await move(0);
    expect(radio.adverts, hasLength(1));
  });

  test('takes half the hour’s automatic messages at most', () async {
    await open();
    for (var i = 0; i < 15; i++) {
      await move(200);
    }
    expect(radio.adverts, hasLength(gpsAdvertShare));
    expect(container.read(autoSendBudgetProvider).hasRoom(now), isTrue);
  });

  test('sends nothing once the budget is used up', () async {
    await open();
    final budget = container.read(autoSendBudgetProvider);
    await budget.loaded;
    while (budget.hasRoom(now)) {
      budget.note(now);
    }
    await move(200);
    expect(radio.adverts, isEmpty);
  });

  test('keeps quiet under the cover', () async {
    await open();
    container.read(coverModeProvider.notifier).raise();
    await move(200);
    expect(radio.adverts, isEmpty);
  });

  test('keeps quiet during an SOS', () async {
    await open();
    await container.read(safetyProvider.notifier).setTarget('c:1');
    await container.read(safetyProvider.notifier).sendSos();
    await settle();
    await move(200);
    expect(radio.adverts, isEmpty);
  });

  test('keeps quiet in the demo', () async {
    demo = true;
    await open();
    await move(200);
    expect(radio.adverts, isEmpty);
  });

  test('one the radio refuses is tried again', () async {
    await open();
    radio.refuseAdvert = true;
    await move(200);
    expect(radio.adverts, isEmpty);
    radio.refuseAdvert = false;
    await move(0);
    expect(radio.adverts, hasLength(1));
  });
}
