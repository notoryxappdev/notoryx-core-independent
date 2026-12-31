import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notoryx_core/app/rule_web.dart';

void main() {
  test('https anywhere, http only on the local network', () {
    for (final ok in [
      'https://example.org/hook?a=1',
      ' https://example.org ',
      'http://192.168.1.4:8123/x',
      'http://10.0.0.2',
      'http://172.16.0.1',
      'http://hub.local/x',
      'http://localhost:80',
      'http://[fd00::1]/',
      'http://[fe80::1]/',
    ]) {
      expect(ruleWebAddress(ok), isNotNull, reason: ok);
    }
    for (final bad in [
      '',
      'example.org',
      'http://example.org',
      'http://172.32.0.1',
      'http://192.169.0.1',
      'http://10.example.org',
      'http://local.example.org',
      'http://[2001:db8::1]/',
      'ftp://192.168.1.4',
      'file:///etc/hosts',
      'https://name:secret@example.org',
      'https://example.org/${'x' * maxRuleAddress}',
    ]) {
      expect(ruleWebAddress(bad), isNull, reason: bad);
    }
  });

  test('says exactly five things', () {
    final body = jsonDecode(
      ruleWebBody(
        rule: 'R',
        at: DateTime.utc(2026, 1, 2, 3),
        battery: 50,
        node: 'Sam',
        text: 'Hi',
      ),
    );
    expect(body, {
      'rule': 'R',
      'time': '2026-01-02T03:00:00.000Z',
      'battery': 50,
      'node': 'Sam',
      'text': 'Hi',
    });
  });

  final asked = <String>[];
  Future<bool> call(
    String address,
    http.Response Function(http.Request request) answer,
  ) {
    asked.clear();
    return callRuleWeb(
      MockClient((r) async {
        asked.add('${r.method} ${r.url} ${r.body}');
        return answer(r);
      }),
      Uri.parse(address),
      'b',
    );
  }

  test('posts, and goes by the status alone', () async {
    expect(
      await call('https://a.org/x', (_) => http.Response('huge' * 9999, 204)),
      isTrue,
    );
    expect(asked, ['POST https://a.org/x b']);
    expect(await call('https://a.org', (_) => http.Response('', 500)), isFalse);
    expect(await call('https://a.org', (_) => throw 'no network'), isFalse);
  });

  test('follows a redirect only to the same host', () async {
    http.Response to(String where) =>
        http.Response('', 307, headers: {'location': where});
    expect(
      await call(
        'https://a.org/x',
        (r) => r.url.path == '/y' ? http.Response('', 200) : to('/y'),
      ),
      isTrue,
    );
    for (final where in ['https://b.org/y', 'http://a.org/y']) {
      expect(await call('https://a.org/x', (_) => to(where)), isFalse);
      expect(asked, hasLength(1), reason: where);
    }
    expect(await call('https://a.org/x', (_) => to('/x')), isFalse);
    expect(asked.length, lessThan(6));
  });

  test('gives up after ten seconds', () {
    fakeAsync((time) {
      bool? done;
      unawaited(
        callRuleWeb(
          MockClient((_) => Completer<http.Response>().future),
          Uri.parse('https://a.org'),
          '',
        ).then((v) => done = v),
      );
      time.elapse(const Duration(seconds: 9));
      expect(done, isNull);
      time.elapse(const Duration(seconds: 2));
      expect(done, isFalse);
    });
  });
}
