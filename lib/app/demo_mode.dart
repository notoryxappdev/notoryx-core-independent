/// Whether this part of the app is showing the demo, for the few places
/// that act differently there.
library;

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

/// Tools left off the Tools page in the demo, by tool id. Each one reaches
/// out to the internet, warns or protects a real person, or keeps things on
/// this phone outside the demo's own store.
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
