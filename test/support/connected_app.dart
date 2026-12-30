import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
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

  String get radioKey => sync.radio!.key;

  static Future<ConnectedApp> open(
    WidgetTester tester, {
    required Widget Function(ConnectedApp app) home,
    void Function(ScriptedRadio radio)? prepare,
    Future<void> Function(ConnectedApp app)? before,
    Locale locale = const Locale('en'),
    double textScale = 1,
    Duration answerTimeout = const Duration(seconds: 5),
    DateTime Function()? clock,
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
          connectionProvider.overrideWith(() => _AlreadyConnected(app.sync)),
          if (clock != null) safetyClockProvider.overrideWithValue(clock),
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

  @override
  RadioConnectionState build() => Connected(
    radio: _sync.radio!,
    sync: _sync,
    target: const BleTarget(deviceId: 'aa', label: 'Test radio', rssi: -60),
  );
}
