import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/battery_watch.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/remote_busy.dart';
import 'package:notoryx_core/app/server_history.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/battery_watch_screen.dart';
import 'package:notoryx_core/screens/server_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_notifier.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

void main() {
  final ridge = PublicKey(List.filled(32, 0x42));
  final creek = PublicKey(List.filled(32, 0x43));

  void repeaters(ScriptedRadio radio) {
    radio.contacts
      ..add(
        contactFrame(
          'Ridge Relay',
          keyByte: 0x42,
          type: NodeType.repeater,
          lastModified: 11,
        ),
      )
      ..add(
        contactFrame(
          'Creek Relay',
          keyByte: 0x43,
          type: NodeType.repeater,
          lastModified: 12,
        ),
      );
  }

  /// Status replies for [node]: one a day, ending a minute ago at [end]
  /// volts after changing [perDay] each day.
  Future<void> history(
    ConnectedApp app,
    PublicKey node, {
    required double end,
    double perDay = 0,
    int days = 5,
  }) async {
    final now = DateTime.now().subtract(const Duration(minutes: 1));
    for (var d = days; d >= 0; d--) {
      await keepServerCheck(
        app.store,
        app.radioKey,
        node.hex,
        ServerStatus.parse(
          repeaterStatusBlock(battery: ((end - perDay * d) * 1000).round()),
        )!,
        now.subtract(Duration(days: d)),
      );
    }
  }

  Future<ConnectedApp> open(
    WidgetTester tester, {
    Future<void> Function(ConnectedApp app)? before,
    void Function(ScriptedRadio radio)? prepare,
    FakeNotifier? notifier,
    DateTime Function()? clock,
    Widget? home,
    Duration? tick,
  }) => ConnectedApp.open(
    tester,
    home: (_) => home ?? const BatteryWatchScreen(),
    prepare: (radio) {
      repeaters(radio);
      prepare?.call(radio);
    },
    before: before,
    clock: clock,
    overrides: [
      if (notifier != null) messageNotifierProvider.overrideWithValue(notifier),
      if (tick != null) batteryTickProvider.overrideWithValue(tick),
    ],
  );

  ProviderContainer container(WidgetTester tester) => ProviderScope.containerOf(
    tester.element(find.byType(BatteryWatchScreen)),
  );

  /// Runs one look of the runner the way the app does, on the test's own
  /// clock, and waits for it to finish.
  Future<String?> tick(ConnectedApp app, BatteryWatchRunner runner) async {
    String? asked;
    var done = false;
    unawaited(
      runner.tick().then((key) {
        asked = key;
        done = true;
      }),
    );
    for (var i = 0; i < 80 && !done; i++) {
      await app.settle(1);
    }
    expect(done, isTrue, reason: 'the check never finished');
    await app.settle(2);
    return asked;
  }

  testWidgets('automatic checks are off until a repeater is added', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.text('Off until you add a repeater.'), findsOneWidget);
    expect(find.textContaining('At most 6 checks an hour'), findsOneWidget);
    expect(
      find.textContaining('only answers someone who is already logged in'),
      findsOneWidget,
    );
    expect(find.textContaining('No battery readings yet'), findsOneWidget);
    // Six hours is where it starts.
    expect(
      tester
          .widget<SegmentedButton<int>>(
            find.byKey(const Key('battery-interval')),
          )
          .selected,
      {6},
    );

    await app.tap(find.byKey(const Key('battery-add')));
    // Only repeaters and room servers can be added, not people.
    expect(find.text('Alice'), findsNothing);
    expect(find.text('Creek Relay'), findsOneWidget);
    await app.tap(find.text('Ridge Relay'));

    expect(find.text('Off until you add a repeater.'), findsNothing);
    expect(find.text('Ridge Relay'), findsOneWidget);
    await app.scrollTo(find.byKey(const Key('battery-status-unknown')));
    expect(find.text('Not enough readings'), findsOneWidget);
    final entry = (await app.run(
      () => BatteryWatchStore(app.store).entries(app.radioKey),
    ))[ridge.hex]!;
    expect(entry.watched, isTrue);

    // Already added, so not offered again.
    await app.scrollTo(find.byKey(const Key('battery-add')));
    await app.tap(find.byKey(const Key('battery-add')));
    expect(find.text('Creek Relay'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Ridge Relay'),
      ),
      findsNothing,
    );
    await app.tap(find.text('Cancel'));
    await app.close();
  });

  testWidgets('the interval and the alerts switch are saved', (tester) async {
    final app = await open(tester);
    await app.tap(find.text('12 h'));
    await app.tap(find.byKey(const Key('battery-alerts')));
    final settings = await app.run(BatteryWatchStore(app.store).settings);
    expect(settings.hours, 12);
    expect(settings.alerts, isFalse);
    await app.close();
  });

  testWidgets('a card shows percent, volts, status, trend and days to empty', (
    tester,
  ) async {
    final app = await open(
      tester,
      before: (app) async {
        await history(app, ridge, end: 3.2, perDay: -0.05);
        await history(app, creek, end: 4.0);
      },
    );
    // Low comes before fine.
    final rows = container(tester).read(batteryRowsProvider(app.radioKey))!;
    expect([for (final r in rows) r.name], ['Ridge Relay', 'Creek Relay']);
    expect(rows.first.summary.status, BatteryStatus.low);
    expect(rows.last.summary.status, BatteryStatus.fine);

    await app.scrollTo(find.text('17%'));
    expect(find.text('3.20 V'), findsWidgets);
    expect(find.text('Low'), findsOneWidget);
    expect(find.byIcon(Icons.battery_alert), findsOneWidget);
    await app.scrollTo(find.byKey(const Key('battery-days-to-empty')));
    expect(find.text('Days until empty: about 4'), findsOneWidget);
    expect(find.text('Falling 0.050 V per day'), findsOneWidget);
    expect(find.text('Trend over 5 d. Readings used: 6'), findsWidgets);
    expect(find.text('Reliable trend (fit 100%)'), findsWidgets);
    expect(find.text('Longest gap without a reading: 24 h'), findsWidgets);
    expect(find.text('Last reading 1 min ago'), findsWidgets);

    await app.scrollTo(find.text('83%'));
    await app.scrollTo(find.text('Holding steady'));
    expect(find.text('Looks fine'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
    await app.close();
  });

  testWidgets('a pack is noticed and its cells can be set', (tester) async {
    final app = await open(
      tester,
      before: (app) => history(app, creek, end: 12.3),
    );
    await app.scrollTo(find.byKey(const Key('battery-use-cells')));
    expect(
      find.text(
        '12.30 V looks like several cells in series. Suggested number: 3',
      ),
      findsOneWidget,
    );
    await app.tap(find.byKey(const Key('battery-use-cells')));
    expect(find.byKey(const Key('battery-use-cells')), findsNothing);
    final entry = (await app.run(
      () => BatteryWatchStore(app.store).entries(app.radioKey),
    ))[creek.hex]!;
    expect(entry.cells, 3);
    await app.scrollTo(find.text('92%'));

    // Another chemistry changes the percent.
    await app.scrollTo(find.byKey(const Key('battery-chemistry')));
    await app.tap(find.byKey(const Key('battery-chemistry')));
    await app.tap(find.text('LiFePO4').last);
    final after = (await app.run(
      () => BatteryWatchStore(app.store).entries(app.radioKey),
    ))[creek.hex]!;
    expect(after.chemistry, BatteryChemistry.lifepo4);
    expect(find.text('92%'), findsNothing);
    await app.close();
  });

  testWidgets('clearing history asks first and keeps the status history', (
    tester,
  ) async {
    final app = await open(
      tester,
      before: (app) => history(app, creek, end: 4.0),
    );
    await app.scrollTo(find.byKey(const Key('battery-clear')));
    await app.tap(find.byKey(const Key('battery-clear')));
    expect(find.text('Clear battery history?'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(find.text('83%'), findsOneWidget);

    await app.tap(find.byKey(const Key('battery-clear')));
    await app.tap(find.byKey(const Key('battery-clear-yes')));
    // Nothing left to show, and it wasn't being watched: the card goes.
    expect(find.text('83%'), findsNothing);
    expect(find.textContaining('No battery readings yet'), findsOneWidget);
    expect(
      await app.run(() => loadServerChecks(app.store, app.radioKey, creek.hex)),
      hasLength(6),
    );
    await app.close();
  });

  testWidgets('a check asks once, saves the reading and warns once when low', (
    tester,
  ) async {
    final notifier = FakeNotifier();
    final app = await open(
      tester,
      notifier: notifier,
      // 3.10 V on channel 1.
      prepare: (radio) => radio.nodeTelemetry[0x42] = [1, 116, 0x01, 0x36],
      before: (app) => BatteryWatchStore(app.store)
          .change(app.radioKey, ridge.hex, (e) => e.copyWith(watched: true)),
    );
    final runner = container(tester).read(batteryWatchRunnerProvider);
    expect(await tick(app, runner), ridge.hex);
    expect(app.radio.telemetryRequests, hasLength(1));
    // No login is sent.
    expect(app.radio.link.sentCodes, isNot(contains(CommandCode.sendLogin)));

    await app.scrollTo(find.text('8%'));
    expect(find.text('3.10 V'), findsWidgets);
    expect(find.text('Low'), findsOneWidget);
    expect(notifier.shown, hasLength(1));
    expect(notifier.shown.single.title, 'Repeater battery');
    expect(notifier.shown.single.body, 'Ridge Relay is low: 8%.');
    expect(notifier.shown.single.kind, AlertKind.mesh);

    // Not again inside two minutes, and not before the interval is over.
    expect(await tick(app, runner), isNull);
    expect(app.radio.telemetryRequests, hasLength(1));
    unawaited(runner.noteResult(app.radioKey, ridge.hex, answered: true));
    await app.settle();
    expect(notifier.shown, hasLength(1));
    await app.close();
  });

  Future<void> watchBoth(ConnectedApp app) async {
    final watch = BatteryWatchStore(app.store);
    for (final node in [ridge, creek]) {
      await watch.change(
        app.radioKey,
        node.hex,
        (e) => e.copyWith(watched: true),
      );
    }
  }

  testWidgets('starting the app again does not reset the limits', (
    tester,
  ) async {
    var now = DateTime.now();
    final app = await open(tester, clock: () => now, before: watchBoth);
    final scope = container(tester);
    expect(await tick(app, scope.read(batteryWatchRunnerProvider)), ridge.hex);
    // A new runner is what a restart leaves.
    now = now.add(const Duration(seconds: 90));
    expect(await tick(app, scope.refresh(batteryWatchRunnerProvider)), isNull);
    now = now.add(const Duration(seconds: 30));
    expect(
      await tick(app, scope.refresh(batteryWatchRunnerProvider)),
      creek.hex,
    );
    await app.close();
  });

  testWidgets('waits while something else is asking through the radio', (
    tester,
  ) async {
    final app = await open(tester, before: watchBoth);
    final scope = container(tester);
    final runner = scope.read(batteryWatchRunnerProvider);
    final busy = scope.read(remoteBusyProvider.notifier);
    expect(busy.take(app), isTrue);
    expect(await tick(app, runner), isNull);
    expect(app.radio.telemetryRequests, isEmpty);
    final entries = await app.run(
      () => BatteryWatchStore(app.store).entries(app.radioKey),
    );
    expect(entries[ridge.hex]!.lastCheck, isNull, reason: 'still due');
    expect(entries[ridge.hex]!.misses, 0);
    busy.release(app);

    // Holds it while it asks, and gives it back.
    final seen = <bool>[];
    scope.listen(remoteBusyProvider, (_, on) => seen.add(on));
    expect(await tick(app, runner), ridge.hex);
    expect(seen, [true, false]);
    await app.close();
  });

  testWidgets('one that is no longer a contact is not asked', (tester) async {
    final app = await open(
      tester,
      before: (app) async {
        await watchBoth(app);
        await app.store.removeContact(app.radioKey, ridge);
      },
    );
    final runner = container(tester).read(batteryWatchRunnerProvider);
    expect(await tick(app, runner), creek.hex);
    await app.close();
  });

  testWidgets('a check the radio could not send is not silence', (
    tester,
  ) async {
    final app = await open(
      tester,
      prepare: (radio) => radio.refuseTelemetry = true,
      before: watchBoth,
    );
    final scope = container(tester);
    final runner = scope.read(batteryWatchRunnerProvider);
    expect(await tick(app, runner), ridge.hex);
    final entry = (await app.run(
      () => BatteryWatchStore(app.store).entries(app.radioKey),
    ))[ridge.hex]!;
    expect(entry.lastCheck, isNotNull);
    expect(entry.misses, 0);
    expect(scope.read(remoteBusyProvider), isFalse);
    await app.close();
  });

  testWidgets('with alerts off a low battery is not announced', (tester) async {
    final notifier = FakeNotifier();
    final app = await open(
      tester,
      notifier: notifier,
      prepare: (radio) => radio.nodeTelemetry[0x42] = [1, 116, 0x01, 0x36],
      before: (app) async {
        final watch = BatteryWatchStore(app.store);
        await watch.change(
          app.radioKey,
          ridge.hex,
          (e) => e.copyWith(watched: true),
        );
        await watch.saveSettings(const BatteryWatchSettings(alerts: false));
      },
    );
    final runner = container(tester).read(batteryWatchRunnerProvider);
    expect(await tick(app, runner), ridge.hex);
    expect(notifier.shown, isEmpty);
    await app.close();
  });

  testWidgets('three checks in a row without an answer say it is silent', (
    tester,
  ) async {
    final notifier = FakeNotifier();
    var now = DateTime.now();
    final app = await open(
      tester,
      notifier: notifier,
      clock: () => now,
      before: (app) => BatteryWatchStore(app.store)
          .change(app.radioKey, ridge.hex, (e) => e.copyWith(watched: true)),
    );
    final runner = container(tester).read(batteryWatchRunnerProvider);
    for (var i = 1; i <= 4; i++) {
      expect(await tick(app, runner), ridge.hex, reason: 'check $i');
      expect(notifier.shown, hasLength(i < 3 ? 0 : 1), reason: 'check $i');
      now = now.add(const Duration(hours: 7));
    }
    expect(app.radio.telemetryRequests, hasLength(4));
    expect(
      notifier.shown.single.body,
      'Ridge Relay is silent. Checks in a row without an answer: 3.',
    );
    await app.scrollTo(find.text('Checks in a row without an answer: 4'));
    await app.close();
  });

  testWidgets('while the app runs, due repeaters are asked by themselves', (
    tester,
  ) async {
    final app = await open(
      tester,
      tick: const Duration(milliseconds: 50),
      home: Consumer(
        builder: (context, ref, _) {
          ref.listen(batteryWatchProvider, (_, _) {});
          return const BatteryWatchScreen();
        },
      ),
      prepare: (radio) {
        radio.nodeTelemetry[0x42] = [1, 116, 0x01, 0x90];
        radio.nodeTelemetry[0x43] = [1, 116, 0x01, 0x90];
      },
      before: (app) async {
        final watch = BatteryWatchStore(app.store);
        for (final node in [ridge, creek]) {
          await watch.change(
            app.radioKey,
            node.hex,
            (e) => e.copyWith(watched: true),
          );
        }
      },
    );
    await app.settle(12);
    // Two are due, but checks are two minutes apart.
    expect(app.radio.telemetryRequests, hasLength(1));
    await app.scrollTo(find.text('83%'));
    await app.close();
  });

  testWidgets('offline, the page still shows what is saved', (tester) async {
    final app = await open(
      tester,
      before: (app) => history(app, creek, end: 4.0),
    );
    await app.setConnected(false);
    await app.scrollTo(find.text('83%'));
    final runner = container(tester).read(batteryWatchRunnerProvider);
    expect(await tick(app, runner), isNull);
    await app.close();
  });

  testWidgets('the repeater\u2019s status page has the same card', (
    tester,
  ) async {
    final app = await open(
      tester,
      before: (app) => history(app, ridge, end: 3.9, perDay: -0.01),
      home: ServerScreen(
        node: (
          publicKey: ridge.hex,
          name: 'Ridge Relay',
          type: NodeType.repeater,
          latitude: null,
          longitude: null,
          lastAdvert: 0,
          isContact: true,
          favourite: false,
          outPathLength: 0,
        ),
      ),
    );
    await app.scrollTo(find.byType(BatteryWatchCard));
    await app.scrollTo(find.text('75%'));
    expect(find.text('Battery watch'), findsOneWidget);
    await app.scrollTo(find.text('Falling 0.010 V per day'));
    await app.close();
  });
}
