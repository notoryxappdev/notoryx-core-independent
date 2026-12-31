import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/live_sensor.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/telemetry_live.dart';
import 'package:notoryx_core/screens/telemetry_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_notifier.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

void main() {
  final sensor = PublicKey(List.filled(32, 0x51));
  const tag = 0x01020304;

  /// What the sensor answers to a telemetry request: battery, temperature
  /// and humidity on sensor 2, pressure on sensor 3, light on sensor 4.
  const telemetry = [
    1, 116, 0x01, 0x86, // 3.90 V
    2, 103, 0x00, 0xD7, // 21.5 °C
    2, 104, 90, // 45 %
    3, 115, 0x27, 0x74, // 1010.0 hPa
    4, 101, 0x01, 0x2C, // 300 lx
  ];

  // The tester of the test that is running, for the helpers below.
  late WidgetTester current;

  Future<ConnectedApp> open(
    WidgetTester tester, {
    NodeType type = NodeType.sensor,
    bool isSelf = false,
    void Function(ScriptedRadio radio)? prepare,
    Future<void> Function(ConnectedApp app)? before,
    FakeNotifier? notifier,
    Duration second = const Duration(milliseconds: 1),
    Duration? noticeBefore,
  }) => ConnectedApp.open(
    current = tester,
    home: (_) => TelemetryScreen(
      nodeKey: sensor.hex,
      name: 'Creek Sensor',
      type: type,
      isSelf: isSelf,
    ),
    prepare: (radio) {
      radio.contacts.add(
        contactFrame(
          'Creek Sensor',
          keyByte: 0x51,
          type: type,
          lastModified: 11,
        ),
      );
      radio.nodeTelemetry[0x51] = telemetry;
      prepare?.call(radio);
    },
    before: before,
    overrides: [
      autoRefreshSecondProvider.overrideWithValue(second),
      liveTagProvider.overrideWithValue(() => tag),
      if (notifier != null) messageNotifierProvider.overrideWithValue(notifier),
      if (noticeBefore != null)
        liveNoticeBeforeProvider.overrideWithValue(noticeBefore),
    ],
  );

  Finder tick(int channel, String kind) =>
      find.byKey(Key('live-tick-$channel-$kind'));

  /// The requests of [type] the app sent to the sensor, without the key.
  List<List<int>> sent(ConnectedApp app, int type) => [
    for (final frame in app.radio.requests)
      if (frame[33] == type) frame.sublist(33),
  ];

  group('auto refresh', () {
    testWidgets('starts at every 20 s, 10 times', (tester) async {
      final app = await open(tester);
      expect(find.text('Every 20 s'), findsOneWidget);
      expect(find.text('Requests: 10'), findsOneWidget);
      await app.close();
    });

    testWidgets('asks the chosen number of times, then says so', (
      tester,
    ) async {
      final app = await open(
        tester,
        before: (app) => saveAutoRefresh(app.store, app.radioKey, sensor.hex, (
          seconds: 10,
          times: 3,
        )),
      );
      expect(find.text('Every 10 s'), findsOneWidget);
      expect(find.text('Requests: 3'), findsOneWidget);
      await app.scrollTo(find.byKey(const Key('auto-refresh-start')));
      await app.tap(find.byKey(const Key('auto-refresh-start')));
      await app.settle(12);
      expect(app.radio.telemetryRequests, hasLength(3));
      expect(find.text('Done. Requests sent: 3'), findsOneWidget);
      expect(find.byKey(const Key('auto-refresh-start')), findsOneWidget);
      await app.close();
    });

    testWidgets('waits between requests, shows a counter, and can be stopped', (
      tester,
    ) async {
      final app = await open(
        tester,
        second: const Duration(seconds: 1),
        before: (app) => saveAutoRefresh(app.store, app.radioKey, sensor.hex, (
          seconds: 10,
          times: 4,
        )),
      );
      await app.scrollTo(find.byKey(const Key('auto-refresh-start')));
      await app.tap(find.byKey(const Key('auto-refresh-start')));
      expect(app.radio.telemetryRequests, hasLength(1));
      expect(find.text('Request 1 of 4'), findsOneWidget);
      // Ten seconds later the next one goes out.
      await tester.pump(const Duration(seconds: 10));
      await app.settle();
      expect(app.radio.telemetryRequests, hasLength(2));
      expect(find.text('Request 2 of 4'), findsOneWidget);

      await app.tap(find.byKey(const Key('auto-refresh-stop')));
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(app.radio.telemetryRequests, hasLength(2));
      expect(find.byKey(const Key('auto-refresh-start')), findsOneWidget);
      await app.close();
    });

    testWidgets('goes on while the page is scrolled down', (tester) async {
      final app = await open(tester, second: const Duration(seconds: 1));
      await app.scrollTo(find.byKey(const Key('auto-refresh-start')));
      await app.tap(find.byKey(const Key('auto-refresh-start')));
      expect(app.radio.telemetryRequests, hasLength(1));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -20000));
      await app.settle();
      expect(find.byType(AutoRefreshCard), findsNothing, reason: 'off screen');
      await tester.pump(const Duration(seconds: 20));
      await app.settle();
      expect(app.radio.telemetryRequests, hasLength(2));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 20000));
      await app.settle();
      await app.scrollTo(find.byKey(const Key('auto-refresh-progress')));
      expect(find.text('Request 2 of 10'), findsOneWidget);
      await app.close();
    });

    testWidgets('goes on when a request gets no answer', (tester) async {
      final app = await open(
        tester,
        second: const Duration(seconds: 1),
        prepare: (radio) => radio.nodeTelemetry.clear(),
      );
      await app.scrollTo(find.byKey(const Key('auto-refresh-start')));
      await app.tap(find.byKey(const Key('auto-refresh-start')));
      // The note about it moves everything below.
      await app.settle(40);
      expect(app.radio.telemetryRequests, hasLength(1));
      await tester.pump(const Duration(seconds: 20));
      await app.settle();
      expect(app.radio.telemetryRequests, hasLength(2));
      await app.close();
    });

    /// The card by itself, with [ask] for the request.
    Future<ConnectedApp> card(
      WidgetTester tester,
      Future<void> Function() ask,
    ) => ConnectedApp.open(
      tester,
      home: (app) => Scaffold(
        body: AutoRefreshCard(
          radioKey: app.radioKey,
          nodeKey: sensor.hex,
          onAsk: ask,
        ),
      ),
      before: (app) => saveAutoRefresh(app.store, app.radioKey, sensor.hex, (
        seconds: 10,
        times: 3,
      )),
      overrides: [
        autoRefreshSecondProvider.overrideWithValue(const Duration(seconds: 1)),
      ],
    );

    testWidgets('stop and start during a request leave one run', (
      tester,
    ) async {
      final asked = <Completer<void>>[];
      final app = await card(tester, () {
        asked.add(Completer<void>());
        return asked.last.future;
      });
      final start = find.byKey(const Key('auto-refresh-start'));
      await app.tap(start);
      expect(asked, hasLength(1));
      await app.tap(find.byKey(const Key('auto-refresh-stop')));
      await app.tap(start);
      // The first request is still out, so the next one waits for it.
      expect(asked, hasLength(1));
      asked[0].complete();
      await app.settle();
      expect(asked, hasLength(2));
      asked[1].complete();
      await app.settle();
      expect(find.text('Request 1 of 3'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await app.settle();
      expect(asked, hasLength(3));
      await app.close();
    });

    testWidgets('a request that breaks off does not get it stuck', (
      tester,
    ) async {
      var asked = 0;
      final app = await card(tester, () async {
        if (++asked == 1) throw StateError('the link closed');
      });
      await app.tap(find.byKey(const Key('auto-refresh-start')));
      expect(find.text('Request 1 of 3'), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        await tester.pump(const Duration(seconds: 10));
        await app.settle();
      }
      expect(asked, 3);
      expect(find.text('Done. Requests sent: 3'), findsOneWidget);
      await app.close();
    });

    testWidgets('stops when the page is left', (tester) async {
      final app = await open(tester, second: const Duration(seconds: 1));
      await app.scrollTo(find.byKey(const Key('auto-refresh-start')));
      await app.tap(find.byKey(const Key('auto-refresh-start')));
      expect(app.radio.telemetryRequests, hasLength(1));
      // Closing with the wait still running: a timer left behind would
      // fail the test.
      await app.close();
      await tester.pump(const Duration(seconds: 60));
      expect(app.radio.telemetryRequests, hasLength(1));
    });

    testWidgets('the choices are remembered for the contact', (tester) async {
      final app = await open(tester);
      final seconds = find.byKey(const Key('auto-refresh-seconds'));
      await app.scrollTo(seconds);
      final box = tester.getRect(seconds);
      await tester.tapAt(Offset(box.right - 4, box.center.dy));
      await app.settle();
      expect(find.text('Every 300 s'), findsOneWidget);
      final times = find.byKey(const Key('auto-refresh-times'));
      final timesBox = tester.getRect(times);
      await tester.tapAt(Offset(timesBox.left + 4, timesBox.center.dy));
      await app.settle();
      expect(find.text('Requests: 1'), findsOneWidget);
      expect(
        await app.run(
          () => loadAutoRefresh(app.store, app.radioKey, sensor.hex),
        ),
        (seconds: 300, times: 1),
      );
      await app.close();
    });

    testWidgets('is there for any node but the radio itself', (tester) async {
      var app = await open(tester, type: NodeType.chat);
      expect(find.byType(AutoRefreshCard), findsOneWidget);
      // The live card is only for sensors.
      expect(find.byType(LiveSensorCard), findsNothing);
      await app.close();
      app = await open(tester, isSelf: true);
      expect(find.byType(AutoRefreshCard), findsNothing);
      expect(find.byType(LiveSensorCard), findsNothing);
      await app.close();
    });
  });

  group('live updates', () {
    /// Brings [finder] on screen wherever it is: the list only builds what
    /// is near, and the live card changes height as it goes.
    Future<void> show(ConnectedApp app, Finder finder) async {
      final tester = current;
      if (finder.evaluate().isEmpty) {
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, 20000),
        );
        await app.settle(2);
      }
      await app.scrollTo(finder);
    }

    Future<void> choose(ConnectedApp app, Finder finder) async {
      await show(app, finder);
      await app.tap(finder);
    }

    Future<void> load(ConnectedApp app) async {
      await choose(app, find.byIcon(Icons.sensors));
      await show(app, tick(2, 'temperature'));
    }

    Future<void> start(ConnectedApp app) async {
      await load(app);
      await choose(app, tick(2, 'temperature'));
      await choose(app, find.byKey(const Key('live-start')));
    }

    testWidgets('readings are loaded first, then ticked within 14 bytes', (
      tester,
    ) async {
      final app = await open(tester);
      await show(app, find.byType(LiveSensorCard));
      expect(
        find.text('Request the readings first, then tick the ones to watch.'),
        findsOneWidget,
      );
      await load(app);
      expect(
        find.text('Sends when it moves by more than 0.5°C'),
        findsOneWidget,
      );
      await show(app, find.byKey(const Key('live-bytes')));
      expect(find.text('Bytes used: 0 of 14'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('live-start')))
            .onPressed,
        isNull,
      );

      await choose(app, tick(2, 'temperature'));
      await choose(app, tick(2, 'humidity'));
      await show(app, find.byKey(const Key('live-bytes')));
      expect(find.text('Bytes used: 7 of 14'), findsOneWidget);
      expect(find.byKey(const Key('live-full')), findsNothing);
      await choose(app, tick(3, 'barometer'));
      await show(app, find.byKey(const Key('live-bytes')));
      expect(find.text('Bytes used: 11 of 14'), findsOneWidget);

      // A fourth reading of two bytes would make 15: it can't be ticked,
      // and the page says why.
      expect(find.byKey(const Key('live-full')), findsOneWidget);
      expect(find.textContaining('usually three readings'), findsOneWidget);
      await show(app, tick(4, 'luminosity'));
      expect(
        tester.widget<CheckboxListTile>(tick(4, 'luminosity')).onChanged,
        isNull,
      );
      await app.tap(tick(4, 'luminosity'));
      await show(app, find.byKey(const Key('live-bytes')));
      expect(find.text('Bytes used: 11 of 14'), findsOneWidget);

      // Unticking makes room again.
      await choose(app, tick(3, 'barometer'));
      await show(app, find.byKey(const Key('live-bytes')));
      expect(find.text('Bytes used: 7 of 14'), findsOneWidget);
      expect(find.byKey(const Key('live-full')), findsNothing);
      await app.close();
    });

    testWidgets('what is ticked stays while the page is scrolled', (
      tester,
    ) async {
      final app = await open(tester);
      await load(app);
      await choose(app, tick(2, 'temperature'));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -20000));
      await app.settle();
      expect(find.byType(LiveSensorCard), findsNothing, reason: 'off screen');
      await show(app, find.byKey(const Key('live-bytes')));
      expect(find.text('Bytes used: 4 of 14'), findsOneWidget);
      await app.close();
    });

    testWidgets('sends the ticked readings with their steps and the time', (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (radio) => radio.answers[(0x51, liveSubscribeType)] = (_) => [
          0x60, 0x54, 0, 0, ...'ridge'.codeUnits, 0, //
        ],
      );
      await load(app);
      await choose(app, tick(2, 'temperature'));
      await choose(app, tick(2, 'humidity'));
      await choose(app, tick(3, 'barometer'));

      // A wider step for the temperature.
      await choose(app, find.byKey(const Key('live-step-2-temperature')));
      await tester.enterText(find.byKey(const Key('live-step-field')), '0');
      await app.settle(2);
      expect(find.text('Enter a number above 0'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('live-step-field')), '1,5');
      await app.settle(2);
      await app.tap(find.byKey(const Key('live-step-save')));
      expect(
        find.text('Sends when it moves by more than 1.5°C'),
        findsOneWidget,
      );

      await show(app, find.byKey(const Key('live-hours')));
      await app.tap(
        find.descendant(
          of: find.byKey(const Key('live-hours')),
          matching: find.text('6 h'),
        ),
      );
      await choose(app, find.byKey(const Key('live-start')));

      expect(sent(app, liveSubscribeType).single, [
        8, 0x04, 0x03, 0x02, 0x01, 0x60, 0x54, 0, 11, //
        2, 103, 0, 15,
        2, 104, 4,
        3, 115, 0, 10,
      ]);
      await show(app, find.byKey(const Key('live-running')));
      expect(find.text('Region: ridge'), findsOneWidget);
      expect(find.text('Updates received: 0'), findsOneWidget);
      expect(find.textContaining('No update yet'), findsOneWidget);
      expect(
        find.text(
          'Watching: Temperature (sensor 2) (1.5°C), '
          'Humidity (sensor 2) (2.0%), Pressure (sensor 3) (1.0 hPa)',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Until '), findsOneWidget);
      await app.close();
    });

    testWidgets('updates count up, show the latest values and are saved', (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (radio) =>
            radio.answers[(0x51, liveSubscribeType)] = (_) => [0x10, 0x0E],
      );
      await start(app);
      final before = await app.run(
        () => app.store.watchTelemetry(app.radioKey, sensor.hex).first,
      );

      void push(int withTag, List<int> lpp) => app.radio.link.emit([
        PushCode.binaryResponse,
        0,
        ...u32(withTag),
        ...u32(1700000000),
        ...lpp,
      ]);

      push(tag, [2, 103, 0x00, 0xE1]); // 22.5 °C
      await app.settle();
      await show(app, find.byKey(const Key('live-count')));
      expect(find.text('Updates received: 1'), findsOneWidget);
      expect(find.text('Latest values'), findsOneWidget);
      expect(find.text('22.5°C'), findsWidgets);
      expect(find.textContaining('Last update at '), findsOneWidget);

      // Somebody else's tag is not ours.
      push(0x0A0B0C0D, [2, 103, 0x01, 0x2C]);
      // A reading cut short still counts as an update, with what came whole.
      push(tag, [2, 103, 0x00, 0xEB, 2, 104]);
      await app.settle();
      expect(find.text('Updates received: 2'), findsOneWidget);
      expect(find.text('23.5°C'), findsWidgets);
      expect(find.text('30.0°C'), findsNothing);

      final after = await app.run(
        () => app.store.watchTelemetry(app.radioKey, sensor.hex).first,
      );
      expect(after.length, before.length + 2);
      await app.close();
    });

    testWidgets('a refusal and silence are said plainly', (tester) async {
      var app = await open(
        tester,
        prepare: (radio) =>
            radio.answers[(0x51, liveSubscribeType)] = (_) => [0, 0, 0, 0],
      );
      await start(app);
      await show(app, find.byKey(const Key('live-problem')));
      expect(find.textContaining('The sensor refused'), findsOneWidget);
      expect(find.byKey(const Key('live-running')), findsNothing);
      await app.close();

      app = await open(tester);
      await start(app);
      await app.waitForNoAnswer();
      await show(app, find.byKey(const Key('live-problem')));
      expect(find.textContaining('The sensor did not answer'), findsOneWidget);
      expect(find.byKey(const Key('live-running')), findsNothing);
      await app.close();
    });

    testWidgets('stop ends it at once and tells the sensor', (tester) async {
      final app = await open(
        tester,
        prepare: (radio) {
          radio.answers[(0x51, liveSubscribeType)] = (_) => [0x10, 0x0E];
          radio.answers[(0x51, liveUnsubscribeType)] = (_) => [0];
        },
      );
      await start(app);
      await choose(app, find.byKey(const Key('live-stop')));
      expect(find.byKey(const Key('live-running')), findsNothing);
      expect(sent(app, liveUnsubscribeType).single, [9]);
      expect(find.byKey(const Key('live-unconfirmed')), findsNothing);

      // Updates that still arrive are no longer counted.
      app.radio.link.emit([
        PushCode.binaryResponse,
        0,
        ...u32(tag),
        ...u32(1700000000),
        2,
        103,
        0,
        0xE1,
      ]);
      await app.settle();
      expect(find.byKey(const Key('live-running')), findsNothing);
      await app.close();
    });

    testWidgets('a stop the sensor does not confirm runs out by itself', (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (radio) =>
            radio.answers[(0x51, liveSubscribeType)] = (_) => [0x10, 0x0E],
      );
      await start(app);
      await choose(app, find.byKey(const Key('live-stop')));
      expect(find.byKey(const Key('live-running')), findsNothing);
      await app.waitForNoAnswer();
      await show(app, find.byKey(const Key('live-unconfirmed')));
      expect(
        find.textContaining('keeps sending until its time runs out'),
        findsOneWidget,
      );
      await app.close();
    });

    testWidgets('a notice comes before the end, and it can be extended', (
      tester,
    ) async {
      final notifier = FakeNotifier();
      final app = await open(
        tester,
        notifier: notifier,
        // The sensor grants 3 seconds; the notice comes 1 second in.
        noticeBefore: const Duration(seconds: 2),
        prepare: (radio) =>
            radio.answers[(0x51, liveSubscribeType)] = (_) => [3, 0],
      );
      await start(app);
      expect(find.byKey(const Key('live-extend')), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      await app.settle(2);
      await show(app, find.byKey(const Key('live-extend')));
      expect(find.text('Live updates end soon.'), findsOneWidget);
      expect(notifier.shown.single.title, 'Live updates end soon');
      expect(notifier.shown.single.body, contains('Creek Sensor'));

      await app.tap(find.byKey(const Key('live-extend')));
      expect(sent(app, liveSubscribeType), hasLength(2));
      expect(
        sent(app, liveSubscribeType).last,
        sent(app, liveSubscribeType).first,
      );
      expect(find.byKey(const Key('live-running')), findsOneWidget);
      expect(find.byKey(const Key('live-extend')), findsNothing);
      await app.close();
    });

    testWidgets('when the time runs out it ends and says so', (tester) async {
      final app = await open(
        tester,
        notifier: FakeNotifier(),
        noticeBefore: const Duration(milliseconds: 500),
        prepare: (radio) =>
            radio.answers[(0x51, liveSubscribeType)] = (_) => [2, 0],
      );
      await start(app);
      await show(app, find.byKey(const Key('live-running')));
      await tester.pump(const Duration(seconds: 2));
      await app.settle(2);
      expect(find.byKey(const Key('live-running')), findsNothing);
      await show(
        app,
        find.text('Live updates ended because the time ran out.'),
      );
      await app.close();
    });
  });
}
