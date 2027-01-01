import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/ping_series.dart';
import 'package:notoryx_core/app/remote_busy.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/screens/ping_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../support/connected_app.dart';
import '../support/scripted_radio.dart';

final _ridge = '42' * 32;

/// How many bytes of the key each ping was sent to.
List<int> _addresses(ScriptedRadio radio) => [
  for (final f in radio.traces) f.length - 10,
];

void main() {
  late DateTime now;
  setUp(() => now = DateTime.utc(2026, 12, 31, 12));

  Future<ConnectedApp> open(
    WidgetTester tester, {
    void Function(ScriptedRadio radio)? prepare,
  }) {
    var seconds = 0;
    return ConnectedApp.open(
      tester,
      prepare: prepare,
      clock: () => now,
      overrides: [
        // Each ping takes a second longer than the one before.
        pingWatchProvider.overrideWithValue(() {
          final took = Duration(seconds: ++seconds);
          return () => took;
        }),
      ],
      home: (_) => Scaffold(body: RepeaterPingCard(publicKey: _ridge)),
    );
  }

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(RepeaterPingCard)));

  testWidgets('five pings, each shown, and then how they did together', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.text('Ping'));
    await app.settle(20);
    expect(_addresses(app.radio), [4, 4, 4, 4, 4]);
    expect(
      find.text('1. 1.0 s. It heard you at -5.0 dB. You heard it at 6.0 dB.'),
      findsOneWidget,
    );
    expect(
      find.text('0 of 5 lost. Average 3.0 s, slowest 5.0 s.'),
      findsOneWidget,
    );
    expect(find.textContaining('short address'), findsNothing);

    // Not again right away.
    await app.tap(find.text('Ping'));
    expect(app.radio.traces, hasLength(5));
    now = now.add(pingRest);
    await tester.pump(pingRest);
    await app.tap(find.text('Ping'));
    await app.settle(20);
    expect(app.radio.traces, hasLength(10));
    await app.close();
  });

  testWidgets('a repeater that knows only its short address', (tester) async {
    final app = await open(
      tester,
      prepare: (radio) {
        final answer = radio.link.onSend!;
        radio.link.onSend = (frame) {
          radio.traceReturns = frame.length == 11;
          return answer(frame);
        };
      },
    );
    await app.tap(find.text('Ping'));
    await app.settle(60);
    expect(_addresses(app.radio), [4, 4, 1, 1, 1, 1, 1]);
    expect(find.textContaining('0 of 5 lost.'), findsOneWidget);
    expect(find.textContaining('short address'), findsOneWidget);
    await app.close();
  });

  testWidgets('nothing comes back, and Stop ends it', (tester) async {
    final app = await open(tester, prepare: (r) => r.traceReturns = false);
    await app.tap(find.text('Ping'));
    await app.settle(4);
    await app.tap(find.byKey(const ValueKey('ping-stop')));
    final sent = app.radio.traces.length;
    expect(sent, lessThan(5));
    await app.settle(30);
    expect(app.radio.traces, hasLength(sent));
    expect(find.byKey(const ValueKey('ping-stop')), findsNothing);

    now = now.add(pingRest);
    await tester.pump(pingRest);
    await app.tap(find.text('Ping'));
    await app.settle(120);
    expect(find.text('5 of 5 lost.'), findsOneWidget);
    expect(find.textContaining('noise or a busy repeater'), findsOneWidget);
    await app.close();
  });

  testWidgets('not while calling for help or while the radio is asking', (
    tester,
  ) async {
    final app = await open(tester);
    final call = Completer<void>();
    unawaited(
      container(tester)
          .read(callingForHelpProvider)
          .during(SafetyCall.sos, () => now, () => call.future),
    );
    await app.tap(find.text('Ping'));
    expect(find.textContaining('while an SOS'), findsOneWidget);
    expect(app.radio.traces, isEmpty);
    call.complete();

    container(tester).read(remoteBusyProvider.notifier).take(app);
    await app.tap(find.text('Ping'));
    expect(find.textContaining('busy with something else'), findsOneWidget);
    expect(app.radio.traces, isEmpty);
    container(tester).read(remoteBusyProvider.notifier).release(app);
    await app.tap(find.text('Ping'));
    await app.settle(20);
    expect(app.radio.traces, hasLength(5), reason: 'nothing to wait for');
    await app.close();
  });
}
