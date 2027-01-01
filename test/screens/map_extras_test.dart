// The map's filters, what holding it offers, places shared in chats, calls
// for help, guesses and looks.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/map_view.dart';
import 'package:notoryx_core/app/mesh_links.dart' show publicChannelSecret;
import 'package:notoryx_core/app/place_post.dart';
import 'package:notoryx_core/app/places.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/zone_alerts.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/node_page.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/map_list_screen.dart';
import 'package:notoryx_core/screens/map_look.dart';
import 'package:notoryx_core/screens/map_tab.dart';
import 'package:notoryx_core/screens/places_screen.dart';
import 'package:notoryx_core/screens/zone_alerts_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

void main() {
  // A little before now, so that nothing heard looks older than it is.
  int secondsAgo(Duration ago) =>
      DateTime.now().subtract(ago).millisecondsSinceEpoch ~/ 1000;

  Future<ConnectedApp> open(
    WidgetTester tester, {
    Widget Function(ConnectedApp app)? home,
    Future<void> Function(ConnectedApp app)? before,
    List<List<int>> extra = const [],
    int policy = 0,
  }) => ConnectedApp.open(
    tester,
    home: home ?? (app) => Scaffold(body: MapTab(radioKey: app.radioKey)),
    prepare: (radio) {
      radio
        ..locationPolicy = policy
        ..latitude = 35.20
        ..longitude = -80.80
        ..contacts.addAll([
          contactFrame(
            'Ridge Relay',
            keyByte: 2,
            type: NodeType.repeater,
            latitude: 35.25,
            longitude: -80.75,
            lastModified: 11,
            lastAdvert: secondsAgo(const Duration(minutes: 5)),
          ),
          contactFrame(
            'Sam',
            keyByte: 3,
            latitude: 35.15,
            longitude: -80.85,
            lastModified: 12,
            lastAdvert: secondsAgo(const Duration(days: 20)),
          ),
          contactFrame(
            'Kim',
            keyByte: 9,
            lastModified: 13,
            lastAdvert: secondsAgo(Duration.zero),
          ),
          ...extra,
        ]);
    },
    before: before,
    overrides: [
      mapTilesProvider.overrideWithValue(null),
      phonePositionProvider.overrideWithValue(() async => null),
    ],
  );

  Future<void> heard(ConnectedApp app, String text) => app.store.saveIncoming(
    app.radioKey,
    channelPost(text, secondsAgo(Duration.zero), slot: 1),
  );

  ProviderContainer container(WidgetTester tester) => ProviderScope.containerOf(
    tester.element(find.byType(Scaffold).first),
    listen: false,
  );

  /// Holds the map somewhere with nothing on it.
  Future<void> hold(WidgetTester tester, ConnectedApp app) async {
    await tester.longPressAt(const Offset(200, 500));
    await app.settle();
    expect(find.text('This place'), findsOneWidget);
  }

  Finder relay() => find.bySemanticsLabel('Ridge Relay');
  Finder sam() => find.bySemanticsLabel(RegExp('^Sam'));

  group('filters', () {
    testWidgets('hide by kind, say how many, and show all again', (
      tester,
    ) async {
      final app = await open(tester);
      expect(relay(), findsOneWidget);
      expect(sam(), findsOneWidget);
      expect(find.byKey(const Key('map-node-count')), findsNothing);

      await app.tap(find.byKey(const Key('map-nodes')));
      await app.tap(find.byKey(const Key('map-filter-repeaters')));
      expect(
        find.text('Shown: 1 · Hidden: 1 · Repeaters: 0'),
        findsNWidgets(2),
      );
      await tester.tapAt(const Offset(10, 10));
      await app.settle();
      expect(relay(), findsNothing);
      expect(sam(), findsOneWidget);
      expect(
        find.bySemanticsLabel('Choose which nodes show. A filter is on'),
        findsOneWidget,
      );

      await app.tap(find.byKey(const Key('map-show-all')));
      expect(relay(), findsOneWidget);
      expect(find.byKey(const Key('map-node-count')), findsNothing);
      await app.close();
    });

    testWidgets('by last heard and by the start of a key', (tester) async {
      final app = await open(tester);
      await app.tap(find.byKey(const Key('map-nodes')));
      await app.tap(find.byKey(const Key('map-heard-hour')));
      expect(find.textContaining('Shown: 1 · Hidden: 1'), findsNWidgets(2));
      await app.tap(find.byKey(const Key('map-heard-any')));
      final key = find.byKey(const Key('map-filter-key'));
      await tester.ensureVisible(key);
      await tester.enterText(key, 'xyz');
      await app.settle();
      expect(find.textContaining('only has the digits'), findsOneWidget);
      expect(find.textContaining('Shown: 2 · Hidden: 0'), findsOneWidget);
      await tester.enterText(key, '03');
      await app.settle();
      expect(find.textContaining('only has the digits'), findsNothing);
      expect(find.textContaining('Shown: 1 · Hidden: 1'), findsNWidgets(2));
      await app.close();
    });

    testWidgets('repeaters with the same short ID get a mark', (tester) async {
      // Its key starts like the other one's and then goes its own way.
      final twin = contactFrame(
        'Camp Relay',
        keyByte: 2,
        type: NodeType.repeater,
        latitude: 35.10,
        longitude: -80.70,
        lastModified: 14,
        lastAdvert: secondsAgo(Duration.zero),
      )..[5] = 9;
      final app = await open(tester, extra: [twin]);
      expect(find.text('Shared ID 02'), findsNothing);
      await app.tap(find.byKey(const Key('map-nodes')));
      final ids = find.byKey(const Key('map-filter-ids'));
      await tester.scrollUntilVisible(
        ids,
        100,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('map-filter-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pump();
      await app.tap(ids);
      await tester.tapAt(const Offset(10, 10));
      await app.settle();
      expect(find.text('Shared ID 02'), findsNWidgets(2));
      expect(
        find.bySemanticsLabel('Ridge Relay, Shared ID 02'),
        findsOneWidget,
      );
      expect(sam(), findsOneWidget);
      await app.close();
    });

    testWidgets('a hidden node is still found, and says that it is hidden', (
      tester,
    ) async {
      final app = await open(
        tester,
        before: (app) =>
            app.store.saveSetting('map.filter', '{"repeaters":false}'),
      );
      expect(relay(), findsNothing);
      await app.tap(find.byKey(const Key('map-search')));
      expect(find.text('Repeater · Hidden by a filter'), findsOneWidget);
      await app.tap(find.text('Ridge Relay'));
      expect(find.text('Hidden by a filter'), findsOneWidget);
      expect(find.text('35.25000, -80.75000'), findsOneWidget);
      await app.tap(find.byTooltip('Back'));
      await app.settle();
      expect(relay(), findsOneWidget);
      await app.close();
    });

    testWidgets('someone who called for help is never hidden', (tester) async {
      final app = await open(
        tester,
        before: (app) async {
          await app.store.saveSetting(
            'map.filter',
            '{"people":false,"repeaters":false}',
          );
          await heard(app, 'Sam: MECP/0/M01 35.17000,-80.82000');
        },
      );
      expect(relay(), findsNothing);
      expect(sam(), findsOneWidget);
      final pin = find.bySemanticsLabel('Call for help from Sam');
      expect(pin, findsOneWidget);
      await app.tap(pin);
      expect(find.text('35.17000, -80.82000'), findsOneWidget);
      await app.close();
    });

    testWidgets('the pin stays when the next call has no position', (
      tester,
    ) async {
      final app = await open(
        tester,
        before: (app) async {
          await heard(app, 'Sam: SOS 35.17000,-80.82000');
          await heard(app, 'Sam: SOS Position unknown.');
        },
      );
      await app.tap(find.bySemanticsLabel('Call for help from Sam'));
      expect(find.text('SOS Position unknown.'), findsOneWidget);
      expect(find.text('35.17000, -80.82000'), findsOneWidget);
      expect(find.textContaining('last position '), findsOneWidget);
      await app.close();
    });

    testWidgets('a hidden guess is counted and found', (tester) async {
      final app = await open(
        tester,
        before: (app) async {
          final now = DateTime.now().millisecondsSinceEpoch;
          await app.store.saveSetting('map.view.guesses', '1');
          await app.store.saveSetting('map.filter', '{"people":false}');
          await app.store.saveSetting(
            'map.nearest_hops:${app.radioKey}',
            '{"${'09' * 32}":{"02":$now}}',
          );
        },
      );
      expect(find.text('Shown: 1 · Hidden: 2 · Repeaters: 1'), findsOneWidget);
      await app.tap(find.byKey(const Key('map-search')));
      expect(find.text('Person · Hidden by a filter · Guess'), findsOneWidget);
      await app.tap(find.text('Kim'));
      expect(find.text('Hidden by a filter'), findsOneWidget);
      expect(find.textContaining('Guess ~35.2'), findsOneWidget);
      await app.tap(find.byTooltip('Back'));
      await app.settle();
      expect(find.bySemanticsLabel('Kim, Guess'), findsOneWidget);
      await app.close();
    });

    testWidgets('the list on its own page has the same filter', (tester) async {
      final app = await open(
        tester,
        home: (app) => MapListScreen(radioKey: app.radioKey),
        before: (app) =>
            app.store.saveSetting('map.filter', '{"repeaters":false}'),
      );
      expect(find.text('Sam'), findsOneWidget);
      expect(find.text('Ridge Relay'), findsNothing);
      await app.tap(find.byKey(const Key('map-show-all')));
      expect(find.text('Ridge Relay'), findsOneWidget);
      await app.close();
    });

    testWidgets('under the cover they are as new', (tester) async {
      final app = await open(
        tester,
        before: (app) async {
          await app.store.saveSetting('map.filter', '{"heard":"hour"}');
          await app.store.saveSetting('map.view.guesses', '1');
        },
      );
      container(tester).read(coverModeProvider.notifier).raise();
      await app.settle();
      await app.tap(find.byKey(const Key('map-nodes')));
      final any = tester.widget<ChoiceChip>(
        find.byKey(const Key('map-heard-any')),
      );
      expect(any.selected, isTrue);
      expect(find.byKey(const Key('map-guesses')), findsNothing);
      await app.tap(find.byKey(const Key('map-filter-repeaters')));
      final saved = await app.run(() => app.store.setting('map.filter'));
      expect(saved, '{"heard":"hour"}');
      await app.close();
    });
  });

  group('holding the map', () {
    testWidgets('shares the place under a name in a chat', (tester) async {
      final app = await open(tester);
      await hold(tester, app);
      await app.tap(find.byKey(const Key('map-place-share')));
      await tester.enterText(
        find.byKey(const Key('map-place-name')),
        'Ridge camp',
      );
      await app.tap(find.byKey(const Key('map-place-next')));
      await app.tap(find.text('Alice'));
      final place = parsePlacePost(app.radio.sentTexts.single)!;
      expect(place.label, 'Ridge camp');
      expect(find.text('Sent to Alice.'), findsOneWidget);
      await app.close();
    });

    testWidgets('asks before a channel that anyone can read', (tester) async {
      final app = await open(
        tester,
        before: (app) async {
          // The well known key, so that everyone has it.
          await app.store.saveChannels(app.radioKey, [
            ChannelInfo(index: 0, name: 'Public', secret: publicChannelSecret),
          ]);
        },
      );
      await hold(tester, app);
      await app.tap(find.byKey(const Key('map-place-share')));
      await app.tap(find.byKey(const Key('map-place-next')));
      await app.tap(find.text('Public'));
      expect(find.text('Anyone can read this'), findsOneWidget);
      await app.tap(find.text('Cancel'));
      expect(app.radio.sentTexts, isEmpty);
      await app.close();
    });

    testWidgets('a place waits behind a call for help', (tester) async {
      final app = await open(tester);
      final calling = container(tester).read(callingForHelpProvider);
      final call = Completer<void>();
      final made = calling.during(
        SafetyCall.values.first,
        DateTime.now,
        () => call.future,
      );
      await hold(tester, app);
      await app.tap(find.byKey(const Key('map-place-share')));
      await app.tap(find.byKey(const Key('map-place-next')));
      await app.tap(find.text('Alice'));
      expect(app.radio.sentTexts, isEmpty);
      call.complete();
      await made;
      await app.settle(20);
      expect(app.radio.sentTexts, hasLength(1));
      await app.close();
    });

    testWidgets('sets the radio’s position after showing both', (tester) async {
      final app = await open(tester);
      app.radio.customSettings['gps'] = '1';
      await hold(tester, app);
      await app.tap(find.byKey(const Key('map-place-radio')));
      expect(
        find.textContaining('Now: 35.20000, -80.80000\nNew: '),
        findsOneWidget,
      );
      expect(find.textContaining('GPS is on'), findsOneWidget);
      expect(app.radio.latitude, 35.20);
      await app.tap(find.byKey(const Key('map-set-radio')));
      expect(app.radio.latitude, isNot(35.20));
      expect(find.text('The radio’s position is set.'), findsOneWidget);
      await app.close();
    });

    testWidgets('warns whenever the position could be shared', (tester) async {
      for (final policy in [0, 1, 2]) {
        final app = await open(tester, policy: policy);
        await hold(tester, app);
        await app.tap(find.byKey(const Key('map-place-radio')));
        expect(
          find.textContaining('Your radio shares its position'),
          policy == 0 ? findsNothing : findsOneWidget,
          reason: '$policy',
        );
        await app.close();
      }
    });

    testWidgets('sets nothing with the radio away', (tester) async {
      final app = await open(tester);
      await app.setConnected(false);
      await hold(tester, app);
      await app.tap(find.byKey(const Key('map-place-radio')));
      expect(find.text('Connect to the radio first.'), findsOneWidget);
      expect(app.radio.latitude, 35.20);
      await app.close();
    });

    testWidgets('the middle of the map works without holding', (tester) async {
      final app = await open(tester);
      await app.tap(find.byKey(const Key('map-options')));
      await app.tap(find.byKey(const Key('map-here')));
      expect(find.text('This place'), findsOneWidget);
      await app.tap(find.byKey(const Key('map-place-copy')));
      expect(find.text('MGRS'), findsOneWidget);
      await app.close();
    });

    testWidgets('the cover leaves out sharing and the radio', (tester) async {
      final app = await open(tester);
      container(tester).read(coverModeProvider.notifier).raise();
      await app.settle();
      await hold(tester, app);
      expect(find.byKey(const Key('map-place-copy')), findsOneWidget);
      for (final hidden in ['share', 'save', 'radio', 'alert']) {
        expect(find.byKey(Key('map-place-$hidden')), findsNothing);
      }
      await app.close();
    });

    testWidgets('adds a zone around the place', (tester) async {
      final app = await open(tester);
      await hold(tester, app);
      await app.tap(find.byKey(const Key('map-place-alert')));
      await tester.enterText(find.byKey(const Key('zone-name')), 'Camp');
      await app.tap(find.byKey(const Key('zone-save')));
      final saved = ZoneSettings.decode(
        await app.run(() => app.store.setting(ZoneSettings.key)),
      );
      expect(saved.zones.single.name, 'Camp');
      expect(saved.enabled, isTrue);
      await app.close();
    });
  });

  group('shared places', () {
    const camp = 'Sam: m:35.170000,-80.820000|Ridge camp|poi';

    testWidgets('a pin opens its card, and can be removed and brought back', (
      tester,
    ) async {
      final app = await open(tester, before: (app) => heard(app, camp));
      final pin = find.bySemanticsLabel('Ridge camp');
      expect(pin, findsOneWidget);
      await app.tap(pin);
      expect(find.textContaining('Sam in #trail'), findsOneWidget);
      expect(find.text('The sender’s name isn’t proven.'), findsOneWidget);
      expect(find.text('35.17000, -80.82000'), findsOneWidget);
      await app.tap(find.byKey(const Key('shared-place-remove')));
      expect(pin, findsNothing);
      await app.tap(find.text('Undo'));
      expect(pin, findsOneWidget);
      await app.close();
    });

    testWidgets('a chat shows its name, not how it was sent', (tester) async {
      final app = await open(
        tester,
        home: (_) => ConversationScreen(
          thread: Threads.channel(1),
          title: '#trail',
          isChannel: true,
        ),
        before: (app) => heard(app, camp),
      );
      expect(find.textContaining('Ridge camp'), findsOneWidget);
      expect(find.textContaining('|poi'), findsNothing);
      await app.close();
    });

    testWidgets('a chat shows all of one that holds a call for help', (
      tester,
    ) async {
      final app = await open(
        tester,
        home: (_) => ConversationScreen(
          thread: Threads.channel(1),
          title: '#trail',
          isChannel: true,
        ),
        before: (app) async {
          await heard(app, 'Sam: m:46.5,8.25|Camp|SOS broken leg');
          await heard(app, 'Kim: m:46.5,8.25|Kim|t SOS lost');
        },
      );
      expect(
        find.textContaining('SOS broken leg', findRichText: true),
        findsWidgets,
      );
      expect(find.textContaining('SOS lost', findRichText: true), findsWidgets);
      await app.close();
    });

    testWidgets('can be turned off, and none show under the cover', (
      tester,
    ) async {
      final app = await open(tester, before: (app) => heard(app, camp));
      final pin = find.bySemanticsLabel('Ridge camp');
      await app.tap(find.byKey(const Key('map-options')));
      await app.tap(find.byKey(const Key('map-shared-places')));
      expect(pin, findsNothing);
      await app.run(() => app.store.removeSetting('map.sharedPlaces'));
      expect(pin, findsOneWidget);
      container(tester).read(coverModeProvider.notifier).raise();
      await app.settle();
      expect(pin, findsNothing);
      await app.close();
    });
  });

  testWidgets('names stand beside the markers only when zoomed in', (
    tester,
  ) async {
    final app = await open(tester);
    final name = find.byKey(ValueKey('map-name-${'02' * 32}'));
    expect(name, findsNothing);
    await app.tap(find.byKey(const Key('map-search')));
    await app.tap(find.text('Ridge Relay'));
    expect(name, findsOneWidget);
    await app.run(() => setMapNames(app.store, false));
    expect(name, findsNothing);
    await app.close();
  });

  testWidgets('a guess says that it is one and shows no position', (
    tester,
  ) async {
    final app = await open(
      tester,
      home: (app) => MapListScreen(radioKey: app.radioKey),
      before: (app) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        await app.store.saveSetting(
          'map.nearest_hops:${app.radioKey}',
          '{"${'09' * 32}":{"02":$now}}',
        );
      },
    );
    // Off until it's turned on.
    expect(find.text('Kim'), findsNothing);
    await app.run(() => setMapGuesses(app.store, true));
    expect(find.text('Kim'), findsOneWidget);
    expect(find.textContaining('Guess ~35.2'), findsOneWidget);
    expect(find.textContaining('Seen near Ridge Relay'), findsOneWidget);
    await app.tap(find.text('Kim'));
    await app.settle(); // until the page covers the list
    expect(find.byType(NodePage), findsOneWidget);
    expect(find.textContaining('Guess ~35.2'), findsOneWidget);
    expect(find.byIcon(Icons.navigation_outlined), findsNothing);
    await app.close();
  });

  testWidgets('the map is dark with the theme, always or never', (
    tester,
  ) async {
    final app = await open(
      tester,
      home: (_) => Column(
        children: [
          const MapLook(tiles: Text('light')),
          Theme(
            data: ThemeData.dark(),
            child: const MapLook(tiles: Text('dark')),
          ),
        ],
      ),
    );
    Finder darkened(String text) => find.ancestor(
      of: find.text(text),
      matching: find.byType(ColorFiltered),
    );
    expect(darkened('light'), findsNothing);
    expect(darkened('dark'), findsOneWidget);
    await app.run(() => setMapDark(app.store, MapDark.always));
    expect(darkened('light'), findsOneWidget);
    await app.run(() => setMapDark(app.store, MapDark.never));
    expect(darkened('dark'), findsNothing);
    await app.close();
  });

  group('zone alerts', () {
    Future<void> kept(ConnectedApp app) => PlacesEditor(app.store).addAll(
      waypoints: [
        for (var i = 1; i <= 9; i++)
          Waypoint(name: 'Spring $i', latitude: 35 + i / 100, longitude: -80.8),
      ],
      routes: [
        PlaceRoute(
          name: 'Ridge walk',
          points: [PlacePoint(35.2, -80.8), PlacePoint(35.3, -80.8)],
        ),
      ],
    );

    testWidgets('a zone can go around a waypoint', (tester) async {
      final app = await open(
        tester,
        home: (_) => const ZoneAlertsScreen(),
        before: kept,
      );
      await app.tap(find.byKey(const Key('zone-add')));
      await app.tap(find.byKey(const Key('zone-centre')));
      await tester.enterText(
        find.byKey(const Key('zone-centre-search')),
        'spring 7',
      );
      await app.settle();
      await app.tap(find.text('Spring 7'));
      await tester.enterText(find.byKey(const Key('zone-name')), 'Water');
      await app.tap(find.byKey(const Key('zone-save')));
      final saved = ZoneSettings.decode(
        await app.run(() => app.store.setting(ZoneSettings.key)),
      );
      expect(saved.zones.single.lat, closeTo(35.07, 1e-9));
      await app.close();
    });

    testWidgets('a waypoint’s menu can add one', (tester) async {
      final app = await open(
        tester,
        home: (_) => const PlacesScreen(),
        before: kept,
      );
      await app.tap(find.text('Spring 3'));
      await app.tap(find.byKey(const ValueKey('waypoint-zone')));
      await app.tap(find.byKey(const Key('zone-save')));
      final zone = ZoneSettings.decode(
        await app.run(() => app.store.setting(ZoneSettings.key)),
      ).zones.single;
      expect(zone.name, 'Spring 3');
      expect(zone.lat, closeTo(35.03, 1e-9));
      await app.close();
    });

    testWidgets('a route is watched, and a deleted one says so', (
      tester,
    ) async {
      final app = await open(
        tester,
        home: (_) => const ZoneAlertsScreen(),
        before: kept,
      );
      await app.scrollTo(find.byKey(const ValueKey('trail-track-null')));
      await app.tap(find.byKey(const ValueKey('trail-track-null')));
      await app.tap(find.text('Ridge walk').last);
      final route = (await app.run(() => PlacesEditor(app.store).all()))
          .routes
          .single;
      final saved = ZoneSettings.decode(
        await app.run(() => app.store.setting(ZoneSettings.key)),
      );
      expect(saved.routeId, route.id);
      await app.run(() => PlacesEditor(app.store).removeRoute(route.id));
      await app.scrollTo(find.byKey(const Key('trail-route-gone')));
      expect(find.byKey(const Key('trail-route-gone')), findsOneWidget);
      await app.close();
    });
  });
}
