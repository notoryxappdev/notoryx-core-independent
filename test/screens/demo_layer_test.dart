import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/demo.dart';
import 'package:notoryx_core/app/track_log.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/demo_layer.dart';
import 'package:notoryx_core/screens/home_screen.dart';
import 'package:notoryx_core/screens/tools_screen.dart';

class _Idle extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}

void main() {
  testWidgets('shows its banner on every page and leaves the app as it was', (
    tester,
  ) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = MeshDatabase.inMemory();
    final typed = TextEditingController(text: 'half a message');
    addTearDown(typed.dispose);
    Future<void> settle([int rounds = 12]) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(_Idle.new),
          deepLinkProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (_, child) => DemoLayer(child: child!),
          home: Scaffold(body: TextField(controller: typed)),
        ),
      ),
    );
    final outside = ProviderScope.containerOf(
      tester.element(find.byType(DemoLayer)),
    );
    expect(find.byKey(const ValueKey('demo-banner')), findsNothing);

    outside.read(demoProvider.notifier).start().ignore();
    await settle(25);
    expect(find.byKey(const ValueKey('demo-banner')), findsOneWidget);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text('half a message'), findsNothing);
    expect(tester.takeException(), isNull);

    // Also over a page opened in it, where tools that reach out are missing.
    final inside = tester.state<NavigatorState>(find.byType(Navigator).last);
    inside
        .push(MaterialPageRoute<void>(builder: (_) => const ToolsScreen()))
        .ignore();
    await settle();
    expect(find.byKey(const ValueKey('demo-banner')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('tools-search')), 'MQTT');
    await settle(4);
    expect(find.byKey(const ValueKey('tool-mqtt')), findsNothing);
    expect(
      demoHiddenTools.difference({for (final t in allTools) t.id}),
      isEmpty,
    );

    // A button that isn't part of the demo says so.
    await tester.runAsync(
      () => outside.read(demoProvider)!.container.read(trackFileSaverProvider)(
        'x',
        Uint8List(1),
      ),
    );
    await settle(4);
    expect(find.textContaining('so the demo leaves it out'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('demo-leave')));
    await settle();
    expect(find.byKey(const ValueKey('demo-banner')), findsNothing);
    expect(find.text('half a message'), findsOneWidget);
    expect(outside.read(demoProvider), isNull);

    await tester.pumpWidget(const SizedBox());
    await settle(4);
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  });
}
