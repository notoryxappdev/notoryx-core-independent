/// Replying to a message, or marking its chat read, from its notification.
///
/// The buttons work without opening the app, in an isolate of their own that
/// can't read the app's encrypted database. So they hand what was done to
/// the running app, through a port. A reply that no app takes is kept on a
/// notification of its own, which puts it in the chat's message box when
/// it's tapped. It is never written to the phone's storage unencrypted.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import 'alert_choices.dart';
import 'area_messages.dart';
import 'calls_for_help.dart';
import 'chat_notices.dart';
import 'chat_send.dart';
import 'connection.dart';
import 'language.dart';
import 'notifications.dart';
import 'radios.dart';
import 'reactions.dart';
import 'safety.dart';
import 'short_letters.dart';

/// The buttons on a message's notification.
const replyAction = 'reply';
const markReadAction = 'mark_read';

/// The name the running app's port is registered under.
const notificationPort = 'notoryx_notification_actions';

/// How long the running app has to say it took a reply.
const appAnswerWait = Duration(seconds: 3);

/// The app leaves alone what is older than this, because by the time its
/// answer is back, the person may have been told that nothing was sent.
const _tooLate = Duration(milliseconds: 2500);

/// Runs when a button on a notification is used, in an isolate of its own.
@pragma('vm:entry-point')
Future<void> onNotificationAction(NotificationResponse response) async {
  DartPluginRegistrant.ensureInitialized();
  // Only buttons need the app's texts, and what this shows has none.
  AppLocalizations english() => lookupAppLocalizations(const Locale('en'));
  await handOver(response, LocalMessageNotifier(english));
}

/// Hands what was done on a notification to the running app. When no app
/// takes a reply, [notifier] shows it with a way to send it after all.
Future<void> handOver(
  NotificationResponse response,
  MessageNotifier notifier, {
  DateTime Function() clock = DateTime.now,
  Duration wait = appAnswerWait,
}) async {
  final payload = NotificationPayload.decode(response.payload);
  final text = response.input?.trim() ?? '';
  final isReply = response.actionId == replyAction;
  if (payload == null || (isReply && text.isEmpty)) return;
  final now = clock();
  final taken = await _appTakes({
    'action': response.actionId,
    'payload': response.payload,
    'text': text,
    'at': now.millisecondsSinceEpoch,
  }, wait);
  if (isReply && !taken) await _showUnsent(notifier, payload, text, now);
}

/// Whether the running app says, within [wait], that it takes [message].
Future<bool> _appTakes(Map<String, Object?> message, Duration wait) async {
  final app = IsolateNameServer.lookupPortByName(notificationPort);
  if (app == null) return false;
  final answers = ReceivePort();
  // An app that was closed can leave its port's name behind. Then nothing
  // ever answers.
  app.send({...message, 'answer': answers.sendPort});
  final taken = await answers.first
      .then((_) => true)
      .timeout(wait, onTimeout: () => false);
  answers.close();
  return taken;
}

/// What a reply to [payload]'s message says once it's sent: on a channel it
/// starts by naming the person it answers.
String _asSent(NotificationPayload payload, String text) =>
    switch (payload.sender) {
      final sender? when payload.chat.isChannel => replyText(sender, text),
      _ => text,
    };

/// Shows [text], a reply to [payload]'s message, as not sent yet. The iOS app
/// does the same in `AppDelegate.swift` when none of this can run. With
/// [hiddenAs] it says only that, and the text waits for a tap.
Future<void> _showUnsent(
  MessageNotifier notifier,
  NotificationPayload payload,
  String text,
  DateTime at, {
  String? hiddenAs,
}) => notifier.show(
  id: _noticeId(at),
  title: hiddenAs == null
      ? payload.unsentTitle ?? payload.chat.title
      : 'NOTORYX Independent',
  body: hiddenAs ?? [text, ?payload.unsentHint].join('\n'),
  chat: payload.chat,
  kind: AlertKind.of(payload.chat),
  radioKey: payload.radioKey,
  sender: payload.sender,
  draft: text,
  offLockScreen: payload.offLockScreen,
);

/// Every notice keeps its own place, away from the ids of messages, because
/// each can hold a text that is nowhere else.
int _noticeId(DateTime at) =>
    0x10000000 | (at.millisecondsSinceEpoch & 0xfffffff);

final notificationRepliesProvider = Provider<NotificationReplies>((ref) {
  final replies = NotificationReplies(ref);
  ref.onDispose(replies.close);
  return replies;
});

/// Carries out what is done on notifications while the app runs.
class NotificationReplies {
  NotificationReplies(this._ref) {
    IsolateNameServer.removePortNameMapping(notificationPort);
    IsolateNameServer.registerPortWithName(_port.sendPort, notificationPort);
    _port.listen(_onAction);
  }

  final Ref _ref;
  final _port = ReceivePort();

  /// Remembers which kept replies were last put in a message box.
  static const _lastTakenSetting = 'notify_draft_taken';

