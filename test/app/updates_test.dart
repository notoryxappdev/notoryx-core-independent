// Update checks: what they ask, when, and what they make of the answers.
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notoryx_core/app/about.dart';
import 'package:notoryx_core/app/capped_fetch.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/updates.dart';
import 'package:notoryx_core/data/data.dart';

String list(List<(String, {bool test, bool draft})> releases) => jsonEncode([
  for (final r in releases)
    {'tag_name': r.$1, 'prerelease': r.test, 'draft': r.draft},
]);

(String, {bool test, bool draft}) rel(
  String tag, {
  bool test = false,
  bool draft = false,
}) => (tag, test: test, draft: draft);

class _Idle extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late DateTime now;
  late List<Uri> asked;
  late Future<String> Function(Uri) answer;

  setUp(() {
    db = MeshDatabase.inMemory();
    now = DateTime(2026, 12, 31, 12);
    asked = [];
    answer = (url) async => url.path.contains('MeshCore')
        ? list([
            rel('repeater-v1.19.0'),
            rel('companion-v1.18.0'),
            rel('companion-v1.20.0', test: true),
          ])
        : list([
            rel('v0.1.0-test.60', draft: true),
            rel('v0.1.0-test.9', test: true),
            rel('v0.1.0-test.59', test: true),
            rel('v0.1.0-test.58', test: true),
          ]);
  });
  tearDown(() => db.close());

  ProviderContainer open({String version = '0.1.0-test.58'}) {
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        connectionProvider.overrideWith(_Idle.new),
        updateClockProvider.overrideWithValue(() => now),
        appVersionProvider.overrideWith(
          (ref) => (name: 'App', version: version, build: '58'),
        ),
        releaseListFetchProvider.overrideWithValue((url) {
          asked.add(url);
          return answer(url);
        }),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('test versions count for the app, drafts never do', () {
    expect(
      newestApp(
        list([
          rel('v0.1.0-test.60', draft: true),
          rel('nonsense'),
          rel('v0.1.0-test.59', test: true),
          rel('v0.1.0-test.58', test: true),
        ]),
      )!.tag,
      'v0.1.0-test.59',
    );
    expect(newestApp('[]'), isNull);
    expect(() => newestApp('{"message": "slow down"}'), throwsFormatException);
  });

  test('only full firmware for radios that talk to an app counts', () {
    expect(
      newestFirmware(
        list([
          rel('repeater-v1.30.0'),
          rel('companion-v1.21.0', test: true),
          rel('companion-v1.9.0'),
          rel('companion-v1.18.0'),
        ]),
      )!.tag,
      'companion-v1.18.0',
    );
  });

  test('checking finds a newer app and remembers it', () async {
    final c = open();
    await c.read(appVersionProvider.future);
    await c.read(updatesProvider.notifier).checkNow();
    final app = c.read(appUpdateProvider);
    expect(app.state, UpdateState.newer);
    expect(app.tag, 'v0.1.0-test.59');
    expect(
      appReleasePage(app.tag!).path,
      endsWith('/releases/tag/v0.1.0-test.59'),
    );
    // With no radio, whether firmware is newer can't be told.
    expect(c.read(firmwareUpdateProvider).state, UpdateState.unknown);
    expect(c.read(firmwareUpdateProvider).version, '1.18.0');

    final again = open(version: '0.1.0-test.59');
    await again.read(appVersionProvider.future);
    await again.read(updatesProvider.future);
    expect(again.read(appUpdateProvider).state, UpdateState.current);
  });

  test('firmware is looked for on more than the first page', () async {
    answer = (url) async => switch (url.queryParameters['page']) {
      null => '[]',
      '3' => list([rel('companion-v1.18.0')]),
      _ => list([rel('repeater-v1.19.0')]),
    };
    final c = open();
    await c.read(updatesProvider.notifier).checkNow();
    expect(c.read(updatesProvider).value!.firmwareTag, 'companion-v1.18.0');
    expect(asked.where((u) => u.path.contains('MeshCore')), hasLength(3));
  });

  test('no answer is said, and what was known stays', () async {
    final c = open();
    await c.read(appVersionProvider.future);
    await c.read(updatesProvider.notifier).checkNow();
    final before = c.read(updatesProvider).value!.checkedAt;
    now = now.add(const Duration(hours: 2));
    answer = (_) async => throw Exception('offline');
    await c.read(updatesProvider.notifier).checkNow();
    final u = c.read(updatesProvider).value!;
    expect(u.appProblem, UpdateProblem.noAnswer);
    expect(u.firmwareProblem, UpdateProblem.noAnswer);
    expect(u.checking, isFalse);
    expect(u.appTag, 'v0.1.0-test.59');
    expect(u.checkedAt, before);
  });

  test('nothing is asked until the person switches it on', () async {
    final c = open();
    c.listen(updateRunnerProvider, (_, _) {});
    await c.read(updatesProvider.future);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await c.read(updatesProvider.notifier).checkIfDue();
    expect(asked, isEmpty);
  });

  test('switched on, it asks at once and then once a day', () async {
    final c = open();
    final notifier = c.read(updatesProvider.notifier);
    await notifier.setDaily(true);
    final first = asked.length;
    expect(first, greaterThan(0));
    now = now.add(const Duration(hours: 23));
    await notifier.checkIfDue();
    expect(asked, hasLength(first));
    now = now.add(const Duration(hours: 2));
    await notifier.checkIfDue();
    expect(asked, hasLength(first * 2));
    await notifier.setDaily(false);
    now = now.add(const Duration(days: 3));
    await notifier.checkIfDue();
    expect(asked, hasLength(first * 2));
  });

  test(
    'a daily check that brought nothing is tried again in 3 hours',
    () async {
      final good = answer;
      answer = (_) async => throw Exception('offline');
      var c = open();
      await c.read(updatesProvider.notifier).setDaily(true);
      final first = asked.length;
      // Also after the app was closed in between.
      c = open();
      now = now.add(const Duration(hours: 2, minutes: 59));
      await c.read(updatesProvider.notifier).checkIfDue();
      expect(asked, hasLength(first));
      now = now.add(const Duration(minutes: 1));
      answer = good;
      await c.read(updatesProvider.notifier).checkIfDue();
      final second = asked.length;
      expect(second, greaterThan(first));
      // It worked, so the next one is a day away again.
      now = now.add(const Duration(hours: 4));
      await c.read(updatesProvider.notifier).checkIfDue();
      expect(asked, hasLength(second));
    },
  );

  test('half an answer counts as one: the next check is a day away', () async {
    final good = answer;
    answer = (url) async => url.path.contains('MeshCore')
        ? throw const FormatException('odd')
        : good(url);
    final c = open();
    await c.read(updatesProvider.notifier).setDaily(true);
    final first = asked.length;
    now = now.add(const Duration(hours: 4));
    await c.read(updatesProvider.notifier).checkIfDue();
    expect(asked, hasLength(first));
  });

  /// A release as GitHub lists it, with [files] files to download.
  Map<String, Object?> bigRelease(String tag, int files) => {
    'tag_name': tag,
    'draft': false,
    'prerelease': false,
    'assets': [
      for (var i = 0; i < files; i++)
        {
          'name': 'board-$i-$tag.bin',
          'browser_download_url': 'https://example.org/$tag/board-$i.bin',
          'uploader': 'x' * 1250,
        },
    ],
  };

  test('finds the firmware in a list as big as the real one', () async {
    // Three kinds for each version, hundreds of files each: 50 releases
    // come to more than 16 MB.
    final all = [
      for (var v = 19; v > 0; v--)
        for (final (kind, files) in const [
          ('room-server', 175),
          ('repeater', 207),
          ('companion', 361),
        ])
          bigRelease('$kind-v1.$v.0', files),
    ];
    final sizes = <int>[];
    final client = MockClient((request) async {
      final query = request.url.queryParameters;
      final size = int.parse(query['per_page']!);
      final from = (int.parse(query['page']!) - 1) * size;
      final body = jsonEncode(all.skip(from).take(size).toList());
      sizes.add(body.length);
      return http.Response(body, 200);
    });
    expect(jsonEncode(all.take(50).toList()).length, greaterThan(16000000));
    answer = (url) => url.path.contains('MeshCore')
        ? downloadReleaseList(client, url)
        : Future.value('[]');
    final c = open();
    await c.read(updatesProvider.notifier).checkNow();
    final u = c.read(updatesProvider).value!;
    expect(u.firmwareTag, 'companion-v1.19.0');
    expect(u.firmwareProblem, UpdateProblem.none);
    // It was on the first page, which leaves room for much longer lists.
    expect(sizes, hasLength(1));
    expect(sizes.single * 4, lessThan(maxReleaseListBytes));
  });

  test('an answer of no use is told apart from no answer', () async {
    Future<UpdateProblem> after(Future<String> Function() reply) async {
      answer = (_) => reply();
      final c = open();
      await c.read(updatesProvider.notifier).checkNow();
      final u = c.read(updatesProvider).value!;
      expect(u.appProblem, u.firmwareProblem);
      return u.appProblem;
    }

    Future<String> from(http.Response reply) =>
        downloadReleaseList(MockClient((_) async => reply), appReleasesApi);
    expect(
      await after(() => throw const FetchException(FetchProblem.tooBig)),
      UpdateProblem.unreadable,
    );
    expect(
      await after(() => from(http.Response('slow down', 403))),
      UpdateProblem.unreadable,
    );
    expect(
      await after(() => from(http.Response('<html>', 200))),
      UpdateProblem.unreadable,
    );
    expect(
      await after(() => throw const FetchException(FetchProblem.noConnection)),
      UpdateProblem.noAnswer,
    );
    expect(
      await after(() => throw const FetchException(FetchProblem.tooSlow)),
      UpdateProblem.noAnswer,
    );
  });

  test('a note put away stays away until something newer', () async {
    final c = open();
    final notifier = c.read(updatesProvider.notifier);
    await notifier.checkNow();
    await notifier.hide('v0.1.0-test.59');
    expect(c.read(updatesProvider).value!.hidden, {'v0.1.0-test.59'});
    final again = open();
    expect((await again.read(updatesProvider.future)).hidden, {
      'v0.1.0-test.59',
    });
  });

  test('damaged settings are started again', () {
    expect(Updates.fromJson('nonsense').daily, isFalse);
    expect(Updates.fromJson('[1]').hidden, isEmpty);
  });
}
