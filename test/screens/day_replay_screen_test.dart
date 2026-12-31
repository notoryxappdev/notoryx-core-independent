import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/day_replay.dart';
import 'package:notoryx_core/app/node_journal.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/day_replay_screen.dart';
import 'package:notoryx_core/screens/map_tab.dart' show mapTilesProvider;

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  final evening = DateTime(2026, 12, 30, 20);

  /// Stores a tracked position as heard at [at].
  Future<void> heard(ConnectedApp app, String name, DateTime at, double lat) =>
      MeshStore(app.db, clock: () => at).saveIncoming(
        app.radioKey,
        channelPost(
          '$name: m:${lat.toStringAsFixed(5)},8.00000|$name|t',
          at.millisecondsSinceEpoch ~/ 1000,
          slot: 2,
        ),
      );

  Future<void> aDay(ConnectedApp app) async {
    await heard(app, 'Sam', DateTime(2026, 12, 29, 15), 45.9);
    await heard(app, 'Sam', DateTime(2026, 12, 30, 9), 46);
    await heard(app, 'Sam', DateTime(2026, 12, 30, 10), 46.01);
    await heard(app, 'Sam', DateTime(2026, 12, 30, 12), 46.02);
    await heard(app, 'Lee', DateTime(2026, 12, 30, 11), 46.05);
    await recordSighting(
      app.db,
      app.radioKey,
      nodeKey: 'bb' * 32,
      at: DateTime(2026, 12, 30, 13),
      name: 'Ridge Relay',
      latitude: 46.1,
      longitude: 8.1,
    );
  }

  Future<ConnectedApp> open(
    WidgetTester tester, {
    Future<void> Function(ConnectedApp app)? before,
  }) => ConnectedApp.open(
    tester,
    home: (_) => const DayReplayScreen(),
    prepare: (radio) => radio.channels[2] = ('Ridge team', List.filled(16, 2)),
    before: before,
    overrides: [
      mapTilesProvider.overrideWithValue(null),
      replayClockProvider.overrideWithValue(() => evening),
    ],
  );

  String clock(WidgetTester tester, int hour, [int minute = 0]) => TimeOfDay(
    hour: hour,
    minute: minute,
  ).format(tester.element(find.byType(Scaffold).first));
  String shownTime(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('replay-time'))).data!;
  String line(WidgetTester tester, String id) =>
      tester.widget<Text>(find.byKey(ValueKey('replay-line-$id'))).data!;
  Finder pin(String name) =>
      find.descendant(of: find.byType(FlutterMap), matching: find.text(name));
  Slider slider(WidgetTester tester) =>
      tester.widget<Slider>(find.byKey(const Key('replay-slider')));

  testWidgets('opens at the end of the day’s data, with a line per person', (
    tester,
  ) async {
    final app = await open(tester, before: aDay);
    expect(find.text(l10n.replayToday), findsOneWidget);
    expect(shownTime(tester), clock(tester, 12));
    expect(slider(tester).value, slider(tester).max);
    expect(slider(tester).max, 3 * 3600);
    expect(
      line(tester, 't:Sam'),
      l10n.replayPersonLine('Sam', clock(tester, 12), '46.02000, 8.00000'),
    );
    expect(
      line(tester, 't:Lee'),
      l10n.replayPersonLine('Lee', clock(tester, 11), '46.05000, 8.00000'),
    );
    // The same words are what a screen reader gets.
    expect(find.bySemanticsLabel(line(tester, 't:Sam')), findsOneWidget);
    expect(find.text(l10n.replayNothingSent), findsOneWidget);
    expect(pin('Sam'), findsOneWidget);
    expect(pin('Lee'), findsOneWidget);
    // Sam's three positions of today make one trail.
    final trails = tester
        .widget<PolylineLayer>(find.byType(PolylineLayer))
        .polylines;
    expect(trails.single.points, const [
      LatLng(46, 8),
      LatLng(46.01, 8),
      LatLng(46.02, 8),
    ]);
    // Only the team so far.
    expect(find.textContaining('Ridge Relay'), findsNothing);

    await app.tap(find.text(l10n.replayEveryone));
    expect(shownTime(tester), clock(tester, 13));
    expect(
      find.text(
        l10n.replayPersonLine(
          'Ridge Relay',
          clock(tester, 13),
          '46.10000, 8.10000',
        ),
      ),
      findsOneWidget,
    );
    expect(app.radio.sentTexts, isEmpty);
    await app.close();
  });

  testWidgets('the slider moves through the day', (tester) async {
    final app = await open(tester, before: aDay);
    slider(tester).onChanged!(0);
    await tester.pump();
    expect(shownTime(tester), clock(tester, 9));
    expect(
      line(tester, 't:Sam'),
      l10n.replayPersonLine('Sam', clock(tester, 9), '46.00000, 8.00000'),
    );
    expect(line(tester, 't:Lee'), l10n.replayPersonNotYet('Lee'));
    expect(pin('Lee'), findsNothing);
    expect(
      tester.widget<PolylineLayer>(find.byType(PolylineLayer)).polylines,
      isEmpty,
    );

    slider(tester).onChanged!(2.5 * 3600);
    await tester.pump();
    expect(shownTime(tester), clock(tester, 11, 30));
    expect(
      line(tester, 't:Sam'),
      l10n.replayPersonLine('Sam', clock(tester, 10), '46.01000, 8.00000'),
    );
    expect(pin('Lee'), findsOneWidget);
    expect(slider(tester).semanticFormatterCallback!(3600), clock(tester, 10));
    await app.close();
  });

  testWidgets('plays at the chosen speed, pauses, and stops at the end', (
    tester,
  ) async {
    final app = await open(tester, before: aDay);
    IconButton play() =>
        tester.widget<IconButton>(find.byKey(const Key('replay-play')));
    expect(play().tooltip, l10n.replayPlay);
    expect(find.text(l10n.replaySpeedValue(5)), findsOneWidget);

    // At the end already, so playing starts the day again.
    await tester.tap(find.byKey(const Key('replay-play')));
    await tester.pump();
    expect(play().tooltip, l10n.replayPause);
    expect(shownTime(tester), clock(tester, 9));
    // Five minutes of the day for each second.
    await tester.pump(const Duration(seconds: 1));
    expect(shownTime(tester), clock(tester, 9, 5));
    await tester.pump(const Duration(seconds: 2));
    expect(shownTime(tester), clock(tester, 9, 15));

    await tester.tap(find.byKey(const Key('replay-play')));
    await tester.pump();
    expect(play().tooltip, l10n.replayPlay);
    await tester.pump(const Duration(seconds: 3));
    expect(shownTime(tester), clock(tester, 9, 15));

    // An hour of the day for each second.
    await app.tap(find.byKey(const Key('replay-speed')));
    for (final speed in [1, 5, 15, 60]) {
      expect(find.text(l10n.replaySpeedValue(speed)), findsWidgets);
    }
    await app.tap(find.text(l10n.replaySpeedValue(60)).last);
    await tester.tap(find.byKey(const Key('replay-play')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(shownTime(tester), clock(tester, 10, 15));
    expect(
      line(tester, 't:Sam'),
      l10n.replayPersonLine('Sam', clock(tester, 10), '46.01000, 8.00000'),
    );
    // It stops by itself at the end of the day's data.
    await tester.pump(const Duration(seconds: 2));
    expect(shownTime(tester), clock(tester, 12));
    expect(play().tooltip, l10n.replayPlay);
    await tester.pump(const Duration(seconds: 5));
    expect(shownTime(tester), clock(tester, 12));
    expect(app.radio.sentTexts, isEmpty);
    await app.close();
  });

  testWidgets('a person can be hidden, and another day picked', (tester) async {
    final app = await open(tester, before: aDay);
    await app.tap(find.byKey(const ValueKey('replay-chip-t:Sam')));
    expect(find.byKey(const ValueKey('replay-line-t:Sam')), findsNothing);
    expect(pin('Sam'), findsNothing);
    expect(pin('Lee'), findsOneWidget);
    expect(
      tester
          .widget<FilterChip>(find.byKey(const ValueKey('replay-chip-t:Sam')))
          .selected,
      isFalse,
    );
    await app.tap(find.byKey(const ValueKey('replay-chip-t:Sam')));
    expect(pin('Sam'), findsOneWidget);

    final material = MaterialLocalizations.of(
      tester.element(find.byType(Scaffold).first),
    );
    final yesterday = material.formatMediumDate(DateTime(2026, 12, 29));
    await app.tap(find.byKey(const Key('replay-day')));
    await app.tap(find.text(yesterday).last);
    expect(shownTime(tester), clock(tester, 15));
    expect(
      line(tester, 't:Sam'),
      l10n.replayPersonLine('Sam', clock(tester, 15), '45.90000, 8.00000'),
    );
    expect(find.byKey(const ValueKey('replay-chip-t:Lee')), findsNothing);
    // One position only: nothing to play or move through.
    expect(
      tester.widget<IconButton>(find.byKey(const Key('replay-play'))).onPressed,
      isNull,
    );
    expect(find.byKey(const Key('replay-slider')), findsNothing);

    // Back to today, which opens at its end again.
    await app.tap(find.byKey(const Key('replay-day')));
    await app.tap(find.text(l10n.replayToday).last);
    expect(shownTime(tester), clock(tester, 12));
    expect(find.byKey(const ValueKey('replay-chip-t:Lee')), findsOneWidget);
    await app.close();
  });

  testWidgets('says so when the day has nothing', (tester) async {
    final app = await open(tester);
    expect(find.text(l10n.replayNoData), findsOneWidget);
    expect(find.byKey(const Key('replay-slider')), findsNothing);
    expect(find.text(l10n.replayToday), findsOneWidget);
    await app.close();
  });
}
