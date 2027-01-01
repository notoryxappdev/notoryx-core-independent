// "Reset route" on a contact with a kept route lets go of that route too, or
// the next message would bring it back.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/node_routes.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/delivery_help.dart';
import 'package:notoryx_core/screens/route_screen.dart';

import '../support/connected_app.dart';

final _alice = PublicKey(List.filled(32, 1));

void main() {
  late Contact contact;
  late Message message;

  Future<ConnectedApp> open(WidgetTester tester, Widget Function() home) =>
      ConnectedApp.open(
        tester,
        before: (app) async {
          await app.sync.setRoute(_alice, [7], hashBytes: 1);
          await setNodeRoute(
            app.store,
            app.radioKey,
            _alice.hex,
            const NodeRoute.keep([7], hashBytes: 1),
          );
          contact = (await app.store.contact(app.radioKey, _alice.hex))!;
          final id = await app.store.saveOutgoing(
            app.radioKey,
            thread: Threads.direct(_alice.hex),
            body: 'hello',
            sentAt: 1,
          );
          await app.store.markFailed(id);
          message = (await app.store.message(id))!;
        },
        home: (_) => home(),
      );

  Future<void> expectReleased(WidgetTester tester, ConnectedApp app) async {
    RouteMode? mode;
    nodeRoute(
      app.store,
      app.radioKey,
      _alice.hex,
    ).then((r) => mode = r.mode).ignore();
    await app.settle(4);
    expect(app.radio.pathResets, 1);
    expect(mode, RouteMode.automatic);
  }

  testWidgets('from a message that did not arrive', (tester) async {
    final app = await open(
      tester,
      () => Scaffold(
        body: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => showDeliveryHelp(
              context,
              ref,
              message,
              retrying: false,
              onSend: () {},
              contact: contact,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await app.tap(find.text('open'));
    await app.tap(find.text('Reset route'));
    await app.tap(find.byKey(const ValueKey('flood-confirm')));
    await expectReleased(tester, app);
    await app.close();
  });

  testWidgets('from the route page', (tester) async {
    final app = await open(tester, () => RouteScreen(contact: contact));
    await app.scrollTo(find.text('Flood the mesh'));
    await app.tap(
      find.descendant(
        of: find.ancestor(
          of: find.text('Flood the mesh'),
          matching: find.byType(ListTile),
        ),
        matching: find.text('Use this route'),
      ),
    );
    await app.tap(find.byKey(const ValueKey('flood-confirm')));
    await expectReleased(tester, app);
    await app.close();
  });
}
