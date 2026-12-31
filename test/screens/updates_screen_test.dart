// The Updates page, the quiet note on Home and in Settings, and the ways
// in from About and from a connection that failed.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/about.dart';
import 'package:notoryx_core/app/internet_use.dart';
import 'package:notoryx_core/app/updates.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/about_screen.dart';
import 'package:notoryx_core/screens/internet_use_screen.dart';
import 'package:notoryx_core/screens/settings_screen.dart';
import 'package:notoryx_core/screens/updates_screen.dart';
import 'package:notoryx_core/widgets/linked_text.dart';

import '../support/connected_app.dart';

final en = lookupAppLocalizations(const Locale('en'));

void main() {
  late List<Uri> asked;
  late List<Uri> opened;
  late bool offline;
  late bool refused;

  setUp(() {
    asked = [];
    opened = [];
    offline = false;
    refused = false;
  });

  Future<ConnectedApp> open(
    WidgetTester tester,
    Widget home, {
    Updates found = const Updates(),
  }) => ConnectedApp.open(
    tester,
    before: (app) => app.store.saveSetting(updatesSetting, found.toJson()),
    overrides: [
      appVersionProvider.overrideWith(
        (ref) => (name: 'App', version: '0.1.0-test.58', build: '58'),
      ),
      pageOpenerProvider.overrideWithValue((page) async {
        opened.add(page);
        return true;
      }),
      releaseListFetchProvider.overrideWithValue((url) async {
        asked.add(url);
        if (offline) throw Exception('offline');
        if (refused) throw const FormatException('status 403');
        return url.path.contains('MeshCore')
            ? '[{"tag_name": "companion-v9.9.9"}]'
            : '[{"tag_name": "v0.1.0-test.59", "prerelease": true}]';
      }),
    ],
    home: (_) => home,
  );

  testWidgets('asks only when told to, says what is out, opens the page', (
    tester,
  ) async {
    final app = await open(tester, const UpdatesScreen());
    expect(asked, isEmpty);
    expect(find.text(en.newsNever), findsOneWidget);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('update-daily')))
          .value,
      isFalse,
    );
    await app.tap(find.byKey(const ValueKey('update-check')));
    expect(asked, isNotEmpty);
    expect(find.textContaining(en.newsNewer('0.1.0-test.59')), findsOneWidget);
    expect(opened, isEmpty);
    await app.tap(
      find.descendant(
        of: find.byKey(const ValueKey('update-app')),
        matching: find.text(en.newsOpenPage),
      ),
    );
    expect(opened.single, appReleasePage('v0.1.0-test.59'));
    await app.close();
  });

  testWidgets('no answer is said on both', (tester) async {
    offline = true;
    final app = await open(tester, const UpdatesScreen());
    await app.tap(find.byKey(const ValueKey('update-check')));
    expect(find.textContaining(en.newsFailed), findsNWidgets(2));
    expect(find.textContaining(en.newsCurrent), findsNothing);
    await app.close();
  });

  testWidgets('an answer it can’t use isn’t blamed on the internet', (
    tester,
  ) async {
    refused = true;
    final app = await open(tester, const UpdatesScreen());
    await app.tap(find.byKey(const ValueKey('update-check')));
    expect(find.textContaining(en.newsUnreadable), findsNWidgets(2));
    expect(find.textContaining(en.newsFailed), findsNothing);
    await app.close();
  });

  testWidgets('a quiet note says so until it is put away', (tester) async {
    final app = await open(
      tester,
      const SettingsScreen(),
      found: const Updates(appTag: 'v0.1.0-test.59'),
    );
    final note = find.byKey(const ValueKey('update-note-v0.1.0-test.59'));
    expect(note, findsOneWidget);
    expect(asked, isEmpty);
    await app.tap(note);
    expect(find.byType(UpdatesScreen), findsOneWidget);
    await tester.pageBack();
    await app.settle();
    await app.tap(find.byTooltip(en.close));
    expect(note, findsNothing);
    await app.close();
  });

  testWidgets('About leads to updates and to the privacy page', (tester) async {
    final app = await open(tester, const AboutScreen());
    await app.scrollTo(find.byKey(const ValueKey('about-updates')));
    await app.tap(find.byKey(const ValueKey('about-updates')));
    expect(find.byType(UpdatesScreen), findsOneWidget);
    await tester.pageBack();
    await app.settle();
    await app.tap(find.byKey(const ValueKey('about-privacy')));
    expect(find.byType(InternetUseScreen), findsOneWidget);
    await app.close();
  });

  testWidgets('the privacy page shows every use, and fits large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 16000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await open(tester, const InternetUseScreen());
    for (final use in internetUses) {
      expect(find.byKey(ValueKey('internet-${use.id}')), findsOneWidget);
      expect(find.text(use.text(en)), findsOneWidget);
    }
    await app.close();
  });
}
