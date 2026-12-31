import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/coverage_report.dart';
import 'package:notoryx_core/app/coverage_share.dart';
import 'package:notoryx_core/app/coverage_sharing.dart';
import 'package:notoryx_core/app/coverage_targets.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';

import '../support/coverage_rig.dart' show MemoryVault;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late MemoryVault vault;
  late List<({Uri url, String body, Map<String, String> headers})> posts;
  final now = DateTime.utc(2026, 11, 23, 12);

  /// The app opened last.
  late ProviderContainer app;

  /// Holds every answer back until it is let go, when set.
  Completer<void>? gate;

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        coverageVaultProvider.overrideWithValue(vault),
        safetyClockProvider.overrideWithValue(() => now),
        coverageOnWifiProvider.overrideWithValue(() async => true),
        coveragePostProvider.overrideWithValue((url, body, headers) async {
          posts.add((url: url, body: body, headers: headers));
          await gate?.future;
          return (status: 200, body: '{"erased":3}');
        }),
      ],
    );
    addTearDown(c.dispose);
    return app = c;
  }

  setUp(() {
    db = MeshDatabase.inMemory();
    vault = MemoryVault();
    posts = [];
    gate = null;
  });
  tearDown(() => db.close());

  Future<CoverageShareState> loaded(ProviderContainer c) async {
    c.listen(coverageSharingProvider, (_, _) {});
    for (var i = 0; i < 50 && !c.read(coverageSharingProvider).loaded; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return c.read(coverageSharingProvider);
  }

  test('off by default, with delayed, Wi-Fi only and hidden ends', () async {
    final s = (await loaded(container())).settings;
    expect(s.enabled, isFalse);
    expect(s.privacy, CoveragePrivacy.delayed);
    expect(s.wifiOnly, isTrue);
    expect(s.hideEnds, isTrue);
    expect(s.mapper, '');
  });

  test('agreeing turns it on, makes a coverage key and is saved', () async {
    final c = container();
    await loaded(c);
    final sharing = c.read(coverageSharingProvider.notifier);
    expect(await sharing.publicKey(), isNull);
    await sharing.agreeAndStart();
    await sharing.setPrivacy(CoveragePrivacy.live);
    await sharing.setMapper('  Placeholder <Mapper>  ');
    final key = await sharing.publicKey();
    expect(base64.decode(key!), hasLength(32));

    final again = container();
    final s = (await loaded(again)).settings;
    expect(s.enabled, isTrue);
    expect(s.privacy, CoveragePrivacy.live);
    expect(s.mapper, 'Placeholder Mapper');
    expect(await again.read(coverageSharingProvider.notifier).publicKey(), key);
  });

  test('erase sends a signed request for this phone’s key', () async {
    final c = container();
    await loaded(c);
    final sharing = c.read(coverageSharingProvider.notifier);
    // Never shared: nothing to erase, nothing sent.
    expect(await sharing.eraseMyUploads(), 0);
    expect(posts, isEmpty);

    await sharing.agreeAndStart();
    expect(await sharing.eraseMyUploads(), 3);
    final erase = posts.singleWhere((p) => p.url.path == '/v1/erase');
    final body = jsonDecode(erase.body) as Map<String, Object?>;
    expect(body['format'], 'notoryx-coverage-erase/1');
    expect(body['key'], await sharing.publicKey());
    expect(body['time'], '2026-11-23T12:00:00.000Z');
    expect(
      ed.verify(
        ed.PublicKey(base64.decode(body['key']! as String)),
        Uint8List.fromList(utf8.encode(erase.body)),
        base64.decode(erase.headers['X-Notoryx-Signature']!),
      ),
      isTrue,
    );
  });

  test(
    'a key from before moves to secure storage and stays the same',
    () async {
      final seed = base64.encode(List.generate(32, (i) => i + 1));
      final store = MeshStore(db);
      await store.saveSetting('coverage_key_seed', seed);
      final c = container();
      await loaded(c);
      final expected = base64.encode(
        ed.public(ed.newKeyFromSeed(base64.decode(seed))).bytes,
      );
      expect(
        await c.read(coverageSharingProvider.notifier).publicKey(),
        expected,
      );
      expect(await store.setting('coverage_key_seed'), isNull);
      expect(vault.values, {coverageSeedName: seed});
      await c.read(coverageSharingProvider.notifier).agreeAndStart();
      expect(vault.values, {coverageSeedName: seed});
    },
  );

  test('without secure storage sharing stays off', () async {
    vault.broken = true;
    final c = container();
    await loaded(c);
    final sharing = c.read(coverageSharingProvider.notifier);
    await expectLater(sharing.agreeAndStart(), throwsStateError);
    expect(c.read(coverageSharingProvider).settings.enabled, isFalse);
    expect(await sharing.publicKey(), isNull);
  });

  test('other maps are kept, with their API key in secure storage', () async {
    final c = container();
    await loaded(c);
    final sharing = c.read(coverageSharingProvider.notifier);
    const map = CoverageTarget(
      id: '1',
      name: 'Valley map',
      url: 'https://maps.example/upload',
    );
    await sharing.saveTarget(map, apiKey: ' secret ');
    final again = container();
    final kept = (await loaded(again)).settings;
    expect(kept.enabled, isFalse);
    expect(kept.shares, isTrue);
    expect(kept.targets.single.toJson(), map.toJson());
    expect(vault.values[coverageApiKeyName('1')], 'secret');
    expect(
      await MeshStore(db).setting('coverage_share'),
      isNot(contains('secret')),
    );
    // Changing it without a new API key keeps the one there is.
    await again
        .read(coverageSharingProvider.notifier)
        .saveTarget(map.withEnabled(false));
    expect(vault.values[coverageApiKeyName('1')], 'secret');
    await again.read(coverageSharingProvider.notifier).removeTarget('1');
    expect(vault.values, isNot(contains(coverageApiKeyName('1'))));
    expect(again.read(coverageSharingProvider).settings.targets, isEmpty);
  });

  test('stopping turns it off', () async {
    final c = container();
    await loaded(c);
    final sharing = c.read(coverageSharingProvider.notifier);
    await sharing.agreeAndStart();
    await sharing.stop();
    expect(c.read(coverageSharingProvider).settings.enabled, isFalse);
    expect(c.read(coverageSharingProvider).waiting, 0);
    final again = container();
    expect((await loaded(again)).settings.enabled, isFalse);
  });

  test('Wi-Fi or a cable counts; mobile data alone does not', () {
    bool on(List<String> names, {bool usable = true}) =>
        onWifiOrCable([for (final n in names) (name: n, usable: usable)]);
    expect(on(['rmnet_data0', 'lo']), isFalse);
    expect(on(['pdp_ip0']), isFalse);
    expect(on(['ccmni1']), isFalse);
    expect(on(['wlan0', 'rmnet_data0']), isTrue);
    expect(on(['en0', 'pdp_ip0']), isTrue);
    expect(on(['Wi-Fi']), isTrue);
    expect(on(['Ethernet 2']), isTrue);
    expect(on(['wlan0'], usable: false), isFalse);
  });

  const valley = CoverageTarget(
    id: '1',
    name: 'Valley map',
    url: 'https://maps.example/upload',
  );

  /// Readings from hours ago, enough for three requests.
  CoverageLog readings() {
    final log = CoverageLog();
    for (var i = 0; i < coverageCellsPerUpload * 2 + 10; i++) {
      log.hear(
        cell: '88${i.toRadixString(16).padLeft(13, '0')}',
        at: now.subtract(const Duration(hours: 20)),
        session: 1,
        hideEnds: false,
        snr: 1,
        rssi: -90,
      );
    }
    return log;
  }

  Future<void> save(CoverageShareSettings settings, {CoverageLog? log}) async {
    final store = MeshStore(db);
    await store.saveSetting('coverage_share', jsonEncode(settings.toJson()));
    await store.saveSetting(
      'coverage_share_log',
      jsonEncode((log ?? readings()).toJson()),
    );
  }

  Future<void> wait() => Future<void>.delayed(const Duration(milliseconds: 50));

  group('while an upload is on its way', () {
    /// Opens the app with [settings]; the first request hangs.
    Future<CoverageSharing> uploading(CoverageShareSettings settings) async {
      vault.values[coverageSeedName] = base64.encode(
        List.generate(32, (i) => i + 1),
      );
      await save(settings);
      gate = Completer<void>();
      final c = container();
      await loaded(c);
      for (var i = 0; i < 100 && posts.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(posts, hasLength(1));
      return c.read(coverageSharingProvider.notifier);
    }

    /// [change] is done only once that request is, and no more follow it.
    Future<void> endsIt(Future<void> Function() change) async {
      var done = false;
      final changing = change().then((_) => done = true);
      await wait();
      expect(done, isFalse);
      expect(posts, hasLength(1));
      gate!.complete();
      gate = null;
      await changing;
      await wait();
    }

    final own = const CoverageShareSettings().copyWith(enabled: true);

    test('stopping waits for it, and nothing follows', () async {
      final sharing = await uploading(own);
      await endsIt(sharing.stop);
      expect(posts, hasLength(1));
      expect(sharing.state.waiting, 0);
    });

    test('changing the privacy waits for it, and nothing follows', () async {
      final sharing = await uploading(own);
      await endsIt(() => sharing.setPrivacy(CoveragePrivacy.anonymous));
      expect(posts, hasLength(1));
    });

    test('the cover holds the rest back until it is gone', () async {
      final sharing = await uploading(own);
      app.read(coverModeProvider.notifier).raise();
      gate!.complete();
      gate = null;
      await wait();
      await sharing.upload();
      expect(posts, hasLength(1));
      app.read(coverModeProvider.notifier).drop();
      await sharing.upload();
      expect(posts, hasLength(3));
    });

    test('nothing goes out after the erasing', () async {
      final sharing = await uploading(own);
      await endsIt(sharing.eraseMyUploads);
      expect([for (final p in posts) p.url.path], ['/v1/reports', '/v1/erase']);
      // What was recorded before stays here, also later on.
      await sharing.upload();
      expect(posts, hasLength(2));
    });

    for (final (name, change)
        in <(String, Future<void> Function(CoverageSharing))>[
          ('turning it off', (s) => s.saveTarget(valley.withEnabled(false))),
          ('removing it', (s) => s.removeTarget('1')),
          (
            'another privacy',
            (s) => s.saveTarget(
              CoverageTarget.fromJson({
                ...valley.toJson(),
                'privacy': CoveragePrivacy.anonymous.name,
              })!,
            ),
          ),
        ]) {
      test('on another map, $name waits for it too', () async {
        final sharing = await uploading(
          const CoverageShareSettings().copyWith(targets: [valley]),
        );
        await endsIt(() => change(sharing));
        expect(posts, hasLength(1));
      });
    }
  });

  test('another address counts as a new map, and needs its key', () async {
    vault.values[coverageApiKeyName('1')] = 'secret';
    await save(const CoverageShareSettings().copyWith(targets: [valley]));
    // Not sent yet: no Wi-Fi.
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        coverageVaultProvider.overrideWithValue(vault),
        safetyClockProvider.overrideWithValue(() => now),
        coverageOnWifiProvider.overrideWithValue(() async => false),
      ],
    );
    addTearDown(c.dispose);
    int waiting() =>
        c.read(coverageSharingProvider).targetStatus['1']?.waiting ?? 0;
    expect((await loaded(c)).settings.targets.single.enabled, isTrue);
    expect(waiting(), greaterThan(0));
    CoverageTarget at(String url) =>
        CoverageTarget.fromJson({...valley.toJson(), 'url': url})!;
    final sharing = c.read(coverageSharingProvider.notifier);
    // The same server keeps the key, but gets none of the old readings.
    await sharing.saveTarget(at('https://maps.example/v2'));
    expect(vault.values[coverageApiKeyName('1')], 'secret');
    expect(waiting(), 0);
    // Another server never sees the old key.
    await sharing.saveTarget(at('https://other.example/up'));
    expect(vault.values, isNot(contains(coverageApiKeyName('1'))));
    await sharing.saveTarget(at('https://third.example/up'), apiKey: 'new');
    expect(vault.values[coverageApiKeyName('1')], 'new');
  });

  group('damaged data', () {
    test('a damaged log starts empty and leaves the settings', () async {
      final own = const CoverageShareSettings().copyWith(
        enabled: true,
        mapper: 'Sam',
        targets: [valley],
      );
      for (final log in ['nonsense', '[1]', '{"buckets":[5]}']) {
        await save(own);
        await MeshStore(db).saveSetting('coverage_share_log', log);
        final c = container();
        final s = await loaded(c);
        expect(s.settings.enabled, isTrue, reason: log);
        expect(s.settings.mapper, 'Sam');
        expect(s.settings.targets, hasLength(1));
        expect(c.read(coverageSharingProvider.notifier).hexagons(), isEmpty);
        c.dispose();
      }
    });

    test('damaged settings never turn sharing on, nor lose the log', () async {
      for (final raw in [
        'nonsense',
        '[true]',
        '{"enabled":"yes"}',
        '{"enabled":true}',
        '{"enabled":true,"privacy":"x"}',
        '{"enabled":true,"privacy":7}',
      ]) {
        await save(const CoverageShareSettings());
        await MeshStore(db).saveSetting('coverage_share', raw);
        final c = container();
        final s = await loaded(c);
        expect(s.settings.shares, isFalse, reason: raw);
        expect(s.settings.hideEnds, isTrue);
        expect(c.read(coverageSharingProvider.notifier).hexagons(), isNotEmpty);
        await wait();
        expect(posts, isEmpty);
        c.dispose();
      }
    });
  });

  group('one request', () {
    late HttpServer server;
    late Uri url;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      url = Uri.parse('http://127.0.0.1:${server.port}/up');
    });
    tearDown(() => server.close(force: true));

    test('reads no more of an answer than it needs', () async {
      server.listen((r) async {
        await r.drain<void>();
        r.response.add(List.filled(coverageReplyMaxBytes * 3, 0x61));
        await r.response.close().catchError((_) => null);
      });
      final res = await coverageHttpPost(url, '{}', const {});
      expect((res.status, res.body.length), (200, coverageReplyMaxBytes));
    });

    test('an answer that never ends is cut off in time', () async {
      server.listen((r) async {
        await r.drain<void>();
        r.response.bufferOutput = false;
        // Something keeps coming, so waiting for each piece isn't enough.
        final drip = Timer.periodic(
          const Duration(milliseconds: 20),
          (_) => r.response.write('a'),
        );
        await r.response.done.catchError((_) => null);
        drip.cancel();
      });
      await expectLater(
        coverageHttpPost(
          url,
          '{}',
          const {},
          limit: const Duration(milliseconds: 300),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });
  });

  test('reports are signed and checked on another thread', () async {
    final c = container();
    final work = c.read(coverageWorkProvider);
    final report = await makeCoverageReportAway(
      work,
      readings().reportable.take(3).toList(),
      key: CoverageKey.generate(),
      created: now,
    );
    final result = await checkCoverageReportAway(work, report, now);
    expect((result.check!.accepted, result.check!.whole), (3, true));
  });
}
