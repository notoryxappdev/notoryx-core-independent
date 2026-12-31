/// Telling apart the pieces of one photo that don't belong together.
///
/// Anyone on a channel can send pieces under a photo's number, and nothing
/// in a piece says who made it. So pieces that disagree are all kept, up to
/// a few, and the set that fits together is the photo.
library;

import 'dart:typed_data';

import 'colour_photo.dart';

/// A piece as it is kept: [variant] 0 came first for its number and count,
/// the others said something else later.
typedef StoredPiece = ({int index, int count, int variant, Uint8List data});

/// Different pieces kept for one number and count.
const maxPieceVariants = 3;

/// The number a piece is stored under, so that those with another count or
/// other contents have a place of their own. One from before this is its
/// plain index.
int storedPieceSlot(int index, int count, int variant) =>
    variant << 16 | count << 8 | index;

StoredPiece storedPiece(int slot, int count, Uint8List data) =>
    (index: slot & 0xFF, count: count, variant: slot >> 16, data: data);

/// The pieces that say there are [count] in all, by number, first come
/// first.
typedef PieceGroup = ({int count, Map<int, List<Uint8List>> pieces});

List<PieceGroup> pieceGroups(Iterable<StoredPiece> all) {
  final sorted = [...all]
    ..sort(
      (a, b) => storedPieceSlot(
        a.index,
        a.count,
        a.variant,
      ).compareTo(storedPieceSlot(b.index, b.count, b.variant)),
    );
  final groups = <int, Map<int, List<Uint8List>>>{};
  for (final p in sorted) {
    ((groups[p.count] ??= {})[p.index] ??= []).add(p.data);
  }
  return [
    for (final MapEntry(:key, :value) in groups.entries)
      (count: key, pieces: value),
  ];
}

/// The most ways of putting one group together that are tried.
const maxPieceTries = 64;

/// Ways to put [pieces] together: the ones that came first, then with one of
/// them changed, then the rest, [maxPieceTries] at most.
Iterable<Map<int, Uint8List>> pieceChoices(
  Map<int, List<Uint8List>> pieces,
) sync* {
  final first = {
    for (final MapEntry(:key, :value) in pieces.entries) key: value.first,
  };
  yield first;
  var tries = 1;
  final open = [
    for (final MapEntry(:key, :value) in pieces.entries)
      if (value.length > 1) key,
  ];
  for (final key in open) {
    for (final other in pieces[key]!.skip(1)) {
      if (tries++ >= maxPieceTries) return;
      yield {...first, key: other};
    }
  }
  // Counting up through every mix; those with fewer than two changes have
  // been.
  final picked = List.filled(open.length, 0);
  while (true) {
    var i = 0;
    while (i < open.length && ++picked[i] == pieces[open[i]]!.length) {
      picked[i++] = 0;
    }
    if (i == open.length) return;
    if (picked.where((p) => p > 0).length < 2) continue;
    if (tries++ >= maxPieceTries) return;
    yield {
      ...first,
      for (final (i, key) in open.indexed) key: pieces[key]![picked[i]],
    };
  }
}

/// What a photo has come to, [T] being the picture: how many pieces of how
/// many are here.
typedef FoundPhoto<T> = ({
  PhotoProgress progress,
  T? picture,
  int have,
  int count,
});

int _rank(PhotoProgress p) => switch (p) {
  PhotoProgress.whole => 3,
  PhotoProgress.rough => 2,
  PhotoProgress.waiting => 1,
  PhotoProgress.damaged => 0,
};

/// The best photo in [all], put together with [assemble], or null when there
/// is nothing at all.
FoundPhoto<T>? bestPhoto<T>(
  Iterable<StoredPiece> all,
  ({PhotoProgress progress, T? picture}) Function(
    Map<int, Uint8List> pieces,
    int count,
  )
  assemble,
) {
  FoundPhoto<T>? best;
  for (final (:count, :pieces) in pieceGroups(all)) {
    var photo = (progress: PhotoProgress.damaged, picture: null as T?);
    for (final choice in pieceChoices(pieces)) {
      photo = assemble(choice, count);
      if (photo.progress != PhotoProgress.damaged) break;
    }
    final have = pieces.keys.where((i) => i < count).length;
    final now = _rank(photo.progress);
    final before = best == null ? -1 : _rank(best.progress);
    if (now > before || (now == before && have > best!.have)) {
      best = (
        progress: photo.progress,
        picture: photo.picture,
        have: have,
        count: count,
      );
    }
  }
  return best;
}
