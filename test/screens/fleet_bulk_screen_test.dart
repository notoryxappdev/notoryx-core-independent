// One change on many repeaters, on screen, against a made up mesh.
import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/fleet.dart';
import 'package:notoryx_core/app/fleet_bulk.dart';
import 'package:notoryx_core/app/fleet_poll.dart';
import 'package:notoryx_core/app/fleet_radio.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/fleet_bulk_screen.dart';
import 'package:notoryx_core/screens/fleet_screen.dart';

import '../support/fake_fleet_radio.dart';

class _NoRadio extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final ridge = '01' * 32, creek = '02' * 32, barn = '03' * 32;

  late MeshDatabase db;
  late FleetStore store;
  late FakeFleetRadio radio;
  late MemoryFleetSecrets secrets;
  late FakeTimers timers;
  FakeFleetRadio? connected;

  setUp(() {
    radio = FakeFleetRadio()..known.addAll([ridge, creek, barn]);
    for (final key in [ridge, creek, barn]) {
      radio.settings[key] = {'advert.interval': '120', 'repeat': 'on'};
    }
    connected = radio;
    secrets = MemoryFleetSecrets()..saved[ridge] = 'secret';
    timers = FakeTimers()..instant = true;
  });

  Future<void> settle(WidgetTester tester, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    double textScale = 1,
    Widget home = const FleetBulkScreen(),
  }) async {
    // Tall, so the whole page is built at once.
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    db = MeshDatabase.inMemory();
    store = FleetStore(MeshStore(db));
    await tester.runAsync(() async {
      await store.add(ridge, name: 'Ridge Relay');
      await store.add(creek, name: 'Creek');
      await store.add(barn, name: 'Barn');
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(_NoRadio.new),
          safetyClockProvider.overrideWithValue(
            () => DateTime(2026, 12, 30, 12),
          ),
          fleetRadioProvider.overrideWith((ref) => connected),
          fleetSecretsProvider.overrideWithValue(secrets),
          fleetTimerProvider.overrideWithValue(timers.start),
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
          home: home,
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 4);
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await settle(tester, 2);
    await tester.tap(finder);
    await settle(tester);
  }

  Finder key(String name) => find.byKey(ValueKey(name));
  bool enabled(WidgetTester tester, String name) =>
      tester.widget<ButtonStyleButton>(key(name)).onPressed != null;
  Finder inRow(String repeater, String text) => find.descendant(
    of: key('fleet-bulk-row-$repeater'),
    matching: find.textContaining(text),
  );
  Future<void> type(WidgetTester tester, String value) async {
    await tester.enterText(key('fleet-bulk-value'), value);
    // Long enough for the error under the box to fade out.
    await settle(tester);
  }

  Future<void> choose(WidgetTester tester, FleetSetting setting) async {
    await tap(tester, key('fleet-bulk-setting'));
    await tap(tester, find.text(setting.wire).last);
  }

  List<String> sets() => [
    for (final l in radio.log)
      if (l.contains(' set ')) l.substring(4),
  ];

  testWidgets('a value outside the range can\u2019t be read or sent', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Allowed: 0 for off, or 60 to 240'), findsOneWidget);
    expect(enabled(tester, 'fleet-bulk-read'), isFalse);
    await type(tester, '30');
    expect(find.textContaining('This setting can\u2019t take'), findsOneWidget);
    expect(enabled(tester, 'fleet-bulk-read'), isFalse);
    await type(tester, '180');
    expect(find.textContaining('This setting can\u2019t take'), findsNothing);
    expect(enabled(tester, 'fleet-bulk-read'), isTrue);

    // Every repeater is ticked at first; with none there is nothing to read.
    for (final r in [ridge, creek, barn]) {
      expect(
        tester.widget<CheckboxListTile>(key('fleet-bulk-tick-$r')).value,
        isTrue,
      );
      await tap(tester, key('fleet-bulk-tick-$r'));
    }
    expect(enabled(tester, 'fleet-bulk-read'), isFalse);

    await choose(tester, FleetSetting.floodMax);
    expect(find.text('Allowed: 0 to 64'), findsOneWidget);
    await type(tester, '65');
    expect(find.textContaining('This setting can\u2019t take'), findsOneWidget);
    await choose(tester, FleetSetting.rxDelay);
    expect(find.text('Allowed: 0 or more'), findsOneWidget);
    await close(tester);
  });

  testWidgets('read, preview, confirm, send, then undo', (tester) async {
    radio.settings[creek]!['advert.interval'] = '180';
    radio.settings[barn]!.remove('advert.interval');
    await open(tester);
    await type(tester, '180');
    await tap(tester, key('fleet-bulk-read'));

    // In order by name: Barn, Creek, Ridge Relay.
    expect(
      [
        for (final l in radio.log)
          if (l.startsWith('cmd')) l.substring(4, 6),
      ],
      ['03', '02', '01'],
    );
    expect(radio.passwords[ridge], 'secret');
    expect(radio.passwords[creek], '');
    expect(find.text('What will change'), findsOneWidget);
    expect(inRow(ridge, '120 \u2192 180'), findsOneWidget);
    expect(inRow(creek, 'Already set'), findsOneWidget);
    expect(inRow(barn, 'Could not be read: no answer'), findsOneWidget);
    expect(inRow(barn, 'sent anyway'), findsOneWidget);
    expect(find.text('Send to 2 repeaters'), findsOneWidget);

    await tap(tester, key('fleet-bulk-send'));
    expect(find.text('Send to 2 repeaters'), findsNWidgets(2));
    expect(
      tester.widget<SelectableText>(key('fleet-bulk-command')).data,
      'set advert.interval 180',
    );
    await tap(tester, find.text('Cancel'));
    expect(sets(), isEmpty);

    await tap(tester, key('fleet-bulk-send'));
    await tap(tester, key('fleet-bulk-confirm'));
    expect(sets(), [
      '03 set advert.interval 180',
      '01 set advert.interval 180',
    ]);
    expect(find.text('Results'), findsOneWidget);
    expect(inRow(ridge, 'Changed and checked'), findsOneWidget);
    expect(inRow(ridge, 'It answered: OK'), findsOneWidget);
    expect(inRow(creek, 'Already set'), findsOneWidget);
    expect(inRow(barn, 'Changed and checked'), findsOneWidget);
    expect(key('fleet-bulk-retry'), findsNothing);

    // Undo: only Ridge Relay had an old value read.
    expect(find.textContaining('Undo sends each changed'), findsOneWidget);
    radio.log.clear();
    await tap(tester, key('fleet-bulk-undo'));
    expect(sets(), ['01 set advert.interval 120']);
    expect(inRow(ridge, 'Old value put back'), findsOneWidget);
    expect(key('fleet-bulk-undo'), findsNothing);
    await close(tester);
  });

  testWidgets('changing an input clears the preview', (tester) async {
    await open(tester);
    await type(tester, '180');
    await tap(tester, key('fleet-bulk-read'));
    expect(key('fleet-bulk-send'), findsOneWidget);
    await type(tester, '200');
    expect(key('fleet-bulk-send'), findsNothing);
    expect(key('fleet-bulk-read'), findsOneWidget);

    await tap(tester, key('fleet-bulk-read'));
    expect(key('fleet-bulk-send'), findsOneWidget);
    await choose(tester, FleetSetting.repeat);
    expect(key('fleet-bulk-send'), findsNothing);

    // An on or off setting has a switch, not a text box.
    expect(key('fleet-bulk-value'), findsNothing);
    await tap(tester, find.text('Off'));
    await tap(tester, key('fleet-bulk-read'));
    expect(inRow(ridge, 'on \u2192 off'), findsOneWidget);
    expect(find.text('Send to 3 repeaters'), findsOneWidget);
    await close(tester);
  });

  testWidgets('failures are shown with the reply and can be tried again', (
    tester,
  ) async {
    await open(tester);
    await type(tester, '90');
    await tap(tester, key('fleet-bulk-read'));
    radio.onCommand = (repeater, command) {
      if (!command.startsWith('set')) return FakeFleetRadio.usual;
      if (repeater == ridge) return 'Error: locked';
      if (repeater == creek) return null;
      return 'OK - reboot to apply';
    };
    await tap(tester, key('fleet-bulk-send'));
    await tap(tester, key('fleet-bulk-confirm'));
    expect(
      inRow(ridge, 'Failed: it answered something unexpected'),
      findsOneWidget,
    );
    expect(inRow(ridge, 'It answered: Error: locked'), findsOneWidget);
    expect(inRow(creek, 'Failed: no answer'), findsOneWidget);
    expect(inRow(barn, 'reading it back did not show'), findsOneWidget);
    expect(inRow(barn, 'Restart the repeater'), findsOneWidget);

    // A late answer for Creek still counts.
    radio.lateReplies.add((
      key: creek,
      command: 'set advert.interval 90',
      reply: 'OK',
    ));
    await settle(tester);
    expect(inRow(creek, 'The answer came late.'), findsOneWidget);

    radio.onCommand = null;
    radio.log.clear();
    await tap(tester, key('fleet-bulk-retry'));
    expect(sets(), ['01 set advert.interval 90']);
    expect(inRow(ridge, 'Changed and checked'), findsOneWidget);
    expect(key('fleet-bulk-retry'), findsNothing);
    await close(tester);
  });

  testWidgets('stop works between repeaters, while reading and sending', (
    tester,
  ) async {
    timers.instant = false;
    await open(tester);
    await type(tester, '90');
    await tester.tap(key('fleet-bulk-read'));
    await settle(tester);
    expect(find.text('Asking 2 of 3'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tap(tester, key('fleet-bulk-stop'));
    expect(
      find.textContaining('Stopped before every repeater'),
      findsOneWidget,
    );
    expect(key('fleet-bulk-send'), findsNothing);
    expect(radio.log.where((l) => l.startsWith('cmd')), hasLength(1));

    timers.instant = true;
    await tap(tester, key('fleet-bulk-read'));
    timers.instant = false;
    await tap(tester, key('fleet-bulk-send'));
    await tester.tap(key('fleet-bulk-confirm'));
    await settle(tester);
    expect(find.text('Sending 1 of 3'), findsOneWidget);
    await tap(tester, key('fleet-bulk-stop'));
    expect(sets(), ['03 set advert.interval 90']);
    expect(inRow(barn, 'Changed and checked'), findsOneWidget);
    expect(inRow(creek, '120 \u2192 90'), findsOneWidget);
    await close(tester);
  });

  testWidgets('leaving during a run asks first, and the next run waits', (
    tester,
  ) async {
    await open(tester, home: const FleetScreen());
    await tap(tester, key('fleet-bulk'));
    await type(tester, '90');
    final gate = radio.hold = Completer<void>();
    await tap(tester, key('fleet-bulk-read'));

    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Stop and leave?'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(find.byType(FleetBulkScreen), findsOneWidget);

    await tester.binding.handlePopRoute();
    await settle(tester);
    await tap(tester, key('fleet-bulk-leave'));
    await settle(tester, 12); // until the page has slid away
    expect(find.byType(FleetBulkScreen), findsNothing);

    // The one being asked isn't done: a poll or a new change has to wait.
    await tap(tester, key('fleet-poll-all'));
    expect(find.textContaining('The radio is busy asking'), findsOneWidget);
    expect(radio.log, ['login 03']);
    await tap(tester, key('fleet-bulk'));
    await type(tester, '90');
    expect(find.textContaining('The radio is busy asking'), findsWidgets);
    expect(enabled(tester, 'fleet-bulk-read'), isFalse);

    radio.hold = null;
    gate.complete();
    await settle(tester);
    expect(enabled(tester, 'fleet-bulk-read'), isTrue);
    // Nobody else was asked, and with no run going there is no question.
    expect(radio.log.where((l) => l.startsWith('login')), hasLength(1));
    await tester.binding.handlePopRoute();
    await settle(tester, 20);
    expect(find.byType(FleetBulkScreen), findsNothing);
    await close(tester);
  });

  testWidgets('one that may have changed says so and is in Undo', (
    tester,
  ) async {
    await open(tester);
    await type(tester, '90');
    await tap(tester, key('fleet-bulk-read'));
    radio.onCommand = (repeater, command) =>
        repeater == creek ? null : FakeFleetRadio.usual;
    await tap(tester, key('fleet-bulk-send'));
    await tap(tester, key('fleet-bulk-confirm'));
    expect(inRow(creek, 'It may have changed.'), findsOneWidget);
    expect(key('fleet-bulk-retry'), findsOneWidget);
    radio.onCommand = null;
    radio.log.clear();
    await tap(tester, key('fleet-bulk-undo'));
    expect(sets(), contains('02 set advert.interval 120'));
    await close(tester);
  });

  testWidgets('needs a radio, and is opened from the tune button', (
    tester,
  ) async {
    connected = null;
    await open(tester, home: const FleetScreen());
    await tap(tester, key('fleet-bulk'));
    expect(find.text('Change many repeaters'), findsOneWidget);
    expect(find.text('Connect to the radio first.'), findsOneWidget);
    await type(tester, '90');
    expect(enabled(tester, 'fleet-bulk-read'), isFalse);
    await close(tester);
  });

  testWidgets('waits while the list is being polled', (tester) async {
    timers.instant = false;
    radio.statuses[ridge] = fleetStatusOf();
    await open(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(FleetBulkScreen)),
    );
    final polling = container.read(fleetPollProvider.notifier).pollAll();
    await settle(tester);
    await type(tester, '90');
    expect(find.text('A poll is already running.'), findsOneWidget);
    expect(enabled(tester, 'fleet-bulk-read'), isFalse);
    container.read(fleetPollProvider.notifier).stop();
    await tester.runAsync(() => polling);
    await settle(tester);
    expect(find.text('A poll is already running.'), findsNothing);
    expect(enabled(tester, 'fleet-bulk-read'), isTrue);
    await close(tester);
  });

  testWidgets('fits in German with large text', (tester) async {
    await open(tester, locale: const Locale('de'), textScale: 2);
    expect(find.text('Viele Repeater ändern'), findsOneWidget);
    await type(tester, '90');
    await tap(tester, key('fleet-bulk-read'));
    expect(tester.takeException(), isNull);
    await tap(tester, key('fleet-bulk-send'));
    expect(tester.takeException(), isNull);
    await tap(tester, key('fleet-bulk-confirm'));
    expect(find.text('Ergebnisse'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });
}
