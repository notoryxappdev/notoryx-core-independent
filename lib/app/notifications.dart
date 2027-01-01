import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    hide Message;
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    as notes
    show Message;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../radio/protocol/open_check_in.dart';
import 'alert_choices.dart';
import 'app_lock.dart';
import 'busy_channels.dart';
import 'calls_for_help.dart';
import 'chat_notices.dart';
import 'collected.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'quiet_call.dart';
import 'emergency_words.dart';
import 'gifs.dart';
import 'heard_twice.dart';
import 'language.dart';
import 'message_filters.dart';
import 'message_standing.dart';
import 'notification_replies.dart';
import 'radios.dart';
import 'read_new.dart';
import 'safety.dart';

/// A chat to open, carried by a notification.
typedef ChatLink = ({String thread, String title, bool isChannel});

/// Whether messages can be written in [chat]: someone known only by the
/// start of their key can't be answered.
bool canAnswer(ChatLink chat) => chat.isChannel || chat.thread.length == 2 + 64;

/// What a notification carries along: its chat, and what tapping it or
/// replying to it needs.
final class NotificationPayload {
  const NotificationPayload({
    required this.chat,
    this.id,
    this.message,
    this.radioKey,
    this.sender,
    this.unsentTitle,
    this.unsentHint,
    this.draft,
    this.offLockScreen = false,
  });

  final ChatLink chat;

  /// The notification's id.
  final int? id;

  /// The one message it is about, when that isn't its [id]. Null when it
  /// stands for several.
  final int? message;

  /// The radio the chat is on. Notifications from older versions don't say.
  final String? radioKey;

  /// Who a reply in a channel is addressed to.
  final String? sender;

  /// How to say that a reply isn't sent yet, for when the app isn't running
  /// and its texts can't be looked up.
  final String? unsentTitle, unsentHint;

  /// A reply that wasn't sent, as it was typed.
  final String? draft;

  /// Whether what follows from it stays off the lock screen too.
  final bool offLockScreen;

  String encode() => jsonEncode({
    'thread': chat.thread,
    'title': chat.title,
    'isChannel': chat.isChannel,
    'id': ?id,
    'message': ?message,
    'radio': ?radioKey,
    'sender': ?sender,
    'unsentTitle': ?unsentTitle,
    'unsentHint': ?unsentHint,
    'draft': ?draft,
    if (offLockScreen) 'offLock': true,
  });

  /// Null when [encoded] can't be read.
  static NotificationPayload? decode(String? encoded) {
    if (encoded == null) return null;
    try {
      final json = jsonDecode(encoded) as Map<String, Object?>;
      return NotificationPayload(
        chat: (
          thread: json['thread']! as String,
          title: json['title']! as String,
          isChannel: json['isChannel'] == true,
        ),
        id: json['id'] as int?,
        message: json['message'] as int?,
        radioKey: json['radio'] as String?,
        sender: json['sender'] as String?,
        unsentTitle: json['unsentTitle'] as String?,
        unsentHint: json['unsentHint'] as String?,
        draft: json['draft'] as String?,
        offLockScreen: json['offLock'] == true,
      );
    } on Object {
      return null;
    }
  }
}

/// What a notification is about. On Android each has its own entry in the
/// phone's settings, with its own sound and its own switch.
enum AlertKind {
  /// SOS, check-ins and trip contacts gone quiet.
  safety('safety'),
  mention('mentions'),
  direct('direct'),
  channel('channels'),

  /// The radio itself, and who is on the mesh.
  mesh('mesh'),

  /// Zones, trails and sensor limits.
  places('places'),

  /// The person's own automation rules.
  automation('automation'),

  /// Official weather warnings.
  weather('weather');

  const AlertKind(this.id);

  /// What Android knows it by. Never change one: the person's choices for it
  /// would be lost.
  final String id;

  String label(AppLocalizations l10n) => switch (this) {
    safety => l10n.sosAndCheckIns,
    mention => l10n.alertKindMentions,
    direct => l10n.directMessages,
    channel => l10n.filterChannels,
    mesh => l10n.alertKindMesh,
    places => l10n.alertKindPlaces,
    automation => l10n.ruleTitle,
    weather => l10n.gautWarnTitle,
  };

  /// What a message or a notice in [chat] is, when nothing makes it special.
  static AlertKind of(ChatLink chat) => chat.isChannel ? channel : direct;
}

