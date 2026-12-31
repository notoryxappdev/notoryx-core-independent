/// Whether this part of the app is showing the demo, for the few places
/// that act differently there.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cover_mode.dart';

/// True inside the demo, which has its own copy of every provider.
final demoModeProvider = Provider<bool>((ref) => false);

/// Ends the demo. Does nothing outside it.
final leaveDemoProvider = Provider<void Function()>((ref) => () {});

/// Whether the demo can be started from here.
final demoOfferedProvider = Provider<bool>(
  (ref) => !ref.watch(demoModeProvider) && !ref.watch(coverModeProvider),
);

/// Whether [context] is inside the demo, for widgets without a ref.
bool inDemo(BuildContext context) =>
    context
        .findAncestorWidgetOfExactType<UncontrolledProviderScope>()
        ?.container
        .read(demoModeProvider) ??
    false;

/// Something the demo has no business with was asked for: a real file, key
/// or connection. An [Error], so that providers don't try it again.
final class NotInDemo extends UnsupportedError {
  NotInDemo() : super('not in the demo');
}

/// Throws [NotInDemo] in the [demo]. For everything that replaces, exports
/// or deletes real things, whichever page it is called from.
void refuseInDemo(bool demo) {
  if (demo) throw NotInDemo();
}

/// Counts what was asked for in the demo but isn't part of it. The demo
/// says so each time, since a button that does nothing looks broken.
final demoRefusalsProvider = NotifierProvider<DemoRefusals, int>(
  DemoRefusals.new,
);

class DemoRefusals extends Notifier<int> {
  @override
  int build() => 0;

  void add() => state++;
}

/// Whether [ref] is the demo's, in which case the demo also says that this
/// isn't part of it.
bool demoRefuses(Ref ref) {
  if (!ref.read(demoModeProvider)) return false;
  ref.read(demoRefusalsProvider.notifier).add();
  return true;
}

/// Tools left off the Tools page in the demo, by tool id. Each one reaches
/// out to the internet, warns or protects a real person, or keeps things on
/// this phone outside the demo's own store. Their pages show a `DemoGate`
/// there, so no other way to them works either.
const demoHiddenTools = {
  'connection',
  'setup-guide',
  'mqtt',
  'tak',
  'backup',
  'app-lock',
  'identity-key',
  'sarneg',
  'repeater-update',
  'repeater-names',
  'map-download',
  'map-packs',
  'trails',
  'coverage-tools',
  'coverage',
  'wardrive',
  'alerts',
  'automation',
  'zone-alerts',
  'trip',
  'team-setup',
  'team-tracking',
  'appearance',
};

/// Settings left out in the demo, by setting id: those tools, and what would
/// ask or tell a server about a radio that isn't there.
const demoHiddenSettings = {
  ...demoHiddenTools,
  'network-stats',
  'observer-reach',
  'missed-posts',
  'sentinel',
  'coverage-share',
  'updates',
  'read-new',
  'translate-read',
  'translate-write',
};
