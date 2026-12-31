/// Making a node key whose ID starts the way a person wants.
///
/// A node's ID is the start of its public key, and which public key comes
/// from a private one can't be steered, so the only way is to try many.
/// Working each out from scratch is slow. Keys next to each other are a
/// short sum apart though, so from one random private key this walks along
/// its neighbours, many at a time. Every run starts at a new random place,
/// and the key found is worked out again from scratch before it is given.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A new node key. The private one is what the firmware takes: 32 bytes of
/// secret number, then 32 random bytes used when signing.
typedef NodeKeys = ({Uint8List publicKey, Uint8List privateKey});

/// Whether a node may have an ID starting with [first]: firmware keeps 00
/// and FF for itself.
bool idStartAllowed(int first) => first > 0 && first < 0xFF;

/// The average number of keys to try for [bytes] wanted bytes.
int expectedTries(int bytes) => 1 << (8 * bytes);

/// Something heard from a [KeySearch].
sealed class KeySearchEvent {
  const KeySearchEvent();
}

/// How many keys have been tried so far.
final class KeysTried extends KeySearchEvent {
  const KeysTried(this.tries);

  final int tries;
}

/// The search is over.
final class KeyFound extends KeySearchEvent {
  const KeyFound(this.keys, this.tries);

  final NodeKeys keys;
  final int tries;
}

/// A search under way.
abstract interface class KeySearch {
  /// Ends after [KeyFound]; an error means it could not go on.
  Stream<KeySearchEvent> get events;

  /// Stops it at once. Nothing it had is kept.
  void cancel();
}

/// Starts a search for a key starting with the given 1 to 3 bytes. Tests
/// replace this.
final keySearchProvider = Provider<KeySearch Function(Uint8List start)>(
  (ref) => IsolateKeySearch.new,
);

/// Keys this device can try in a second, measured away from the screen's
/// thread.
final keySpeedProvider = FutureProvider.autoDispose<double>(
  (ref) => Isolate.run(() => measureKeySpeed(const Duration(milliseconds: 300))),
);

/// Runs [KeyWalk] in an isolate of its own.
class IsolateKeySearch implements KeySearch {
  IsolateKeySearch(Uint8List start) {
    _port.listen((message) {
      switch (message) {
        case final int tries:
          _events.add(KeysTried(tries));
        case (
          final Uint8List publicKey,
          final Uint8List privateKey,
          final int tries,
        ):
          _events.add(
            KeyFound((publicKey: publicKey, privateKey: privateKey), tries),
          );
          cancel();
        case _:
          if (!_events.isClosed) _events.addError(StateError('$message'));
          cancel();
      }
    });
    unawaited(_begin(start));
  }

  final _port = ReceivePort();
  final _events = StreamController<KeySearchEvent>();
  Isolate? _isolate;
  bool _over = false;

  Future<void> _begin(Uint8List start) async {
    try {
      final isolate = await Isolate.spawn(
        _search,
        (_port.sendPort, start),
        onError: _port.sendPort,
        debugName: 'key search',
      );
      _isolate = isolate;
      if (_over) isolate.kill(priority: Isolate.immediate);
    } on Object catch (e) {
      if (!_over) {
        _events.addError(e);
        cancel();
      }
    }
  }

  @override
  Stream<KeySearchEvent> get events => _events.stream;

  @override
  void cancel() {
    if (_over) return;
    _over = true;
    _isolate?.kill(priority: Isolate.immediate);
    _port.close();
    unawaited(_events.close());
  }
}

void _search((SendPort, Uint8List) job) {
  final (port, start) = job;
  final walk = KeyWalk(start);
  final since = Stopwatch()..start();
  while (true) {
    final found = walk.step();
    if (found != null) {
      port.send((found.publicKey, found.privateKey, walk.tries));
      return;
    }
    if (since.elapsedMilliseconds >= 250) {
      since.reset();
      port.send(walk.tries);
    }
  }
}

/// How many keys a second [KeyWalk] gets through when run for [time].
double measureKeySpeed(Duration time) {
  final walk = KeyWalk(Uint8List(3));
  final watch = Stopwatch()..start();
  do {
    walk.step();
  } while (watch.elapsed < time);
  return walk.tries / (watch.elapsedMicroseconds / 1e6);
}

/// Walks along neighbouring keys looking for one starting with [start].
class KeyWalk {
  KeyWalk(this.start, {math.Random? random})
    : assert(start.isNotEmpty && start.length <= 3, 'one to three bytes'),
      _wanted = [
        for (final (i, b) in start.indexed) b << (8 * i),
      ].fold(0, (a, b) => a | b),
      _mask = (1 << (8 * start.length)) - 1,
      _random = random ?? math.Random.secure() {
    _begin();
  }

  final Uint8List start;
  final math.Random _random;

  /// [start] as a number, lowest byte first as in a key, and the bits of a
  /// key that count.
  final int _wanted;
  final int _mask;

