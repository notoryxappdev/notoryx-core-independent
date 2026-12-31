import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/team_tracking.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/main.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/communities_screen.dart';
import 'package:notoryx_core/screens/day_replay_screen.dart';
import 'package:notoryx_core/screens/map_tab.dart';
import 'package:notoryx_core/screens/team_setup_screen.dart';
import 'package:notoryx_core/screens/team_tracking_screen.dart';
import 'package:notoryx_core/screens/tools_screen.dart';

import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/open_connect.dart';
import '../support/scripted_radio.dart';
import '../support/tabs.dart';

class _Connector implements RadioConnector {
  @override
  bool get supportsUsb => false;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) => Stream.value(
    const BleTarget(deviceId: 'aa', label: 'MeshCore-Base', rssi: -60),
  );

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) async {
    final link = FakeRadioLink();
    ScriptedRadio(link);
    return link;
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final l10n = lookupAppLocalizations(const Locale('en'));

  test('Tools lists team setup, team tracking, day replay and communities', () {
    ToolEntry tool(String id) => allTools.singleWhere((t) => t.id == id);
    expect(tool('team-setup').section, ToolSection.safety);
    expect(tool('team-setup').page(), isA<TeamSetupScreen>());
    expect(tool('team-setup').title(l10n), 'Team setup');
    expect(tool('team-tracking').section, ToolSection.safety);
    expect(tool('team-tracking').page(), isA<TeamTrackingScreen>());
    expect(tool('team-tracking').title(l10n), 'Team tracking');
    expect(tool('day-replay').section, ToolSection.mapAndField);
    expect(tool('day-replay').page(), isA<DayReplayScreen>());
    expect(tool('day-replay').title(l10n), 'Replay a day');
    expect(tool('communities').section, ToolSection.messages);
    expect(tool('communities').page(), isA<CommunitiesScreen>());
    expect(tool('communities').needsRadio, isTrue);
  });

  testWidgets('the map’s menu hides and shows the team', (tester) async {
    final db = MeshDatabase.inMemory();
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          radioConnectorProvider.overrideWithValue(_Connector()),
          messageNotifierProvider.overrideWithValue(FakeNotifier()),
          foregroundCheckProvider.overrideWithValue(() => true),
          mapTilesProvider.overrideWithValue(null),
          phonePositionProvider.overrideWithValue(() async => null),
          allowedPhonePositionProvider.overrideWithValue(() async => null),
          deepLinkProvider.overrideWith((ref) => const Stream.empty()),
        ],
        child: const NotoryxApp(),
      ),
    );
    await settle();
    await openConnect(tester);
    await tester.tap(find.text('MeshCore-Base'));
    await settle();
    await tester.tap(tab('Map'));
    await settle();
    expect(find.byType(TeamLayer), findsOneWidget);

    await tester.tap(find.byKey(const Key('map-options')));
    await settle();
    expect(find.text(l10n.teamLayerShow), findsNothing);
    await tester.tap(find.text(l10n.teamLayerHide));
    await settle();
    expect(
      await tester.runAsync(() => MeshStore(db).setting(teamLayerSetting)),
      '0',
    );
    await tester.tap(find.byKey(const Key('map-options')));
    await settle();
    await tester.tap(find.text(l10n.teamLayerShow));
    await settle();
    expect(
      await tester.runAsync(() => MeshStore(db).setting(teamLayerSetting)),
      '1',
    );

    await tester.pumpWidget(const SizedBox());
    await settle();
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  });
}
