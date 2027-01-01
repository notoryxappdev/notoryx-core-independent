/// Links opened from outside the app, kept until they can be asked about.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_lock.dart';
import 'cover_mode.dart';
import 'deep_link_handler.dart';
import 'mesh_links.dart';

/// The link that waits to be asked about, or null. Only the newest one is
/// kept: it is what the person tapped last.
final incomingLinkProvider = NotifierProvider<IncomingLink, MeshLink?>(
  IncomingLink.new,
);

class IncomingLink extends Notifier<MeshLink?> {
  @override
  MeshLink? build() {
    ref.listen(deepLinkProvider, (_, next) {
      final link = next.value;
      if (link == null || next.isLoading) return;
      // Under the cover a link is nobody's business, also not later on.
      if (ref.read(coverModeProvider)) return;
      state = link;
    });
    ref.listen(coverModeProvider, (_, covered) {
      if (covered) state = null;
    });
    return null;
  }

  /// Gives the link once, and only when the app is open to the person.
  MeshLink? take() {
    final lock = ref.read(appLockProvider);
    if (!lock.loaded || lock.locked || ref.read(coverModeProvider)) {
      return null;
    }
    final link = state;
    if (link != null) state = null;
    return link;
  }
}