  /// Keys looked at so far.
  int tries = 0;

  /// Neighbours looked at in one go on each side.
  static const _side = 128;

  /// The points 8, 16, 24... times the base point. Steps of 8 keep the
  /// lowest three bits of the secret number clear, as they must be.
  static final List<_Point> _steps = () {
    final eight = _times(BigInt.from(8), _basePoint);
    final out = [eight];
    for (var i = 1; i < _side; i++) {
      out.add(_add(out.last, eight));
    }
    return out;
  }();

  /// d·x·y of each step, and the hop from one middle to the next.
  static final List<_Num> _stepTwists = [
    for (final p in _steps) _d * (p.x * p.y),
  ];
  static final _Point _hop = _add(_add(_steps.last, _steps.last), _steps.first);

  late BigInt _secret;
  late _Point _middle;

  void _begin() {
    final bytes = _clamped([for (var i = 0; i < 32; i++) _random.nextInt(256)]);
    _secret = _fromBytes(bytes);
    _middle = _times(_secret, _basePoint);
  }

  /// Looks at the next few hundred keys. Returns the one that fits, or null
  /// when none does.
  NodeKeys? step() {
    final m = _middle;
    final twist = m.x * m.y;
    // The start of a public key is the start of its y, which is a fraction.
    // All the fractions share one division.
    final over = <_Num>[m.y];
    final under = <_Num>[_one];
    for (var i = 0; i < _side; i++) {
      final yy = m.y * _steps[i].y;
      final xx = m.x * _steps[i].x;
      final t = twist * _stepTwists[i];
      over
        ..add(yy + xx)
        ..add(yy - xx);
      under
        ..add(_one - t)
        ..add(_one + t);
    }
    final running = <_Num>[under.first];
    for (var i = 1; i < under.length; i++) {
      running.add(running[i - 1] * under[i]);
    }
    var inverse = _invert(running.last);
    NodeKeys? found;
    for (var i = under.length - 1; i >= 0; i--) {
      final own = i == 0 ? inverse : inverse * running[i - 1];
      if (i > 0) inverse = inverse * under[i];
      if ((over[i] * own).lowBits() & _mask != _wanted) continue;
      // 0 is the middle, then one ahead, one behind, two ahead...
      final hops = i == 0 ? 0 : (i.isOdd ? (i + 1) ~/ 2 : -(i ~/ 2));
      found ??= _check(_secret + BigInt.from(8 * hops));
    }
    tries += under.length;
    _secret += BigInt.from(8 * (2 * _side + 1));
    if (_secret.bitLength > 255) {
      _begin(); // Walked off the end, which all but never happens.
    } else {
      _middle = _add(_middle, _hop);
    }
    return found;
  }

  /// The keys for [secret], worked out from scratch, or null if they don't
  /// fit after all.
  NodeKeys? _check(BigInt secret) {
    final number = _toBytes(secret);
    final clamped = _clamped(number);
    for (var i = 0; i < 32; i++) {
      if (clamped[i] != number[i]) return null;
    }
    final publicKey = publicKeyFor(number);
    for (var i = 0; i < start.length; i++) {
      if (publicKey[i] != start[i]) return null;
    }
    final spare = sha512.convert([
      for (var i = 0; i < 64; i++) _random.nextInt(256),
    ]).bytes;
    return (
      publicKey: publicKey,
      privateKey: Uint8List.fromList([...number, ...spare.take(32)]),
    );
  }
}

/// The public key for the secret number [secret], the first half of a
/// private key.
Uint8List publicKeyFor(List<int> secret) {
  final p = _times(_fromBytes(secret.sublist(0, 32)), _basePoint);
  final out = p.y.lowBytes(32);
  if (p.x.lowBytes(1)[0].isOdd) out[31] |= 0x80;
  return out;
}

Uint8List _clamped(List<int> bytes) {
  final out = Uint8List.fromList(bytes);
  out[0] &= 0xF8;
  out[31] = (out[31] & 0x7F) | 0x40;
  return out;
}

BigInt _fromBytes(List<int> bytes) {
  var out = BigInt.zero;
  for (final b in bytes.reversed) {
    out = (out << 8) | BigInt.from(b);
  }
  return out;
}

Uint8List _toBytes(BigInt value) {
  final out = Uint8List(32);
  var rest = value;
  for (var i = 0; i < 32; i++) {
    out[i] = (rest & BigInt.from(0xFF)).toInt();
    rest >>= 8;
  }
  return out;
}

// Points on the Ed25519 curve, as plain x and y.

typedef _Point = ({_Num x, _Num y});

