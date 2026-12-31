/// Finding out whether a newer app or newer radio firmware is out. It asks
/// GitHub's public release lists: when the person taps Check now, or once a
/// day if they switched that on. It only tells; nothing is downloaded.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'about.dart';
import 'capped_fetch.dart';
import 'connection.dart';
import 'release_version.dart';

/// The one settings key all of this is kept under.
const updatesSetting = 'updates';

/// The list of this app's releases, test versions included.
final appReleasesApi = Uri.https(
  'api.github.com',
  '/repos/notoryxappdev/notoryx-core-independent-releases/releases',
  {'per_page': '30'},
);

/// Where the MeshCore project puts its firmware out.
const firmwareReleasesUrl = 'https://github.com/meshcore-dev/MeshCore/releases';

/// Page [page] of the MeshCore firmware releases. Every kind of firmware is
/// in the one list, so the one for phones' radios can be a few pages in.
Uri firmwareReleasesApi(int page) => Uri.https(
  'api.github.com',
  '/repos/meshcore-dev/MeshCore/releases',
  {'per_page': '$firmwarePageSize', 'page': '$page'},
);

/// How many releases a page has. Few, as each one lists hundreds of files:
/// five came to more than 2 MB at the end of 2026.
const firmwarePageSize = 5;

/// How many pages are looked through for the radio's kind of firmware. The
/// first one nearly always has it.
const firmwarePages = 8;

/// The biggest answer that is read.
const maxReleaseListBytes = 16 * 1024 * 1024;

/// The start of the name of a release for radios that talk to an app.
const _companionTag = 'companion-';

/// How long there is between two checks the app makes by itself.
const dailyCheckEvery = Duration(hours: 24);

/// How long until it tries again when neither list could be had.
const failedCheckRetry = Duration(hours: 3);

/// Downloads one list as text. Throws when that fails. Tests replace this.
final releaseListFetchProvider = Provider<Future<String> Function(Uri)>(
  (ref) => (url) async {
    final client = http.Client();
    try {
      return await downloadReleaseList(client, url);
    } finally {
      client.close();
    }
  },
);

/// Gets the list at [url] as text. Throws a [FetchException] when no whole
/// answer came, and a [FormatException] when it was a refusal.
Future<String> downloadReleaseList(http.Client client, Uri url) async {
  final reply = await fetchCapped(
    client,
    http.Request('GET', url)
      ..headers['Accept'] = 'application/vnd.github+json'
      ..headers['User-Agent'] = 'NOTORYX-Independent update check',
    maxBytes: maxReleaseListBytes,
    timeout: const Duration(seconds: 30),
    cancel: CancelSwitch(),
  );
  if (reply.status != 200) {
    throw FormatException('answered with status ${reply.status}');
  }
  return utf8.decode(reply.bytes, allowMalformed: true);
}

/// Why a check brought nothing.
enum UpdateProblem {
  none,

  /// No answer came: most likely there is no internet.
  noAnswer,

  /// There was an answer, but too big, a refusal, or without what was
  /// looked for.
  unreadable,
}

UpdateProblem _problem(Object error) => switch (error) {
  FormatException() ||
  FetchException(problem: FetchProblem.tooBig) => UpdateProblem.unreadable,
  _ => UpdateProblem.noAnswer,
};

/// The time checks go by. Tests replace this.
final updateClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Reads a GitHub release list. Drafts are left out. Throws a
/// [FormatException] when it isn't one.
List<({String tag, bool test})> parseReleaseList(String body) {
  final json = jsonDecode(body);
  if (json is! List) throw const FormatException('not a list of releases');
  return [
    for (final r in json)
      if (r is Map && r['draft'] != true)
        if (r['tag_name'] case final String tag)
          (tag: tag, test: r['prerelease'] == true),
  ];
}

/// A release's name, and the version it stands for.
typedef FoundRelease = ({String tag, ReleaseVersion version});

FoundRelease? _newest(Iterable<FoundRelease> all) => all.fold(
  null,
  (best, r) => best == null || r.version > best.version ? r : best,
);

/// The newest app release in a list, test versions included. Null when none
/// has a name this app can read.
FoundRelease? newestApp(String body) => _newest([
  for (final (:tag, test: _) in parseReleaseList(body))
    if (ReleaseVersion.parse(tag) case final v?) (tag: tag, version: v),
]);

/// The newest full firmware release for radios that talk to an app.
FoundRelease? newestFirmware(String body) => _newest([
  for (final (:tag, :test) in parseReleaseList(body))
    if (!test && tag.startsWith(_companionTag))
      if (ReleaseVersion.parse(tag.substring(_companionTag.length))
          case final v? when v.stage == null)
        (tag: tag, version: v),
]);