/// One message as a person said it: who, what, and when. Android reads a
/// notification that has this out in the car, and lets it be answered there
/// by voice.
typedef SpokenMessage = ({String from, String text, DateTime at});

/// Shows message notifications. The app uses [LocalMessageNotifier]; tests
/// swap in a fake.
abstract interface class MessageNotifier {
  /// Prepares notifications and asks for permission. [onOpen] runs when the
  /// person taps one, also when that is what started the app.
  Future<void> init(void Function(NotificationPayload tapped) onOpen);

  /// Shows a notification about [chat] on the radio [radioKey]. With
  /// [canReply] it has buttons to answer, addressed to [sender] in a
  /// channel, and to mark the chat read. [draft] is a reply that wasn't
  /// sent: tapping the notification puts it in the chat's message box. With
  /// [offLockScreen] Android shows it only once the phone is unlocked. Only
  /// what may be read out by a car comes with [spoken]. The notification of
  /// a chat also lists the messages [earlier] than the newest, oldest first,
  /// and says which [message] it is about when that is only one.
  Future<void> show({
    required int id,
    required String title,
    required String body,
    required ChatLink chat,
    required AlertKind kind,
    String? radioKey,
    bool canReply = false,
    String? sender,
    String? draft,
    bool offLockScreen = false,
    SpokenMessage? spoken,
    int? message,
    List<SpokenMessage> earlier = const [],
  });

  /// The ids of this app's notifications that can be seen now.
  Future<Set<int>> showing();

  /// Takes notifications away.
  Future<void> cancel(Iterable<int> ids);
}

/// Whether a [linux] session has no desktop to hand notifications to, as
/// when the app is started over a remote shell. Asking then only fails.
bool noNotificationBus({
  required bool linux,
  required Map<String, String> environment,
}) => linux && (environment['DBUS_SESSION_BUS_ADDRESS'] ?? '').isEmpty;

final class LocalMessageNotifier implements MessageNotifier {
  LocalMessageNotifier(this._l10n);

  /// The app's texts in its current language.
  final AppLocalizations Function() _l10n;
  final _plugin = FlutterLocalNotificationsPlugin();
  void Function(NotificationPayload tapped)? _onOpen;

  /// Whether this is a Linux session with nowhere to show notifications.
  static bool get _nowhere => noNotificationBus(
    linux: defaultTargetPlatform == TargetPlatform.linux,
    environment: Platform.environment,
  );

  /// The language the plugin was last set up in.
  String? _language;

  /// What Apple's systems know a message's buttons by.
  static const _withButtons = 'message';

