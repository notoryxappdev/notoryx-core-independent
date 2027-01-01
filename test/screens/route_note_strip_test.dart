import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/route_history.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';

import '../support/connected_app.dart';

final _alice = PublicKey(List.filled(32, 1));

void main() {
  Future<ConnectedApp> open(WidgetTester tester) => ConnectedApp.open(
    tester,
    before: (app) async {
      await app.sync.setRoute(_alice, [7], hashBytes: 1);
      await changeRouteHistory(app.store, app.radioKey, (now) {
        final key = routeKey(_alice.hex, ['07'], 1);
        final at = DateTime.now();
        return now
            .withTry(key, worked: false, now: at)
            .withTry(key, worked: false, now: at);
      });
    },
    home: (_) =>
        ConversationScreen(thread: Threads.direct(_alice.hex), title: 'Alice'),
  );
  final note = find.byKey(const ValueKey('route-note'));

  testWidgets('a failing route is mentioned until it is kept', (tester) async {
    final app = await open(tester);
    expect(note, findsOneWidget);
    expect(
      find.text('Most messages along this route didn’t get through.'),
      findsOneWidget,
    );
    await app.tap(find.text('Keep it'));
    expect(note, findsNothing);
    await app.close();
  });

  testWidgets('it is out of the way of a call for help', (tester) async {
    final app = await open(tester);
    final box = find.byType(TextField).last;
    await tester.enterText(box, 'SOS at the ford');
    await app.settle(2);
    expect(note, findsNothing);
    await tester.enterText(box, 'hello');
    await app.settle(2);
    expect(note, findsOneWidget);
    await app.close();
  });

  testWidgets('a new route drops the old one after asking', (tester) async {
    final app = await open(tester);
    await app.tap(find.text('Find a new route'));
    await app.tap(find.byKey(const ValueKey('flood-confirm')));
    expect(app.radio.pathResets, 1);
    expect(note, findsNothing);
    await app.close();
  });
}
