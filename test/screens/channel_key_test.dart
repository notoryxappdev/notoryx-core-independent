import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/radio/radio.dart' show toHex;
import 'package:notoryx_core/screens/manage_actions.dart';

import '../support/connected_app.dart';

void main() {
  const key = '00112233445566778899aabbccddeeff';
  final name = find.byKey(const ValueKey('channel-key-name'));
  final keyField = find.byKey(const ValueKey('channel-key'));
  final join = find.widgetWithText(FilledButton, 'Join');

  Future<ConnectedApp> open(WidgetTester tester) => ConnectedApp.open(
    tester,
    home: (app) => Scaffold(
      body: Consumer(
        builder: (context, ref, _) => Column(
          children: [
            TextButton(
              onPressed: () => showAddChannel(context, ref),
              child: const Text('add'),
            ),
            TextButton(
              onPressed: () async {
                final channels = await app.store.channels(app.radioKey);
                if (!context.mounted) return;
                await showChannelActions(
                  context,
                  ref,
                  channel: channels.firstWhere((c) => c.name == '#trail'),
                );
              },
              child: const Text('trail'),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> type(
    ConnectedApp app,
    WidgetTester t,
    Finder f,
    String s,
  ) async {
    await t.enterText(f, s);
    await app.settle(2);
  }

  bool ready(WidgetTester tester) =>
      tester.widget<FilledButton>(join).onPressed != null;

  testWidgets('joins a channel by its name and key', (tester) async {
    final app = await open(tester);
    await app.tap(find.text('add'));
    await app.tap(find.text('Type a name and a key'));
    await type(app, tester, name, 'Camp');
    await type(app, tester, keyField, '12 34');
    expect(ready(tester), isFalse);
    await type(app, tester, keyField, '11' * 16);
    expect(find.textContaining('key of #trail'), findsOneWidget);
    expect(ready(tester), isFalse);
    await type(app, tester, keyField, key.toUpperCase());
    await app.tap(join);
    expect(app.radio.channels[2]!.$1, 'Camp');
    expect(toHex(app.radio.channels[2]!.$2), key);
    await app.close();
  });

  testWidgets('another key makes another channel and leaves the old one', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.text('trail'));
    await app.tap(find.text('Show or change the key'));
    expect(find.text('11' * 16), findsOneWidget);
    expect(find.textContaining('Another key means'), findsOneWidget);
    expect(ready(tester), isFalse, reason: 'nothing is changed yet');
    await type(app, tester, keyField, key);
    await app.tap(join);
    expect(toHex(app.radio.channels[1]!.$2), '11' * 16);
    expect(toHex(app.radio.channels[2]!.$2), key);
    await app.close();
  });

  testWidgets('the cover hides keys', (tester) async {
    final app = await open(tester);
    ProviderScope.containerOf(tester.element(find.text('add')))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle(2);
    await app.tap(find.text('trail'));
    expect(find.text('Show or change the key'), findsNothing);
    await app.close();
  });
}
