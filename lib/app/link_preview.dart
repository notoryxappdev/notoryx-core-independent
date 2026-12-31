/// Link previews: the title and summary a web page gives about itself.
/// Loading one contacts that website, which then sees this device's
/// internet address, so previews load only when asked unless the person
/// turns automatic previews on.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';
import 'picture_check.dart';

const linkPreviewsAutoSetting = 'link_previews_auto';

/// Most of a page read, in bytes. The tags needed are near the top.
const _maxBytes = 256 * 1024;

/// Chinese and Japanese put no space between a link and what follows it.
final _webLink = RegExp(
  r'https?://[^\s<>"\u3000-\u303F\uFF01-\uFF0F\uFF1A-\uFF20\uFF3B-\uFF40\uFF5B-\uFF65]+',
  caseSensitive: false,
);

/// [link] without the punctuation of the sentence around it. A bracket stays
/// when it was opened in the link itself.
String _trimmed(String link) {
  var end = link.length;
  int count(String c) => c.allMatches(link.substring(0, end)).length;
  while (end > 0) {
    final last = link[end - 1];
    final loose = switch (last) {
      ')' => count(')') > count('('),
      ']' => count(']') > count('['),
      _ => '.,;:!?'.contains(last),
    };
    if (!loose) break;
    end--;
  }
  return link.substring(0, end);
}

/// The web links in [text], without trailing punctuation, and where they are.
List<({int start, String link})> webLinks(String text) => [
  for (final m in _webLink.allMatches(text))
    (start: m.start, link: _trimmed(m[0]!)),
];

/// The first web link in [text].
String? firstWebLink(String text) => webLinks(text).firstOrNull?.link;

typedef LinkPreview = ({String title, String? description, String site});

String _decode(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&#x27;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Reads the title and description from [html]. Null if it has no title.
LinkPreview? parseLinkPreview(String html, Uri url) {
  String? meta(String name) {
    for (final tag in RegExp(
      r'<meta\b[^>]*>',
      caseSensitive: false,
    ).allMatches(html)) {
      final t = tag[0]!;
      final key = RegExp(
        '(?:property|name)\\s*=\\s*["\']$name["\']',
        caseSensitive: false,
      );
      if (!key.hasMatch(t)) continue;
      final content = RegExp(
        r'''content\s*=\s*["']([^"']*)["']''',
        caseSensitive: false,
      ).firstMatch(t);
      if (content != null && content[1]!.trim().isNotEmpty) {
        return _decode(content[1]!);
      }
    }
    return null;
  }

  final title =
      meta('og:title') ??
      meta('twitter:title') ??
      switch (RegExp(
        r'<title[^>]*>([^<]*)</title>',
        caseSensitive: false,
      ).firstMatch(html)) {
        final m? when m[1]!.trim().isNotEmpty => _decode(m[1]!),
        _ => null,
      };
  if (title == null) return null;
  final description = meta('og:description') ?? meta('description');
  return (
    title: title.length > 120 ? '${title.substring(0, 117)}…' : title,
    description: description == null
        ? null
        : description.length > 200
        ? '${description.substring(0, 197)}…'
        : description,
    site: meta('og:site_name') ?? url.host,
  );
}

/// Fetches a page and reads its preview. Null on any failure.
Future<LinkPreview?> fetchLinkPreview(Uri url) async {
  if (url.scheme != 'https' && url.scheme != 'http') return null;
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..userAgent = 'NOTORYX-Independent link preview';
  try {
    final request = await client
        .getUrl(url)
        .timeout(const Duration(seconds: 5));
    request.maxRedirects = 3;
    final response = await request.close().timeout(const Duration(seconds: 8));
    final type = response.headers.contentType;
    if (response.statusCode != 200 || type == null || type.subType != 'html') {
      return null;
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 8))) {
      bytes.addAll(chunk);
      if (bytes.length >= _maxBytes) break;
    }
    return parseLinkPreview(
      utf8.decode(bytes, allowMalformed: true),
      response.redirects.isEmpty ? url : response.redirects.last.location,
    );
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Loads previews. Tests replace it.
final linkPreviewFetcherProvider = Provider<Future<LinkPreview?> Function(Uri)>(
  (ref) => fetchLinkPreview,
);

final linkPreviewProvider = FutureProvider.family<LinkPreview?, String>(
  (ref, url) => ref.read(linkPreviewFetcherProvider)(Uri.parse(url)),
);

class LinkPreviewsAuto extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async =>
      await ref.read(storeProvider).setting(linkPreviewsAutoSetting) == '1';

  Future<void> set(bool on) async {
    await ref
        .read(storeProvider)
        .saveSetting(linkPreviewsAutoSetting, on ? '1' : '0');
    state = AsyncData(on);
  }
}

final linkPreviewsAutoProvider = AsyncNotifierProvider<LinkPreviewsAuto, bool>(
  LinkPreviewsAuto.new,
);

/// Largest image loaded from a link, in bytes.
const maxLinkImageBytes = 3 * 1024 * 1024;

/// Whether [url] points straight at a picture or GIF.
bool isImageLink(String url) {
  final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
  return RegExp(r'\.(gif|png|jpe?g|webp)$').hasMatch(path);
}

/// The picture at [url], or null if it isn't one, is too big, or fails.
/// The website is told [clientName], and may send the request on to another
/// address up to [maxRedirects] times.
Future<Uint8List?> fetchLinkImage(
  Uri url, {
  String clientName = 'NOTORYX-Independent link preview',
  int maxRedirects = 3,
}) async {
  if (url.scheme != 'https' && url.scheme != 'http') return null;
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..userAgent = clientName;
  try {
    final request = await client
        .getUrl(url)
        .timeout(const Duration(seconds: 5));
    request.maxRedirects = maxRedirects;
    final response = await request.close().timeout(const Duration(seconds: 10));
    final type = response.headers.contentType;
    if (response.statusCode != 200 ||
        type == null ||
        type.primaryType != 'image') {
      return null;
    }
    if (response.contentLength > maxLinkImageBytes) return null;
    final bytes = BytesBuilder();
    await for (final chunk in response.timeout(const Duration(seconds: 15))) {
      bytes.add(chunk);
      if (bytes.length > maxLinkImageBytes) return null;
    }
    return checkedPicture(bytes.takeBytes());
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

final linkImageFetcherProvider = Provider<Future<Uint8List?> Function(Uri)>(
  (ref) => fetchLinkImage,
);

final linkImageProvider = FutureProvider.family<Uint8List?, String>(
  (ref, url) async =>
      checkedPicture(await ref.read(linkImageFetcherProvider)(Uri.parse(url))),
);