  MeshStore get _store => _ref.read(storeProvider);
  AppLocalizations get _l10n => _ref.read(appL10nProvider);
  MessageNotifier get _notifier => _ref.read(messageNotifierProvider);
  DateTime _now() => _ref.read(safetyClockProvider)();

  void close() {
    if (IsolateNameServer.lookupPortByName(notificationPort) ==
        _port.sendPort) {
      IsolateNameServer.removePortNameMapping(notificationPort);
    }
    _port.close();
  }

  Future<void> _onAction(Object? message) async {
    if (message case {
      'action': final String action,
      'payload': final String encoded,
      'text': final String text,
      'at': final int at,
      'answer': final SendPort answer,
    }) {
      final written = DateTime.fromMillisecondsSinceEpoch(at);
      final age = _now().difference(written);
      final payload = NotificationPayload.decode(encoded);
      final radioKey = payload?.radioKey;
      if (payload == null || radioKey == null) return;
      if (age.isNegative || age > _tooLate) return;
      // From here on the reply is this app's to look after.
      answer.send(true);
      try {
        // Answered, so the next message doesn't list these again.
        _ref.read(chatNoticesProvider).forget((
          radioKey: radioKey,
          thread: payload.chat.thread,
        ));
        if (action == replyAction) {
          await _reply(radioKey, payload, text);
        } else if (await _sameChat(radioKey, payload.chat)) {
          await readChat(_store, _notifier, radioKey, payload.chat.thread);
        }
      } on Object catch (e) {
        _ref.read(connectionLogProvider).add('notification $action: $e');
        if (action == replyAction) {
          final shows = await _shows(text);
          await _showUnsent(
            _notifier,
            payload,
            text,
            written,
            hiddenAs: shows == AlertShows.nothing ? _l10n.clangNotSent : null,
          );
        }
      }
    }
  }

  Future<void> _reply(
    String radioKey,
    NotificationPayload payload,
    String text,
  ) async {
    final chat = payload.chat;
    if (!await _sameChat(radioKey, chat)) {
      if (await _shows(text) != AlertShows.nothing) {
        return _tellChanged(chat, text);
      }
      // The text is nowhere else. It is told once this is tapped.
      return _notice(
        chat,
        radioKey: radioKey,
        title: _l10n.notifyNotSent(chat.title),
        body: text,
        draft: text,
      );
    }
    final body = await asSentIn(
      _store,
      radioKey,
      chat.thread,
      _asSent(payload, text),
    );
    if (_ref.read(
      chatLimitedProvider((radioKey: radioKey, thread: chat.thread)),
    )) {
      // From here it would go to everyone. In the chat it can be limited.
      await _ref.read(chatDraftsProvider).add(radioKey, chat.thread, body);
      return _notice(
        chat,
        radioKey: radioKey,
        title: _l10n.notifyNotSentYet(chat.title),
        body: _l10n.notifyAreaLimit,
      );
    }
    final radioName = (await _store.radio(radioKey))?.name ?? '';
    if (!await fitsOneMessage(
      _store,
      chat.thread,
      body,
      radioKey: radioKey,
      radioName: radioName,
    )) {
      await _ref.read(chatDraftsProvider).add(radioKey, chat.thread, body);
      return _notice(
        chat,
        radioKey: radioKey,
        title: _l10n.notifyNotSentYet(chat.title),
        body: _l10n.notifyTooLong,
      );
    }
    final id = await _store.saveWaiting(
      radioKey,
      thread: chat.thread,
      body: body,
      replyTo: await _answered(radioKey, payload),
    );
    await _follow(id, radioKey, chat, text);
  }

  /// The message on the notification, when a reply to it names its writer.
  /// One notification can stand for several posts; then it isn't known.
  Future<int?> _answered(String radioKey, NotificationPayload payload) async {
    final id = payload.message ?? payload.id;
    if (id == null || !payload.chat.isChannel || payload.sender == null) {
      return null;
    }
    final m = await _store.message(id);
    return m != null &&
            m.radioKey == radioKey &&
            m.thread == payload.chat.thread &&
            m.senderName == payload.sender
        ? id
        : null;
  }

