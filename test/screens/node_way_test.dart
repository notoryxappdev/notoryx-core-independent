// Picking how messages to one contact travel, and the region of a repeater.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/channel_regions.dart';
import 'package:notoryx_core/app/node_region.dart';
import 'package:notoryx_core/app/node_routes.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/route_screen.dart';
import 'package:notoryx_core/screens/server_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

final _alice = PublicKey(List.filled(32, 1));
final _tower = PublicKey(List.filled(32, 2));

void main() {
  Future<ConnectedApp> openRoute(WidgetTester tester) => ConnectedApp.open(
    tester,
    prepare: (radio) => radio.contacts.addAll([
      contactFrame(
        'Tower',
        keyByte: 2,
        type: NodeType.repeater,
        lastModified: 20,
      ),
    ]),
    home: (app) => Builder(
      builder: (context) => TextButton(
        onPressed: () async {
          final row = await app.store.contact(app.radioKey, _alice.hex);
          if (!context.mounted) return;
          await Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => RouteScreen(contact: row!)),
          );
        },
        child: const Text('go'),
      ),
    ),
  );

  testWidgets('a route is typed, kept, and followed when another is picked', (
    tester,
  ) async {
    final app = await openRoute(tester);
    await app.tap(find.text('go'));
    Future<NodeRoute> chosen() =>
        app.run(() => nodeRoute(app.store, app.radioKey, _alice.hex));

    final keep = find.byKey(const ValueKey('way-keep'));
    await app.scrollTo(keep);
    // No route yet, so there is nothing to keep.
    await app.tap(keep);
    expect((await chosen()).mode, RouteMode.automatic);

    Future<void> type(String ids) async {
      await app.scrollTo(find.text('Build your own route'));
      await app.tap(find.text('Build your own route'));
      await app.scrollTo(find.byKey(const ValueKey('route-type-ids')));
      await app.tap(find.byKey(const ValueKey('route-type-ids')));
      await tester.enterText(find.byKey(const ValueKey('route-ids')), ids);
      await app.settle(2);
      await app.tap(find.text('OK'));
      final use = find.widgetWithText(FilledButton, 'Use this route');
      await app.scrollTo(use);
      await app.tap(use);
      await tester.pump(const Duration(seconds: 5));
      await tester.drag(find.byType(ListView), const Offset(0, 4000));
      await app.settle(4);
    }

    await type('02, a7');
    await app.scrollTo(keep);
    await app.tap(keep);
    expect((await chosen()).path, [0x02, 0xA7]);
    expect(find.textContaining('Only along: Tower → A7'), findsOneWidget);

    await type('02');
    expect((await chosen()).path, [0x02]);

    await app.scrollTo(find.byKey(const ValueKey('way-flood')));
    await app.tap(find.byKey(const ValueKey('way-flood')));
    expect((await chosen()).mode, RouteMode.flood);
    await app.close();
  });

  testWidgets('a repeater gets a region, and the login goes out in it', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      prepare: (radio) {
        radio.contacts.add(
          contactFrame(
            'Tower',
            keyByte: 2,
            type: NodeType.repeater,
            lastModified: 20,
          ),
        );
      },
      before: (app) => addMyRegion(app.store, 'ny'),
      home: (_) => ServerScreen(
        node: (
          publicKey: _tower.hex,
          name: 'Tower',
          type: NodeType.repeater,
          latitude: null,
          longitude: null,
          lastAdvert: 0,
          isContact: true,
          favourite: false,
          outPathLength: pathUnknown,
        ),
      ),
    );
    await app.tap(find.byKey(const ValueKey('uipg-settings')));
    expect(find.text('As the radio is set up'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('node-region')));
    await app.tap(find.byKey(const ValueKey('region-pick-ny')));
    expect(
      await app.run(() => nodeRegion(app.store, app.radioKey, _tower.hex)),
      'ny',
    );
    expect(find.text('ny'), findsOneWidget);
    await app.close();
  });

  testWidgets('a radio without regions shows no region to pick', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      prepare: (radio) {
        final answer = radio.link.onSend!;
        radio.link.onSend = (f) => f[0] == CommandCode.setFloodScope
            ? [errorFrame(RadioErrorCode.unsupportedCommand)]
            : answer(f);
      },
      home: (_) => ServerScreen(
        node: (
          publicKey: _tower.hex,
          name: 'Tower',
          type: NodeType.repeater,
          latitude: null,
          longitude: null,
          lastAdvert: 0,
          isContact: true,
          favourite: false,
          outPathLength: pathUnknown,
        ),
      ),
    );
    await app.tap(find.byKey(const ValueKey('uipg-settings')));
    expect(find.byKey(const ValueKey('node-region')), findsNothing);
    await app.close();
  });
}
