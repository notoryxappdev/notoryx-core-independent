import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/check_in_alarm.dart';
import 'package:notoryx_core/app/keep_alive.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/offline_map_check.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/trip.dart';
import 'package:notoryx_core/app/trip_ruok.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/trip_hub_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_notifier.dart';
import '../support/radio_frames.dart';

/// The scripted radio's one contact.
final alice = '01' * 32;

class _NoAlarm implements CheckInAlarm {
  @override
  Future<void> cancel() async {}

  @override
  Future<void> schedule({
    required DateTime at,
    required String title,
    required String body,
    required ChatLink chat,
    String? radioKey,
  }) async {}

  @override
  Future<bool> waiting() async => true;
}

void main() {
  late FakeNotifier notifier;
  late List<(String, Uint8List)> saved;
  var ahead = Duration.zero;
  var stamp = 1700000100;

  Future<ConnectedApp> open(
    WidgetTester tester, {
    bool withAlice = true,
    bool hasPosition = true,
    Future<bool> Function()? positionCheck,
    Future<LatLng?> Function()? position,
    bool? offlineMap = true,
    bool limited = false,
  }) async {
    notifier = FakeNotifier();
    saved = [];
    ahead = Duration.zero;
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const TripHubScreen(),
      clock: () => DateTime.now().add(ahead),
      before: (app) async {
        if (withAlice) {
          await app.store.saveSetting(tripContactsSetting, jsonEncode([alice]));
        }
      },
      overrides: [
        messageNotifierProvider.overrideWithValue(notifier),
        checkInAlarmProvider.overrideWithValue(_NoAlarm()),
        notificationsAllowedProvider.overrideWith((ref) async => true),
        tripHasPositionProvider.overrideWithValue(
          positionCheck ?? () async => hasPosition,
        ),
        tripPositionProvider.overrideWithValue(
          position ?? () async => const LatLng(46.5, -121.25),
        ),
        phonePositionProvider.overrideWithValue(
          () async => const LatLng(46.5, -121.25),
        ),
        offlineMapProvider.overrideWithValue((_) async => offlineMap),
        batteryRestrictedProvider.overrideWith((ref) async => limited),
        tripFileSaverProvider.overrideWithValue((name, bytes) async {
          saved.add((name, bytes));
          return true;
        }),
      ],
    );
    // What the app itself keeps running.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TripHubScreen)),
    );
    container.listen(tripRunnersProvider, (_, _) {});
    await app.settle(2);
    return app;
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(
        tester.element(find.byType(TripHubScreen, skipOffstage: false)),
      );

  /// A direct message from Alice arrives.
  Future<void> hear(ConnectedApp app, String text) async {
    app.radio.queue.add([
      ResponseCode.contactMessageV3,
      0,
      0,
      0,
      ...List.filled(6, 1),
      0,
      0,
      ...u32(stamp++),
      ...utf8.encode(text),
    ]);
    app.radio.link.emit([PushCode.messagesWaiting]);
    await app.settle();
  }

  /// Does something that reads and writes several times, the way the app
  /// does it: started here, with the database given time in between.
  Future<void> go(ConnectedApp app, Future<void> Function() work) async {
    var done = false;
    unawaited(work().whenComplete(() => done = true));
    for (var i = 0; i < 12 && !done; i++) {
      await app.settle(2);
    }
    expect(done, isTrue);
    await app.settle(2);
  }

  Future<TripPlan> plan(ConnectedApp app) => app.run(
    () async =>
        TripPlan.decode(await app.store.setting('trip_plan:${app.radioKey}')),
  );

  Future<List<TripLogEntry>> log(ConnectedApp app) => app.run(
    () async =>
        decodeTripLog(await app.store.setting('trip_log:${app.radioKey}')),
  );

  testWidgets('says when there is no offline map or the app may be stopped', (
    tester,
  ) async {
    final app = await open(tester, offlineMap: false, limited: true);
    await app.tap(find.byKey(const ValueKey('trip-start')));
    expect(find.text('No offline map for this place'), findsOneWidget);
    expect(find.text('The phone may stop this app'), findsOneWidget);
    await app.close();
  });

  testWidgets('a map that can’t be checked is no warning', (tester) async {
    final app = await open(tester, offlineMap: null);
    await app.tap(find.byKey(const ValueKey('trip-start')));
    expect(find.text('No known path'), findsOneWidget);
    expect(find.text('No offline map for this place'), findsNothing);
    expect(find.text('The phone may stop this app'), findsNothing);
    await app.close();
  });

  testWidgets('with nobody on the trip it cannot start', (tester) async {
    final app = await open(tester, withAlice: false);
    expect(find.text('My trip'), findsOneWidget);
    expect(find.text('Not started'), findsOneWidget);
    expect(find.text('Add a trip contact in the plan first.'), findsOneWidget);
    final start = tester.widget<FilledButton>(
      find.byKey(const ValueKey('trip-start')),
    );
    expect(start.onPressed, isNull);
    expect(find.textContaining('Nobody is on this trip yet'), findsOneWidget);

    await app.tap(find.text('Ready'));
    expect(find.text('Nobody to reach'), findsOneWidget);
    expect(
      find.text('The trip can’t start until the first point is put right.'),
      findsOneWidget,
    );
    await app.close();
  });

  testWidgets('start lists the warnings, review opens the checks', (
    tester,
  ) async {
    final app = await open(tester, hasPosition: false);
    await app.tap(find.byKey(const ValueKey('trip-start')));
    expect(find.text('Before you go'), findsOneWidget);
    // The scripted radio has no route to Alice yet.
    expect(find.text('No known path'), findsOneWidget);
    expect(find.textContaining('no route to Alice'), findsOneWidget);
    expect(find.text('No position'), findsOneWidget);

    await app.tap(find.text('Review'));
    await app.settle();
    expect(find.text('Before you go'), findsNothing);
    expect(
      find.text('You can start, but look at these first.'),
      findsOneWidget,
    );
    expect(find.text('No known path'), findsOneWidget);
    expect((await plan(app)).started, isFalse);

    await app.tap(find.text('Refresh'));
    expect(find.text('No position'), findsOneWidget);
    await app.close();
  });

  testWidgets('start anyway, then end: stored, logged, timer follows', (
    tester,
  ) async {
    final app = await open(tester);
    await go(
      app,
      () =>
          containerOf(tester)
              .read(tripControllerProvider(app.radioKey))
              .setEvery(const Duration(hours: 1)),
    );
    await app.tap(find.byKey(const ValueKey('trip-start')));
    await app.tap(find.text('Start anyway'));
    expect(find.textContaining('Started '), findsOneWidget);
    expect(find.textContaining('Next check-in due'), findsOneWidget);
    expect((await plan(app)).started, isTrue);
    expect(containerOf(tester).read(safetyProvider).value!.timerOn, isTrue);

    await app.tap(find.text('Log'));
    await app.settle();
    expect(find.text('Trip started'), findsWidgets);

    await app.tap(find.text('Trip').last);
    await app.settle();
    await app.tap(find.byKey(const ValueKey('trip-end')));
    expect(find.text('Not started'), findsOneWidget);
    expect((await plan(app)).started, isFalse);
    expect(containerOf(tester).read(safetyProvider).value!.timerOn, isFalse);
    expect(
      [for (final e in await log(app)) e.kind],
      [TripLogKind.ended, TripLogKind.started],
    );
    await app.close();
  });

  testWidgets('a trip started before is shown as going on', (tester) async {
    final app = await open(tester);
    await app.run(
      () => app.store.saveSetting(
        'trip_plan:${app.radioKey}',
        TripPlan(
          name: 'North ridge',
          startedAt: DateTime.now().subtract(const Duration(hours: 1)),
        ).encode(),
      ),
    );
    expect(find.text('North ridge'), findsOneWidget);
    expect(find.textContaining('Started '), findsOneWidget);
    expect(find.text('No check-in timer'), findsOneWidget);
    expect(find.byKey(const ValueKey('trip-end')), findsOneWidget);
    await app.close();
  });

  testWidgets('the plan keeps the name, the roster and the interval', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.text('Trip plan'));
    await app.settle();
    await tester.enterText(
      find.byKey(const ValueKey('trip-name')),
      'North ridge',
    );
    await app.settle();
    expect((await plan(app)).name, 'North ridge');
    expect(find.text('Alice'), findsOneWidget);

    await app.tap(find.text('Off'));
    await app.tap(find.text('2 hours').last);
    expect((await plan(app)).every, const Duration(hours: 2));
    // Planning doesn't start the timer.
    expect(containerOf(tester).read(safetyProvider).value!.timerOn, isFalse);

    await app.tap(find.byTooltip('Remove'));
    expect(
      containerOf(tester).read(safetyProvider).value!.tripContacts,
      isEmpty,
    );
    await app.tap(find.byKey(const ValueKey('trip-add-contact')));
    await app.tap(find.text('Alice'));
    expect(containerOf(tester).read(safetyProvider).value!.tripContacts, [
      alice,
    ]);
    await app.close();
  });

  testWidgets('the roster shows when someone was heard and what they said', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.text('Not heard yet'), findsOneWidget);
    await hear(app, 'At the hut');
    expect(find.text('Last heard just now'), findsOneWidget);
    expect(find.text('Last message: At the hut'), findsOneWidget);
    expect(find.text('Overdue'), findsNothing);

    // Four hours on with a two hour limit, Alice is overdue.
    await go(
      app,
      () =>
          containerOf(tester)
              .read(safetyProvider.notifier)
              .setQuietLimit(const Duration(hours: 2)),
    );
    ahead = const Duration(hours: 4);
    containerOf(tester).invalidate(tripNowProvider);
    await app.settle();
    expect(find.text('Overdue'), findsOneWidget);
    expect(find.text('Last heard 240 min ago'), findsOneWidget);
    expect(find.text('Quiet: Alice'), findsOneWidget);
    await app.close();
  });

  testWidgets('the log: notes, dead zones, filter, search, export, delete', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.text('Log'));
    await app.settle();
    expect(find.textContaining('Nothing in the log yet'), findsOneWidget);

    await app.tap(find.byKey(const ValueKey('trip-add-note')));
    await tester.enterText(
      find.byKey(const ValueKey('trip-note-text')),
      'Water at the spring',
    );
    await app.settle(2);
    await app.tap(find.text('Save'));
    expect(find.text('Water at the spring'), findsOneWidget);

    await app.tap(find.byKey(const ValueKey('trip-add-note')));
    await tester.enterText(
      find.byKey(const ValueKey('trip-note-text')),
      'Gully',
    );
    await app.tap(find.byKey(const ValueKey('trip-note-dead-zone')));
    await app.tap(find.text('Save'));
    expect(find.text('Gully'), findsOneWidget);
    expect(find.text('46.50000, -121.25000'), findsOneWidget);
    // The map can read it.
    final zones = containerOf(tester).read(tripDeadZonesProvider);
    expect(zones.single.text, 'Gully');
    expect(zones.single.position, const LatLng(46.5, -121.25));

    await tester.dragUntilVisible(
      find.byKey(const ValueKey('trip-filter-deadZone')),
      find.byKey(const ValueKey('trip-filter-all')),
      const Offset(-150, 0),
    );
    await tester.pump();
    await app.tap(find.byKey(const ValueKey('trip-filter-deadZone')));
    expect(find.text('Water at the spring'), findsNothing);
    expect(find.text('Gully'), findsOneWidget);
    await tester.dragUntilVisible(
      find.byKey(const ValueKey('trip-filter-all')),
      find.byKey(const ValueKey('trip-filter-deadZone')),
      const Offset(150, 0),
    );
    await tester.pump();
    await app.tap(find.byKey(const ValueKey('trip-filter-all')));
    await tester.enterText(find.byType(TextField), 'spring');
    await app.settle(2);
    expect(find.text('Gully'), findsNothing);
    expect(find.text('Water at the spring'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'zzz');
    await app.settle(2);
    expect(find.text('Nothing matches'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');
    await app.settle(2);

    await app.tap(find.byKey(const ValueKey('trip-export')));
    expect(
      find.textContaining('positions and your trip contacts’'),
      findsOneWidget,
    );
    await app.tap(find.text('Export').last);
    expect(saved.single.$1, 'trip-log.json');
    final file = jsonDecode(utf8.decode(saved.single.$2)) as Map;
    expect(file['schema'], 1);
    expect((file['entries'] as List).length, 2);
    expect(((file['plan'] as Map)['roster'] as List).single, {
      'publicKey': alice,
      'name': 'Alice',
    });

    await app.tap(find.byKey(const ValueKey('trip-delete-log')));
    expect(find.text('Delete the trip log?'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect((await log(app)).length, 2);
    await app.tap(find.byKey(const ValueKey('trip-delete-log')));
    await app.tap(find.text('Delete'));
    expect(await log(app), isEmpty);
    expect(find.textContaining('Nothing in the log yet'), findsOneWidget);
    await app.close();
  });

  testWidgets('while a trip runs the log fills by itself', (tester) async {
    final app = await open(tester);
    final container = containerOf(tester);
    final trip = container.read(tripControllerProvider(app.radioKey));
    // Before the trip nothing is written down.
    await hear(app, 'Too early');
    expect(await log(app), isEmpty);

    await go(app, trip.start);
    await hear(app, 'At the hut');
    await go(app, () => container.read(safetyProvider.notifier).checkIn());
    await go(
      app,
      () => container
          .read(safetyProvider.notifier)
          .startTimer(const Duration(hours: 1)),
    );
    await go(app, () => container.read(safetyProvider.notifier).sendMissed());
    await app.setConnected(false);
    await app.setConnected(true);

    final lines = (await log(app)).reversed.toList();
    expect(
      [for (final e in lines) e.kind],
      [
        TripLogKind.started,
        TripLogKind.received,
        TripLogKind.sent,
        TripLogKind.missed,
        TripLogKind.radioOff,
        TripLogKind.radioOn,
      ],
    );
    expect(lines[1].who, 'Alice');
    expect(lines[1].text, 'At the hut');
    expect(lines[2].text, startsWith("Check-in: I'm OK."));
    await app.close();
  });

  testWidgets('Are you OK: asks everyone and counts the answers', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.text('Are you OK?'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('ruok-ask')));
    expect(app.radio.sentTexts, contains('Are you OK? Reply OK or HELP.'));
    expect(find.text('Waiting 1'), findsOneWidget);
    expect(find.text('OK 0'), findsOneWidget);
    expect(find.text('Needs help 0'), findsOneWidget);
    expect(find.text('No answer 0'), findsOneWidget);

    await hear(app, 'OK, at the hut');
    expect(find.text('OK 1'), findsOneWidget);
    expect(find.text('Waiting 0'), findsOneWidget);
    expect(find.text('OK · OK, at the hut'), findsOneWidget);
    expect(notifier.shown, isEmpty);
    // Everyone answered: nobody left to ask again.
    expect(find.byKey(const ValueKey('ruok-again')), findsNothing);

    // A new round takes the place of the old one.
    await app.tap(find.byKey(const ValueKey('ruok-ask')));
    expect(find.text('Waiting 1'), findsOneWidget);
    expect(find.text('OK 0'), findsOneWidget);
    await hear(app, 'HELP twisted ankle');
    expect(find.text('Needs help 1'), findsOneWidget);
    final told = notifier.shown.single;
    expect(told.title, 'Alice needs help');
    expect(told.body, contains('HELP twisted ankle'));
    expect(told.kind, AlertKind.safety);
    expect(told.chat.thread, 'd:$alice');
    await app.close();
  });

  testWidgets('no answer after 15 minutes, ask again, and a late reply', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.byKey(const ValueKey('ruok-ask')));
    final asked = app.radio.sentTexts.length;
    ahead = const Duration(minutes: 16);
    containerOf(tester).invalidate(tripNowProvider);
    await app.settle();
    expect(find.text('No answer 1'), findsOneWidget);
    expect(find.text('Waiting 0'), findsOneWidget);

    await app.tap(find.byKey(const ValueKey('ruok-again')));
    expect(app.radio.sentTexts.length, asked + 1);
    expect(app.radio.sentTexts.last, 'Are you OK? Reply OK or HELP.');
    expect(find.text('Waiting 1'), findsOneWidget);

    // The tally is stored, so it is there after a restart.
    final stored = await app.run(
      () => app.store.setting('trip_ruok:${app.radioKey}'),
    );
    expect(RuokRound.decode(stored)!.people.single.key, alice);

    await app.tap(find.text('Clear'));
    expect(find.text('Waiting 1'), findsNothing);
    await app.close();
  });

  testWidgets('a note is kept when the page is left while it is located', (
    tester,
  ) async {
    final found = Completer<LatLng?>();
    final app = await open(tester, position: () => found.future);
    await app.tap(find.text('Log'));
    await app.settle();
    await app.tap(find.byKey(const ValueKey('trip-add-note')));
    await tester.enterText(
      find.byKey(const ValueKey('trip-note-text')),
      'Bridge is out',
    );
    await app.tap(find.byKey(const ValueKey('trip-note-position')));
    await app.tap(find.text('Save'));
    // Still looking for the position: the person goes to another tab, which
    // takes the log page away.
    await app.tap(find.text('Trip').last);
    await app.settle();
    expect(find.byKey(const ValueKey('trip-add-note')), findsNothing);
    found.complete(const LatLng(46.5, -121.25));
    await app.settle();
    final note = (await log(app)).single;
    expect(note.kind, TripLogKind.note);
    expect(note.text, 'Bridge is out');
    expect(note.position, const LatLng(46.5, -121.25));
    await app.close();
  });

  testWidgets('leaving the page during the checks starts nothing', (
    tester,
  ) async {
    final checked = Completer<bool>();
    final app = await open(tester, positionCheck: () => checked.future);
    await app.tap(find.byKey(const ValueKey('trip-start')));
    // The checks are still running: the person goes to the log.
    await app.tap(find.text('Log'));
    await app.settle();
    expect(find.byKey(const ValueKey('trip-start')), findsNothing);
    checked.complete(true);
    await app.settle();
    expect(tester.takeException(), isNull);
    expect((await plan(app)).started, isFalse);
    await app.close();
  });

  testWidgets('the round is kept before the question goes out', (tester) async {
    final app = await open(tester);
    // What is stored at the moment the radio is handed the question.
    Future<String?>? stored;
    final answer = app.radio.link.onSend!;
    app.radio.link.onSend = (frame) {
      if (frame[0] == CommandCode.sendTextMessage) {
        stored = app.store.setting('trip_ruok:${app.radioKey}');
      }
      return answer(frame);
    };
    await app.tap(find.byKey(const ValueKey('ruok-ask')));
    final round = RuokRound.decode(await app.run(() => stored!))!;
    expect(round.people.single.key, alice);
    expect(round.people.single.sent, isTrue);
    await app.close();
  });

  testWidgets('a question the radio refuses is marked as not sent', (
    tester,
  ) async {
    final app = await open(tester);
    app.radio.refuseText = true;
    await app.tap(find.byKey(const ValueKey('ruok-ask')));
    expect(find.text('Not sent 1'), findsOneWidget);
    expect(find.text('Waiting 0'), findsOneWidget);
    // Asking again is refused too: they stay where they were.
    await app.tap(find.byKey(const ValueKey('ruok-again')));
    expect(find.text('Not sent 1'), findsOneWidget);
    await app.close();
  });

  testWidgets('ask again leaves out someone taken off the trip', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.byKey(const ValueKey('ruok-ask')));
    final asked = app.radio.sentTexts.length;
    ahead = const Duration(minutes: 16);
    containerOf(tester).invalidate(tripNowProvider);
    await app.settle();
    expect(find.byKey(const ValueKey('ruok-again')), findsOneWidget);

    await go(
      app,
      () =>
          containerOf(tester)
              .read(safetyProvider.notifier)
              .removeTripContact(alice),
    );
    // Nobody left to ask again, so the button goes.
    expect(find.byKey(const ValueKey('ruok-again')), findsNothing);
    // And asked for anyway, nothing goes out and they leave the tally.
    late int count;
    await go(app, () async {
      count = await containerOf(tester)
          .read(ruokControllerProvider(app.radioKey))
          .askAgain();
    });
    expect(count, 0);
    expect(app.radio.sentTexts.length, asked);
    final stored = await app.run(
      () => app.store.setting('trip_ruok:${app.radioKey}'),
    );
    expect(RuokRound.decode(stored)!.people, isEmpty);
    await app.close();
  });

  testWidgets('a call for help after another answer raises the alert once', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.byKey(const ValueKey('ruok-ask')));
    await hear(app, '@[Test radio] OK');
    expect(find.text('OK 1'), findsOneWidget);
    expect(notifier.shown, isEmpty);
    await hear(app, 'HELP broken leg');
    expect(find.text('Needs help 1'), findsOneWidget);
    expect(find.text('OK 0'), findsOneWidget);
    expect(notifier.shown.single.title, 'Alice needs help');
    await hear(app, 'help please');
    await hear(app, 'OK now');
    expect(find.text('Needs help 1'), findsOneWidget);
    expect(notifier.shown.length, 1);
    await app.close();
  });

  testWidgets('with the radio away nothing can be asked or started', (
    tester,
  ) async {
    final app = await open(tester);
    await app.setConnected(false);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('trip-start')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('ruok-ask')))
          .onPressed,
      isNull,
    );
    expect(find.text('Connect a radio to use this'), findsWidgets);
    await app.tap(find.text('Ready'));
    await app.settle();
    expect(find.text('Radio not connected'), findsOneWidget);
    await app.close();
  });
}
