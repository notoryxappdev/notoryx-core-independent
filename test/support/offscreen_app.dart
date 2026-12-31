import 'dart:ui' show Locale;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/language.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';

import 'fake_notifier.dart';
import 'fake_radio_link.dart';
import 'scripted_radio.dart';

/// The app's providers connected to a [ScriptedRadio], without a screen.
class OffscreenApp {
  OffscreenApp._();

  final db = MeshDatabase.inMemory();
  late final store = MeshStore(db);
  final link = FakeRadioLink();
  late final radio = ScriptedRadio(link);
  late MeshSync sync;
  late final _Connection _connection;
  late final ProviderContainer container;
  final notifier = FakeNotifier();

  /// What the app's clock reads.
  DateTime now = DateTime.utc(2026, 12, 31, 12);

  String get radioKey => sync.radio!.key;

  static Future<OffscreenApp> open({
    void Function(OffscreenApp app)? prepare,
    List<Override> overrides = const [],
  }) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final app = OffscreenApp._();
    prepare?.call(app);
    app.radio; // answers from here on
    app.sync = MeshSync(
      RadioSession(app.link, timeout: const Duration(milliseconds: 300)),
      app.store,
    );
    await app.sync.start(now: app.now);
    app._connection = _Connection(app.sync);
    app.container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(app.db),
        connectionProvider.overrideWith(() => app._connection),
        safetyClockProvider.overrideWithValue(() => app.now),
        messageNotifierProvider.overrideWithValue(app.notifier),
        appL10nProvider.overrideWithValue(
          lookupAppLocalizations(const Locale('en')),
        ),
        ...overrides,
      ],
    );
    return app;
  }

  /// Connects to the same radio again over [link], as after a lost link.
  Future<void> reconnect(FakeRadioLink link) async {
    link.onSend = this.link.onSend;
    final fresh = MeshSync(
      RadioSession(link, timeout: const Duration(milliseconds: 300)),
      store,
    );
    await fresh.start(now: now);
    sync = fresh;
    _connection.use(fresh);
  }

  void disconnect() => _connection.leave();

  Future<void> close() async {
    container.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await sync.stop().timeout(const Duration(seconds: 1), onTimeout: () {});
    await db.close();
  }
}

/// Lets everything under way go on for [milliseconds].
Future<void> settle([int milliseconds = 40]) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

class _Connection extends ConnectionController {
  _Connection(this._sync);

  final MeshSync _sync;

  Connected _connected(MeshSync sync) => Connected(
    radio: sync.radio!,
    sync: sync,
    target: const BleTarget(deviceId: 'aa', label: 'Test radio', rssi: -60),
  );

  @override
  RadioConnectionState build() => _connected(_sync);

  void use(MeshSync sync) => state = _connected(sync);

  void leave() {
    if (state case Connected(:final radio)) {
      state = ViewingSaved(radioKey: radio.key, radioName: radio.self.name);
    }
  }
}
