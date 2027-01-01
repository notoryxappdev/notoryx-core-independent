import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/console_help.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/console_parts.dart';
import 'package:notoryx_core/screens/radio_console_screen.dart';
import 'package:notoryx_core/screens/trusted_console_screen.dart';

import '../support/connected_app.dart';

final _alice = PublicKey(List.filled(32, 1));

void main() {
  testWidgets('the radio’s own console leaves out a secret it tells', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const RadioConsoleScreen(),
    );
    for (final command in ['get prv.key', 'get name']) {
      await tester.enterText(find.byType(TextField), command);
      await app.tap(find.byTooltip('Run command'));
    }
    expect(find.text('> ran get prv.key'), findsNothing);
    expect(find.text('> ••••••'), findsOneWidget);
    expect(find.text('> ran get name'), findsOneWidget);
    await app.close();
  });

  final box = find.byKey(const ValueKey('console-command'));
  String typed(WidgetTester tester) =>
      tester.widget<TextField>(box).controller!.text;

  Future<ConnectedApp> open(WidgetTester tester) async {
    late Contact alice;
    return ConnectedApp.open(
      tester,
      before: (app) async =>
          alice = (await app.store.contact(app.radioKey, _alice.hex))!,
      home: (_) => TrustedConsoleScreen(contact: alice),
    );
  }

  Future<void> send(ConnectedApp app, WidgetTester tester, String text) async {
    await tester.enterText(box, text);
    await app.tap(find.byIcon(Icons.send));
  }

  testWidgets('up and down go through what was sent, never a password', (
    tester,
  ) async {
    final app = await open(tester);
    await send(app, tester, 'get name');
    await send(app, tester, 'password hunter2');
    expect(find.text('> password ••••••'), findsOneWidget);
    expect(find.textContaining('hunter2'), findsNothing);
    final kept = await app.run(
      () => app.store.threadSnapshot(
        app.radioKey,
        Threads.direct(_alice.hex),
        console: true,
      ),
    );
    expect(kept.map((m) => m.body), ['get name', 'password ••••••']);
    await app.tap(find.widgetWithText(ActionChip, 'ver'));

    await tester.enterText(box, 'half');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(typed(tester), 'ver');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(typed(tester), 'get name');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(typed(tester), 'get name');
    await app.tap(find.byTooltip('Later command'));
    await app.tap(find.byTooltip('Later command'));
    expect(typed(tester), 'half');
    await app.tap(find.byTooltip('Earlier command'));
    expect(typed(tester), 'ver');
    await app.close();
  });

  testWidgets('a command from the list is filled in, not sent', (tester) async {
    final app = await open(tester);
    await app.tap(find.byKey(const ValueKey('console-list')));
    await tester.enterText(
      find.byKey(const ValueKey('command-search')),
      'restarts it',
    );
    await app.settle(4);
    final tile = find.widgetWithText(ListTile, 'reboot');
    expect(tile, findsOneWidget);
    expect(
      find.descendant(
        of: tile,
        matching: find.byIcon(Icons.warning_amber_rounded),
      ),
      findsOneWidget,
    );
    final sent = app.radio.link.sent.length;
    await app.tap(tile);
    expect(typed(tester), 'reboot');
    expect(app.radio.link.sent, hasLength(sent));
    await app.tap(find.byIcon(Icons.send));
    expect(find.text('Run it'), findsOneWidget);
    expect(app.radio.link.sent, hasLength(sent));
    await app.close();
  });

  testWidgets('the list marks what needs the cable or a restart', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) =>
          const Scaffold(body: CommandListSheet(kind: ConsoleKind.repeater)),
    );
    await tester.enterText(
      find.byKey(const ValueKey('command-search')),
      'set freq',
    );
    await app.settle(2);
    expect(
      find.textContaining('Works only by cable, not over the mesh'),
      findsOneWidget,
    );
    expect(find.textContaining('Takes effect after a restart'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('command-search')), 'zzz');
    await app.settle(2);
    expect(find.text('No such command in the list.'), findsOneWidget);
    await app.close();
  });
}
