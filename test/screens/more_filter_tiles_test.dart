import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/message_filters.dart';
import 'package:notoryx_core/app/spam_filter.dart';
import 'package:notoryx_core/app/try_counts.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/screens/filters_screen.dart';
import 'package:notoryx_core/screens/hidden_posts_screen.dart';
import 'package:notoryx_core/screens/message_options_screen.dart';

import '../support/connected_app.dart';

void main() {
  testWidgets('the filter choices are kept', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const FiltersScreen(),
    );
    expect(find.byKey(const ValueKey('filter-copies')), findsNothing);
    await app.run(() => setSpamFilter(app.store, on: true));
    await app.tap(find.byKey(const ValueKey('filter-copies')));
    await app.tap(find.text('4'));
    await app.tap(find.byKey(const ValueKey('filter-crowds')));
    await app.tap(find.byKey(const ValueKey('filter-runs')));
    final setup = await app.run(() => MessageFilters(app.store).setup());
    expect(setup.copies, 4);
    expect(setup.crowds, isTrue);
    expect(setup.runs, isTrue);
    await app.close();
  });

  testWidgets('a channel can be left alone from its hidden posts', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (app) =>
          HiddenPostsScreen(radioKey: app.radioKey, thread: Threads.channel(1)),
    );
    await app.tap(find.byKey(const ValueKey('filter-here')));
    final setup = await app.run(() => MessageFilters(app.store).setup());
    expect(setup.unfiltered, hasLength(1));
    await app.close();
  });

  testWidgets('the number of tries, how long that takes, and back', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const MessageOptionsScreen(),
    );
    expect(find.textContaining('after about 95 seconds'), findsOneWidget);
    expect(find.byKey(const ValueKey('tries-usual')), findsNothing);
    await app.tap(find.byKey(const ValueKey('tries-flood')));
    expect(find.text('5 tries'), findsNothing);
    await app.tap(find.text('1 try'));
    expect(find.textContaining('after about 50 seconds'), findsOneWidget);
    expect((await app.run(() => readTries(app.store))).floodAttempts, 1);
    await app.scrollTo(find.byKey(const ValueKey('tries-usual')));
    await app.tap(find.byKey(const ValueKey('tries-usual')));
    expect((await app.run(() => readTries(app.store))).floodAttempts, 4);
    await app.close();
  });

  for (final page in [const MessageOptionsScreen(), const FiltersScreen()]) {
    testWidgets('$page fits a small phone with large text', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await ConnectedApp.open(
        tester,
        textScale: 2,
        locale: const Locale('de'),
        before: (app) => setSpamFilter(app.store, on: true),
        home: (_) => page,
      );
      for (var i = 0; i < 6; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -400));
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
      await app.close();
    });
  }
}
