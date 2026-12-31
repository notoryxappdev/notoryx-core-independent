/// A trace along a path the person types in as repeater IDs, whether or not
/// the radio has a route like it.
library;

import 'dart:typed_data';

import '../radio/radio.dart';

/// The most bytes of IDs that can be typed.
const maxTypedPathBytes = 64;

/// The longest trace command the radio takes. The first ten bytes aren't
/// IDs.
const maxTraceCommandBytes = 172;
const _commandStart = 10;

/// The most repeaters one trace can visit.
const maxTraceHops = 64;

/// How long to wait for the radio to say it takes the trace on.
const traceAcceptTime = Duration(seconds: 15);

/// Why typed text isn't a path.
enum TypedPathProblem {
  /// Something in it isn't a hex digit. Names aren't accepted.
  notHex,

  /// An ID isn't 1, 2 or 3 bytes, or an unbroken row of digits doesn't
  /// divide into whole IDs.
  oddLength,

  /// The IDs aren't all as long as each other.
  mixed,

  /// More IDs than a trace can carry.
  tooLong,
}

/// What reading typed text gave: the IDs in lower case hex, each [idBytes]
/// long, or why it isn't a path. Both are empty for empty text.
typedef TypedPath = ({
  List<String> ids,
  int idBytes,
  TypedPathProblem? problem,
});

final _between = RegExp(r'[\s,;/\\>→⟶➔➜\-‐‑‒–—=]+');
final _hex = RegExp(r'^[0-9a-f]+$');

/// Reads repeater IDs from [text]: separated by commas, spaces, arrows,
/// slashes or dashes, or one unbroken row that is cut at [radioIdBytes].
TypedPath readTypedPath(String text, {required int radioIdBytes}) {
  TypedPath no(TypedPathProblem why) =>
      (ids: const [], idBytes: radioIdBytes, problem: why);
  final parts = [
    for (final p in text.trim().toLowerCase().split(_between))
      if (p.isNotEmpty) p,
  ];
  if (parts.isEmpty) {
    return (ids: const [], idBytes: radioIdBytes, problem: null);
  }
  if (parts.any((p) => !_hex.hasMatch(p))) return no(TypedPathProblem.notHex);
  final int size;
  final List<String> ids;
  if (parts.length == 1 && parts.single.length > 2) {
    final row = parts.single;
    size = radioIdBytes;
    if (row.length % (size * 2) != 0) return no(TypedPathProblem.oddLength);
    ids = [
      for (var i = 0; i < row.length; i += size * 2)
        row.substring(i, i + size * 2),
    ];
  } else {
    if (parts.any((p) => p.length.isOdd || p.length > 6)) {
      return no(TypedPathProblem.oddLength);
    }
    size = parts.first.length ~/ 2;
    if (parts.any((p) => p.length != size * 2)) {
      return no(TypedPathProblem.mixed);
    }
    ids = parts;
  }
  if (ids.length * size > maxTypedPathBytes) {
    return no(TypedPathProblem.tooLong);
  }
  return (ids: ids, idBytes: size, problem: null);
}

/// Why a typed path can't be sent.
enum TypedTraceProblem {
  /// The way there and back is more than one trace can carry.
  tooLong,

  /// The trace command has no 3 byte IDs, and nobody known has this one, so
  /// it can't be filled in to 4 bytes.
  idNotKnown,

  /// Several known repeaters have it.
  idShared,
}

/// A trace ready to send, or why it can't be.
sealed class TypedTracePlan {
  const TypedTracePlan();
}

final class TypedTraceReady extends TypedTracePlan {
  const TypedTraceReady({
    required this.hops,
    required this.hashBytes,
    required this.roundTrip,
  });

  final List<Uint8List> hops;
  final int hashBytes;
  final bool roundTrip;
}

final class TypedTraceRefused extends TypedTracePlan {
  const TypedTraceRefused(this.problem, {this.id = ''});

  final TypedTraceProblem problem;

  /// The ID it is about, for the two about IDs.
  final String id;
}

/// Turns typed [ids] into a trace. With [roundTrip] it goes back the way it
/// came, so n repeaters become 2n − 1 stops. [knownKeys] are the full keys
/// of the repeaters and rooms this app knows, which fill in 3 byte IDs.
TypedTracePlan planTypedTrace(
  List<String> ids, {
  required bool roundTrip,
  required Iterable<String> knownKeys,
}) {
  var out = ids;
  if (ids.isNotEmpty && ids.first.length == 6) {
    out = [];
    for (final id in ids) {
      final starts = {
        for (final key in knownKeys)
          if (key.toLowerCase().startsWith(id))
            key.toLowerCase().substring(0, 8),
      };
      if (starts.isEmpty) {
        return TypedTraceRefused(TypedTraceProblem.idNotKnown, id: id);
      }
      if (starts.length > 1) {
        return TypedTraceRefused(TypedTraceProblem.idShared, id: id);
      }
      out.add(starts.single);
    }
  }
  final all = roundTrip ? [...out, ...out.reversed.skip(1)] : out;
  final hops = [for (final h in all) fromHex(h)];
  final bytes = hops.fold(0, (sum, h) => sum + h.length);
  if (hops.length > maxTraceHops ||
      _commandStart + bytes > maxTraceCommandBytes) {
    return const TypedTraceRefused(TypedTraceProblem.tooLong);
  }
  return TypedTraceReady(
    hops: hops,
    hashBytes: out.isEmpty ? 1 : out.first.length ~/ 2,
    roundTrip: roundTrip,
  );
}
