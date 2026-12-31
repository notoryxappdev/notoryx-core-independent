import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/screens/bots_screen.dart';

import '../support/connected_app.dart';

void main() {
  testWidgets('a reply leaves room for the automatic mark', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const BotsScreen(),
    );
    await app.tap(find.byType(FloatingActionButton));
    TextButton save() => tester.widget(find.widgetWithText(TextButton, 'Save'));
    final reply = find.byType(TextField).last;
    await tester.enterText(reply, 'a' * 152);
    await tester.pump();
    expect(save().onPressed, isNotNull);
    await tester.enterText(reply, 'a' * 153);
    await tester.pump();
    expect(save().onPressed, isNull);
    await app.close();
  });
}