  @override
  Future<void> init(void Function(NotificationPayload tapped) onOpen) async {
    if (_nowhere) return;
    _onOpen = onOpen;
    await _setUp();
    if (Platform.isAndroid) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
    }
    final launch = await _plugin.getNotificationAppLaunchDetails();
    final response = launch?.notificationResponse;
    if (launch?.didNotificationLaunchApp == true && response != null) {
      _onResponse(response);
    }
  }

  Future<void> _setUp() async {
    final l10n = _l10n();
    _language = l10n.localeName;
    final darwin = DarwinInitializationSettings(
      notificationCategories: [
        DarwinNotificationCategory(
          _withButtons,
          actions: [
            DarwinNotificationAction.text(
              replyAction,
              l10n.reply,
              buttonTitle: l10n.send,
              placeholder: l10n.message,
              // Android asks to unlock the phone for this by itself.
              options: {DarwinNotificationActionOption.authenticationRequired},
            ),
            DarwinNotificationAction.plain(markReadAction, l10n.markAsRead),
          ],
        ),
      ],
    );
    await _plugin.initialize(
      settings: InitializationSettings(
        android: const AndroidInitializationSettings('ic_notification'),
        iOS: darwin,
        macOS: darwin,
        linux: LinuxInitializationSettings(defaultActionName: l10n.linuxOpen),
        windows: const WindowsInitializationSettings(
          appName: 'NOTORYX Independent',
          appUserModelId: 'BastionMesh.NotoryxIndependent',
          guid: '0277b9dd-2b81-4f49-939b-30acccb4dab8',
        ),
      ),
      onDidReceiveNotificationResponse: _onResponse,
      onDidReceiveBackgroundNotificationResponse: onNotificationAction,
    );
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android == null) return;
    // One that is already there only gets its name in the current language.
    // Everything used to be in one, 'messages'. What the person chose for it
    // goes on for the others, apart from calls for help.
    AndroidNotificationChannel? before;
    try {
      before = (await android.getNotificationChannels())
          ?.where((c) => c.id == 'messages')
          .firstOrNull;
    } on Object {
      before = null; // a phone that can't tell
    }
    for (final kind in AlertKind.values) {
      final old = kind == AlertKind.safety ? null : before;
      await android.createNotificationChannel(
        AndroidNotificationChannel(
          kind.id,
          kind.label(l10n),
          importance: old?.importance ?? Importance.high,
          playSound: old?.playSound ?? true,
          sound: old?.sound,
          enableVibration: old?.enableVibration ?? true,
        ),
      );
    }
    if (before != null) {
      await android.deleteNotificationChannel(channelId: before.id);
    }
  }

  @override
  Future<Set<int>> showing() async {
    try {
      return {for (final n in await _plugin.getActiveNotifications()) ?n.id};
    } on Object {
      return const {}; // not every system can tell
    }
  }

  @override
  Future<void> cancel(Iterable<int> ids) async {
    if (_nowhere) return;
    for (final id in ids) {
      await _plugin.cancel(id: id);
    }
  }

  /// A notification was tapped or, on a Mac, one of its buttons was used.
  void _onResponse(NotificationResponse response) {
    // Windows fills in an action for a plain tap too.
    if (response.actionId case replyAction || markReadAction) {
      unawaited(handOver(response, this));
      return;
    }
    final tapped = NotificationPayload.decode(response.payload);
    if (tapped != null) _onOpen?.call(tapped);
  }

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    required ChatLink chat,
    required AlertKind kind,
    String? radioKey,
    bool canReply = false,
    String? sender,
    String? draft,
    bool offLockScreen = false,
    SpokenMessage? spoken,
    int? message,
    List<SpokenMessage> earlier = const [],
  }) async {
    if (_nowhere) return;
    final l10n = canReply ? _l10n() : null;
    // The systems get the names of buttons and kinds beforehand. Outside the
    // app itself, which has no [_onOpen], the language isn't known.
    if ((canReply || _onOpen != null) && _language != _l10n().localeName) {
      await _setUp();
    }
    final darwin = DarwinNotificationDetails(
      categoryIdentifier: canReply ? _withButtons : null,
    );
    await _plugin.show(
      id: id,
      title: title,
      // Android has the earlier ones in its own layout.
      body: defaultTargetPlatform == TargetPlatform.android
          ? body
          : _withEarlier(body, earlier, named: chat.isChannel),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          // Only names one that isn't there yet; see _setUp.
          kind.id,
          kind.label(_l10n()),
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.message,
          visibility: offLockScreen ? NotificationVisibility.secret : null,
          styleInformation: androidStyle(
            title: title,
            body: body,
            isGroup: chat.isChannel,
            // A car shows on a screen of its own what stays off the lock
            // screen here, and reads it out to everyone in it.
            spoken: canReply && !offLockScreen ? spoken : null,
            earlier: earlier,
            you: _l10n().youLabel,
          ),
          actions: l10n == null ? null : androidActions(l10n),
        ),
        iOS: darwin,
        macOS: darwin,
      ),
      payload: NotificationPayload(
        chat: chat,
        id: id,
        message: message,
        radioKey: radioKey,
        sender: sender,
        unsentTitle: l10n?.notifyNotSentYet(chat.title),
        unsentHint: l10n?.notifyTapToSend,
        draft: draft,
        offLockScreen: offLockScreen,
      ).encode(),
    );
  }
}

/// [body] with the messages [earlier] than it on lines below, newest first,
/// so that a notification cut short still shows the newest. They are [named]
/// in a channel.
String _withEarlier(
  String body,
  List<SpokenMessage> earlier, {
  required bool named,
}) => [
  body,
  for (final m in earlier.reversed) named ? '${m.from}: ${m.text}' : m.text,
].join('\n');

/// How Android lays a notification out. With [spoken] it is a conversation,
/// the only kind a car takes; without, it is plain text that stays on the
/// phone. Both show the [earlier] messages too. In a group the [title] names
/// the chat, and otherwise the sender.
StyleInformation androidStyle({
  required String title,
  required String body,
  required bool isGroup,
  required SpokenMessage? spoken,
  required String you,
  List<SpokenMessage> earlier = const [],
}) => spoken == null
    ? BigTextStyleInformation(_withEarlier(body, earlier, named: isGroup))
    : MessagingStyleInformation(
        Person(name: you),
        groupConversation: isGroup,
        conversationTitle: isGroup ? title : null,
        messages: [
          for (final m in [...earlier, spoken])
            notes.Message(m.text, m.at, Person(name: isGroup ? m.from : title)),
        ],
      );