final _d = _Num.of(
  BigInt.parse(
    '52036cee2b6ffe738cc740797779e89800700a4d4141d8ab75eb4dca135978a3',
    radix: 16,
  ),
);
final _Point _basePoint = (
  x: _Num.of(
    BigInt.parse(
      '216936d3cd6e53fec0a4e231fdd6dc5c692cc7609525a7b2c9562d608f25d51a',
      radix: 16,
    ),
  ),
  y: _Num.of(
    BigInt.parse(
      '6666666666666666666666666666666666666666666666666666666666666658',
      radix: 16,
    ),
  ),
);

/// [a] plus [b]. The same sum also doubles a point.
_Point _add(_Point a, _Point b) {
  final xy = a.x * b.y;
  final yx = a.y * b.x;
  final xx = a.x * b.x;
  final yy = a.y * b.y;
  final t = _d * (xx * yy);
  final plus = _one + t;
  final minus = _one - t;
  final both = _invert(plus * minus);
  return (x: (xy + yx) * (both * minus), y: (yy + xx) * (both * plus));
}

_Point _times(BigInt number, _Point point) {
  _Point out = (x: _Num.of(BigInt.zero), y: _one);
  for (var i = number.bitLength - 1; i >= 0; i--) {
    out = _add(out, out);
    if (((number >> i) & BigInt.one) == BigInt.one) out = _add(out, point);
  }
  return out;
}

final _one = _Num.of(BigInt.one);

/// A whole number modulo 2^255 - 19, in ten parts of 26 bits. The parts may
/// stray a little outside that between sums, below zero too.
extension type _Num(Int64List parts) {
  factory _Num.of(BigInt value) {
    final out = Int64List(_parts);
    final mask = BigInt.from(_mask);
    for (var i = 0; i < _parts; i++) {
      out[i] = ((value >> (26 * i)) & mask).toInt();
    }
    return _Num(out);
  }

  static const _parts = 10;
  static const _mask = (1 << 26) - 1;

  _Num operator +(_Num other) {
    final out = Int64List(_parts);
    for (var i = 0; i < _parts; i++) {
      out[i] = parts[i] + other.parts[i];
    }
    return _Num(out);
  }

  _Num operator -(_Num other) {
    final out = Int64List(_parts);
    for (var i = 0; i < _parts; i++) {
      out[i] = parts[i] - other.parts[i];
    }
    return _Num(out);
  }

  _Num operator *(_Num other) {
    final (a, b) = (parts, other.parts);
    final c = _wide..fillRange(0, 20, 0);
    for (var i = 0; i < _parts; i++) {
      final v = a[i];
      for (var j = 0; j < _parts; j++) {
        c[i + j] += v * b[j];
      }
    }
    // Bring the upper half into range, then fold it back in: 2^260 is 608
    // in this arithmetic.
    for (var i = _parts; i < 19; i++) {
      c[i + 1] += c[i] >> 26;
      c[i] &= _mask;
    }
    final out = Int64List(_parts);
    var carry = 0;
    for (var i = 0; i < _parts; i++) {
      final v = c[i] + 608 * c[i + _parts] + carry;
      out[i] = v & _mask;
      carry = v >> 26;
    }
    final first = out[0] + 608 * carry;
    out[0] = first & _mask;
    out[1] += first >> 26;
    return _Num(out);
  }

  /// Room for a product before it is brought into range.
  static final _wide = Int64List(20);

  /// The lowest 26 bits of the number brought into range. Off only within a
  /// hair of the ends, which chance never hits.
  int lowBits() {
    var carry = 0;
    for (var i = 0; i < _parts - 1; i++) {
      carry = (parts[i] + carry) >> 26;
    }
    // What is above 2^255 counts 19 each.
    final above = (parts[_parts - 1] + carry) >> 21;
    return (parts[0] + 19 * above) & _mask;
  }

  /// The first [count] bytes of the number, lowest first.
  Uint8List lowBytes(int count) {
    var v = BigInt.zero;
    for (var i = _parts - 1; i >= 0; i--) {
      v = (v << 26) + BigInt.from(parts[i]);
    }
    return Uint8List.sublistView(_toBytes(v % _prime), 0, count);
  }
}

final _prime = (BigInt.one << 255) - BigInt.from(19);

_Num _squares(_Num value, int times) {
  var out = value;
  for (var i = 0; i < times; i++) {
    out = out * out;
  }
  return out;
}

/// One over [z]: z to the power 2^255 - 21, by the usual short way.
_Num _invert(_Num z) {
  final z2 = z * z;
  final z9 = _squares(z2, 2) * z;
  final z11 = z9 * z2;
  final a5 = z11 * z11 * z9;
  final a10 = _squares(a5, 5) * a5;
  final a20 = _squares(a10, 10) * a10;
  final a40 = _squares(a20, 20) * a20;
  final a50 = _squares(a40, 10) * a10;
  final a100 = _squares(a50, 50) * a50;
  final a200 = _squares(a100, 100) * a100;
  final a250 = _squares(a200, 50) * a50;
  return _squares(a250, 5) * z11;
}
