/// What each version of this app brought, from a list inside the app.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'about.dart';
import 'connection.dart';

/// The settings key for the newest version whose news the person has seen.
const newsSeenSetting = 'news_seen';

/// One version and what was new in it, in plain words.
typedef VersionNews = ({
  int build,
  List<String Function(AppLocalizations)> news,
});

/// Every version told about, the newest first. Add the next one on top. It
/// says "Coming next" until the installed app has that build number.
final versionNews = <VersionNews>[
  (
    build: 62,
    news: [(l) => l.newsTypeOn, (l) => l.newsSosFirst, (l) => l.newsFindPerson],
  ),
  (
    build: 61,
    news: [
      (l) => l.newsPages,
      (l) => l.newsQuietPin,
      (l) => l.newsSending,
      (l) => l.newsFixes,
      (l) => l.newsMapNodes,
      (l) => l.newsShare,
      (l) => l.newsRoutes,
      (l) => l.newsWeather,
    ],
  ),
  (
    build: 59,
    news: [
      (l) => l.newsLook,
      (l) => l.newsChats,
      (l) => l.newsTalk,
      (l) => l.newsTrips,
      (l) => l.newsFleet,
      (l) => l.newsCoverage,
      (l) => l.newsHelp,
    ],
  ),
  (build: 58, news: [(l) => l.newsHopping, (l) => l.newsLongChats]),
  (build: 57, news: [(l) => l.newsSameName]),
  (build: 56, news: [(l) => l.newsQrPhoto, (l) => l.newsTraceStop]),
  (build: 55, news: [(l) => l.newsTools, (l) => l.newsHealth]),
  (
    build: 54,
    news: [(l) => l.newsTraceMap, (l) => l.newsWhoRelays, (l) => l.newsStats],
  ),
];

/// The version in the list that is installed: the newest that isn't newer
/// than [build]. Null when the app is older than all of them.
int? installedNews(int build) => versionNews
    .where((v) => v.build <= build)
    .map((v) => v.build)
    .fold(null, (a, b) => a == null || b > a ? b : a);

/// Whether something new came with an update that the person hasn't looked
/// at. The page never opens by itself; this only puts a mark on its row.
final newsUnreadProvider = AsyncNotifierProvider<NewsUnread, bool>(
  NewsUnread.new,
);

class NewsUnread extends AsyncNotifier<bool> {
  Future<int?> _installed() async => installedNews(
    int.tryParse((await ref.read(appVersionProvider.future)).build) ?? 0,
  );

  @override
  Future<bool> build() async {
    final store = ref.read(storeProvider);
    final seen = int.tryParse(await store.setting(newsSeenSetting) ?? '');
    final installed = await _installed();
    if (installed == null) return false;
    if (seen != null) return installed > seen;
    // The first run of a version that keeps count. Someone who has used the
    // app before has been updated; to anyone else nothing here is new.
    if (await store.setting('last_radio') != null ||
        (await store.watchRadios().first).isNotEmpty) {
      return true;
    }
    await store.saveSetting(newsSeenSetting, '$installed');
    return false;
  }

  /// The person opened the page.
  Future<void> seen() async {
    final installed = await _installed();
    if (installed == null || !ref.mounted) return;
    state = const AsyncData(false);
    await ref.read(storeProvider).saveSetting(newsSeenSetting, '$installed');
  }
}