/// The buttons on a message. Neither opens the app, which a car asks for,
/// and each says what it is for so that it also works by voice.
List<AndroidNotificationAction> androidActions(AppLocalizations l10n) => [
  AndroidNotificationAction(
    replyAction,
    l10n.reply,
    semanticAction: SemanticAction.reply,
    inputs: [AndroidNotificationActionInput(label: l10n.message)],
  ),
  AndroidNotificationAction(
    markReadAction,
    l10n.markAsRead,
    semanticAction: SemanticAction.markAsRead,
  ),
];

/// The phone's own notifications, with nothing held back.
final phoneNotifierProvider = Provider<MessageNotifier>(
  (ref) => LocalMessageNotifier(() => ref.read(appL10nProvider)),
);

/// Keeps what notifications say out of sight while the cover is up.
///
/// Every notification still comes, on its own kind so a call for help
/// still sounds like one. But it carries no name, no text and no chat to
/// open: only the line a locked app shows for a new message. Nothing can
/// be answered from it, and tapping it just brings the app up.
///
/// While the cover hides a call for help nothing comes at all: it could be
/// the answer. Every message is there, unread, once the real PIN is used.
final class CoverNotifier implements MessageNotifier {
  CoverNotifier(
    this._phone, {
    required this.covered,
    required this.l10n,
    this.hush,
    this.ready,
  });

  final MessageNotifier _phone;

  /// Whether the cover is up now.
  final bool Function() covered;

  /// The app's texts in its current language.
  final AppLocalizations Function() l10n;

  /// Whether nothing may be announced now.
  final bool Function()? hush;

  /// Done once that is known, after the app started. Null when it is.
  final Future<void>? Function()? ready;

  @override
  Future<void> init(void Function(NotificationPayload tapped) onOpen) =>
      _phone.init(onOpen);

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    required ChatLink chat,
    required AlertKind kind,
    String? radioKey,
    bool canReply = false,
    String? sender,
    String? draft,
    bool offLockScreen = false,
    SpokenMessage? spoken,
    int? message,
    List<SpokenMessage> earlier = const [],
  }) async {
    if (ready?.call() case final known?) await known;
    if (hush?.call() ?? false) return;
    if (covered()) {
      return _phone.show(
        id: id,
        title: 'NOTORYX Independent',
        body: l10n().newMessageHidden,
        chat: (thread: '', title: '', isChannel: false),
        kind: kind,
      );
    }
    await _phone.show(
      id: id,
      title: title,
      body: body,
      chat: chat,
      kind: kind,
      radioKey: radioKey,
      canReply: canReply,
      sender: sender,
      draft: draft,
      offLockScreen: offLockScreen,
      spoken: spoken,
      message: message,
      earlier: earlier,
    );
  }

  @override
  Future<Set<int>> showing() => _phone.showing();

  @override
  Future<void> cancel(Iterable<int> ids) => _phone.cancel(ids);
}

/// Where the app's notifications go. When the cover goes up, the ones
/// already showing are taken away: they name chats and could be tapped or
/// answered.
final messageNotifierProvider = Provider<MessageNotifier>((ref) {
  final phone = ref.watch(phoneNotifierProvider);
  ref.listen(coverModeProvider, (_, up) async {
    if (!up) return;
    try {
      await phone.cancel(await phone.showing());
    } on Object catch (e) {
      if (ref.mounted) ref.read(connectionLogProvider).add('cover: $e');
    }
  });
  return CoverNotifier(
    phone,
    covered: () => ref.read(coverModeProvider),
    l10n: () => ref.read(appL10nProvider),
    // Only the whole app has it from the start, and only there it counts.
    hush: () => ref.exists(quietCallProvider) && ref.read(quietHushProvider),
    ready: () =>
        !ref.exists(quietCallProvider) || ref.read(quietCallProvider).loaded
        ? null
        : ref
              .read(quietCallProvider.notifier)
              .loaded
              .timeout(const Duration(seconds: 5), onTimeout: () {}),
  );
});

