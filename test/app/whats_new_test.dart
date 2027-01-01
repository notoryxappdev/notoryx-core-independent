// The list of what each version brought, and its unread mark.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/about.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/whats_new.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  setUp(() => db = MeshDatabase.inMemory());
  tearDown(() => db.close());

  ProviderContainer open(int build) {
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        appVersionProvider.overrideWith(
          (ref) => (name: 'App', version: '0.1.0', build: '$build'),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('the newest version is first, and each says something', () {
    final builds = [for (final v in versionNews) v.build];
    expect(builds, [...builds]..sort((a, b) => b.compareTo(a)));
    expect(builds.toSet(), hasLength(builds.length));
    final en = lookupAppLocalizations(const Locale('en'));
    for (final v in versionNews) {
      expect(v.news, isNotEmpty);
      expect(v.news.map((n) => n(en)).toSet(), hasLength(v.news.length));
    }
  });

  test('the installed version is the newest that isn’t still to come', () {
    expect(installedNews(58), 58);
    expect(installedNews(1000), versionNews.first.build);
    expect(installedNews(3), isNull);
  });

  test('someone new to the app has nothing to catch up on', () async {
    expect(await open(58).read(newsUnreadProvider.future), isFalse);
    // The next version is news to them, though.
    final c = open(59);
    expect(await c.read(newsUnreadProvider.future), isTrue);
    await c.read(newsUnreadProvider.notifier).seen();
    expect(c.read(newsUnreadProvider).value, isFalse);
    expect(await open(59).read(newsUnreadProvider.future), isFalse);
  });

  test('someone who used the app before this page sees the mark', () async {
    await MeshStore(db).saveSetting('last_radio', '{}');
    expect(await open(58).read(newsUnreadProvider.future), isTrue);
  });

  test('a build between two listed versions brings no mark twice', () async {
    final newest = versionNews.first.build;
    final c = open(newest);
    await MeshStore(db).saveSetting(newsSeenSetting, '${newest - 1}');
    expect(await c.read(newsUnreadProvider.future), isTrue);
    await c.read(newsUnreadProvider.notifier).seen();
    expect(await open(newest + 1).read(newsUnreadProvider.future), isFalse);
  });
}
