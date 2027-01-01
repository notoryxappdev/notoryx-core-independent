import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notoryx_core/app/mesh_links.dart' show publicChannelSecret;
import 'package:notoryx_core/app/region_tag.dart' show channelMark;
import 'package:notoryx_core/app/weather_warnings.dart';
import 'package:notoryx_core/screens/weather_warnings_screen.dart';

import '../support/connected_app.dart';

void main() {
  Future<ConnectedApp> open(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    double textScale = 1,
    Future<void> Function(ConnectedApp app)? before,
  }) => ConnectedApp.open(
    tester,
    home: (_) => const WeatherWarningsScreen(),
    locale: locale,
    textScale: textScale,
    before: before,
    prepare: (r) => r
      ..channels[0] = ('Public', publicChannelSecret)
      ..latitude = 35.4
      ..longitude = -83.4,
    overrides: [
      weatherWarningsClientProvider.overrideWithValue(
        () => MockClient((_) async => http.Response('', 503)),
      ),
    ],
  );

  testWidgets('everything starts off, and the channel is its own step', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.byType(SwitchListTile), findsOneWidget);
    await app.tap(find.text('Tell me about warnings'));
    await app.settle();
    Future<WeatherWarningSettings> saved() async =>
        WeatherWarningSettings.fromJson(
          await app.run(() => app.store.setting(weatherWarningsSetting)),
        );
    expect((await saved()).on, isTrue);
    expect((await saved()).post, isFalse);
    await app.tap(find.text('Also post them on a channel'));
    expect(find.text('Pick a channel, or nothing is posted'), findsOneWidget);
    await app.scrollTo(find.text('Public'));
    expect(
      tester
          .widget<RadioListTile<String>>(
            find.widgetWithText(RadioListTile<String>, 'Public'),
          )
          .enabled,
      isFalse,
    );
    await app.scrollTo(find.text('#trail'));
    await app.tap(find.text('#trail'));
    final channels = await app.run(() => app.store.channels(app.radioKey));
    expect((await saved()).channels[app.radioKey], (
      mark: channelMark(channels.firstWhere((c) => c.name == '#trail').secret),
      name: '#trail',
    ));
    await app.scrollTo(find.text('Look now'));
    expect(find.textContaining('Tries without an answer: 1'), findsOneWidget);
    await app.close();
  });

  testWidgets('fits large text in German, and says a channel is gone', (
    tester,
  ) async {
    final app = await open(
      tester,
      locale: const Locale('de'),
      textScale: 2,
      before: (app) => app.store.saveSetting(
        weatherWarningsSetting,
        WeatherWarningSettings(
          on: true,
          post: true,
          channels: {app.radioKey: (mark: 'x', name: 'Berg')},
        ).toJson(),
      ),
    );
    await app.scrollTo(
      find.textContaining('Berg ist nicht mehr auf diesem Funkgerät'),
    );
    await app.scrollTo(find.text('Jetzt nachsehen'));
    expect(tester.takeException(), isNull);
    await app.close();
  });
}
