import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/home_screen.dart';
import 'package:notoryx_core/screens/safety_screen.dart';

import '../support/connected_app.dart';

void main() {
  late int sent;
  late List<String> buzzes;

  Future<void> open(WidgetTester tester, {bool reader = false}) async {
    sent = 0;
    buzzes = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          buzzes.add('${call.arguments}');
        }
        return null;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(accessibleNavigation: reader),
          child: child!,
        ),
        home: Scaffold(
          body: Center(
            child: HoldToSendButton(
              label: 'Hold for SOS',
              who: '#trail',
              onSend: () => sent++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> hold(WidgetTester tester, int ms, {Offset? move}) async {
    final finger = await tester.startGesture(
      tester.getCenter(find.byType(HoldToSendButton)),
    );
    for (var t = 0; t < ms; t += 100) {
      await tester.pump(const Duration(milliseconds: 100));
      if (move != null && t == ms ~/ 200 * 100) await finger.moveBy(move);
    }
    await finger.up();
    await tester.pumpAndSettle();
  }

  testWidgets('a hold buzzes lightly at the start and firmly when sent', (
    tester,
  ) async {
    await open(tester);
    await hold(tester, 1800);
    expect(sent, 0);
    expect(buzzes, ['HapticFeedbackType.lightImpact']);
    await hold(tester, 2200);
    expect(sent, 1);
    expect(buzzes.last, 'HapticFeedbackType.heavyImpact');
  });

  testWidgets('moving the finger away calls it off, however late', (
    tester,
  ) async {
    await open(tester);
    await hold(tester, 3600, move: const Offset(0, 30));
    expect(sent, 0);
    // A finger that only trembles does not.
    await hold(tester, 2400, move: const Offset(0, 8));
    expect(sent, 1);
  });

  testWidgets('less motion does not shorten the hold', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester);
    await hold(tester, 1500);
    expect(sent, 0);
    await hold(tester, 2200);
    expect(sent, 1);
  });

  testWidgets('a screen reader is asked first', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester, reader: true);
    final button = find.semantics.byLabel('Hold for SOS');
    tester.semantics.longPress(button);
    await tester.pumpAndSettle();
    expect(sent, 0);
    expect(find.textContaining('#trail'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(sent, 0);

    // Some pass a hold on as it is.
    await hold(tester, 2300);
    expect(sent, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    tester.semantics.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send SOS'));
    await tester.pumpAndSettle();
    expect(sent, 1);
    semantics.dispose();
  });

  testWidgets('a keyboard is asked first, with the focus on Cancel', (
    tester,
  ) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Send an SOS?'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Send an SOS?'), findsNothing);
    expect(sent, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(sent, 1);
  });

  for (final page in ['Home', 'Safety']) {
    testWidgets('$page: with nobody chosen, pick who and tap once more', (
      tester,
    ) async {
      final app = await ConnectedApp.open(
        tester,
        home: (app) => page == 'Home'
            ? HomeScreen(radioKey: app.radioKey, radioName: 'Base')
            : const SafetyScreen(),
        overrides: [
          deepLinkProvider.overrideWith((_) => const Stream.empty()),
          phonePositionProvider.overrideWithValue(
            () async => const LatLng(46.5, -121.25),
          ),
        ],
      );
      Future<List<String>> out() => app.run(
        () => (app.db.select(
          app.db.messages,
        )..where((m) => m.outgoing.equals(true))).map((m) => m.body).get(),
      );
      Future<void> holdSos() async {
        final button = find.byType(HoldToSendButton);
        await tester.ensureVisible(button);
        await app.settle(2);
        final finger = await tester.startGesture(tester.getCenter(button));
        for (var i = 0; i < 23; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await finger.up();
        await app.settle();
      }

      await holdSos();
      await app.tap(find.byKey(const ValueKey('sos-to-c:1')));
      // A double tap on the name can't send.
      await app.tap(find.byKey(const ValueKey('sos-choose-cancel')));
      expect(await out(), isEmpty);

      await holdSos();
      await app.tap(find.byKey(const ValueKey('sos-to-c:1')));
      expect(await out(), isEmpty);
      await app.settle(6);
      await app.tap(find.byKey(const ValueKey('sos-choose-send')));
      await app.settle();
      expect(await out(), [startsWith('SOS - I need help.')]);
      await app.close();
    });
  }
}