/// Whether the phone lets this app notify. Only looks, never asks, and says
/// yes where the phone doesn't tell.
final notificationsAllowedProvider = FutureProvider.autoDispose<bool>((
  ref,
) async {
  final plugin = FlutterLocalNotificationsPlugin();
  try {
    final android = plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) return await android.areNotificationsEnabled() ?? true;
    final options =
        await plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.checkPermissions() ??
        await plugin
            .resolvePlatformSpecificImplementation<
              MacOSFlutterLocalNotificationsPlugin
            >()
            ?.checkPermissions();
    return options?.isEnabled ?? true;
  } on Object {
    return true;
  }
});

/// Opens this app's page in the phone's own notification settings. Null where
/// there is no such page to open. Tests replace this.
final notificationSettingsProvider = Provider<Future<void> Function()?>(
  (ref) => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS || TargetPlatform.macOS =>
      () async =>
          FlutterLocalNotificationsPlugin().openAppNotificationSettings(),
    _ => null,
  },
);

/// Whether the app is in front, for deciding when to notify.
typedef ForegroundCheck = bool Function();

final foregroundCheckProvider = Provider<ForegroundCheck>(
  (ref) =>
      () => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
);

/// Notifies about new messages while a radio is connected.
final messageAlertsProvider = Provider<void>((ref) {
  final alerts = ref.read(_alertsProvider);
  StreamSubscription<Message>? sub;
  MeshSync? heard;
  ref.onDispose(() => unawaited(sub?.cancel()));
  // Follows at once, so that nothing falls between what a radio had kept and
  // what it hears next.
  ref.listen(connectionProvider, fireImmediately: true, (_, state) {
    final sync = state is Connected ? state.sync : null;
    if (sync == heard) return;
    heard = sync;
    unawaited(sub?.cancel());
    sub = sync?.incoming.listen((message) {
      final now = ref.read(connectionProvider);
      final radio = now is Connected && now.sync == sync ? now.radio : null;
      final name = (radio ?? sync.radio)?.self.name;
      if (name != null) unawaited(alerts.onMessage(message, myName: name));
    });
  });
});

/// Notifies about [message], heard by a radio called [myName] that isn't the
/// one in use, as it would for that one.
final otherRadioAlertsProvider =
    Provider<Future<void> Function(Message message, {required String myName})>(
      (ref) => ref.watch(_alertsProvider).onMessage,
    );

/// Notifies about what a radio had kept while no phone was there: one
/// summary, and each call for help on its own.
final collectedAlertsProvider =
    Provider<Future<void> Function(CollectedFrom from)>(
      (ref) => ref.watch(_alertsProvider).onCollected,
    );

/// Apart from the connection, so what a busy channel has counted is still
/// summed up after the radio is gone.
final _alertsProvider = Provider<_MessageAlerts>((ref) {
  final alerts = _MessageAlerts(ref);
  ref.onDispose(alerts.close);
  return alerts;
});

/// Decides which messages notify, and what the notification says.
class _MessageAlerts {
  _MessageAlerts(this._ref)
    : _busy = BusyChannels(_ref.read(safetyClockProvider));

  final Ref _ref;
  final BusyChannels _busy;
  Timer? _timer;

  /// How often to look at the clock while posts wait to be summed up. One
  /// timer for the whole wait would stand still while the phone sleeps.
  static const _look = Duration(minutes: 1);

  MeshStore get _store => _ref.read(storeProvider);

  void close() => _timer?.cancel();

  Future<void> onMessage(Message message, {required String myName}) async {
    await _alert(message, myName);
    await _sumUpDue();
  }

  /// Messages looked at already: while the radio in use is being switched,
  /// one can come both ways.
  final _seen = <int>{};

  bool _isNew(Message message) {
    if (!_seen.add(message.id)) return false;
    if (_seen.length > 1000) _seen.remove(_seen.first);
    return true;
  }

