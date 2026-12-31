import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/tak_feed.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/tak_layer.dart';
import 'package:notoryx_core/screens/tak_screen.dart';
import 'package:notoryx_core/screens/tools_screen.dart';

import '../support/connected_app.dart';

class _Socket implements TakSocket {
  _Socket(this.port);

  final int port;
  final sent = <String>[];
  final arriving = StreamController<Uint8List>.broadcast();
  bool closed = false;

  @override
  Future<int> send(List<List<int>> datagrams, String host, int port) async {
    sent.addAll([for (final d in datagrams) '$host:$port ${utf8.decode(d)}']);
    return datagrams.length;
  }

  @override
  Stream<Uint8List> get datagrams => arriving.stream;

  @override
  bool join(String group) => false;

  @override
  void close() => closed = true;
}

class _NoTimer implements Timer {
  @override
  void cancel() {}

  @override
  bool get isActive => false;

  @override
  int get tick => 0;
}

String cot(String uid, String name, {double lat = 46.5, double lon = 7.25}) =>
    '<event version="2.0" uid="$uid" type="a-f-G-U-C" '
    'stale="2026-12-30T09:05:00Z"><point lat="$lat" lon="$lon"/>'
    '<detail><contact callsign="$name"/></detail></event>';

void main() {
  final now = DateTime.utc(2026, 12, 30, 9);

  group('the Share with TAK page', () {
    late List<_Socket> sockets;

    Future<ConnectedApp> open(
      WidgetTester tester, {
      Locale locale = const Locale('en'),
      double textScale = 1,
      Widget Function(ConnectedApp app)? home,
    }) {
      sockets = [];
      return ConnectedApp.open(
        tester,
        locale: locale,
        textScale: textScale,
        clock: () => now,
        prepare: (radio) => radio
          ..latitude = 46.1
          ..longitude = 7.1,
        overrides: [
          takSocketProvider.overrideWithValue((port) async {
            final socket = _Socket(port);
            sockets.add(socket);
            return socket;
          }),
          takTickerProvider.overrideWithValue((_, _) => _NoTimer()),
        ],
        home: home ?? (_) => const TakScreen(),
      );
    }

    bool switchOn(WidgetTester tester, String key) =>
        tester.widget<SwitchListTile>(find.byKey(Key(key))).value;

    bool fieldEnabled(WidgetTester tester, String key) =>
        tester.widget<TextField>(find.byKey(Key(key))).enabled ?? true;

    testWidgets('is off, with the usual address and ports', (tester) async {
      final app = await open(tester);
      expect(switchOn(tester, 'tak-send'), isFalse);
      expect(switchOn(tester, 'tak-show'), isFalse);
      expect(find.text('127.0.0.1'), findsOneWidget);
      expect(find.text('4242'), findsOneWidget);
      expect(find.text('6969'), findsOneWidget);
      expect(find.text('Off'), findsNWidgets(2));
      expect(sockets, isEmpty);
      await app.close();
    });

    testWidgets('asks before sending, and saying no leaves it off', (
      tester,
    ) async {
      final app = await open(tester);
      await app.tap(find.byKey(const Key('tak-send')));
      expect(find.text('Send positions outside the app?'), findsOneWidget);
      expect(find.textContaining('sent to 127.0.0.1:4242'), findsOneWidget);
      expect(find.textContaining('not encrypted'), findsOneWidget);
      await app.tap(find.text('Cancel'));
      expect(switchOn(tester, 'tak-send'), isFalse);
      expect(sockets, isEmpty);
      await app.close();
    });

    testWidgets('after a yes it sends, shows the count, and locks the fields', (
      tester,
    ) async {
      final app = await open(tester);
      await tester.enterText(find.byKey(const Key('tak-host')), 'tak.test');
      await tester.enterText(find.byKey(const Key('tak-port')), '8087');
      await app.tap(find.byKey(const Key('tak-send')));
      expect(find.textContaining('sent to tak.test:8087'), findsOneWidget);
      await app.tap(find.byKey(const Key('tak-agree')));
      expect(switchOn(tester, 'tak-send'), isTrue);
      expect(sockets.single.sent.single, startsWith('tak.test:8087 <?xml'));
      final time = TimeOfDay.fromDateTime(now.toLocal())
          .format(tester.element(find.byType(TakScreen)));
      expect(find.text('Positions sent at $time: 1'), findsOneWidget);
      expect(fieldEnabled(tester, 'tak-host'), isFalse);
      expect(fieldEnabled(tester, 'tak-port'), isFalse);
      expect(
        find.text('Turn the switch off to change this.'),
        findsNWidgets(2),
      );
      // It is saved, so it is still on after a restart.
      final saved = TakConfig.fromJson(
        await app.run(() => app.store.setting(takSetting)),
      );
      expect(saved.enabled, isTrue);
      expect(saved.host, 'tak.test');
      expect(saved.port, 8087);

      // Off again needs no question, and frees the fields.
      await app.tap(find.byKey(const Key('tak-send')));
      expect(find.byType(AlertDialog), findsNothing);
      expect(switchOn(tester, 'tak-send'), isFalse);
      expect(sockets.single.closed, isTrue);
      expect(fieldEnabled(tester, 'tak-host'), isTrue);
      await app.close();
    });

    testWidgets('says it waits when there is no radio', (tester) async {
      final app = await open(tester);
      await app.tap(find.byKey(const Key('tak-send')));
      await app.tap(find.byKey(const Key('tak-agree')));
      await app.setConnected(false);
      expect(find.text('On. Waiting for a radio.'), findsOneWidget);
      expect(sockets.single.closed, isTrue);
      await app.close();
    });

    testWidgets('won’t turn on without an address or with a bad port', (
      tester,
    ) async {
      final app = await open(tester);
      await tester.enterText(find.byKey(const Key('tak-port')), '70000');
      await app.tap(find.byKey(const Key('tak-send')));
      expect(find.text('Enter a port from 1 to 65535.'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.enterText(find.byKey(const Key('tak-port')), '4242');
      await tester.enterText(find.byKey(const Key('tak-host')), '  ');
      await app.tap(find.byKey(const Key('tak-send')));
      expect(find.text('Enter an address first.'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(switchOn(tester, 'tak-send'), isFalse);

      await tester.enterText(find.byKey(const Key('tak-listen-port')), '0');
      await app.scrollTo(find.byKey(const Key('tak-show')));
      await tester.pump();
      await app.tap(find.byKey(const Key('tak-show')));
      expect(switchOn(tester, 'tak-show'), isFalse);
      expect(sockets, isEmpty);
      await app.close();
    });

    testWidgets('listening shows the port, the count and a group that failed', (
      tester,
    ) async {
      final app = await open(tester);
      await tester.enterText(find.byKey(const Key('tak-listen-port')), '7001');
      await app.tap(find.byKey(const Key('tak-show')));
      expect(switchOn(tester, 'tak-show'), isTrue);
      expect(sockets.single.port, 7001);
      expect(
        find.textContaining('Listening on port 7001. Positions on the map: 0'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Couldn’t join the group 239.2.3.1'),
        findsOneWidget,
      );
      expect(fieldEnabled(tester, 'tak-listen-port'), isFalse);
      expect(
        tester
            .widget<SwitchListTile>(find.byKey(const Key('tak-group')))
            .onChanged,
        isNull,
      );
      sockets.single.arriving.add(utf8.encode(cot('UNIT-1', 'Kim')));
      await app.settle(3);
      expect(
        find.textContaining('Listening on port 7001. Positions on the map: 1'),
        findsOneWidget,
      );
      await app.tap(find.byKey(const Key('tak-show')));
      expect(sockets.single.closed, isTrue);
      expect(find.text('Off'), findsNWidgets(2));
      await app.close();
    });

    testWidgets('fits in German with large text', (tester) async {
      final app = await open(tester, locale: const Locale('de'), textScale: 2);
      expect(find.text('Mit TAK teilen'), findsWidgets);
      await app.tap(find.byKey(const Key('tak-send')));
      expect(find.text('Einschalten'), findsOneWidget);
      await app.tap(find.byKey(const Key('tak-agree')));
      expect(switchOn(tester, 'tak-send'), isTrue);
      expect(tester.takeException(), isNull);
      await app.close();
    });

    testWidgets('is reached from Tools without a radio', (tester) async {
      final tool = allTools.singleWhere((t) => t.id == 'tak');
      expect(tool.section, ToolSection.network);
      expect(tool.needsRadio, isFalse);
      final app = await open(tester, home: (_) => const ToolsScreen());
      await tester.enterText(find.byKey(const ValueKey('tools-search')), 'TAK');
      await app.settle(2);
      await app.tap(find.byKey(const ValueKey('tool-tak')));
      expect(find.byType(TakScreen), findsOneWidget);
      await app.close();
    });
  });

  group('the TAK layer', () {
    Future<ProviderContainer> pumpMap(WidgetTester tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: FlutterMap(
                options: const MapOptions(
                  initialCenter: LatLng(46.5, 7.25),
                  initialZoom: 12,
                ),
                children: const [TakLayer()],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return container;
    }

    void take(ProviderContainer container, String xml) =>
        container.read(takHeardProvider.notifier).take(utf8.encode(xml), now);

    testWidgets('draws nothing under the cover', (tester) async {
      final container = await pumpMap(tester);
      take(container, cot('UNIT-1', 'Kim'));
      await tester.pump();
      expect(find.text('Kim'), findsOneWidget);
      container.read(coverModeProvider.notifier).raise();
      await tester.pump();
      expect(find.byType(TakMarker), findsNothing);
      expect(find.text('Kim'), findsNothing);
      // Nothing was forgotten: it is back with the real PIN.
      container.read(coverModeProvider.notifier).drop();
      await tester.pump();
      expect(find.text('Kim'), findsOneWidget);
    });

    testWidgets('draws nothing until a position comes', (tester) async {
      await pumpMap(tester);
      expect(find.byType(TakMarker), findsNothing);
      expect(find.byType(MarkerLayer), findsNothing);
    });

    testWidgets(
      'shows each position with its callsign, in a shape of its own',
      (tester) async {
        final handle = tester.ensureSemantics();
        final container = await pumpMap(tester);
        take(container, cot('UNIT-1', 'Kim'));
        take(container, cot('UNIT-2', 'Lee', lat: 46.51, lon: 7.27));
        take(container, cot('MESHCORE-0102030405060708', 'Base'));
        // The map gets what came in a burst a second later.
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(TakMarker), findsNWidgets(2));
        expect(find.text('Kim'), findsOneWidget);
        expect(find.text('Lee'), findsOneWidget);
        expect(find.text('Base'), findsNothing);
        // A diamond: a square turned on its corner.
        expect(
          find.descendant(
            of: find.byType(TakMarker),
            matching: find.byType(Transform),
          ),
          findsWidgets,
        );
        expect(find.bySemanticsLabel('TAK position: Kim'), findsOneWidget);
        final target = tester.getSize(
          find
              .descendant(
                of: find.byType(TakMarker).first,
                matching: find.byType(GestureDetector),
              )
              .first,
        );
        expect(target.width, greaterThanOrEqualTo(44));
        expect(target.height, greaterThanOrEqualTo(44));
        handle.dispose();
      },
    );

    testWidgets('a tap tells what is known, and that nobody checked it', (
      tester,
    ) async {
      final container = await pumpMap(tester);
      take(container, cot('UNIT-1', 'Kim'));
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(TakMarker),
          matching: find.byType(GestureDetector),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tak-contact')), findsOneWidget);
      expect(find.text('From TAK, sender not verified'), findsOneWidget);
      expect(find.text('Type: a-f-G-U-C'), findsOneWidget);
      expect(find.text('Position: 46.500000, 7.250000'), findsOneWidget);
      expect(find.textContaining('Valid until'), findsOneWidget);
    });

    testWidgets('a position that ran out leaves the map', (tester) async {
      final container = await pumpMap(tester);
      take(container, cot('UNIT-1', 'Kim'));
      await tester.pump();
      expect(find.byType(TakMarker), findsOneWidget);
      container
          .read(takHeardProvider.notifier)
          .prune(now.add(const Duration(minutes: 6)));
      await tester.pump();
      expect(find.byType(TakMarker), findsNothing);
    });
  });
}
