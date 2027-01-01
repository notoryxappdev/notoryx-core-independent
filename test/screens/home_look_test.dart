// Home: a question before the radio is let go, an amber card when the link
// is quiet, a way to the chats without a first channel, and pulling down.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/mesh_alerts.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/field_stats_screen.dart';
import 'package:notoryx_core/screens/home_screen.dart';
import 'package:notoryx_core/screens/telemetry_screen.dart';
import 'package:notoryx_core/widgets/core_nav_bar.dart';
import 'package:notoryx_core/widgets/radio_hero_card.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';
import '../support/tabs.dart';

class _Quiet extends RadioWatch {
  @override
  bool build() => true;
}

void main() {
  Finder key(String name) => find.byKey(ValueKey(name));

  Future<ConnectedApp> open(
    WidgetTester tester, {
    bool quiet = false,
    void Function(ScriptedRadio radio)? prepare,
  }) => ConnectedApp.open(
    tester,
    home: (app) => HomeScreen(radioKey: app.radioKey, radioName: 'Base'),
    prepare: prepare,
    overrides: [
      deepLinkProvider.overrideWith((_) => const Stream.empty()),
      if (quiet) silentLinkProvider.overrideWith(_Quiet.new),
    ],
  );

  testWidgets('asks before letting go of the radio', (tester) async {
    final app = await open(tester);
    await app.tap(find.byTooltip('Disconnect'));
    expect(find.text('Disconnect the radio?'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(find.byTooltip('Disconnect'), findsOneWidget);
    expect(
      tester.widget<RadioHeroCard>(find.byType(RadioHeroCard)).online,
      isTrue,
    );
    await app.close();
  });

  testWidgets('a quiet link is not called live', (tester) async {
    var app = await open(tester);
    RadioHeroCard card() =>
        tester.widget<RadioHeroCard>(find.byType(RadioHeroCard));
    expect(card().quiet, isFalse);
    expect(find.text('LIVE · BLE'), findsOneWidget);
    await app.close();
    app = await open(tester, quiet: true);
    expect(card().quiet, isTrue);
    expect(find.text('LIVE · BLE'), findsNothing);
    expect(find.text('CONNECTED, BUT QUIET · BLE'), findsOneWidget);
    await app.close();
  });

  testWidgets('without a first channel the tile leads to the chats', (
    tester,
  ) async {
    final app = await open(tester, prepare: (r) => r.channels.clear());
    expect(key('home-channel'), findsNothing);
    await app.tap(key('home-channels'));
    expect(tester.widget<CoreNavBar>(find.byType(CoreNavBar)).selected, 1);
    await app.close();
  });

  testWidgets('pulling down reads nodes and channels from the radio again', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(tab('Nodes'));
    expect(find.text('Bob'), findsNothing);
    app.radio.contacts.add(contactFrame('Bob', keyByte: 4));
    await tester.fling(find.text('Alice'), const Offset(0, 400), 1000);
    await app.settle(20);
    expect(find.text('Bob'), findsOneWidget);

    await app.tap(tab('Chats'));
    final asked = app.radio.link.sent
        .where((f) => f[0] == CommandCode.getChannel)
        .length;
    await tester.fling(find.text('Public'), const Offset(0, 400), 1000);
    await app.settle(20);
    expect(
      app.radio.link.sent.where((f) => f[0] == CommandCode.getChannel).length,
      greaterThan(asked),
    );
    await app.close();
  });

  testWidgets('pulling down on the figures asks the radio for new ones', (
    tester,
  ) async {
    for (final (page, command) in [
      (
        (ConnectedApp app) =>
            TelemetryScreen(nodeKey: app.radioKey, name: 'Base', isSelf: true),
        CommandCode.sendTelemetryRequest,
      ),
      ((ConnectedApp _) => const FieldStatsScreen(), CommandCode.getStats),
    ]) {
      final app = await ConnectedApp.open(tester, home: page);
      int asked() => app.radio.link.sent.where((f) => f[0] == command).length;
      final before = asked();
      await tester.fling(
        find.byType(ListView).first,
        const Offset(0, 400),
        1000,
      );
      await app.settle(20);
      expect(asked(), greaterThan(before), reason: '$command');
      await app.close();
    }
  });
}
