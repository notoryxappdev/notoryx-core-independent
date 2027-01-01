/// Messages written now to go out later. They send while the app is running
/// and connected to the radio they were written for.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'channel_conflicts.dart';
import 'chat_mark.dart';
import 'chat_send.dart';
import 'connection.dart';
import 'internet_posts.dart' show channelMark;
import 'outbox.dart' show waitsForSlot;
import 'safety.dart';
import 'short_letters.dart';

const scheduledMessagesSetting = 'scheduled_messages';

/// A message more than this late is held back, because it may no longer be
/// true. It stays listed as missed.
const scheduledGrace = Duration(hours: 1);

final class ScheduledMessage {
  const ScheduledMessage({
    required this.id,
    required this.radioKey,
    required this.thread,
    required this.title,
    required this.text,
    required this.at,
    this.replyTo,
    this.channel,
  });

  factory ScheduledMessage.fromJson(Map<String, Object?> json) =>
      ScheduledMessage(
        id: json['id']! as int,
        radioKey: json['radio']! as String,
        thread: json['thread']! as String,
        title: json['title']! as String,
        text: json['text']! as String,
        at: DateTime.fromMillisecondsSinceEpoch(json['at']! as int),
        replyTo: json['re'] as int?,
        channel: json['ch'] as String?,
      );

  final int id;
  final String radioKey;
  final String thread;
  final String title;
  final String text;
  final DateTime at;

  /// The message it answers, by its id on this phone.
  final int? replyTo;

  /// The [chatMark] of the channel it was written for, as its slot can hold
  /// another one by the time it is due. Null for a person.
  final String? channel;

  bool isDue(DateTime now) => !at.isAfter(now);

  bool isMissed(DateTime now) => now.difference(at) > scheduledGrace;

  Map<String, Object?> toJson() => {
    'id': id,
    'radio': radioKey,
    'thread': thread,
    'title': title,
    'text': text,
    'at': at.millisecondsSinceEpoch,
    're': ?replyTo,
    'ch': ?channel,
  };
}

/// The messages waiting to go out, soonest first.
class ScheduledMessages extends AsyncNotifier<List<ScheduledMessage>> {
  bool _sending = false;

  @override
  Future<List<ScheduledMessage>> build() async {
    final raw = await ref.read(storeProvider).setting(scheduledMessagesSetting);
    if (raw == null) return const [];
    final list = [
      for (final item in jsonDecode(raw) as List<Object?>)
        ScheduledMessage.fromJson(item! as Map<String, Object?>),
    ]..sort((a, b) => a.at.compareTo(b.at));
    return _withChannels(list);
  }

  /// Says for which channel the posts in [list] are that were kept before
  /// this was noted. Where the radio turned out to have another one in the
  /// slot, it is the one that was saved here.
  Future<List<ScheduledMessage>> _withChannels(
    List<ScheduledMessage> list,
  ) async {
    bool lacks(ScheduledMessage m) =>
        m.channel == null && m.thread.startsWith('c:');
    if (!list.any(lacks)) return list;
    final store = ref.read(storeProvider);
    final marked = <ScheduledMessage>[];
    for (final m in list) {
      if (!lacks(m)) {
        marked.add(m);
        continue;
      }
      final moved = decodeMismatches(
        await store.setting(mismatchKey(m.radioKey)),
      ).where((s) => Threads.channel(s.mine.slot) == m.thread).firstOrNull;
      final mark = moved == null
          ? await chatMark(store, m.radioKey, m.thread)
          : 'c:${channelMark(moved.mine.secret)}';
      marked.add(ScheduledMessage.fromJson({...m.toJson(), 'ch': mark}));
    }
    await store.saveSetting(
      scheduledMessagesSetting,
      jsonEncode([for (final m in marked) m.toJson()]),
    );
    return marked;
  }

  Future<void> _save(List<ScheduledMessage> list) async {
    final sorted = [...list]..sort((a, b) => a.at.compareTo(b.at));
    await ref
        .read(storeProvider)
        .saveSetting(
          scheduledMessagesSetting,
          jsonEncode([for (final m in sorted) m.toJson()]),
        );
    state = AsyncData(sorted);
  }

  Future<void> add({
    required String radioKey,
    required String thread,
    required String title,
    required String text,
    required DateTime at,
    int? replyTo,
  }) async {
    final store = ref.read(storeProvider);
    final channel = thread.startsWith('c:')
        ? await chatMark(store, radioKey, thread)
        : null;
    // As it was checked to fit, whatever the chat's settings are by then.
    final checked = await asSentIn(store, radioKey, thread, text);
    final list = await future;
    await _save([
      ...list,
      ScheduledMessage(
        id: ref.read(safetyClockProvider)().microsecondsSinceEpoch,
        radioKey: radioKey,
        thread: thread,
        title: title,
        text: checked,
        at: at,
        replyTo: replyTo,
        channel: channel,
      ),
    ]);
  }

  Future<void> remove(int id) async {
    final list = await future;
    await _save([
      for (final m in list)
        if (m.id != id) m,
    ]);
  }

  /// Sends everything due for the connected radio.
  Future<void> sendDue() async {
    if (_sending) return;
    _sending = true;
    try {
      final now = ref.read(safetyClockProvider)();
      for (final m in await future) {
        final connection = ref.read(connectionProvider);
        if (connection is! Connected) return;
        if (connection.sync.session.away != null) return; // still due later
        if (m.radioKey != connection.radio.key ||
            !m.isDue(now) ||
            m.isMissed(now)) {
          continue;
        }
        final store = ref.read(storeProvider);
        if (m.thread.startsWith('c:')) {
          final there = await chatMark(store, m.radioKey, m.thread);
          if (there == null || m.channel != null && m.channel != there) {
            // Other people would read it. It stays in the chat, for the
            // person to decide.
            await store.saveHeld(
              m.radioKey,
              thread: m.thread,
              body: m.text,
              replyTo: m.replyTo,
            );
            await remove(m.id);
            continue;
          }
        }
        // Taken off first, so it can never go out twice. If the radio
        // refuses, the chat shows it as failed with Send again.
        await remove(m.id);
        try {
          await sendToThread(
            connection,
            store,
            m.thread,
            m.text,
            replyTo: m.replyTo,
            // While the radio hasn't said which channel is in the slot, it
            // waits in the chat.
            waitIfGone: waitsForSlot(
              connection.sync.unreadSlots,
              m.thread,
              m.text,
            ),
          );
        } on ArgumentError catch (e) {
          // It doesn't fit any more, such as when the chat stopped being
          // compressed. The chat keeps it, for the person to decide.
          await store.saveHeld(
            m.radioKey,
            thread: m.thread,
            body: m.text,
            replyTo: m.replyTo,
          );
          ref.read(connectionLogProvider).add('scheduled message: $e');
        } on Object catch (e) {
          ref.read(connectionLogProvider).add('scheduled message: $e');
        }
      }
    } finally {
      _sending = false;
    }
  }
}

final scheduledMessagesProvider =
    AsyncNotifierProvider<ScheduledMessages, List<ScheduledMessage>>(
      ScheduledMessages.new,
    );

/// Checks for due messages while a radio is connected.
final scheduledSenderProvider = Provider<void>((ref) {
  if (ref.watch(connectionProvider) is! Connected) return;
  void check() =>
      unawaited(ref.read(scheduledMessagesProvider.notifier).sendDue());
  final timer = Timer.periodic(const Duration(seconds: 15), (_) => check());
  ref.onDispose(timer.cancel);
  check();
});
