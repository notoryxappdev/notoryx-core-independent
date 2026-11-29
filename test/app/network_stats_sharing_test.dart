import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/network_stats_share.dart';
import 'package:notoryx_core/app/network_stats_sharing.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

class _FakeConnector implements RadioConnector {
  late FakeRadioLink link;

  @override
  bool get supportsUsb => false;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) => const Stream.empty();

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) async {
    link = FakeRadioLink();
    ScriptedRadio(link);
    return link;
  }
}

/// The time a test summary waits, short enough to sit through.
const _every = Duration(milliseconds: 150);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late _FakeConnector connector;
  late List<Map<String, Object?>> sent;
  late ProviderContainer c;

  setUp(() {
    db = MeshDatabase.inMemory();
    connector = _FakeConnector();
    sent = [];
    c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        radioConnectorProvider.overrideWithValue(connector),
        networkStatsEveryProvider.overrideWithValue(_every),
        networkStatsPostProvider.overrideWithValue((summary) async {
          sent.add(summary);
          return true;
        }),
      ],
    );
    // As the app does at start.
    c.listen(networkStatsRunnerProvider, (_, _) {});
  });
  tearDown(() async {
    c.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await db.close();
  });

  Future<void> wait([Duration d = const Duration(milliseconds: 60)]) =>
      Future<void>.delayed(d);

  /// Waits for the switch to read [on]; the saved setting reaches it a
  /// moment after it is written.
  Future<void> expectSwitch({required bool on}) async {
    final sub = c.listen(networkStatsShareProvider, (_, _) {});
    for (var i = 0; i < 100; i++) {
      if (c.read(networkStatsShareProvider).value == on) break;
      await wait(const Duration(milliseconds: 10));
    }
    expect(c.read(networkStatsShareProvider).value, on);
    sub.close();
  }

  Future<void> connect() async {
    await c
        .read(connectionProvider.notifier)
        .connect(const BleTarget(deviceId: 'aa', label: 'MeshCore-Base'));
    expect(c.read(connectionProvider), isA<Connected>());
  }

  /// The radio hears a flooded advert from the node with [key].
  void hearAdvert(List<int> key, {int hops = 0, int snrQuarters = 24}) =>
      connector.link.emit([
        PushCode.rxLog,
        snrQuarters,
        -90 & 0xFF,
        (PayloadKind.advert.value << 2) | 1,
        hops,
        ...List.filled(hops, 0x3d),
        ...key,
        1,
        2,
      ]);

  final stranger = List.filled(32, 0x5e);

  test('off by default, and nothing is sent while it is off', () async {
    await expectSwitch(on: false);
    expect(await MeshStore(db).setting(networkStatsShareSetting), isNull);
    await connect();
    hearAdvert(stranger);
    await wait(_every * 3);
    expect(sent, isEmpty);
  });

  test('the switch is saved, and switching off removes it', () async {
    final store = c.read(storeProvider);
    await setNetworkStatsShare(store, on: true);
    expect(await store.setting(networkStatsShareSetting), '1');
    await expectSwitch(on: true);
    await setNetworkStatsShare(store, on: false);
    expect(await store.setting(networkStatsShareSetting), isNull);
    await expectSwitch(on: false);
  });

  test(
    'on: a summary of what the radio heard, without its own packets',
    () async {
      await setNetworkStatsShare(c.read(storeProvider), on: true);
      await connect();
      await wait();
      hearAdvert(testKey, hops: 1); // this radio's own advert, repeated back
      hearAdvert(stranger, hops: 2);
      await wait(_every * 3);

      expect(sent, [
        {
          'network': 'meshcore',
          'packets': 1,
          'bestSnrDb': 6.0,
          'maxHops': 2,
          'nodes': [networkNodeHash(toHex(stranger))],
        },
      ]);
      final wire = jsonEncode(sent);
      expect(wire, isNot(contains(networkNodeHash(toHex(testKey)))));
      expect(wire, isNot(contains('Test Node')));

      // Quiet afterwards: no more summaries.
      await wait(_every * 3);
      expect(sent, hasLength(1));
    },
  );

  test('switching off drops what was waiting to go', () async {
    final store = c.read(storeProvider);
    await setNetworkStatsShare(store, on: true);
    await connect();
    await wait();
    hearAdvert(stranger);
    await wait(const Duration(milliseconds: 30));
    await setNetworkStatsShare(store, on: false);
    await wait(_every * 3);
    expect(sent, isEmpty);

    // Still off: later packets are not counted either.
    hearAdvert(stranger);
    await wait(_every * 3);
    expect(sent, isEmpty);
  });

  test('what was heard still goes out after the radio disconnects', () async {
    await setNetworkStatsShare(c.read(storeProvider), on: true);
    await connect();
    await wait();
    hearAdvert(stranger);
    await wait(const Duration(milliseconds: 30));
    await c.read(connectionProvider.notifier).disconnect();
    await wait(_every * 3);
    expect(sent.single['packets'], 1);
  });
}