  /// Says so when the reply [id] can't go out now, or didn't.
  Future<void> _follow(
    int id,
    String radioKey,
    ChatLink chat,
    String text,
  ) async {
    if (!_ref.mounted) return;
    final ended = Completer<MessageStatus?>();
    MessageStatus? status;
    void judge() {
      if (ended.isCompleted) return;
      if (!_ref.mounted) return ended.complete(null); // the app is closing
      final going = switch (status) {
        // About to go out, for as long as its radio is there.
        MessageStatus.waiting => switch (_ref.read(connectionProvider)) {
          Connected(:final radio) when radio.key == radioKey => true,
          _ =>
            _ref
                .read(otherRadiosProvider)
                .any((r) => r.connected && r.radioKey == radioKey),
        },
        MessageStatus.pending => true,
        // A direct message is tried again until it arrives or fails.
        MessageStatus.sent => !chat.isChannel,
        _ => false,
      };
      if (!going) ended.complete(status);
    }

    final rows = _store.watchMessagesById([id]).listen((found) {
      status = found.firstOrNull?.status;
      judge();
    });
    // When the radio goes, a message that hasn't had its turn stays as it is.
    final link = _ref.listen(connectionProvider, (_, _) {
      if (status != null) judge();
    });
    final others = _ref.listen(otherRadiosProvider, (_, _) {
      if (status != null) judge();
    });
    final MessageStatus? end;
    try {
      end = await ended.future;
    } finally {
      link.close();
      others.close();
      await rows.cancel();
    }
    switch (end) {
      case MessageStatus.waiting:
        await _notice(
          chat,
          radioKey: radioKey,
          title: _l10n.notifyWaits(chat.title),
          body: '$text\n${_l10n.deliveryWaitsDetail}',
        );
      case MessageStatus.failed || MessageStatus.held:
        await _notice(
          chat,
          radioKey: radioKey,
          title: _l10n.notifyNotSent(chat.title),
          body: text,
        );
      default:
    }
  }

  /// Whether [chat] is still the one it was when its notification was shown.
  /// A channel's slot can hold another channel by now.
  Future<bool> _sameChat(String radioKey, ChatLink chat) async =>
      !chat.isChannel ||
      (await chatLinkFor(_store, radioKey, chat.thread)).title == chat.title;

  Future<void> _tellChanged(ChatLink chat, String text, {bool asked = false}) =>
      _notice(
        // Tapping this can't open that chat: it's gone.
        (thread: '', title: chat.title, isChannel: false),
        title: _l10n.notifyNotSent(chat.title),
        body: '$text\n${_l10n.notifyChannelChanged}',
        asked: asked,
      );

  /// How much a notice about the reply [text] may show, by the same choice
  /// as an alert for a message.
  Future<AlertShows> _shows(String text) async => isCallForHelp(text)
      ? AlertShows.everything
      : (await readAlertChoices(_store)).shows;

  /// Tells what became of a reply. When alerts may say nothing it names no
  /// chat and no text, unless the person has just [asked] for it by a tap.
  Future<void> _notice(
    ChatLink chat, {
    String? radioKey,
    required String title,
    required String body,
    String? draft,
    bool asked = false,
  }) async {
    final shows = await _shows(body);
    final hidden = shows == AlertShows.nothing && !asked;
    await _notifier.show(
      id: _noticeId(_now()),
      title: hidden ? 'NOTORYX Independent' : title,
      body: hidden ? _l10n.clangNotSent : body,
      chat: chat,
      kind: AlertKind.of(chat),
      radioKey: radioKey,
      draft: draft,
      offLockScreen: shows == AlertShows.offLockScreen,
    );
  }

  /// Whether [tapped]'s chat can be opened while the radio [showing] is the
  /// one on screen.
  Future<bool> canOpen(
    NotificationPayload tapped, {
    required String showing,
  }) async =>
      (tapped.radioKey ?? showing) == showing &&
      await _sameChat(showing, tapped.chat);

  /// Puts the reply that [tapped] kept, if any, in its chat's message box.
  Future<void> takeDraft(NotificationPayload tapped) async {
    final radioKey = tapped.radioKey, draft = tapped.draft;
    if (radioKey == null || draft == null) return;
    // Android hands over the notification that started the app again every
    // time it brings back an app it had closed.
    final mark = '${tapped.id}';
    final taken = (await _store.setting(_lastTakenSetting))?.split(',') ?? [];
    if (taken.contains(mark)) return;
    if (await _sameChat(radioKey, tapped.chat)) {
      await _ref
          .read(chatDraftsProvider)
          .add(radioKey, tapped.chat.thread, _asSent(tapped, draft));
    } else {
      await _tellChanged(tapped.chat, draft, asked: true);
    }
    await _store.saveSetting(
      _lastTakenSetting,
      [mark, ...taken.take(19)].join(','),
    );
  }
}

typedef DraftAddition = ({String radioKey, String thread, String text});

final chatDraftsProvider = Provider<ChatDrafts>((ref) {
  final drafts = ChatDrafts(ref.watch(storeProvider));
  ref.onDispose(drafts.close);
  return drafts;
});

/// Puts text in chats' message boxes from outside the chat.
class ChatDrafts {
  ChatDrafts(this._store);

  final MeshStore _store;
  final _added = StreamController<DraftAddition>.broadcast(sync: true);

  /// What is added, for a chat that is open: it saves what its own box says
  /// over the stored draft.
  Stream<DraftAddition> get added => _added.stream;

  void close() => _added.close();

  /// Puts [text] in the chat's box, after anything already typed there.
  Future<void> add(String radioKey, String thread, String text) async {
    final before = (await _store.draft(radioKey, thread) ?? '').trimRight();
    await _store.saveDraft(
      radioKey,
      thread,
      before.isEmpty ? text : '$before $text',
    );
    _added.add((radioKey: radioKey, thread: thread, text: text));
  }
}
