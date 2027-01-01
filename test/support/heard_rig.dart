import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import 'fake_notifier.dart';
import 'fake_radio_link.dart';
import 'radio_frames.dart';
import 'scripted_radio.dart';

class _Connected extends ConnectionController {
  _Connected(this._state);

  final RadioConnectionState _state;

  @override
  RadioConnectionState build() => _state;
}

/// A connected radio with no screens, for what the app does with messages
/// as they are heard. Its radio is called Base, its contact Alice, and its
/// channels Public (0) and #trail (1).
class HeardRig {
  HeardRig._();

  final notifier = FakeNotifier();
  final db = MeshDatabase.inMemory();
  final link = FakeRadioLink();
  late final ScriptedRadio radio;
  late final MeshStore store;
  late final MeshSync sync;
  late final ProviderContainer container;
  var now = DateTime.utc(2026, 12, 30, 9);
  var inFront = false;

  final trail = Threads.channel(1);
  final alice = Threads.direct('01' * 32);

  String get key => sync.radio!.key;

  static Future<HeardRig> open({
    List<Override> overrides = const [],
    Duration answerTimeout = const Duration(seconds: 5),
  }) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final rig = HeardRig._();
    rig.store = MeshStore(rig.db, clock: () => rig.now);
    rig.radio = ScriptedRadio(rig.link);
    rig.sync = MeshSync(
      RadioSession(rig.link, timeout: answerTimeout),
      rig.store,
    );
    final connected = await rig.sync.start(now: rig.now);
    rig.container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(rig.db),
        storeProvider.overrideWithValue(rig.store),
        safetyClockProvider.overrideWithValue(() => rig.now),
        messageNotifierProvider.overrideWithValue(rig.notifier),
        foregroundCheckProvider.overrideWithValue(() => rig.inFront),
        connectionProvider.overrideWith(
          () => _Connected(
            Connected(
              radio: connected,
              sync: rig.sync,
              target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
            ),
          ),
        ),
        ...overrides,
      ],
    );
    addTearDown(() async {
      rig.container.dispose();
      await rig.sync.stop();
      await rig.db.close();
    });
    return rig;
  }

  Future<void> receive(List<List<int>> frames) async {
    radio.queue.addAll(frames);
    link.emit([PushCode.messagesWaiting]);
    await pumpEventQueue(times: 200);
  }

  /// A channel post, as `Name: words`.
  Future<void> post(String text, {int channel = 1}) =>
      receive([channelMessageFrame(text, channel: channel)]);

  /// A direct message from Alice.
  Future<void> direct(String text) => receive([
    [
      ResponseCode.contactMessageV3,
      ...[0, 0, 0],
      ...List.filled(6, 1),
      ...[0, 0],
      ...u32(1700000100),
      ...utf8.encode(text),
    ],
  ]);

  List<String> get bodies => [for (final n in notifier.shown) n.body];
}
