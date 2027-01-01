import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:notoryx_core/app/alert_choices.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/keep_alive.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/radios.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  const target = TcpTarget(host: 'radio.local', port: 5000);

  test('reconnecting keeps the app alive with the radio name', () {
    expect(
      keepAliveText(
        const Reconnecting(target: target, radioKey: 'aa', radioName: 'Base'),
      ),
      'Reconnecting to Base',
    );
  });

  test('nothing is kept alive while disconnected or first connecting', () {
    expect(keepAliveText(const Disconnected()), isNull);
    expect(keepAliveText(const Connecting(target)), isNull);
  });

  test('the notice tells how many are unread, never under the cover', () async {
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    final keeper = _Keeper();
    final app = ProviderContainer(
      overrides: [
        keepAliveProvider.overrideWithValue(keeper),
        connectionProvider.overrideWith(_Lost.new),
        databaseProvider.overrideWithValue(db),
        coverModeProvider.overrideWith(_Cover.new),
        appLockProvider.overrideWith(_Lock.new),
        allUnreadProvider.overrideWith((ref) => 3),
      ],
    );
    addTearDown(app.dispose);
    app.listen(keepAliveWatcherProvider, (_, _) {});
    (app.read(connectionProvider.notifier) as _Lost).lose();
    await pumpEventQueue();
    expect(keeper.texts.last, 'Reconnecting to Base · Unread: 3');

    for (final shows in [AlertShows.offLockScreen, AlertShows.nothing]) {
      await setAlertShows(app.read(storeProvider), shows);
      await pumpEventQueue();
      expect(keeper.texts.last, 'Reconnecting to Base', reason: shows.name);
    }
    await setAlertShows(app.read(storeProvider), AlertShows.everything);
    await pumpEventQueue();
    expect(keeper.texts.last, 'Reconnecting to Base · Unread: 3');

    (app.read(appLockProvider.notifier) as _Lock).on();
    await pumpEventQueue();
    expect(keeper.texts.last, 'Reconnecting to Base');

    (app.read(coverModeProvider.notifier) as _Cover).on();
    await pumpEventQueue();
    expect(keeper.texts.last, isNot(contains('3')));
    final log = app.read(connectionLogProvider).entries.join('\n');
    expect('background service: on'.allMatches(log), hasLength(1));
  });

  test('the service ends with the task that holds the radio', () {
    final service = File(
      'android/app/src/main/kotlin/com/bastionmesh/notoryx_core/'
      'KeepAliveService.kt',
    ).readAsStringSync();
    expect(service, contains('override fun onTaskRemoved('));
    expect(service, contains('!hasTask(ownerTask)) stop(this)'));
  });
}

final class _Keeper implements BackgroundKeeper {
  final texts = <String>[];

  @override
  Future<void> start(String text) async => texts.add(text);

  @override
  Future<void> stop() async => texts.add('');

  @override
  Future<bool> batteryUnrestricted() async => true;

  @override
  Future<void> requestBatteryUnrestricted() async {}
}

class _Lost extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();

  void lose() => state = const Reconnecting(
    target: TcpTarget(host: 'radio.local', port: 5000),
    radioKey: 'aa',
    radioName: 'Base',
  );
}

class _Cover extends CoverMode {
  @override
  bool build() => false;

  void on() => state = true;
}

class _Lock extends AppLock {
  @override
  AppLockState build() => const AppLockState(loaded: true);

  void on() => state = const AppLockState(loaded: true, enabled: true);
}
