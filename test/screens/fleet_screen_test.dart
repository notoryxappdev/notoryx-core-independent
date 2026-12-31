// The fleet page, adding a repeater, and one repeater's page, against a
// made up mesh.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/fleet.dart';
import 'package:notoryx_core/app/fleet_poll.dart';
import 'package:notoryx_core/app/fleet_radio.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/fleet_cards.dart';
import 'package:notoryx_core/screens/fleet_screen.dart';
import 'package:notoryx_core/screens/history_chart.dart';
import 'package:notoryx_core/screens/tools_screen.dart';

import '../support/fake_fleet_radio.dart';

final _radioKey = 'aa' * 32;

class _Saved extends ConnectionController {
  @override
  RadioConnectionState build() =>
      ViewingSaved(radioKey: _radioKey, radioName: 'Base');
}

Contact _contact(String key, String name, {int lastAdvert = 0}) => Contact(
  radioKey: _radioKey,
  publicKey: key,
  name: name,
  type: NodeType.repeater.value,
  flags: 0,
  outPathLength: 0,
  outPath: Uint8List(0),
  lastAdvert: lastAdvert,
  lastModified: 1,
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final ridge = '01' * 32, creek = '02' * 32, barn = '03' * 32;

  late MeshDatabase db;
  late FleetStore store;
  late FakeFleetRadio radio;
  late MemoryFleetSecrets secrets;
  late FakeTimers timers;
  late DateTime now;
  FakeFleetRadio? connected;
  var contacts = <Contact>[];

  setUp(() {
    now = DateTime(2026, 12, 30, 12);
    radio = FakeFleetRadio();
    connected = radio;
    secrets = MemoryFleetSecrets();
    timers = FakeTimers();
    contacts = [];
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
    Future<void> Function()? before,
    Widget home = const FleetScreen(),
  }) async {
    db = MeshDatabase.inMemory();
    store = FleetStore(MeshStore(db));
    if (before != null) await tester.runAsync(before);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(_Saved.new),
          contactsProvider(_radioKey)
              .overrideWith((ref) => Stream.value(contacts)),
          discoveredProvider(_radioKey)
              .overrideWith((ref) => Stream.value(const <DiscoveredData>[])),
          safetyClockProvider.overrideWithValue(() => now),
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

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await settle(tester, 2);
  }

  Future<void> seed() async {
    for (final (key, name) in [
      (ridge, 'Ridge Relay'),
      (creek, 'Creek'),
      (barn, 'Barn'),
    ]) {
      await store.add(key, name: name);
      radio.known.add(key);
    }
    radio
      ..statuses[ridge] = fleetStatusOf(batteryMv: 4010, upSeconds: 7260)
      ..statuses[creek] = fleetStatusOf(batteryMv: 3400, noiseFloor: -101)
      ..firmware[ridge] = 'v1.18.0'
      ..firmware[creek] = 'v1.17.2'
      ..neighbours[ridge] = 5;
  }

  Finder card(String key) => find.byKey(ValueKey('fleet-$key'));
  Finder inCard(String key, String text) =>
      find.descendant(of: card(key), matching: find.text(text));

  testWidgets('starts empty, and a pasted key adds a repeater', (tester) async {
    connected = null;
    await open(tester);
    expect(find.textContaining('No repeaters yet'), findsOneWidget);
    expect(find.textContaining('Connect a radio'), findsOneWidget);
    expect(find.byKey(const ValueKey('fleet-poll-all')), findsNothing);

    await tap(tester, find.byKey(const ValueKey('fleet-add')));
    expect(find.textContaining('No repeaters to pick from'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('fleet-add-key')),
      'not a key',
    );
    await tap(tester, find.byKey(const ValueKey('fleet-add-save')));
    expect(find.textContaining('That is not a public key'), findsOneWidget);

    final spaced = [
      for (var i = 0; i < 64; i += 8) ridge.substring(i, i + 8).toUpperCase(),
    ].join(' ');
    await tester.enterText(find.byKey(const ValueKey('fleet-add-key')), spaced);
    await tester.enterText(
      find.byKey(const ValueKey('fleet-add-name')),
      'Ridge Relay',
    );
    await tester.enterText(
      find.byKey(const ValueKey('fleet-add-password')),
      'secret',
    );
    await tap(tester, find.byKey(const ValueKey('fleet-add-save')));

    expect(card(ridge), findsOneWidget);
    expect(inCard(ridge, 'Ridge Relay'), findsOneWidget);
    expect(inCard(ridge, 'Not polled yet'), findsOneWidget);
    expect(inCard(ridge, 'Not known yet'), findsNWidgets(6));
    expect(secrets.saved[ridge], 'secret');

    // The same key again is refused with its own message.
    await tap(tester, find.byKey(const ValueKey('fleet-add')));
    await tester.enterText(
      find.byKey(const ValueKey('fleet-add-key')),
      ridge.replaceAllMapped(RegExp('..'), (m) => '${m[0]}:'),
    );
    await tap(tester, find.byKey(const ValueKey('fleet-add-save')));
    expect(find.text('This repeater is already on your list.'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a full list says so', (tester) async {
    await open(
      tester,
      before: () async {
        for (var i = 1; i <= fleetMax; i++) {
          await store.add(i.toRadixString(16).padLeft(2, '0') * 32);
        }
      },
    );
    await tap(tester, find.byKey(const ValueKey('fleet-add')));
    await tester.enterText(
      find.byKey(const ValueKey('fleet-add-key')),
      'ee' * 32,
    );
    await tap(tester, find.byKey(const ValueKey('fleet-add-save')));
    expect(
      find.text('Your list is full. It holds 64 repeaters.'),
      findsOneWidget,
    );
    await close(tester);
  });

  testWidgets('a known repeater can be found by name or key and picked', (
    tester,
  ) async {
    contacts = [
      _contact(ridge, 'Ridge Relay'),
      _contact(creek, 'Creek'),
      _contact(barn, 'Barn'),
      Contact(
        radioKey: _radioKey,
        publicKey: '09' * 32,
        name: 'Sam',
        type: NodeType.chat.value,
        flags: 0,
        outPathLength: 0,
        outPath: Uint8List(0),
        lastAdvert: 0,
        lastModified: 1,
      ),
    ];
    await open(tester, before: () => store.add(barn, name: 'Barn'));
    await tap(tester, find.byKey(const ValueKey('fleet-add')));
    Finder known(String key) => find.byKey(ValueKey('fleet-known-$key'));
    expect(known(ridge), findsOneWidget);
    expect(known(creek), findsOneWidget);
    expect(known(barn), findsNothing, reason: 'already listed');
    expect(find.text('Sam'), findsNothing, reason: 'not a repeater');

    await tester.enterText(
      find.byKey(const ValueKey('fleet-add-search')),
      'ridge',
    );
    await settle(tester, 2);
    expect(known(ridge), findsOneWidget);
    expect(known(creek), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('fleet-add-search')),
      '02:02',
    );
    await settle(tester, 2);
    expect(known(ridge), findsNothing);
    await tap(tester, known(creek));
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('fleet-add-key')))
          .controller!
          .text,
      creek,
    );
    await tap(tester, find.byKey(const ValueKey('fleet-add-save')));
    await scrollTo(tester, card(creek));
    expect(inCard(creek, 'Creek'), findsOneWidget);
    expect(secrets.saved, isEmpty);
    await close(tester);
  });

  testWidgets('poll all asks each in turn and the cards show the answers', (
    tester,
  ) async {
    await open(tester, before: seed);
    await tap(tester, find.byKey(const ValueKey('fleet-poll-all')));
    // Polls go in the order added: Ridge Relay is done, Creek is next.
    expect(find.text('Asking 2 of 3'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(timers.asked, [const Duration(seconds: 20)]);
    timers.fire();
    await settle(tester);
    expect(find.text('Asking 3 of 3'), findsOneWidget);
    timers.fire();
    await settle(tester);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byKey(const ValueKey('fleet-poll-all')), findsOneWidget);

    // Sorted by status: trouble first.
    await scrollTo(tester, card(barn));
    expect(inCard(barn, 'Quiet'), findsOneWidget);
    expect(inCard(barn, 'Last poll failed: no answer.'), findsOneWidget);
    await scrollTo(tester, card(creek));
    expect(inCard(creek, 'Low battery'), findsOneWidget);
    expect(inCard(creek, '3.40 V'), findsOneWidget);
    expect(inCard(creek, '-101 dBm'), findsOneWidget);
    expect(inCard(creek, 'v1.17.2'), findsOneWidget);
    await scrollTo(tester, card(ridge));
    expect(inCard(ridge, 'Healthy'), findsOneWidget);
    expect(inCard(ridge, '4.01 V'), findsOneWidget);
    expect(inCard(ridge, '-112 dBm'), findsOneWidget);
    expect(inCard(ridge, 'SNR 8.5 dB'), findsOneWidget);
    expect(inCard(ridge, '2 h 1 min'), findsOneWidget);
    expect(inCard(ridge, 'v1.18.0'), findsOneWidget);
    expect(inCard(ridge, '5'), findsOneWidget);
    expect(inCard(ridge, 'just now'), findsOneWidget);
    expect(
      find.descendant(
        of: card(ridge),
        matching: find.byIcon(Icons.check_circle_outline),
      ),
      findsOneWidget,
    );
    await close(tester);
  });

  testWidgets('stop ends the run after the one being asked', (tester) async {
    await open(tester, before: seed);
    await tap(tester, find.byKey(const ValueKey('fleet-poll-all')));
    expect(timers.waiting, hasLength(1));
    await tap(tester, find.byKey(const ValueKey('fleet-stop')));
    expect(timers.waiting, isEmpty);
    expect(find.byKey(const ValueKey('fleet-poll-all')), findsOneWidget);
    expect(radio.log.where((l) => l.startsWith('status')), ['status 01']);
    await close(tester);
  });

  testWidgets('sorts by name, battery or last heard and filters by status', (
    tester,
  ) async {
    contacts = [
      _contact(
        barn,
        'Barn',
        lastAdvert:
            DateTime(2026, 12, 30, 11, 55).millisecondsSinceEpoch ~/ 1000,
      ),
    ];
    await open(
      tester,
      before: () async {
        await seed();
        final poller = FleetPoller(
          radio: radio,
          store: store,
          secrets: secrets,
          clock: () => now.subtract(const Duration(minutes: 30)),
        );
        for (final r in await store.load()) {
          await poller.poll(r, fleetSize: 3);
        }
      },
    );
    List<String> order() {
      final tops = {
        for (final key in [ridge, creek, barn])
          if (card(key).evaluate().isNotEmpty)
            key: tester.getTopLeft(card(key)).dy,
      };
      final keys = tops.keys.toList()
        ..sort((a, b) => tops[a]!.compareTo(tops[b]!));
      return [for (final k in keys) k.substring(0, 2)];
    }

    Future<void> sortBy(String label) async {
      await tap(tester, find.byKey(const ValueKey('fleet-sort')));
      await tap(tester, find.text(label).last);
    }

    // Tall, so every card is built at once.
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await settle(tester, 2);

    expect(order(), ['03', '02', '01'], reason: 'quiet, low, healthy');
    await sortBy('Name');
    expect(order(), ['03', '02', '01'], reason: 'Barn, Creek, Ridge Relay');
    await sortBy('Battery');
    expect(order(), ['02', '01', '03']);
    await sortBy('Last heard');
    // Barn never answered a poll, but its advert was heard 5 minutes ago.
    expect(order(), ['03', '02', '01']);
    expect(inCard(barn, '5 min ago'), findsOneWidget);

    await tap(tester, find.byKey(const ValueKey('fleet-filter-lowBattery')));
    expect(order(), ['02']);
    await tap(tester, find.byKey(const ValueKey('fleet-filter-notPolled')));
    expect(order(), isEmpty);
    expect(find.text('No repeater has this status.'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('fleet-filter-all')));
    expect(order(), hasLength(3));
    await close(tester);
  });

  testWidgets('the schedule is off at first and keeps the choice', (
    tester,
  ) async {
    await open(tester, before: seed);
    expect(find.text('Off'), findsOneWidget);
    expect(find.textContaining('uses airtime'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('fleet-schedule')));
    await tap(tester, find.text('Every 6 h').last);
    expect(find.text('Every 6 h'), findsOneWidget);
    expect(
      await tester.runAsync(() => MeshStore(db).setting('fleet_v1:every')),
      '6',
    );
    await close(tester);
  });

  testWidgets(
    'a repeater\u2019s page: key, poll now, password, charts, remove',
    (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await open(
        tester,
        before: () async {
          await seed();
          for (final (days, mv) in [(40, 3900), (5, 3950), (0, 4000)]) {
            await store.addPoint(ridge, (
              at: now.subtract(Duration(days: days, hours: 1)),
              batteryMv: mv,
              noiseFloor: -110 - days,
            ), fleetSize: 3);
          }
        },
      );
      // Tall, so the whole page is built at once.
      tester.view.physicalSize = const Size(800, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await settle(tester, 2);
      await tap(tester, card(ridge));
      expect(find.text(ridge.toUpperCase()), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('fleet-copy-key')));
      expect(copied, ridge);
      expect(find.text('Key copied'), findsOneWidget);

      // Poll now asks only this one.
      await tap(tester, find.byKey(const ValueKey('fleet-poll-now')));
      expect(radio.log.where((l) => l.startsWith('status')), ['status 01']);
      expect(find.text('4.01 V'), findsWidgets);
      expect(find.text('Healthy'), findsOneWidget);

      // Password.
      expect(find.textContaining('No password saved'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('fleet-password')),
        'secret',
      );
      await tap(tester, find.byKey(const ValueKey('fleet-password-save')));
      expect(secrets.saved[ridge], 'secret');
      expect(find.text('A password is saved.'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('fleet-password-clear')));
      expect(secrets.saved, isEmpty);
      expect(find.textContaining('No password saved'), findsOneWidget);
      secrets.saved[ridge] = 'kept';

      // Charts: 7 days at first, with the low battery line.
      HistoryChartCard chart(String name) =>
          tester.widget(find.byKey(ValueKey('fleet-chart-$name')));
      expect(chart('battery').points, hasLength(3));
      expect(chart('battery').reference, 3.6);
      expect(find.textContaining('The line marks 3.6 V'), findsOneWidget);
      expect(chart('noise').points, hasLength(3));
      await tap(tester, find.byKey(const ValueKey('fleet-days-90')));
      expect(chart('battery').points, hasLength(4));
      await tap(tester, find.byKey(const ValueKey('fleet-days-1')));
      expect(chart('battery').points, hasLength(2));
      for (final label in ['1 day', '7 days', '30 days', '90 days']) {
        expect(find.text(label), findsOneWidget);
      }

      // Remove asks first, then deletes the history and the password.
      await tap(tester, find.byKey(const ValueKey('fleet-remove')));
      expect(find.text('Remove Ridge Relay?'), findsOneWidget);
      await tap(tester, find.text('Cancel'));
      expect((await tester.runAsync(store.load))!, hasLength(3));
      await tap(tester, find.byKey(const ValueKey('fleet-remove')));
      await tap(tester, find.byKey(const ValueKey('fleet-remove-confirm')));
      expect(card(ridge), findsNothing);
      expect(card(creek), findsOneWidget);
      expect((await tester.runAsync(store.load))!, hasLength(2));
      expect((await tester.runAsync(() => store.history(ridge)))!, isEmpty);
      expect(secrets.saved, isEmpty);
      await close(tester);
    },
  );

  testWidgets('a phone that can\u2019t keep the password says so', (
    tester,
  ) async {
    secrets.works = false;
    await open(tester);
    await tap(tester, find.byKey(const ValueKey('fleet-add')));
    await tester.enterText(find.byKey(const ValueKey('fleet-add-key')), ridge);
    await tester.enterText(
      find.byKey(const ValueKey('fleet-add-password')),
      'secret',
    );
    await tap(tester, find.byKey(const ValueKey('fleet-add-save')));
    expect(card(ridge), findsOneWidget);
    expect(find.textContaining('could not keep the password'), findsOneWidget);
    await close(tester);
  });

  testWidgets('fits in German with large text', (tester) async {
    await open(
      tester,
      locale: const Locale('de'),
      textScale: 2,
      before: () async {
        await seed();
        final poller = FleetPoller(
          radio: radio,
          store: store,
          secrets: secrets,
          clock: () => now,
        );
        for (final r in await store.load()) {
          await poller.poll(r, fleetSize: 3);
        }
      },
    );
    expect(find.text('Meine Repeater'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await scrollTo(tester, card(creek));
    expect(inCard(creek, 'Akku schwach'), findsOneWidget);
    await tap(tester, card(creek));
    expect(tester.takeException(), isNull);
    await scrollTo(tester, find.byKey(const ValueKey('fleet-remove')));
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('status words and icons differ for every status', (tester) async {
    late AppLocalizations l10n;
    await open(
      tester,
      home: Builder(
        builder: (context) {
          l10n = context.l10n;
          return const SizedBox();
        },
      ),
    );
    final looks = [
      for (final s in FleetStatus.values) fleetStatusLook(s, l10n),
    ];
    expect({
      for (final l in looks) l.icon,
    }, hasLength(FleetStatus.values.length));
    expect({
      for (final l in looks) l.label,
    }, hasLength(FleetStatus.values.length));
    expect(fleetDuration(59), '59 s');
    expect(fleetDuration(3 * 86400 + 4 * 3600), '3 d 4 h');
    await close(tester);
  });

  test('the tool is listed with the network tools, marked advanced', () {
    final tool = allTools.firstWhere((t) => t.id == 'fleet');
    expect(tool.section, ToolSection.network);
    expect(tool.needsRadio, isFalse);
    final en = lookupAppLocalizations(const Locale('en'));
    expect(tool.title(en), 'My repeaters');
    expect(tool.subtitle!(en), startsWith('Advanced.'));
  });
}
