import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/protocol/open_check_in.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/open_check_in_label.dart';
import 'package:notoryx_core/screens/position_map_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

void main() {
  Future<void> pumpLabel(
    WidgetTester tester,
    String body, {
    Locale locale = const Locale('en'),
  }) => tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: OpenCheckInLabel(body)),
    ),
  );

  testWidgets('each status has a picture and a word, never colour alone', (
    tester,
  ) async {
    const words = {
      OpenCheckInStatus.safe: 'Safe',
      OpenCheckInStatus.needsHelp: 'Needs help',
      OpenCheckInStatus.onTheWay: 'On the way',
      OpenCheckInStatus.atMeetingPoint: 'At the meeting point',
    };
    final icons = <IconData>{};
    for (final status in OpenCheckInStatus.values) {
      await pumpLabel(tester, 'CHECK-IN: ${status.words}. [fs:0A1B]');
      expect(find.text(words[status]!), findsOneWidget);
      expect(find.byIcon(openCheckInStatusIcon(status)), findsOneWidget);
      expect(
        find.text('From another app, sender not verified'),
        findsOneWidget,
      );
      icons.add(openCheckInStatusIcon(status));
    }
    expect(icons, hasLength(OpenCheckInStatus.values.length));
  });

  testWidgets('words it doesn’t know still get the warning', (tester) async {
    await pumpLabel(tester, 'CHECK-IN: camp is up [fs:0A1B]');
    expect(find.text('From another app, sender not verified'), findsOneWidget);
    expect(find.byType(Icon), findsNothing);
  });

  testWidgets('other messages get nothing', (tester) async {
    for (final body in [
      'see you at the hut',
      'Check-in: I’m OK. Position unknown.',
      'CHECK-IN: Safe.',
      'CHECK-IN: Safe. [fs:0000]',
    ]) {
      await pumpLabel(tester, body);
      expect(find.byType(Text), findsNothing, reason: body);
    }
  });

  testWidgets('the status is said in the app’s language', (tester) async {
    await pumpLabel(
      tester,
      'CHECK-IN: Needs help. [fs:0A1B]',
      locale: const Locale('de'),
    );
    expect(find.text('Braucht Hilfe'), findsOneWidget);
    expect(
      find.text('Aus einer anderen App, Absender nicht geprüft'),
      findsOneWidget,
    );
  });

  testWidgets('in the chat it is labelled, and its position opens the map', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final app = await ConnectedApp.open(
      tester,
      before: (app) async {
        await app.store.saveIncoming(
          app.radioKey,
          channelPost(
            'Sam: CHECK-IN: Needs help. Hurt 46.500000,7.250000 [fs:0A1B]',
            1798620000,
            slot: 1,
          ),
        );
        await app.store.saveIncoming(
          app.radioKey,
          channelPost('Ridge: all quiet here', 1798620060, slot: 1),
        );
      },
      home: (_) => const ConversationScreen(
        thread: 'c:1',
        title: '#trail',
        isChannel: true,
      ),
    );
    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('Needs help'), findsOneWidget);
    expect(find.byIcon(Icons.sos), findsOneWidget);
    // Only the check-in carries the warning, and nothing calls it signed.
    expect(find.text('From another app, sender not verified'), findsOneWidget);
    expect(find.textContaining('✓'), findsNothing);
    await app.tap(find.text('Show on map'));
    expect(find.byType(PositionMapScreen), findsOneWidget);
    await app.close();
  });
}
