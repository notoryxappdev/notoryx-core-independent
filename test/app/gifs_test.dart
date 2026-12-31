import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/gifs.dart';
import 'package:notoryx_core/app/link_preview.dart';
import 'package:notoryx_core/data/data.dart';

import '../support/test_pictures.dart';

const _id = '3o7aD2saalBwwftBIY';

final _dots = sizedJpeg(4, 3);

/// A server on this computer that every request goes to instead of the
/// address it was meant for, as plain HTTP so the test can read it.
class _StandIn extends HttpOverrides {
  _StandIn._(this._server) {
    _server.listen((request) async {
      headers.add({
        for (final name in _headerNames(request)) name: request.headers[name]!,
      });
      await answer(request.response);
      await request.response.close();
    });
  }

  static Future<_StandIn> start() async =>
      _StandIn._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  /// Every address a connection was opened to.
  final asked = <Uri>[];
  final headers = <Map<String, List<String>>>[];

  FutureOr<void> Function(HttpResponse response) answer = _picture;

  static void _picture(HttpResponse response) => response
    ..headers.contentType = ContentType('image', 'webp')
    ..add(_dots);

  static List<String> _headerNames(HttpRequest request) {
    final names = <String>[];
    request.headers.forEach((name, _) => names.add(name));
    return names;
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (url, _, _) {
          asked.add(url);
          return Socket.startConnect(_server.address, _server.port);
        };

  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      'DIRECT';

  Future<void> stop() => _server.close(force: true);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('A message is a GIF', () {
    test('when it is g: and an id, and nothing else', () {
      expect(gifIdIn('g:$_id'), _id);
      expect(gifIdIn('g:abc123'), 'abc123');
      expect(gifIdIn('g:${'a' * 40}'), 'a' * 40);
      expect(gifIdIn(gifText(_id)), _id);
    });

    test('and anything else is not', () {
      for (final body in [
        '',
        'g:',
        'g:abc12',
        'g:${'a' * 41}',
        'g:${'a' * 100000}',
        'G:$_id',
        'g: $_id',
        ' g:$_id',
        'g:$_id ',
        'g:$_id\n',
        'g:$_id\ng:$_id',
        'look g:$_id',
        'g:$_id nice',
        'gg:$_id',
        _id,
        'g:../../x',
        'g:../../../etc/passwd',
        'g:abc/../../def',
        'g:abc%2e%2e',
        'g:abcdef?x=1',
        'g:abcdef#x',
        'g:abcdef@evil.example',
        'g:https://giphy.com/gifs/$_id',
        'g:аbсdеf', // Cyrillic letters that look like Latin ones.
        'g:١٢٣٤٥٦', // Arabic digits.
        'g:abc\u0000def',
      ]) {
        expect(gifIdIn(body), isNull, reason: body);
      }
    });
  });

  group('The id is read from', () {
    test('every kind of link that has it', () {
      const tracking =
          'v1.Y2lkPTc5MGI3NjExOHl5a2J2bmZ0cXN5d2ZkJmVwPXYxX2dpZnM_c2VhcmNo';
      for (final link in [
        'https://giphy.com/gifs/$_id',
        'https://giphy.com/gifs/dog-$_id',
        'https://giphy.com/gifs/dog-happy-3-day-weekend-$_id',
        'https://giphy.com/gifs/dog-happy-$_id/',
        'https://giphy.com/gifs/dog-happy-$_id?utm_source=share&a=b-c',
        'https://giphy.com/gifs/dog-happy-$_id#top',
        'https://giphy.com/gifs/%E2%9C%A8-$_id',
        'https://giphy.com/gifs/$_id/html5',
        'https://giphy.com/stickers/dog-$_id',
        'https://giphy.com/clips/dog-$_id',
        'https://giphy.com/embed/$_id',
        'https://giphy.com/embed/$_id/video',
        'https://www.giphy.com/gifs/dog-$_id',
        'http://giphy.com/gifs/dog-$_id',
        'HTTPS://GIPHY.com/gifs/dog-$_id',
        'giphy.com/gifs/dog-$_id',
        'https://media.giphy.com/media/$_id/giphy.gif',
        'https://media.giphy.com/media/$_id/200w_d.webp?cid=1-2&ct=g',
        for (var n = 0; n <= 9; n++)
          'https://media$n.giphy.com/media/$_id/giphy.gif',
        'https://media3.giphy.com/media/$tracking/$_id/giphy.gif',
        'https://media3.giphy.com/media/$tracking/$_id',
        'https://i.giphy.com/$_id.gif',
        'https://i.giphy.com/$_id.webp',
        'https://i.giphy.com/media/$_id/giphy.webp',
        'https://i.giphy.com/media/$tracking/$_id/200.mp4',
        _id,
        'g:$_id',
      ]) {
        expect(gifIdFromLink(link), _id, reason: link);
        expect(gifIdFromLink('  $link\n'), _id, reason: 'spaces: $link');
      }
    });

    test('a link with words or code around it', () {
      expect(
        gifIdFromLink('Look at this: https://giphy.com/gifs/dog-$_id.'),
        _id,
      );
      expect(
        gifIdFromLink(
          '<iframe src="https://giphy.com/embed/$_id" width="480"></iframe>',
        ),
        _id,
      );
    });

    test('nothing when the link does not say, or is not to a GIF', () {
      for (final text in [
        '',
        '   ',
        'g:../../x',
        'happy dog',
        // GIPHY's short links hold a code of their own: this one leads to
        // the GIF YsTs5ltWtEhnq.
        'http://gph.is/1gsWDcL',
        'https://gph.is/1gsWDcL',
        'https://gph.is/g/1gsWDcL',
        'gph.is/1gsWDcL',
        'https://giphy.com',
        'https://giphy.com/',
        'https://giphy.com/gifs',
        'https://giphy.com/gifs/',
        'https://giphy.com/gifs/dog',
        'https://giphy.com/gifs/dog-$_id-',
        'https://giphy.com/search/happydogs',
        'https://giphy.com/media/$_id/giphy.gif',
        'https://media.giphy.com/$_id.gif',
        'https://media.giphy.com/media/',
        'https://i.giphy.com/gifs/$_id',
        'https://giphy.com/gifs/${'a' * 41}',
        // Odd bytes and ways out of the folder.
        'https://giphy.com/gifs/%2e%2e%2f%2e%2e%2f$_id',
        'https://giphy.com/gifs/%FF%FE',
        'https://giphy.com/gifs/%',
        'https://giphy.com/gifs/../../$_id',
        'https://i.giphy.com/media/../$_id/giphy.gif',
        // Other places, some dressed up as GIPHY.
        'https://example.org/gifs/dog-$_id',
        'https://example.org/https://giphy.com/gifs/dog-$_id',
        'https://giphy.com@example.org/gifs/dog-$_id',
        'https://giphy.com.example.org/gifs/dog-$_id',
        'https://notgiphy.com/gifs/dog-$_id',
        'https://giphy.co/gifs/dog-$_id',
        'https://media10.giphy.com/media/$_id/giphy.gif',
        'https://mediax.giphy.com/media/$_id/giphy.gif',
        'https://i-giphy.com/$_id.gif',
        'https://i.giphy.com.example.org/$_id.gif',
        'https://media.giphy.com.example.org/media/$_id/giphy.gif',
        'https://notmedia.giphy.com/media/$_id/giphy.gif',
        'https://[::1]/gifs/dog-$_id',
        'file:///gifs/$_id',
        'javascript:alert(1)',
      ]) {
        expect(gifIdFromLink(text), isNull, reason: text);
      }
    });

    test('very long or strange text without trouble', () {
      for (final text in [
        'a' * 1000000,
        'https://giphy.com/gifs/${'a-' * 100000}',
        'https://giphy.com/${'gifs/' * 100000}$_id',
        '${'word ' * 100000}$_id',
      ]) {
        expect(gifIdFromLink(text), isNull);
      }
      // Whatever is pasted, the answer is an id or nothing, never an error.
      final random = Random(1);
      final pieces = [
        ...('https:// giphy.com i.giphy.com media1.giphy.com gph.is /gifs/ '
                '/media/ v1. $_id g: - . / .. % %2f %ff [ ] @ : # ? \\ é 💥')
            .split(' '),
        ' ',
        '\n',
        '\u0000',
      ];
      for (var i = 0; i < 20000; i++) {
        final text = [
          for (var n = random.nextInt(8); n >= 0; n--)
            pieces[random.nextInt(pieces.length)],
        ].join();
        final id = gifIdFromLink(text);
        if (id != null) expect(gifIdIn('g:$id'), id, reason: text);
      }
    });
  });

  test('A picture is always asked for at GIPHY, and only by a real id', () {
    expect('${gifAddress(_id)}', 'https://i.giphy.com/media/$_id/200.webp');
    for (final id in [
      '',
      'abc',
      'a' * 41,
      '../../secret',
      'abcdef/../..',
      'abcdef@example.org',
      'https://example.org',
      '$_id\n',
      '$_id?x=1',
    ]) {
      expect(gifAddress(id), isNull, reason: id);
    }
  });

  test('GIFs are off until turned on, and stay as chosen', () async {
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    final store = MeshStore(db);
    Future<bool> shown() async {
      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      final done = Completer<bool>();
      container.listen(
        showGifsProvider,
        (_, now) => done.complete(now.requireValue),
      );
      final value = await done.future;
      container.dispose();
      return value;
    }

    expect(await shown(), isFalse);
    await setShowGifs(store, on: true);
    expect(await store.setting('show_gifs'), '1');
    expect(await shown(), isTrue);
    await setShowGifs(store, on: false);
    expect(await store.setting('show_gifs'), isNull);
    expect(await shown(), isFalse);
    await store.saveSetting('show_gifs', 'yes');
    expect(await shown(), isFalse);
  });

  group('Loading a GIF', () {
    late _StandIn giphy;
    late ProviderContainer container;

    setUp(() async {
      giphy = await _StandIn.start();
      HttpOverrides.global = giphy;
      container = ProviderContainer();
    });
    tearDown(() async {
      container.dispose();
      HttpOverrides.global = null;
      await giphy.stop();
    });

    /// What someone looking at the GIF [id] gets, until they look away.
    Future<Uint8List?> look(String id) async {
      final done = Completer<Uint8List?>();
      final looking = container.listen(gifProvider(id), (_, now) {
        if (!now.isLoading) done.complete(now.requireValue);
      }, fireImmediately: true);
      final picture = await done.future;
      looking.close();
      // Long enough to be forgotten, if it's going to be.
      await container.pump();
      return picture;
    }

    test('asks GIPHY for the picture and says nothing about you', () async {
      giphy.answer = (response) {
        response.headers.add('set-cookie', 'who=you; Domain=giphy.com');
        _StandIn._picture(response);
      };
      expect(await look(_id), _dots);
      expect(await look('abcdef'), _dots);
      expect(giphy.asked, [gifAddress(_id), gifAddress('abcdef')]);
      expect(giphy.headers, hasLength(2));
      for (final sent in giphy.headers) {
        expect(sent['user-agent'], ['GIF viewer']);
        expect(sent['host'], ['i.giphy.com']);
        // Nothing that could tell one person from another, a cookie from
        // last time included.
        expect(
          sent.keys.toSet().difference({
            'user-agent',
            'host',
            'accept-encoding',
            'content-length',
          }),
          isEmpty,
        );
      }
    });

    test('is done once, however often it is shown', () async {
      expect(await look(_id), isNotNull);
      expect(await look(_id), isNotNull);
      expect(giphy.asked, hasLength(1));
    });

    test('is tried again after it failed', () async {
      giphy.answer = (r) => r.statusCode = HttpStatus.notFound;
      expect(await look(_id), isNull);
      giphy.answer = _StandIn._picture;
      expect(await look(_id), _dots);
      expect(giphy.asked, hasLength(2));
    });

    test('never follows it to another website', () async {
      giphy.answer = (r) => r.redirect(Uri.parse('https://example.org/x.gif'));
      expect(await look(_id), isNull);
      expect(giphy.asked, [gifAddress(_id)]);
    });

    test('takes only a picture', () async {
      giphy.answer = (r) => r
        ..headers.contentType = ContentType.html
        ..write('<p>Sign in</p>');
      expect(await look(_id), isNull);
    });

    test('gives up on a missing one that comes with a picture', () async {
      giphy.answer = (r) {
        r.statusCode = HttpStatus.notFound;
        _StandIn._picture(r);
      };
      expect(await look(_id), isNull);
    });

    test('gives up on one that is too big, announced or not', () async {
      for (final announced in [true, false]) {
        giphy.answer = (r) {
          r.headers.contentType = ContentType('image', 'webp');
          if (announced) r.contentLength = maxLinkImageBytes + 1;
          r.add(Uint8List(maxLinkImageBytes + 1));
        };
        expect(await look(_id), isNull, reason: 'announced: $announced');
      }
    });

    test('gives up when there is no internet', () async {
      await giphy.stop();
      expect(await look(_id), isNull);
    });

    test('asks nobody about something that is not an id', () async {
      expect(await look('../../x'), isNull);
      expect(giphy.asked, isEmpty);
    });
  });

  test('a list says GIF instead of its id', () {
    expect(previewText('g:3o7aD2saalBwwftBIY'), 'GIF');
    expect(previewText('g:me too'), 'g:me too');
  });
}
