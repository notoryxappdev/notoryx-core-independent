/// Which messages alert at all, and how much of one an alert shows.
///
/// These come before what each chat is set to and never write over it. A
/// call for help always alerts and says what it needs to. The cover and the
/// app lock stay stricter than any choice here.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';

const _prefix = 'notify_msg_';
const _direct = 'direct';
const _channels = 'channels';
const _shows = 'shows';

/// How much of a message its alert shows.
enum AlertShows {
  everything(''),

  /// Everything, but the alert stays off the lock screen. Android only.
  offLockScreen('unlocked'),

  /// Nothing but that there is a new message.
  nothing('nothing');

  const AlertShows(this.id);

  /// What it is saved as. Never change one.
  final String id;

  /// The choices this system can keep to. Elsewhere the system's own
  /// settings decide what a lock screen shows.
  static List<AlertShows> get offered => [
    everything,
    if (defaultTargetPlatform == TargetPlatform.android) offLockScreen,
    nothing,
  ];
}

/// The person's choices about alerts for messages.
@immutable
final class AlertChoices {
  const AlertChoices({
    this.direct = true,
    this.channels = true,
    this.shows = AlertShows.everything,
  });

  /// Reads what [store] has, by the end of each key.
  factory AlertChoices._from(Map<String, String> saved) => AlertChoices(
    direct: saved[_direct] != '0',
    channels: saved[_channels] != '0',
    shows: AlertShows.offered.firstWhere(
      (s) => s.id == (saved[_shows] ?? ''),
      orElse: () => AlertShows.everything,
    ),
  );

  /// Whether direct messages, and posts in rooms, alert.
  final bool direct;

  /// Whether posts in channels alert.
  final bool channels;

  final AlertShows shows;

  /// Whether messages of [kind] alert, unless one calls for help.
  bool lets(MessageKind kind) =>
      kind == MessageKind.channel ? channels : direct;

  @override
  bool operator ==(Object other) =>
      other is AlertChoices &&
      other.direct == direct &&
      other.channels == channels &&
      other.shows == shows;

  @override
  int get hashCode => Object.hash(direct, channels, shows);
}

/// The choices as they are now.
Future<AlertChoices> readAlertChoices(MeshStore store) async =>
    AlertChoices._from({
      for (final name in const [_direct, _channels, _shows])
        name: ?await store.setting('$_prefix$name'),
    });

final alertChoicesProvider = StreamProvider<AlertChoices>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(_prefix)
      .map(AlertChoices._from),
);

/// Turns alerts for messages of [kind] on or off.
Future<void> setMessageAlerts(
  MeshStore store,
  MessageKind kind, {
  required bool on,
}) {
  final key = '$_prefix${kind == MessageKind.channel ? _channels : _direct}';
  return on ? store.removeSetting(key) : store.saveSetting(key, '0');
}

/// Saves how much an alert shows.
Future<void> setAlertShows(MeshStore store, AlertShows shows) =>
    shows == AlertShows.everything
    ? store.removeSetting('$_prefix$_shows')
    : store.saveSetting('$_prefix$_shows', shows.id);