  Future<void> onCollected(CollectedFrom from) async {
    final fresh = from.messages.where(_isNew).toList();
    // The first time all of it is from before: it only counts as unread.
    if (from.before == null) return;
    final now = _ref.read(safetyClockProvider)();
    final twice = _ref.read(heardTwiceProvider);
    final calls = {
      for (final m in callsIn(fresh, now: now, before: from.before)) m.id,
    };
    final others = <Message>[];
    for (final m in fresh) {
      if (await twice.isOwn(m)) continue;
      final chat = (radioKey: m.radioKey, thread: m.thread);
      if (_onScreen(chat)) {
        await twice.noteRead(m);
        continue;
      }
      final isCall = calls.contains(m.id);
      final how = await _wanted(m, from.radioName, asCall: isCall);
      if (how == null) continue;
      if (!isCall) {
        if (m.textType != TextType.cliData.value) {
          await twice.once(m, () async => others.add(m));
        }
        continue;
      }
      final known =
          sentWhen(m, now: now, before: from.before) == SentWhen.lately;
      final l10n = _ref.read(appL10nProvider);
      await twice.once(
        m,
        () => _show(
          m,
          shows: how.shows,
          mentioned: how.mentioned,
          note: known
              ? l10n.mradioSentAt(_time(m.sentAt))
              : l10n.mradioSentUnknown,
        ),
      );
    }
    if (others.every(
      (m) => sentWhen(m, now: now, before: from.before) == SentWhen.longAgo,
    )) {
      return;
    }
    await _showCollected(from, others);
  }

  static String _time(int seconds) {
    final t = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    return '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';
  }

  /// One line for all that [from] had kept, however much it is.
  Future<void> _showCollected(CollectedFrom from, List<Message> all) async {
    final locked = parseAppLock(await _store.setting(appLockSetting)).enabled;
    final shows = (await readAlertChoices(_store)).shows;
    if (!_ref.mounted) return;
    final name =
        _ref.read(radioTitlesProvider)[from.radioKey] ?? from.radioName;
    await _ref
        .read(messageNotifierProvider)
        .show(
          id: summaryId(from.radioKey, ''),
          title: locked || shows == AlertShows.nothing || name.trim().isEmpty
              ? 'NOTORYX Independent'
              : name,
          body: _ref.read(appL10nProvider).mradioCollected(all.length),
          chat: (thread: '', title: '', isChannel: false),
          kind: all.any((m) => m.kind == MessageKind.direct)
              ? AlertKind.direct
              : AlertKind.channel,
          radioKey: from.radioKey,
          offLockScreen: shows == AlertShows.offLockScreen,
        );
  }

  Future<void> _alert(Message message, String myName) async {
    if (!_isNew(message)) return;
    final twice = _ref.read(heardTwiceProvider);
    if (await twice.isOwn(message)) return;
    final chat = (radioKey: message.radioKey, thread: message.thread);
    if (hiddenReason(message) != null) return;
    // Also in the chat on screen, and apart from which radio tells of it.
    unawaited(_ref.read(newMessageReaderProvider)(message, myName: myName));
    if (_onScreen(chat)) return twice.noteRead(message);
    final how = await _wanted(message, myName);
    if (how == null) return;
    final canWait =
        message.kind == MessageKind.channel &&
        !how.urgent &&
        await _store.setting(busyChannelsSetting) != '0';
    // Two radios can hear one post. Only the first of them tells.
    await twice.once(message, () async {
      if (canWait && !_busy.alertsAlone(chat, message.id)) return;
      await _show(message, shows: how.shows, mentioned: how.mentioned);
    });
  }

  /// How [message] may alert, by what the person hides, blocks and mutes.
  /// Null when it may not. Unless it is told [asCall], a check-in from
  /// another app gets no further through a quiet channel than a post, and
  /// nothing gets past the switches for all direct messages or all channels.
  Future<({bool mentioned, bool urgent, AlertShows shows})?> _wanted(
    Message message,
    String myName, {
    bool asCall = true,
  }) async {
    final choices = await readAlertChoices(_store);
    final off = !choices.lets(message.kind);
    if (off && !(asCall && isCallForHelp(message.body))) return null;
    final how = await standingOf(
      _store,
      message,
      names: _ref.read(ownRadioNamesProvider(myName)),
      asCall: asCall,
    );
    if (how == null) return null;
    // Anyone can send a check-in, so it gets through a quiet channel, or the
    // switch for all of them, once in a while and not for every copy.
    final chat = (radioKey: message.radioKey, thread: message.thread);
    final quiet = how.quiet || (off && !raisesSosAlarm(message.body));
    if (how.help && quiet && !_helpMayBreakQuiet(chat)) return null;
    return (mentioned: how.mentioned, urgent: how.urgent, shows: choices.shows);
  }

  /// When a check-in from another app last alerted in a quiet channel.
  final _helpBrokeQuiet = <String, DateTime>{};

