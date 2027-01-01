/// The cover: what the app shows after the duress PIN was entered.
///
/// It looks like the app with nothing in it. Chats, contacts, bookmarks,
/// trips and map history are held back from the screen, and nothing is
/// deleted. The radio stays connected and keeps storing what comes in, so
/// everything is there again once the real PIN is entered.
///
/// Nothing is sent either, with one exception the person has to choose: a
/// call for help, see quiet_call.dart. Nothing on the phone shows that.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the cover is up. Kept in memory only, so closing the app ends it
/// and the lock asks again at the next launch.
class CoverMode extends Notifier<bool> {
  @override
  bool build() => false;

  /// The duress PIN was entered.
  void raise() => state = true;

  /// The real PIN was entered.
  void drop() => state = false;
}

final coverModeProvider = NotifierProvider<CoverMode, bool>(CoverMode.new);

/// A list provider's stream: [real] as usual, or only [empty] while the
/// cover is up. Providers that feed screens with stored history go through
/// this, so each screen shows its ordinary empty state.
Stream<T> uncovered<T>(Ref ref, T empty, Stream<T> Function() real) =>
    ref.watch(coverModeProvider) ? Stream.value(empty) : real();

/// Tools left off the Tools page while the cover is up, by tool id.
/// Each would show stored data, a secret, or that a second PIN exists. If
/// one is reached another way, it asks for the real PIN.
const coverHiddenTools = {
  'scheduled',
  'zone-alerts',
  'trip',
  'app-lock',
  'backup',
  'identity-key',
  // Shows where the people sharing with TAK are.
  'tak',
  // Reached from Tools only, so leaving them off is enough.
  'team-setup',
  'team-tracking',
  'day-replay',
  'communities',
  // Name repeaters the person looks after, or say which have a password.
  'fleet',
  'battery-watch',
  'saved-logins',
  // Name the places the person goes to.
  'map-download',
  'trails',
  // Would write everyone's name, key and place to a file, or list who a
  // file names.
  'contacts-export',
  'node-import',
  // Names chats, people and places, and what happened.
  'automation',
  // Names people who may ask, and who did.
  'auto-replies',
  // Names a channel, and tells roughly where the radio is.
  'weather-warnings',
  // Names servers and shows what others shared through them.
  'mqtt',
  // Names the person's radios.
  'radios',
  // Tells what this phone connected to, and when.
  'connection-log',
  // List who is around and how far off, and what was heard when.
  'field-stats',
  'signal-stats',
};
