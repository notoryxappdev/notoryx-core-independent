/// Area-limited messages (experimental): the setting, and whether the
/// connected radio can do it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../radio/radio.dart';
import 'busy_channels.dart' show RadioChat;
import 'connection.dart';
import 'cover_mode.dart';
import 'inbox.dart' show chatId;

export '../data/data.dart' show AreaSupport;

const areaMessagesSetting = 'area_messages';

/// Whether the option is on, and the radius of the circle around the radio.
class AreaMessages {
  const AreaMessages({
    this.on = false,
    this.radiusCode = defaultAreaRadiusCode,
  });

  final bool on;

  /// Index into [areaRadiusKm].
  final int radiusCode;

  double get radiusKm => areaRadiusKm[radiusCode];

  AreaMessages copyWith({bool? on, int? radiusCode}) => AreaMessages(
    on: on ?? this.on,
    radiusCode: radiusCode ?? this.radiusCode,
  );

  Map<String, Object?> toJson() => {'on': on, 'radius': radiusCode};

  static AreaMessages fromJson(Object? json) {
    if (json is! Map<String, Object?>) return const AreaMessages();
    final radius = json['radius'];
    return AreaMessages(
      on: json['on'] == true,
      radiusCode: radius is int && radius >= 0 && radius < areaRadiusKm.length
          ? radius
          : defaultAreaRadiusCode,
    );
  }
}

final areaMessagesProvider =
    NotifierProvider<AreaMessagesNotifier, AreaMessages>(
      AreaMessagesNotifier.new,
    );

class AreaMessagesNotifier extends Notifier<AreaMessages> {
  @override
  AreaMessages build() {
    unawaited(_load());
    return const AreaMessages();
  }

  Future<void> _load() async {
    final raw = await ref.read(storeProvider).setting(areaMessagesSetting);
    if (!ref.mounted || raw == null) return;
    try {
      state = AreaMessages.fromJson(jsonDecode(raw));
    } on FormatException {
      // Unreadable: keep it off.
    }
  }

  Future<void> _save() => ref
      .read(storeProvider)
      .saveSetting(areaMessagesSetting, jsonEncode(state.toJson()));

  Future<void> setOn(bool on) async {
    state = state.copyWith(on: on);
    await _save();
  }

  Future<void> setRadius(int code) async {
    state = state.copyWith(radiusCode: code.clamp(0, areaRadiusKm.length - 1));
    await _save();
  }
}

/// The open chats in which the next messages are limited to an area: the
/// thread, by the screen showing it. Whatever would post there from elsewhere
/// must ask [chatLimitedProvider] first, because only the chat itself can
/// keep to the limit.
final limitedChatsProvider =
    NotifierProvider<LimitedChats, Map<Object, String>>(LimitedChats.new);

class LimitedChats extends Notifier<Map<Object, String>> {
  @override
  Map<Object, String> build() => const {};

  /// Says that [screen] limits what it sends to [thread], or with null that
  /// it doesn't any more. The same chat can be open twice.
  void setLimited(Object screen, String? thread) {
    if (!ref.mounted) return;
    state = {
      for (final MapEntry(:key, :value) in state.entries)
        if (key != screen) key: value,
      screen: ?thread,
    };
  }
}

/// The chats the limit to an area was chosen in and is kept for, open or not,
/// each with its [chatId] when that is known. The side chats keep this.
final keptLimitsProvider =
    NotifierProvider<KeptLimits, Map<RadioChat, String?>>(KeptLimits.new);

class KeptLimits extends Notifier<Map<RadioChat, String?>> {
  @override
  Map<RadioChat, String?> build() => const {};

  /// Notes whether [chat], kept by [id], is [limited].
  void set(RadioChat chat, {required bool limited, String? id}) {
    if (!ref.mounted) return;
    if (limited
        ? state.containsKey(chat) && state[chat] == id
        : !state.containsKey(chat)) {
      return;
    }
    state = {
      for (final MapEntry(:key, :value) in state.entries)
        if (key != chat) key: value,
      if (limited) chat: id,
    };
  }
}

/// Whether the limit to an area is on in a chat right now: in one that is
/// open, or kept for when it is opened again. Under the cover nothing tells
/// of one that is kept.
final chatLimitedProvider = Provider.family<bool, RadioChat>((ref, chat) {
  if (!ref.watch(areaMessagesProvider.select((a) => a.on))) return false;
  if (ref.watch(limitedChatsProvider).containsValue(chat.thread)) return true;
  final kept = ref.watch(keptLimitsProvider);
  if (!kept.containsKey(chat) || ref.watch(coverModeProvider)) return false;
  final channels = ref.watch(channelsProvider(chat.radioKey)).value;
  // Not known yet, so nobody may be told more than was meant.
  if (channels == null) return true;
  // The slot can have another channel by now, which has no limit.
  final channel = channels
      .where((c) => Threads.channel(c.slot) == chat.thread)
      .firstOrNull;
  return kept[chat] == (channel == null ? null : chatId(chat.thread, channel));
});

/// Whether the connected radio supports area limits; unknown with no radio.
/// The radio answers this by itself: nothing goes on the air.
final areaSupportProvider = FutureProvider.autoDispose<AreaSupport>((
  ref,
) async {
  final state = ref.watch(connectionProvider);
  if (state is! Connected) return AreaSupport.unknown;
  return state.sync.areaSupport();
});

/// Whether to offer anything about area limits: only while a radio that is
/// known to support them is connected.
final areaOfferedProvider = Provider.autoDispose<bool>(
  (ref) => ref.watch(areaSupportProvider).value == AreaSupport.supported,
);

/// The circle around the radio's advertised position, or null if the radio
/// has no position.
List<AreaCircle>? areaAround(SelfInfo self, int radiusCode) {
  final lat = self.latitude, lon = self.longitude;
  if (lat == null || lon == null || (lat == 0 && lon == 0)) return null;
  return [AreaCircle(latitude: lat, longitude: lon, radiusCode: radiusCode)];
}
