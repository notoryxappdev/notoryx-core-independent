/// Notices when the phone's connection to the internet comes back or changes,
/// by looking at the addresses it has. Nothing is asked of anyone.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How often to look.
const networkLookEvery = Duration(seconds: 10);

/// The phone's own addresses on networks that lead somewhere, or null when
/// they can't be told. Tests replace this.
final networkAddressesProvider = Provider<Future<Set<String>?> Function()>(
  (ref) => () async {
    try {
      final cards = await NetworkInterface.list(type: InternetAddressType.any);
      return {
        for (final card in cards)
          for (final a in card.addresses)
            if (!a.isLoopback && !a.isLinkLocal) a.address,
      };
    } on Object {
      return null;
    }
  },
);

/// What changed since the last look.
enum NetworkChange {
  /// There is no network now.
  gone,

  /// There is one again, or one more.
  found,

  /// None of the addresses from before is left, so whatever was connected
  /// over them isn't any more.
  replaced,
}

/// Looks at the addresses every [networkLookEvery] until [close].
class NetworkLook {
  NetworkLook(this._addresses, this._onChange) {
    unawaited(_look());
    _timer = Timer.periodic(networkLookEvery, (_) => unawaited(_look()));
  }

  final Future<Set<String>?> Function() _addresses;
  final void Function(NetworkChange change) _onChange;
  late final Timer _timer;
  Set<String>? _last;

  /// The addresses of the last network there was. What was connected over
  /// them still is, as far as anyone has noticed.
  Set<String>? _used;
  bool _looking = false;
  bool _closed = false;

  Future<void> _look() async {
    if (_looking) return;
    _looking = true;
    try {
      final now = await _addresses();
      if (_closed || now == null) return;
      final before = _last;
      _last = now;
      final change = networkChange(before, now, used: _used);
      if (now.isNotEmpty) _used = now;
      if (change != null) _onChange(change);
    } finally {
      _looking = false;
    }
  }

  void close() {
    _closed = true;
    _timer.cancel();
  }
}

/// What the step from [before], null at the first look, to [now] means. Null
/// when it means nothing. [used] are the last ones there were, before a time
/// without any.
NetworkChange? networkChange(
  Set<String>? before,
  Set<String> now, {
  Set<String>? used,
}) {
  if (now.isEmpty) {
    return before == null || before.isNotEmpty ? NetworkChange.gone : null;
  }
  if (before == null || now.difference(before).isEmpty) return null;
  final last = before.isEmpty ? used ?? before : before;
  return last.isNotEmpty && last.intersection(now).isEmpty
      ? NetworkChange.replaced
      : NetworkChange.found;
}
