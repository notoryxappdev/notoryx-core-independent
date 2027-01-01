import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/units.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';

import 'fake_radio_link.dart';
import 'scripted_radio.dart';

/// One screen on its own, connected to a [ScriptedRadio]. Quicker than going
/// through the whole app when a test is about one screen.
class ConnectedApp {
  ConnectedApp._(this._tester);

  final WidgetTester _tester;
  late final ScriptedRadio radio;
  late final MeshSync sync;
  final db = MeshDatabase.inMemory();
  late final store = MeshStore(db);
  late final _connection = _AlreadyConnected(sync);

  String get radioKey => sync.radio!.key;

  static Future<ConnectedApp> open(
    WidgetTester tester, {
    required Widget Function(ConnectedApp app) home,
    void Function(ScriptedRadio radio)? prepare,
    Future<void> Function(ConnectedApp app)? before,
    Locale locale = const Locale('en'),
    Locale region = const Locale('de', 'DE'),
    double textScale = 1,
    Duration answerTimeout = const Duration(seconds: 5),
    DateTime Function()? clock,
    List<Override> overrides = const [],
  }) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final app = ConnectedApp._(tester);
    final link = FakeRadioLink();
    app.radio = ScriptedRadio(link);
    prepare?.call(app.radio);
    await tester.runAsync(() async {
      app.sync = MeshSync(
        RadioSession(link, timeout: answerTimeout),
        app.store,
        serverReplyFloor: const Duration(milliseconds: 60),
        serverReplyGrace: Duration.zero,
      );
      await app.sync.start(now: DateTime.utc(2026, 12, 29));
      await before?.call(app);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(app.db),
          connectionProvider.overrideWith(() => app._connection),
          if (clock != null) safetyClockProvider.overrideWithValue(clock),
          // The same figures whatever the machine is set to.
          phoneRegionProvider.overrideWithValue(region),
          ...overrides,
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: home(app),
        ),
      ),
    );
    await app.settle();
    return app;
  }

  /// Takes the radio away as the app sees it, or gives it back.
  Future<void> setConnected(bool connected) async {
    _connection.show(connected: connected);
    await settle();
  }

  /// Runs database work, which needs real time, and lets the screen show it.
  Future<T> run<T>(Future<T> Function() work) async {
    final result = await _tester.runAsync(work);
    await settle();
    return result as T;
  }

  /// Lets the radio, the database and the screen catch up.
  Future<void> settle([int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await _tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await _tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Long enough for a node that never answers to be given up on: the
  /// scripted radio's estimate is 100 ms, and the app waits twice that.
  Future<void> waitForNoAnswer() => settle(20);

  Future<void> tap(Finder finder) async {
    await _tester.ensureVisible(finder);
    await settle(2);
    await _tester.tap(finder);
    await settle();
  }

  /// Scrolls the screen's main list until [finder] can be tapped.
  Future<void> scrollTo(Finder finder) async {
    await _tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(2);
  }

  Future<void> close() async {
    await _tester.pumpWidget(const SizedBox());
    await settle(4);
    await _tester.runAsync(() async {
      await sync.stop().timeout(const Duration(seconds: 2), onTimeout: () {});
      await db.close().timeout(const Duration(seconds: 2), onTimeout: () {});
    });
    await _tester.pump(const Duration(seconds: 1));
  }
}

class _AlreadyConnected extends ConnectionController {
  _AlreadyConnected(this._sync);

  final MeshSync _sync;
  late final _connected = Connected(
    radio: _sync.radio!,
    sync: _sync,
    target: const BleTarget(deviceId: 'aa', label: 'Test radio', rssi: -60),
  );

  @override
  RadioConnectionState build() => _connected;

  void show({required bool connected}) => state = connected
      ? _connected
      : ViewingSaved(
          radioKey: _connected.radio.key,
          radioName: _connected.radio.self.name,
        );
}
