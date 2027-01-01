import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/battery_watch.dart';
import 'package:notoryx_core/app/bots.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/fleet_radio.dart';
import 'package:notoryx_core/app/follow.dart';
import 'package:notoryx_core/app/network_scan.dart';
import 'package:notoryx_core/app/outbox.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/saved_networks.dart';
import 'package:notoryx_core/app/scheduled_messages.dart';
import 'package:notoryx_core/app/trip_ruok.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/presets/area_preset.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/offscreen_app.dart';
import '../support/radio_frames.dart';

const _home = 910525;

RadioSettings _on(double mhz) =>
    (frequencyMhz: mhz, bandwidthKhz: 62.5, spreadingFactor: 7, codingRate: 5);

ScanTarget _target(double mhz) =>
    ScanTarget(name: '$mhz', settings: _on(mhz), source: ScanSource.preset);

/// Checks that nothing but a call for help goes out while a network scan
/// has the radio elsewhere.
void main() {
  late OffscreenApp app;

  /// Each text sent, with the frequency the radio was on.
  late List<(int, String)> sent;

  /// The scan [scanning] started.
  late Future<void> running;

  /// Frames the radio doesn't take while this is set: new LoRa settings.
  var stuck = false;

  Future<void> open({bool leftElsewhere = false}) async {
    sent = [];
    stuck = false;
    app = await OffscreenApp.open(
      prepare: (app) {
        app.radio
          ..autoAddFlags = 6
          ..autoAddMaxHops = 2;
        final answer = app.link.onSend!;
        app.link.onSend = (frame) {
          if (stuck && frame[0] == CommandCode.setRadioParams) {
            return [errorFrame(RadioErrorCode.badState)];
          }
          final before = app.radio.sentTexts.length;
          final replies = answer(frame);
          for (final t in app.radio.sentTexts.skip(before)) {
            sent.add((app.radio.frequencyKhz, t));
          }
          return replies;
        };
      },
      overrides: [
        scanTimingProvider.overrideWithValue((
          settle: const Duration(milliseconds: 5),
          answers: const Duration(milliseconds: 40),
          more: const Duration(milliseconds: 20),
          retry: const Duration(milliseconds: 5),
        )),
        goHomeLimitProvider.overrideWithValue(
          const Duration(milliseconds: 300),
        ),
        outboxGapProvider.overrideWithValue(Duration.zero),
        phonePositionProvider.overrideWithValue(
          () async => const LatLng(35, -83),
        ),
        allowedPhonePositionProvider.overrideWithValue(
          () async => const LatLng(35, -83),
        ),
      ],
    );
    if (leftElsewhere) {
      stuck = true;
      app.radio
        ..frequencyKhz = 912000
        ..manualAdd = true;
      await app.store.saveSetting(
        scanRestoreSetting(app.radioKey),
        ScanRestore(settings: _on(910.525), manualAdd: false).encode(),
      );
      app.container.read(connectionProvider);
      await app.reconnect(FakeRadioLink());
    }
    app.container
      ..listen(scanRestoreProvider, (_, _) {})
      ..listen(networkScanProvider, (_, _) {})
      ..listen(awayFromHomeNetworkProvider, (_, _) {})
      ..listen(scanBlockedProvider, (_, _) {})
      ..listen(safetyAgainProvider, (_, _) {});
    await app.container.read(safetyProvider.future);
    await app.container.read(safetyProvider.notifier).setTarget('c:0');
    await settle();
  }

  tearDown(() => app.close());

  NetworkScan scan() => app.container.read(networkScanProvider.notifier);
  Safety safety() => app.container.read(safetyProvider.notifier);
  AwayReason? away() => app.container.read(awayFromHomeNetworkProvider);

  /// Starts a scan that stays on its first network until cancelled.
  Future<void> scanning() async {
    running = scan().start([
      _target(911),
    ], listenOnly: const Duration(minutes: 1));
    await settle(80);
    expect(app.radio.frequencyKhz, 911000);
    expect(away(), AwayReason.scanning);
  }

  test('an SOS goes before posts that wait for the radio', () async {
    await open();
    final posts = [
      for (var i = 0; i < 20; i++)
        app.sync.sendChannel(0, 'post $i', region: 'ny'),
    ];
    final sos = safety().sendSos();
    expect(await sos, isTrue);
    final at = sent.indexWhere((s) => s.$2.startsWith('SOS'));
    expect(at, lessThan(15));
    await Future.wait(posts);
    expect(sent, hasLength(21));
  });

  test('an SOS ends the scan and goes out on the home network', () async {
    await open();
    await scanning();
    expect(await safety().sendSos(), isTrue);
    expect(sent.single.$1, _home);
    expect(sent.single.$2, startsWith('SOS'));
    expect(app.notifier.shown, isEmpty);
    await running;
    expect(away(), isNull);
  });

  test('an SOS doesn’t wait for repeaters to be asked', () async {
    await open();
    final running = scan().start([_target(911), _target(912)]);
    await settle(25);
    expect(away(), AwayReason.scanning);
    expect(await safety().sendSos(), isTrue);
    expect(sent.single.$1, _home);
    await running;
  });

  test('a missed check-in ends the scan too', () async {
    await open();
    await scanning();
    expect(await safety().sendMissed(), isTrue);
    expect(sent.single.$1, _home);
    await running;
  });

  test('an SOS goes out anyway, says so, and is sent again', () async {
    await open();
    await scanning();
    stuck = true;
    expect(await safety().sendSos(), isFalse);
    expect(sent.single.$1, 911000);
    expect(app.notifier.shown.single.id, safetyAwayId);
    expect(app.notifier.shown.single.body, contains('sent again'));
    await running;
    expect(away(), AwayReason.notBack);
    expect(sent, hasLength(1));

    stuck = false;
    await scan().restoreNow();
    await settle(100);
    expect(away(), isNull);
    expect(sent, hasLength(2));
    expect(sent.last.$1, _home);
    expect(sent.last.$2, startsWith('SOS (2)'));
    expect(await app.store.setting(safetyAgainSetting(app.radioKey)), isNull);
  });

  test('a check-in is sent again with the time it was made', () async {
    await open(leftElsewhere: true);
    expect(await safety().sendMissed(), isFalse);
    expect(await safety().checkIn(), isFalse);
    expect(sent.map((s) => s.$1), everyElement(912000));
    app.now = app.now.add(const Duration(minutes: 30));
    stuck = false;
    await scan().restoreNow();
    await settle(100);
    expect(sent, hasLength(3), reason: 'the check-in replaces the missed one');
    expect(sent.last.$1, _home);
    expect(sent.last.$2, contains('OK'));
    expect(sent.last.$2, contains('(from '));
    final record = app.container.read(safetyProvider).value!.lastRecord!;
    final m = await app.store.message(record.sends.single.messageId!);
    expect(m!.body, sent.last.$2, reason: 'the record follows the new one');
  });

  test('a typed message waits and goes out once the radio is back', () async {
    await open();
    app.container.listen(outboxSenderProvider, (_, _) {});
    await scanning();
    await expectLater(
      app.sync.sendChannel(0, 'see you at camp', waitIfGone: true),
      throwsA(isA<RadioAway>()),
    );
    expect(sent, isEmpty);
    final waiting = await app.store.waitingMessages(app.radioKey);
    expect(waiting.single.body, 'see you at camp');
    scan().cancel();
    await running;
    await settle(100);
    expect(sent, [(_home, 'see you at camp')]);
  });

  test('a scheduled message stays due', () async {
    await open();
    final messages = app.container.read(scheduledMessagesProvider.notifier);
    await app.container.read(scheduledMessagesProvider.future);
    await messages.add(
      radioKey: app.radioKey,
      thread: 'c:0',
      title: 'Public',
      text: 'later',
      at: app.now,
    );
    await scanning();
    await messages.sendDue();
    expect(
      await app.container.read(scheduledMessagesProvider.future),
      hasLength(1),
    );
    scan().cancel();
    await running;
    await messages.sendDue();
    expect(sent, [(_home, 'later')]);
  });

  test('others wait: trip updates, questions, fleet and following', () async {
    await open(leftElsewhere: true);
    expect(away(), AwayReason.notBack);
    await expectLater(
      safety().sendTripBrief('north ridge'),
      throwsA(isA<SafetyException>()),
    );
    await safety().addTripContact('01' * 32);
    await expectLater(
      app.container.read(ruokControllerProvider(app.radioKey)).ask(),
      throwsA(isA<SafetyException>()),
    );
    expect(app.container.read(fleetRadioProvider), isNull);
    expect(app.container.read(followAskProvider)('01' * 32), isNull);
    await expectLater(
      app.sync.session.run(const SendSelfAdvert()),
      throwsA(isA<RadioAway>()),
    );
    expect(sent, isEmpty);
  });

  test('a bot’s answer waits for the radio', () async {
    await open();
    await app.container.read(botsProvider.future);
    final bots = app.container.read(botsProvider.notifier);
    await bots.setEnabled(true);
    await bots.saveRule(trigger: 'ping', reply: 'pong', onChannels: true);
    app.container.listen(botRunnerProvider, (_, _) {});
    app.sync.session.away = AwayReason.notBack;
    app.radio.queue.add(
      channelMessageFrame('Sam: ping')
        ..replaceRange(7, 11, u32(app.now.millisecondsSinceEpoch ~/ 1000)),
    );
    app.link.emit([PushCode.messagesWaiting]);
    await settle(100);
    expect(sent, isEmpty);
    app.sync.session.away = null;
    await settle(100);
    expect(sent, [(_home, '[auto] pong')]);
  });

  test('waiting for the radio has an end', () async {
    await open();
    final session = app.sync.session..away = AwayReason.notBack;
    expect(await session.untilHome(const Duration(milliseconds: 5)), isFalse);
    session.away = null;
    expect(await session.untilHome(Duration.zero), isTrue);
  });

  test('the battery watch asks nobody, and counts nothing', () async {
    await open();
    final watch = app.container.read(batteryWatchStoreProvider);
    final node = (await watch.contactKeys(app.radioKey)).first;
    await watch.change(app.radioKey, node, (e) => e.copyWith(watched: true));
    final runner = app.container.read(batteryWatchRunnerProvider);
    app.sync.session.away = AwayReason.notBack;
    expect(await runner.tick(), isNull);
    expect((await watch.entry(app.radioKey, node)).lastCheck, isNull);
    app.sync.session.away = null;
    expect(await runner.tick(), node);
  });

  test('the person can say the settings are fine', () async {
    await open(leftElsewhere: true);
    await scan().settingsAreFine();
    await settle();
    expect(away(), isNull);
    expect(app.radio.frequencyKhz, 912000);
    await app.sync.sendChannel(0, 'hello');
    expect(sent, [(912000, 'hello')]);
    expect(await app.store.setting(scanRestoreSetting(app.radioKey)), isNull);
  });

  group('the person’s own changes', () {
    test('are refused during a scan', () async {
      await open();
      await scanning();
      final controller = app.container.read(connectionProvider.notifier);
      const mine = SetRadioParams(
        frequencyMhz: 915,
        bandwidthKhz: 62.5,
        spreadingFactor: 7,
        codingRate: 5,
      );
      await expectLater(
        controller.setRadioParams(mine),
        throwsA(isA<RadioAway>()),
      );
      await expectLater(
        app.sync.changeRadio([mine]),
        throwsA(isA<RadioAway>()),
      );
      expect(app.radio.frequencyKhz, 911000);
      scan().cancel();
      await running;
      expect(app.radio.frequencyKhz, _home);
    });

    test('win over what a scan left, part by part', () async {
      await open(leftElsewhere: true);
      stuck = false;
      await app.container
          .read(connectionProvider.notifier)
          .setRadioParams(
            const SetRadioParams(
              frequencyMhz: 915,
              bandwidthKhz: 62.5,
              spreadingFactor: 7,
              codingRate: 5,
            ),
          );
      await settle();
      expect(away(), isNull, reason: 'they chose the network themselves');
      final left = ScanRestore.decode(
        await app.store.setting(scanRestoreSetting(app.radioKey)),
      )!;
      expect((left.settings, left.manualAdd), (null, false));
      await scan().restoreNow();
      expect(app.radio.frequencyKhz, 915000);
      expect(app.radio.manualAdd, isFalse);
      expect(await app.store.setting(scanRestoreSetting(app.radioKey)), isNull);
    });

    test('of who is added are kept as well', () {
      final raw = ScanRestore(
        settings: _on(910.525),
        repeats: true,
        manualAdd: false,
        autoAdd: const AutoAddConfig(flags: 6, maxHops: 2),
      ).encode();
      ScanRestore? after(RadioCommand c) =>
          ScanRestore.decode(afterChoice(raw, c, manualNow: true));
      SetOtherParams other({required bool manual}) => SetOtherParams(
        manualAddContacts: manual,
        telemetryModes: (base: 0, location: 0, environment: 0),
        advertLocationPolicy: 0,
        multiAcks: 0,
      );
      final flags = after(
        const SetAutoAddConfig(AutoAddConfig(flags: 2, maxHops: 0)),
      )!;
      expect((flags.autoAdd, flags.manualAdd), (null, false));
      expect(after(other(manual: true))!.manualAdd, isFalse);
      expect(after(other(manual: false))!.manualAdd, isNull);
      expect(after(other(manual: false))!.settings, isNotNull);
    });
  });

  test('a scan under the cover leaves no sighting', () async {
    await open();
    app.radio.nearRepeaters[0xAB] = (there: 5, here: 3, rssi: -95);
    app.container.read(coverModeProvider.notifier).raise();
    await scan().start([_target(911)]);
    expect(app.container.read(networkScanProvider).results, hasLength(1));
    expect(await app.store.setting(sightingsSetting), isNull);
  });
}
