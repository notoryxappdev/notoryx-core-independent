import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/coverage_share.dart';
import 'package:notoryx_core/app/coverage_targets.dart';

const _cell = '8844d98061fffff';
const _other = '8844d98139fffff';

void main() {
  final heardAt = DateTime.utc(2026, 12, 30, 9, 3);
  final later = DateTime.utc(2026, 12, 30, 15);

  CoverageLog log() {
    final log = CoverageLog();
    for (final (cell, repeater) in [(_cell, 'A1'), (_other, null)]) {
      log.hear(
        cell: cell,
        at: heardAt,
        session: 1,
        hideEnds: false,
        snr: -3.5,
        rssi: -101,
        repeater: repeater,
      );
    }
    return log;
  }

  CoverageTarget target({
    CoverageTargetFormat format = CoverageTargetFormat.hexagons,
    CoveragePrivacy privacy = CoveragePrivacy.delayed,
  }) => CoverageTarget(
    id: 'x',
    name: 'Valley map',
    url: 'https://maps.example/up',
    format: format,
    privacy: privacy,
  );

  test('only plain https addresses are taken', () {
    expect(
      '${coverageTargetUrl(' https://a.example/x?y=1 ')}',
      'https://a.example/x?y=1',
    );
    for (final bad in [
      '',
      'a.example',
      'http://a.example',
      'https://',
      'https://me:pw@a.example',
      'https://a.example/#x',
      'file:///etc',
    ]) {
      expect(coverageTargetUrl(bad), isNull, reason: bad);
    }
  });

  test('a map survives saving, and a damaged one is dropped', () {
    final t = target(
      format: CoverageTargetFormat.points,
      privacy: CoveragePrivacy.anonymous,
    );
    expect(
      CoverageTarget.fromJson(jsonDecode(jsonEncode(t.toJson())))!.toJson(),
      t.toJson(),
    );
    expect(CoverageTarget.fromJson({...t.toJson(), 'url': 'http://x'}), isNull);
    expect(CoverageTarget.fromJson('x'), isNull);
    // Nothing says it is on, so it is off.
    expect(
      CoverageTarget.fromJson(t.toJson()..remove('enabled'))!.enabled,
      isFalse,
    );
  });

  test('hexagons go out signed, with the API key, and only once', () async {
    final l = log();
    final posts = <(Uri, String, Map<String, String>)>[];
    Future<int> send() => uploadToTarget(
      log: l,
      target: target(),
      post: (url, body, headers) async {
        posts.add((url, body, headers));
        return (status: 202, body: '');
      },
      now: later,
      centreOf: (_) => null,
      key: CoverageKey.generate(),
      apiKey: 'secret',
    );
    expect(await send(), 2);
    final (url, body, headers) = posts.single;
    expect('$url', 'https://maps.example/up');
    expect(headers['X-API-Key'], 'secret');
    expect(headers['X-Notoryx-Signature'], isNotNull);
    expect((jsonDecode(body) as Map)['cells'], hasLength(2));
    expect(await send(), 0);
    expect(posts, hasLength(1));
    // The project's own map still waits for the same readings.
    expect(l.due(later, CoveragePrivacy.delayed), hasLength(2));
  });

  test('the other format has one point for each repeater', () async {
    final l = log();
    String? body;
    Map<String, String>? headers;
    await uploadToTarget(
      log: l,
      target: target(format: CoverageTargetFormat.points),
      post: (url, b, h) async {
        body = b;
        headers = h;
        return (status: 200, body: '');
      },
      now: later,
      centreOf: (_) => const LatLng(46.5, 8.25),
      key: CoverageKey.generate(),
    );
    expect(jsonDecode(body!), {
      'data': [
        {
          'type': 'RX',
          'lat': 46.5,
          'lon': 8.25,
          'timestamp':
              DateTime.utc(2026, 12, 30, 9).millisecondsSinceEpoch ~/ 1000,
          'external_antenna': false,
          'noisefloor': null,
          'power': null,
          'heard_repeats': 'A1(-3.50)',
        },
      ],
    });
    expect(headers!.keys, ['Content-Type']);
    // The hexagon without a repeater has nothing to say there, so it is
    // settled as well.
    expect(l.waitingFor('x'), 0);
  });

  test('a refusal is thrown and keeps the readings waiting', () async {
    final l = log();
    await expectLater(
      uploadToTarget(
        log: l,
        target: target(),
        post: (_, _, _) async => (status: 403, body: 'no key'),
        now: later,
        centreOf: (_) => null,
        key: CoverageKey.generate(),
      ),
      throwsA(isA<CoverageServerException>()),
    );
    expect(l.waitingFor('x'), 2);
  });

  test(
    'readings wait for their delay, and anonymous ones carry no key',
    () async {
      final l = log();
      Future<int> send(DateTime now, List<String> bodies) => uploadToTarget(
        log: l,
        target: target(privacy: CoveragePrivacy.anonymous),
        post: (_, body, headers) async {
          expect(headers, isNot(contains('X-Notoryx-Signature')));
          bodies.add(body);
          return (status: 200, body: '');
        },
        now: now,
        centreOf: (_) => null,
        key: CoverageKey.generate(),
      );
      final bodies = <String>[];
      expect(await send(later, bodies), 0);
      expect(await send(later.add(const Duration(days: 3)), bodies), 2);
      expect(bodies.single, isNot(contains('"key"')));
      expect(bodies.single, isNot(contains('"sig"')));
    },
  );

  test('nothing more is posted once it may not', () async {
    // Three requests' worth.
    CoverageLog many() {
      final l = CoverageLog();
      for (var i = 0; i < coverageCellsPerUpload * 2 + 10; i++) {
        l.hear(
          cell: '88${i.toRadixString(16).padLeft(13, '0')}',
          at: heardAt,
          session: 1,
          hideEnds: false,
          snr: 1,
          rssi: -90,
        );
      }
      return l;
    }

    var posts = 0;
    var on = true;
    Future<({int status, String body})> post(_, _, _) async {
      posts++;
      on = false;
      return (status: 200, body: '');
    }

    final much = later.add(const Duration(days: 3));
    final sent = await uploadToTarget(
      log: many(),
      target: target(privacy: CoveragePrivacy.anonymous),
      post: post,
      still: () => on,
      now: much,
      centreOf: (_) => null,
      key: CoverageKey.generate(),
    );
    expect((sent, posts), (coverageCellsPerUpload, 1));

    posts = 0;
    on = true;
    final own = many();
    Future<int> upload(bool Function() still) => uploadDue(
      log: own,
      privacy: CoveragePrivacy.anonymous,
      key: CoverageKey.generate(),
      post: post,
      still: still,
      now: much,
    );
    expect(await upload(() => on), coverageCellsPerUpload);
    expect(posts, 1);
    expect(await upload(() => false), 0);
    expect(posts, 1);
    // The rest goes in the requests it takes, each once.
    expect(await upload(() => true), coverageCellsPerUpload + 10);
    expect(posts, 3);
    expect(own.due(much, CoveragePrivacy.anonymous), isEmpty);
  });

  test('a map that can’t say what was agreed to is off', () {
    final j = target().toJson();
    expect(CoverageTarget.fromJson(j)!.enabled, isTrue);
    expect(CoverageTarget.fromJson({...j, 'privacy': 'x'})!.enabled, isFalse);
    expect(CoverageTarget.fromJson({...j, 'format': 'x'})!.enabled, isFalse);
  });

  test('the same server is the same host and port', () {
    const url = 'https://maps.example/up';
    expect(sameCoverageServer(url, 'https://maps.example/v2?x=1'), isTrue);
    expect(sameCoverageServer(url, 'https://maps.example:8443/up'), isFalse);
    expect(sameCoverageServer(url, 'https://other.example/up'), isFalse);
  });
}