/// What was found, and what the person chose.
final class Updates {
  const Updates({
    this.daily = false,
    this.triedAt,
    this.checkedAt,
    this.appTag,
    this.firmwareTag,
    this.hidden = const {},
    this.checking = false,
    this.appProblem = UpdateProblem.none,
    this.firmwareProblem = UpdateProblem.none,
  });

  factory Updates.fromJson(String? raw) {
    if (raw == null) return const Updates();
    try {
      final j = jsonDecode(raw) as Map<String, Object?>;
      DateTime? time(Object? ms) =>
          ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
      return Updates(
        daily: j['daily'] == true,
        triedAt: time(j['tried']),
        checkedAt: time(j['checked']),
        appTag: j['app'] as String?,
        firmwareTag: j['firmware'] as String?,
        hidden: {...(j['hidden'] as List? ?? const []).whereType<String>()},
      );
    } on Object {
      return const Updates();
    }
  }

  /// Whether the app looks once a day by itself. Off until switched on.
  final bool daily;

  /// When it last asked, and when it last got an answer.
  final DateTime? triedAt;
  final DateTime? checkedAt;

  /// The newest releases there were then.
  final String? appTag;
  final String? firmwareTag;

  /// Releases whose note on Home was put away.
  final Set<String> hidden;

  final bool checking;

  /// What went wrong the last time.
  final UpdateProblem appProblem;
  final UpdateProblem firmwareProblem;

  /// Whether neither list could be had the last time.
  bool get nothingCame => triedAt != null && triedAt != checkedAt;

  Updates copyWith({
    bool? daily,
    DateTime? triedAt,
    DateTime? checkedAt,
    String? appTag,
    String? firmwareTag,
    Set<String>? hidden,
    bool? checking,
    UpdateProblem? appProblem,
    UpdateProblem? firmwareProblem,
  }) => Updates(
    daily: daily ?? this.daily,
    triedAt: triedAt ?? this.triedAt,
    checkedAt: checkedAt ?? this.checkedAt,
    appTag: appTag ?? this.appTag,
    firmwareTag: firmwareTag ?? this.firmwareTag,
    hidden: hidden ?? this.hidden,
    checking: checking ?? this.checking,
    appProblem: appProblem ?? this.appProblem,
    firmwareProblem: firmwareProblem ?? this.firmwareProblem,
  );

  String toJson() => jsonEncode({
    'daily': daily,
    'tried': ?triedAt?.millisecondsSinceEpoch,
    'checked': ?checkedAt?.millisecondsSinceEpoch,
    'app': ?appTag,
    'firmware': ?firmwareTag,
    'hidden': hidden.toList(),
  });
}

final updatesProvider = AsyncNotifierProvider<UpdatesNotifier, Updates>(
  UpdatesNotifier.new,
);

class UpdatesNotifier extends AsyncNotifier<Updates> {
  @override
  Future<Updates> build() async =>
      Updates.fromJson(await ref.read(storeProvider).setting(updatesSetting));

  Future<void> _keep(Updates next) async {
    state = AsyncData(next);
    await ref.read(storeProvider).saveSetting(updatesSetting, next.toJson());
  }

  /// Switches the daily check on or off. Switching it on checks at once.
  Future<void> setDaily(bool on) async {
    await _keep((await future).copyWith(daily: on));
    if (on) await checkIfDue();
  }

  /// Puts away the note about release [tag]. A newer one shows again.
  Future<void> hide(String tag) async {
    final now = await future;
    // Only the newest of each matter, so the list never grows.
    await _keep(
      now.copyWith(
        hidden: {
          for (final t in now.hidden)
            if (t == now.appTag || t == now.firmwareTag) t,
          tag,
        },
      ),
    );
  }

  /// Checks if the daily check is on and a day has gone by, or a few hours
  /// when the last one brought nothing.
  Future<void> checkIfDue() async {
    final now = await future;
    if (!ref.mounted || !now.daily) return;
    final tried = now.triedAt;
    // The other way round too: the phone's clock may have been set back.
    if (tried != null &&
        ref.read(updateClockProvider)().difference(tried).abs() <
            (now.nothingCame ? failedCheckRetry : dailyCheckEvery)) {
      return;
    }
    await checkNow();
  }

