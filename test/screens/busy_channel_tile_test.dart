import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/busy_channels.dart';
import 'package:notoryx_core/screens/busy_channel_tile.dart';

import '../support/connected_app.dart';

void main() {
  testWidgets('on by default, says what it does, and saves the choice', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const Scaffold(body: BusyChannelTile()),
    );
    SwitchListTile tile() => tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('busy-channels')),
    );
    Future<String?> saved() =>
        tester.runAsync<String?>(() => app.store.setting(busyChannelsSetting));

    expect(tile().value, isTrue);
    expect(find.text('Sum up busy channels'), findsOneWidget);
    final says = (tile().subtitle! as Text).data!;
    // What it says is what the rule does.
    expect(says, contains('$busyAfter alerts'));
    expect(says, contains('${busyWindow.inMinutes} minutes'));
    expect(says, contains('every ${summaryAfter.inMinutes} minutes'));

    await app.tap(find.byType(Switch));
    expect(tile().value, isFalse);
    expect(await saved(), '0');
    await app.tap(find.byType(Switch));
    expect(tile().value, isTrue);
    expect(await saved(), isNull);
    await app.close();
  });

  testWidgets('fits a small screen with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await ConnectedApp.open(
      tester,
      textScale: 2,
      home: (_) =>
          Scaffold(body: ListView(children: const [BusyChannelTile()])),
    );
    expect(tester.takeException(), isNull);
    final tile = tester.getSize(find.byType(BusyChannelTile));
    expect(tile.width, 320);
    expect(tile.height, greaterThanOrEqualTo(44));
    await app.close();
  });
}
