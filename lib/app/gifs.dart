/// GIFs sent as a short text: `g:` and the GIF's id on GIPHY. Only that text
/// goes over the mesh. The picture comes from GIPHY's website, which then
/// sees this device's internet address, so none is loaded until the person
/// turns GIFs on.
library;

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'link_preview.dart';
import 'place_post.dart';

/// Settings key: '1' while GIFs are shown, absent while they aren't.
const showGifsSetting = 'show_gifs';

/// Whether GIFs are shown.
final showGifsProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(showGifsSetting)
      .map((s) => s[''] == '1'),
);

/// Turns showing GIFs on or off.
Future<void> setShowGifs(MeshStore store, {required bool on}) => on
    ? store.saveSetting(showGifsSetting, '1')
    : store.removeSetting(showGifsSetting);

/// The message that sends the GIF [id].
String gifText(String id) => 'g:$id';

/// The id of the GIF a message is, or null when it's anything else.
String? gifIdIn(String body) =>
    RegExp(r'^g:([A-Za-z0-9]{6,40})$').firstMatch(body)?[1];

/// [body] as one line of a list shows it: a GIF says so instead of its id,
/// and a shared place by its name.
String previewText(String body) =>
    gifIdIn(body) != null ? 'GIF' : placeWords(body) ?? body;

/// The id of the GIF in what someone pasted: a link to it on GIPHY, the id on
/// its own, or a message that is one. Null when the text doesn't say, which
/// goes for GIPHY's short gph.is links too: their code isn't the id.
String? gifIdFromLink(String text) {
  final pasted = text.trim();
  if (gifIdIn(pasted) ?? gifIdIn(gifText(pasted)) case final id?) return id;
  final url = Uri.tryParse(firstWebLink(pasted) ?? 'https://$pasted');
  if (url == null) return null;
  final path = [
    for (final part in url.path.split('/'))
      if (part.isNotEmpty) part,
  ];
  final page = url.host == 'giphy.com' || url.host == 'www.giphy.com';
  final media = RegExp(r'^(i|media\d?)\.giphy\.com$').hasMatch(url.host);
  final id = switch (path) {
    ['gifs' || 'stickers' || 'clips' || 'embed', final name, ...] when page =>
      name.split('-').last,
    // Newer links have a long tracking part before the id.
    ['media', final tracking, final id, ...]
        when media && tracking.startsWith('v1.') =>
      id,
    ['media', final id, ...] when media => id,
    [final file] when url.host == 'i.giphy.com' => file.split('.').first,
    _ => null,
  };
  return id == null ? null : gifIdIn(gifText(id));
}

/// Where GIPHY keeps the GIF [id] at a small size, 200 pixels high. Null when
/// [id] isn't one, so nothing else can end up in the address.
Uri? gifAddress(String id) => gifIdIn(gifText(id)) == null
    ? null
    : Uri.https('i.giphy.com', '/media/$id/200.webp');

/// The GIF [id], or null when it can't be loaded. It's kept in memory while
/// the app runs. A failure is forgotten once it's off the screen, so the GIF
/// is tried again the next time it's shown.
final gifProvider = FutureProvider.autoDispose.family<Uint8List?, String>((
  ref,
  id,
) async {
  final kept = ref.keepAlive();
  final address = gifAddress(id);
  final picture = address == null
      ? null
      : await fetchLinkImage(
          address,
          clientName: 'GIF viewer',
          maxRedirects: 0,
        );
  if (picture == null) kept.close();
  return picture;
});