  /// Asks for both lists now.
  Future<void> checkNow() async {
    final before = await future;
    if (!ref.mounted || before.checking) return;
    state = AsyncData(before.copyWith(checking: true));
    final fetch = ref.read(releaseListFetchProvider);
    final ((app, appProblem), (firmware, firmwareProblem)) = await (
      _app(fetch),
      _firmware(fetch),
    ).wait;
    if (!ref.mounted) return;
    final time = ref.read(updateClockProvider)();
    // Read again: the switch may have been turned meanwhile.
    final now = state.value ?? before;
    await _keep(
      now.copyWith(
        checking: false,
        triedAt: time,
        checkedAt: app == null && firmware == null ? null : time,
        appTag: app?.tag,
        firmwareTag: firmware?.tag,
        appProblem: appProblem,
        firmwareProblem: firmwareProblem,
      ),
    );
  }

  static Future<(FoundRelease?, UpdateProblem)> _app(
    Future<String> Function(Uri) fetch,
  ) async {
    try {
      final found = newestApp(await fetch(appReleasesApi));
      return (
        found,
        found == null ? UpdateProblem.unreadable : UpdateProblem.none,
      );
    } on Object catch (e) {
      return (null, _problem(e));
    }
  }

  static Future<(FoundRelease?, UpdateProblem)> _firmware(
    Future<String> Function(Uri) fetch,
  ) async {
    try {
      for (var page = 1; page <= firmwarePages; page++) {
        final body = await fetch(firmwareReleasesApi(page));
        if (newestFirmware(body) case final found?) {
          return (found, UpdateProblem.none);
        }
        if (parseReleaseList(body).isEmpty) break;
      }
      return (null, UpdateProblem.unreadable);
    } on Object catch (e) {
      return (null, _problem(e));
    }
  }
}

/// How the installed version compares with the newest one found.
enum UpdateState {
  /// A newer one is out.
  newer,

  /// This is the newest.
  current,

  /// Not checked yet, or one of the two versions can't be read.
  unknown,
}

/// What is known about one of the two: how it compares, the newest release's
/// tag, and its version to show.
typedef UpdateNews = ({UpdateState state, String? tag, String? version});

UpdateNews _compare(
  String? tag,
  ReleaseVersion? newest,
  ReleaseVersion? installed,
) => (
  state: newest == null || installed == null
      ? UpdateState.unknown
      : newest > installed
      ? UpdateState.newer
      : UpdateState.current,
  tag: tag,
  version: newest?.toString(),
);

/// Whether a newer app is out, going by the last check.
final appUpdateProvider = Provider<UpdateNews>((ref) {
  final tag = ref.watch(updatesProvider).value?.appTag;
  final app = ref.watch(appVersionProvider).value;
  return _compare(
    tag,
    tag == null ? null : ReleaseVersion.parse(tag),
    app == null
        ? null
        : ReleaseVersion.parse(app.version, build: int.tryParse(app.build)),
  );
});

/// Whether newer firmware is out for the connected radio, going by the last
/// check. Unknown with no radio, or one whose firmware has no version name.
final firmwareUpdateProvider = Provider<UpdateNews>((ref) {
  final tag = ref.watch(updatesProvider).value?.firmwareTag;
  final installed = switch (ref.watch(connectionProvider)) {
    Connected(:final radio) => ReleaseVersion.parseFirmware(
      radio.device.firmwareVersion,
    ),
    _ => null,
  };
  return _compare(
    tag,
    tag == null || !tag.startsWith(_companionTag)
        ? null
        : ReleaseVersion.parse(tag.substring(_companionTag.length)),
    installed,
  );
});

/// The page of release [tag] of the app, to open in the browser.
Uri appReleasePage(String tag) =>
    Uri.parse('$releasesUrl/releases/tag/${Uri.encodeComponent(tag)}');

/// The page of firmware release [tag].
Uri firmwareReleasePage(String tag) =>
    Uri.parse('$firmwareReleasesUrl/tag/${Uri.encodeComponent(tag)}');

/// How often the app looks whether a check is due.
final updateTickProvider = Provider<Duration>(
  (ref) => const Duration(hours: 1),
);

/// Makes the daily check while the app runs, if the person switched it on.
final updateRunnerProvider = Provider<void>((ref) {
  final daily = ref.watch(
    updatesProvider.select((u) => u.value?.daily ?? false),
  );
  if (!daily) return;
  void look() => unawaited(
    ref.read(updatesProvider.notifier).checkIfDue().catchError((Object e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('update check: $e');
    }),
  );
  Future.microtask(() {
    if (ref.mounted) look();
  });
  final timer = Timer.periodic(ref.read(updateTickProvider), (_) => look());
  ref.onDispose(timer.cancel);
});
