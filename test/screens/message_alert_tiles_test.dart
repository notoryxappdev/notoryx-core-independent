import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/alert_choices.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/screens/chat_alerts.dart';
import 'package:notoryx_core/screens/message_alert_tiles.dart';

import '../support/connected_app.dart';

void main() {
  testWidgets('the switches and the choice are kept', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) =>
          Scaffold(body: ListView(children: const [MessageAlertTiles()])),
    );
    Future<AlertChoices?> saved() =>
        tester.runAsync(() => readAlertChoices(app.store));
    expect(await saved(), const AlertChoices());
    await app.tap(find.byKey(const ValueKey('alerts-direct')));
    await app.tap(find.byKey(const ValueKey('alerts-channels')));
    await app.tap(find.byKey(const ValueKey('alerts-shows')));
    expect(find.text('Everything, but not on the lock screen'), findsOneWidget);
    await app.tap(find.text('Only that there is a new message'));
    expect(
      await saved(),
      const AlertChoices(
        direct: false,
        channels: false,
        shows: AlertShows.nothing,
      ),
    );
    await app.close();
  });

  testWidgets('a chat’s own choice says when the switch is off', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      before: (app) =>
          setMessageAlerts(app.store, MessageKind.channel, on: false),
      home: (app) => Scaffold(
        body: Builder(
          builder: (context) => Column(
            children: [
              for (final thread in ['c:1', 'd:${'01' * 32}'])
                TextButton(
                  onPressed: () => pickChatAlerts(
                    context,
                    app.store,
                    radioKey: app.radioKey,
                    thread: thread,
                  ),
                  child: Text(thread.substring(0, 1)),
                ),
            ],
          ),
        ),
      ),
    );
    await app.tap(find.text('c'));
    expect(find.textContaining('turned off for all channels'), findsOneWidget);
    await app.tap(find.text('Every message'));
    await app.tap(find.text('d'));
    expect(find.text('Every message'), findsOneWidget);
    expect(find.textContaining('turned off'), findsNothing);
    await app.close();
  });

  testWidgets('fits a small screen with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await ConnectedApp.open(
      tester,
      textScale: 2,
      home: (_) =>
          Scaffold(body: ListView(children: const [MessageAlertTiles()])),
    );
    expect(tester.takeException(), isNull);
    await app.close();
  });
}
