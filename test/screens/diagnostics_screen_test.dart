// The Diagnostics page, and what it says a radio can do.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/about.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/radio_features.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/diagnostics_screen.dart';
import 'package:notoryx_core/screens/support_file_screen.dart';
import 'package:notoryx_core/screens/troubleshooting_screen.dart';

import '../support/connected_app.dart';
import '../support/scripted_radio.dart';

final en = lookupAppLocalizations(const Locale('en'));

void main() {
  Future<ConnectedApp> open(
    WidgetTester tester, {
    void Function(ScriptedRadio)? prepare,
  }) {
    tester.view.physicalSize = const Size(800, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return ConnectedApp.open(
      tester,
      prepare: prepare,
      answerTimeout: const Duration(milliseconds: 200),
      overrides: [
        appVersionProvider.overrideWith(
          (ref) => (name: 'App', version: '0.1.0-test.59', build: '59'),
        ),
      ],
      home: (_) => const DiagnosticsScreen(),
    );
  }

  String feature(WidgetTester tester, RadioFeature f) =>
      (tester
                  .widget<ListTile>(find.byKey(ValueKey('feature-${f.name}')))
                  .subtitle!
              as Text)
          .data!;

  testWidgets('shows the radio, the counts and the way to the tools', (
    tester,
  ) async {
    final app = await open(tester);
    await app.settle(20);
    expect(find.text('${en.widgetConnected}, ${en.bluetooth}'), findsOneWidget);
    expect(find.text('4.01 V'), findsOneWidget);
    expect(find.byKey(const ValueKey('mesh-health')), findsOneWidget);
    expect(find.text(en.diagNoHistory), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('diag-support-file')));
    expect(find.byType(SupportFileScreen), findsOneWidget);
    await tester.pageBack();
    await app.settle();
    await app.tap(find.byKey(const ValueKey('diag-troubleshooting')));
    expect(find.byType(TroubleshootingScreen), findsOneWidget);
    await app.close();
  });

  testWidgets('says yes, no and not known, each only when it is so', (
    tester,
  ) async {
    final app = await open(
      tester,
      prepare: (r) => r
        ..versionCode = 13
        ..areaLimits = true
        ..customSettings['gps'] = '1',
    );
    await app.settle(20);
    expect(feature(tester, RadioFeature.gps), en.diagYes);
    expect(feature(tester, RadioFeature.areaMessages), en.diagYes);
    expect(feature(tester, RadioFeature.autoAdd), en.diagYes);
    expect(feature(tester, RadioFeature.repeat), en.diagYes);
    // Firmware 13 is too old for these, which is a real no.
    expect(feature(tester, RadioFeature.commandLine), en.diagNo);
    expect(feature(tester, RadioFeature.hopping), en.diagNo);
    await app.close();
  });

  testWidgets('a radio that doesn’t answer is not taken for a no', (
    tester,
  ) async {
    final app = await open(tester);
    app.radio.link.onSend = (_) => const [];
    ProviderScope.containerOf(tester.element(find.byType(DiagnosticsScreen)))
        .invalidate(radioFeaturesProvider);
    await app.settle(200);
    expect(feature(tester, RadioFeature.gps), en.diagUnknown);
    expect(feature(tester, RadioFeature.autoAdd), en.diagUnknown);
    await app.close();
  });

  testWidgets('history says why, and hides under the cover', (tester) async {
    final app = await open(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(DiagnosticsScreen)),
    );
    container.read(connectionLogProvider)
      ..add('link dropped while connected')
      ..add('state: reconnecting to Ridge Relay')
      ..add('state: connected to Ridge Relay');
    await tester.pump(const Duration(seconds: 2));
    await app.settle();
    expect(find.textContaining(en.diagDropped), findsWidgets);
    expect(find.textContaining('Ridge'), findsNothing);
    container.read(coverModeProvider.notifier).raise();
    await app.settle();
    expect(find.textContaining(en.diagDropped), findsNothing);
    expect(find.byKey(const ValueKey('diag-support-file')), findsNothing);
    await app.close();
  });

  testWidgets('counts no channels under the cover, as Chats shows none', (
    tester,
  ) async {
    final app = await open(tester);
    String channels() =>
        ((tester
                            .widget<ListTile>(
                              find.widgetWithText(ListTile, en.filterChannels),
                            )
                            .trailing!
                        as ConstrainedBox)
                    .child!
                as Text)
            .data!;
    expect(channels(), '2');
    ProviderScope.containerOf(tester.element(find.byType(DiagnosticsScreen)))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle();
    expect(channels(), '0');
    await app.close();
  });

  testWidgets('without a radio it says so', (tester) async {
    final app = await open(tester);
    await app.setConnected(false);
    expect(find.text(en.mqttNotConnected), findsOneWidget);
    expect(find.text(en.diagFeatures), findsNothing);
    await app.close();
  });
}