  /// Whether a call for help from another app may alert now in the quiet
  /// [chat]: at most once every [openCheckInQuietAlertEvery] per channel.
  bool _helpMayBreakQuiet(({String radioKey, String thread}) chat) {
    final now = _ref.read(safetyClockProvider)();
    final key = '${chat.radioKey}|${chat.thread}';
    final last = _helpBrokeQuiet[key];
    if (last != null &&
        now.difference(last).abs() < openCheckInQuietAlertEvery) {
      return false;
    }
    _helpBrokeQuiet[key] = now;
    return true;
  }

  /// Sums up the busy channels whose time has come, and looks again while
  /// others wait.
  Future<void> _sumUpDue() async {
    for (final MapEntry(key: channel, value: ids) in _busy.takeDue().entries) {
      try {
        await _sumUp(channel, ids);
      } on Object catch (e) {
        _ref.read(connectionLogProvider).add('busy channel: $e');
      }
    }
    _timer?.cancel();
    final wait = _busy.untilDue;
    if (wait == null || !_ref.mounted) return;
    _timer = Timer(wait < _look ? wait : _look, _sumUpDue);
  }

  Future<void> _sumUp(RadioChat channel, Set<int> ids) async {
    final wanted = await _store.alertsFor(channel.radioKey, channel.thread);
    if (wanted != ChatAlerts.all || _onScreen(channel)) return;
    final choices = await readAlertChoices(_store);
    if (!choices.channels) return;
    final unread = await _store.stillUnread(ids);
    if (unread.isEmpty) return;
    _busy.told(channel, unread.map((m) => m.id));
    // One that came since may have alerted by itself, and stays the newest.
    final told = _ref
        .read(chatNoticesProvider)
        .add(channel, unread.map((m) => m.id), mention: false);
    final newest = (await _store.stillUnread(told)).lastOrNull;
    if (newest == null) return;
    final all = await _store.watchUnreadCounts(channel.radioKey).first;
    await _show(
      newest,
      shows: choices.shows,
      // The chat has one notification, so it speaks for all that is unread.
      count: all[channel.thread] ?? unread.length,
    );
  }

  /// Whether [chat] is on screen now, where its messages are read as they
  /// come.
  bool _onScreen(RadioChat chat) =>
      _ref.read(foregroundCheckProvider)() &&
      _ref.read(openThreadProvider) == chat.thread &&
      _ref.read(radioKeyProvider) == chat.radioKey;

  /// The last notification of an ordinary post.
  Future<void> _turn = Future.value();

  /// Shows [message] as [_tell] does. Posts go one after the other, so that
  /// a chat's notification ends up with the newest. A call for help waits
  /// for none of them.
  Future<void> _show(
    Message message, {
    required AlertShows shows,
    bool mentioned = false,
    int? count,
    String? note,
  }) {
    Future<void> tell() => _tell(
      message,
      shows: shows,
      mentioned: mentioned,
      count: count,
      note: note,
    );
    if (isCallForHelp(message.body)) return tell();
    final mine = _turn.then((_) => tell());
    _turn = mine.catchError((Object _) {});
    return mine;
  }

  /// What the chat's notification told about before [message] and is still
  /// unread, oldest first. Adds it to that.
  Future<List<Message>> _earlier(
    Message message, {
    required bool mention,
  }) async {
    final told = _ref
        .read(chatNoticesProvider)
        .add(
          (radioKey: message.radioKey, thread: message.thread),
          [message.id],
          mention: mention,
        );
    final unread = await _store.stillUnread(told);
    return [
      for (final m in unread)
        if (m.id != message.id) m,
    ];
  }

