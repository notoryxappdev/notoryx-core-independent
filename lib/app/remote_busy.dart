/// Who is asking other nodes through the radio right now.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether a fleet poll, a change on many repeaters or a battery check is
/// asking a node through the radio. The radio remembers one question at a
/// time, so a second one would make the answer to the first go missing.
final remoteBusyProvider = NotifierProvider<RemoteBusy, bool>(RemoteBusy.new);

/// Lets one job at a time ask. A job that can't have it does nothing and
/// looks again later.
class RemoteBusy extends Notifier<bool> {
  Object? _holder;

  @override
  bool build() => false;

  /// Takes the radio for [holder]. False when another job has it.
  bool take(Object holder) {
    if (_holder != null) return false;
    _holder = holder;
    state = true;
    return true;
  }

  /// Gives the radio back. Does nothing unless [holder] has it.
  void release(Object holder) {
    if (!identical(_holder, holder)) return;
    _holder = null;
    if (ref.mounted) state = false;
  }
}
