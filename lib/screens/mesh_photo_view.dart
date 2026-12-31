import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/photo_making.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/protocol/colour_photo.dart';
import '../radio/protocol/mesh_photo.dart';

/// The pieces stored under a photo's file key.
final _piecesProvider = StreamProvider.autoDispose
    .family<List<PhotoChunk>, ({String radioKey, int file})>(
      (ref, p) => uncovered(
        ref,
        const [],
        () => ref.watch(storeProvider).watchPhoto(p.radioKey, p.file),
      ),
    );

/// A colour photo as far as its pieces have come, and how many there are.
final _colourProvider = FutureProvider.autoDispose
    .family<
      ({ShownPhoto photo, int have, int count})?,
      ({String radioKey, int file})
    >((ref, p) async {
      final chunks = await ref.watch(_piecesProvider(p).future);
      if (chunks.isEmpty) return null;
      final count = chunks.first.count;
      final photo = await ref.read(photoAssemblerProvider)({
        for (final c in chunks) c.idx: c.data,
      }, count);
      return (
        photo: photo,
        have: chunks.where((c) => c.idx < count).length,
        count: count,
      );
    });

/// How long after its post a photo may still be on its way. After this the
/// missing pieces aren't coming.
const photoGivenUpAfter = Duration(minutes: 10);

/// A mesh photo, or how many of its pieces have arrived. It is looked up by
/// the key of the channel it is shown in, so a photo never turns up in
/// another channel that took its slot.
class MeshPhotoView extends ConsumerWidget {
  const MeshPhotoView({
    required this.caption,
    required this.thread,
    required this.storedAt,
    super.key,
  });

  /// The post the photo came with, which names it.
  final String caption;

  /// The chat the post is in.
  final String thread;

  /// When the post was stored here, Unix milliseconds.
  final int storedAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider) ?? '';
    final secret = (ref.watch(channelsProvider(radioKey)).value ?? const [])
        .where((c) => Threads.channel(c.slot) == thread)
        .firstOrNull
        ?.secret;
    final colourId = colourPhotoIdIn(caption);
    final id = colourId ?? photoIdIn(caption)!;
    final late =
        ref
            .read(safetyClockProvider)()
            .difference(DateTime.fromMillisecondsSinceEpoch(storedAt)) >
        photoGivenUpAfter;
    final file = secret == null
        ? null
        : photoFileKey(secret, id, colour: colourId != null);

    if (colourId != null) {
      final seen = file == null
          ? null
          : ref.watch(_colourProvider((radioKey: radioKey, file: file))).value;
      if (seen == null) {
        return _Note(late ? l10n.cphotoGone : l10n.photoWaiting);
      }
      final (:photo, :have, :count) = seen;
      final note = switch (photo.progress) {
        PhotoProgress.whole => null,
        PhotoProgress.damaged => l10n.cphotoDamaged,
        _ when late => l10n.cphotoIncomplete(have, count),
        _ => l10n.photoArriving(have, count),
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (photo.file case final picture?) _Picture(picture),
          if (note != null) _Note(note),
        ],
      );
    }

    List<PhotoChunk> pieces(int file) =>
        ref.watch(_piecesProvider((radioKey: radioKey, file: file))).value ??
        const [];
    var chunks = file == null ? const <PhotoChunk>[] : pieces(file);
    // Photos from before they were filed by channel.
    if (chunks.isEmpty) chunks = pieces(id);
    if (chunks.isEmpty) {
      return _Note(late ? l10n.cphotoGone : l10n.photoWaiting);
    }
    final count = chunks.first.count;
    final photo = assemblePhoto({for (final c in chunks) c.idx: c.data}, count);
    if (photo != null) return _Picture(photo);
    return _Note(
      late
          ? l10n.cphotoIncomplete(chunks.length, count)
          : l10n.photoArriving(chunks.length, count),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: Theme.of(context).textTheme.bodySmall);
}

/// The picture itself, softened a little as it is shown larger than it is.
class _Picture extends StatelessWidget {
  const _Picture(this.file);

  final Uint8List file;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: context.l10n.photo,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.memory(
        file,
        width: 240,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        errorBuilder: (context, _, _) => _Note(context.l10n.cphotoDamaged),
      ),
    ),
  );
}
