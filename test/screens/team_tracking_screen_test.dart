import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/mesh_links.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/team_tracking.dart';
import 'package:notoryx_core/app/time_ago.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/team_tracking_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

final _teamKey = List.filled(16, 0x22);

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  late DateTime now;
  LatLng? phone;

  setUp(() {
    now = DateTime.now();
    phone = const LatLng(46, 8);
  });

  List<Override> seams() => [
    teamClockProvider.overrideWithValue(() => now),
    phonePositionProvider.overrideWithValue(() async => phone),
    allowedPhonePositionProvider.overrideWithValue(() async => phone),
  ];

  void withTeam(ScriptedRadio radio) =>
      radio.channels[2] = ('Ridge team', _teamKey);

  Future<void> heard(
    ConnectedApp app,
    String text,
    Duration ago, {
    int slot = 2,
  }) =>
      // Arrived that long ago too: a post is as old as when it got here.
      MeshStore(app.db, clock: () => now.subtract(ago)).saveIncoming(
        app.radioKey,
        channelPost(
          text,
          now.subtract(ago).millisecondsSinceEpoch ~/ 1000,
          slot: slot,
        ),
      );

  String ago(Duration d) =>
      timeAgo(now.subtract(d).millisecondsSinceEpoch ~/ 1000, now, l10n);

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));

  void tall(WidgetTester tester) {
    tester.view
      ..physicalSize = const Size(800, 2000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('switching on sends a position and locks the channel', (
    tester,
  ) async {
    tall(tester);
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const TeamTrackingScreen(),
      prepare: withTeam,
      overrides: seams(),
    );
    expect(find.byKey(const Key('team-tracking-card')), findsOneWidget);
    expect(find.text(l10n.teamTrackingNote), findsOneWidget);
    expect(find.text(l10n.teamPeopleNone), findsOneWidget);
    expect(find.byKey(const Key('team-tracking-status')), findsNothing);
    SwitchListTile toggle() => tester.widget<SwitchListTile>(
      find.byKey(const Key('team-tracking-switch')),
    );
    expect(toggle().value, isFalse);

    // The team channel is picked, then tracking is switched on.
    await app.tap(find.byType(DropdownButtonFormField<String>));
    await app.tap(find.text('Ridge team').last);
    await app.tap(find.byKey(const Key('team-tracking-switch')));
    await app.settle(12);
    expect(toggle().value, isTrue);
    expect(app.radio.sentTexts, ['m:46.00000,8.00000|Base|t']);
    expect(find.text(l10n.teamTrackingLocked), findsOneWidget);
    expect(find.textContaining('Ridge team'), findsWidgets);
    // Everyone on the channel sees it: the note stays in view.
    expect(find.text(l10n.teamTrackingNote), findsOneWidget);
    expect(
      find.text(
        l10n.teamTrackingEndsAt(
          TimeOfDay.fromDateTime(now.add(const Duration(hours: 12)))
              .format(tester.element(find.byType(Scaffold).first)),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.text(l10n.teamTrackingLastSent(ago(Duration.zero))),
      findsOneWidget,
    );
    // The channel can't be changed while it is on.
    await app.tap(find.byType(DropdownButtonFormField<String>));
    expect(find.text('#trail'), findsNothing);
    // Its own position is listed as "You".
    expect(find.text(l10n.teamYou), findsOneWidget);
    expect(find.text(l10n.teamPeopleNone), findsNothing);

    await app.tap(find.byKey(const Key('team-tracking-switch')));
    expect(toggle().value, isFalse);
    expect(find.text(l10n.teamTrackingLocked), findsNothing);
    now = now.add(const Duration(hours: 2));
    unawaited(container(tester).read(teamTrackingProvider.notifier).check());
    await app.settle(12);
    expect(app.radio.sentTexts, hasLength(1));
    await app.close();
  });

  testWidgets('says why it stopped after 12 hours', (tester) async {
    tall(tester);
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const TeamTrackingScreen(),
      prepare: withTeam,
      overrides: seams(),
    );
    final tracking = container(tester).read(teamTrackingProvider.notifier);
    unawaited(tracking.turnOn(toHex(_teamKey)));
    await app.settle(12);
    expect(find.text(l10n.teamTrackingLocked), findsOneWidget);
    now = now.add(const Duration(hours: 12, minutes: 1));
    unawaited(tracking.check());
    await app.settle(12);
    expect(find.text(l10n.teamTrackingEndedTime), findsOneWidget);
    expect(find.text(l10n.teamTrackingLocked), findsNothing);

    // And when the channel is taken off the radio.
    unawaited(tracking.turnOn(toHex(_teamKey)));
    await app.settle(12);
    await app.run(() => app.sync.leaveChannel(2));
    unawaited(tracking.check());
    await app.settle(12);
    expect(find.text(l10n.teamTrackingEndedChannel), findsOneWidget);
    await app.close();
  });

  testWidgets('waits for a position, and remembers how often', (tester) async {
    tall(tester);
    phone = null;
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const TeamTrackingScreen(),
      prepare: (radio) {
        withTeam(radio);
        radio.channels
          ..[0] = ('Public', publicChannelSecret)
          ..[1] = ('#trail', hashtagSecret('#trail'));
      },
      overrides: seams(),
    );
    expect(find.text(l10n.teamTrackingMinutes(15)), findsOneWidget);
    await app.tap(find.byType(DropdownButtonFormField<int>));
    for (final minutes in [10, 15, 30, 60]) {
      expect(find.text(l10n.teamTrackingMinutes(minutes)), findsWidgets);
    }
    await app.tap(find.text(l10n.teamTrackingMinutes(30)).last);
    expect(await app.run(() => app.store.setting(teamIntervalSetting)), '30');
    expect(find.text(l10n.teamTrackingMinutes(30)), findsOneWidget);

    // Only the team channel is offered: it is the one already chosen.
    await app.tap(find.byKey(const Key('team-tracking-switch')));
    await app.settle(12);
    expect(app.radio.sentTexts, isEmpty);
    expect(find.text(l10n.teamTrackingWaiting), findsOneWidget);
    expect(
      container(tester).read(teamTrackingProvider).requireValue.channelKey,
      toHex(_teamKey),
    );
    await app.close();
  });

  testWidgets('cannot be switched on without a private channel or a radio', (
    tester,
  ) async {
    tall(tester);
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const TeamTrackingScreen(),
      prepare: (radio) => radio.channels
        ..[0] = ('Public', publicChannelSecret)
        ..[1] = ('#trail', hashtagSecret('#trail')),
      overrides: seams(),
    );
    expect(find.text(l10n.teamTrackingNoChannels), findsOneWidget);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const Key('team-tracking-switch')))
          .onChanged,
      isNull,
    );
    await app.setConnected(false);
    expect(find.text(l10n.connectARadioToUseThis), findsOneWidget);
    await app.close();
  });

  testWidgets('lists the team, with old positions marked', (tester) async {
    tall(tester);
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const TeamTrackingScreen(),
      prepare: withTeam,
      overrides: seams(),
      before: (app) async {
        await heard(
          app,
          'Sam: m:46.00100,8.00200|Sam|t',
          const Duration(minutes: 5),
        );
        await heard(
          app,
          'Ridge Relay: m:46.01000,8.02000|Ridge Relay|t',
          const Duration(minutes: 50),
        );
        await heard(app, 'Sam: on my way', const Duration(minutes: 4));
      },
    );
    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('Ridge Relay'), findsOneWidget);
    expect(
      find.text('${ago(const Duration(minutes: 5))}\n46.00100, 8.00200'),
      findsOneWidget,
    );
    expect(
      find.text(
        '${l10n.teamPinOld(ago(const Duration(minutes: 50)))}\n'
        '46.01000, 8.02000',
      ),
      findsOneWidget,
    );
    double opacity(String name) => tester
        .widget<Opacity>(
          find.ancestor(of: find.text(name), matching: find.byType(Opacity)),
        )
        .opacity;
    expect(opacity('Sam'), 1);
    expect(opacity('Ridge Relay'), lessThan(1));
    await app.close();
  });

  testWidgets('the map layer shows pins with name and age, and can be hidden', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (app) => Scaffold(
        body: FlutterMap(
          options: const MapOptions(
            initialCenter: LatLng(46.005, 8.01),
            initialZoom: 13,
          ),
          children: [TeamLayer(radioKey: app.radioKey)],
        ),
      ),
      prepare: withTeam,
      overrides: seams(),
      before: (app) async {
        await heard(
          app,
          'Sam: m:46.00000,8.00000|Sam|t',
          const Duration(minutes: 20),
        );
        await heard(
          app,
          'Sam: m:46.00100,8.00200|Sam|t',
          const Duration(minutes: 5),
        );
        await heard(
          app,
          'Ridge Relay: m:46.01000,8.02000|Ridge Relay|t',
          const Duration(minutes: 50),
        );
      },
    );
    final pins = tester.widgetList<TeamPin>(find.byType(TeamPin)).toList();
    expect(
      [for (final p in pins) (p.name, p.stale)],
      [('Ridge Relay', true), ('Sam', false)],
    );
    expect(
      find.bySemanticsLabel(
        l10n.teamPinLabel('Sam', ago(const Duration(minutes: 5))),
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        l10n.teamPinLabel(
          'Ridge Relay',
          l10n.teamPinOld(ago(const Duration(minutes: 50))),
        ),
      ),
      findsOneWidget,
    );
    // Sam's two positions are joined by a dashed line.
    final lines = tester
        .widget<PolylineLayer>(find.byType(PolylineLayer))
        .polylines;
    expect(lines.single.points, const [LatLng(46, 8), LatLng(46.001, 8.002)]);
    expect(lines.single.pattern.segments, isNotNull);

    await app.run(() => setTeamLayer(app.store, false));
    expect(find.byType(TeamPin), findsNothing);
    expect(find.byType(PolylineLayer), findsNothing);
    await app.close();
  });

  testWidgets('a chat shows a shared position as one short line', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const ConversationScreen(
        thread: 'c:2',
        title: 'Ridge team',
        isChannel: true,
      ),
      prepare: withTeam,
      overrides: seams(),
      before: (app) async {
        await heard(
          app,
          'Sam: m:46.00100,8.00200|Sam|t',
          const Duration(minutes: 5),
        );
        await heard(app, 'Sam: m:46.5,8.5|camp', const Duration(minutes: 4));
      },
    );
    expect(
      find.text('${l10n.teamPositionShared} · 46.00100, 8.00200'),
      findsOneWidget,
    );
    expect(find.byType(TeamPositionLine), findsOneWidget);
    expect(find.textContaining('|Sam|t'), findsNothing);
    await app.close();
  });
}