  /// Shows [message] or, given a [count], that many posts of which it's the
  /// newest. It takes the place of the chat's last notification and lists
  /// what that said, but a call for help always has one of its own. A [note] goes on a line of its own. It [shows] what the
  /// person chose, but a call for help always says what it needs.
  Future<void> _tell(
    Message message, {
    required AlertShows shows,
    required bool mentioned,
    int? count,
    String? note,
  }) async {
    final chat = await chatLinkFor(_store, message.radioKey, message.thread);
    // A locked app shouldn't show its messages on the lock screen.
    final locked = parseAppLock(await _store.setting(appLockSetting)).enabled;
    final isCall = isCallForHelp(message.body);
    final silent = locked || (shows == AlertShows.nothing && !isCall);
    final l10n = _ref.read(appL10nProvider);
    final text = previewText(message.body);
    // With several radios the title ends with the one that heard it.
    final radio = _ref.read(radioTitlesProvider)[message.radioKey];
    final on = radio == null ? '' : ' · $radio';
    final says =
        message.kind == MessageKind.channel && message.senderName != null
        ? '${message.senderName}: $text'
        : text;
    final earlier = isCall
        ? const <Message>[]
        : await _earlier(message, mention: mentioned);
    final alone = earlier.isEmpty && count == null;
    await _ref
        .read(messageNotifierProvider)
        .show(
          id: isCall
              ? message.id
              : chatNoticeId(
                  message.radioKey,
                  message.thread,
                  mention: mentioned,
                ),
          message: alone ? message.id : null,
          earlier: [
            if (!silent)
              for (final m in earlier)
                (
                  from: m.senderName ?? chat.title,
                  text: [
                    ?emergencyWords(l10n, m.body),
                    previewText(m.body),
                  ].join('\n'),
                  at: DateTime.fromMillisecondsSinceEpoch(m.storedAt),
                ),
          ],
          title: silent
              ? 'NOTORYX Independent'
              : mentioned
              ? '${l10n.mentionedYou(chat.title)}$on'
              : '${chat.title}$on',
          body: [
            if (count != null) l10n.notifyNewPosts(count),
            // How serious it says it is, or that it is a drill.
            if (!silent) ?emergencyWords(l10n, message.body),
            if (!silent) says else if (count == null) l10n.newMessageHidden,
            ?note,
          ].join('\n'),
          chat: chat,
          kind: isCall
              ? AlertKind.safety
              : mentioned
              ? AlertKind.mention
              : AlertKind.of(chat),
          radioKey: message.radioKey,
          canReply:
              !silent &&
              canAnswer(chat) &&
              message.textType != TextType.cliData.value,
          // Among several posts nobody can say whose is answered. A reply
          // being typed while another post comes goes out the same way, as
          // the notification it is sent from is then this one.
          sender: alone ? message.senderName : null,
          offLockScreen: shows == AlertShows.offLockScreen && !isCall,
          // What the person keeps off the lock screen is not for the car.
          spoken: silent || (shows == AlertShows.offLockScreen && !isCall)
              ? null
              : (
                  from: message.senderName ?? chat.title,
                  text: [
                    if (count != null) l10n.notifyNewPosts(count),
                    ?emergencyWords(l10n, message.body),
                    text,
                    ?note,
                  ].join('\n'),
                  at: _ref.read(safetyClockProvider)(),
                ),
        );
  }
}

/// The id of the one notification of a chat, or of the posts in it that
/// [mention] the person.
int chatNoticeId(String radioKey, String thread, {bool mention = false}) =>
    summaryId(radioKey, mention ? '$thread|@' : thread);

/// The same for every summary of a channel, so a new one takes the place of
/// the last. It's above any message's id, and below 2^28 because the plugin
/// numbers a notification's buttons from 16 times its id.
int summaryId(String radioKey, String thread) =>
    0x8000000 | ('$radioKey|$thread'.hashCode & 0x7ffffff);

/// Marks everything in [thread] read, and takes away the notifications about
/// its messages.
Future<void> readChat(
  MeshStore store,
  MessageNotifier notifier,
  String radioKey,
  String thread,
) async {
  await store.markRead(radioKey, thread);
  final showing = await notifier.showing();
  if (showing.isEmpty) return;
  final collected = summaryId(radioKey, '');
  await notifier.cancel({
    if (showing.contains(collected) &&
        (await store.watchUnreadCounts(radioKey).first).isEmpty)
      collected,
    for (final mention in const [false, true])
      if (chatNoticeId(radioKey, thread, mention: mention) case final id
          when showing.contains(id))
        id,
    ...await store.messagesIn(radioKey, thread, showing),
  });
}

/// The name to show for [thread]: the channel or contact name, or a key
/// prefix for someone not yet a contact.
Future<ChatLink> chatLinkFor(
  MeshStore store,
  String radioKey,
  String thread,
) async {
  final id = thread.substring(2);
  if (thread.startsWith('c:')) {
    final channels = await store.watchChannels(radioKey).first;
    final slot = int.parse(id);
    final name = channels.where((c) => c.slot == slot).firstOrNull?.name;
    return (thread: thread, title: name ?? 'Channel $slot', isChannel: true);
  }
  final contacts = await store.watchContacts(radioKey).first;
  final name = contacts.where((c) => c.publicKey == id).firstOrNull?.name;
  return (
    thread: thread,
    title: name ?? 'Unknown ${id.substring(0, 6)}',
    isChannel: false,
  );
}
