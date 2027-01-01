import 'package:notoryx_core/app/notifications.dart';

typedef ShownNotification = ({
  int id,
  String title,
  String body,
  ChatLink chat,
  AlertKind kind,
  String? radioKey,
  bool canReply,
  String? sender,
  String? draft,
  bool offLockScreen,
  SpokenMessage? spoken,
});

/// Records notifications instead of showing them.
class FakeNotifier implements MessageNotifier {
  final shown = <ShownNotification>[];

  /// For each one shown, the earlier messages it lists, and the message it
  /// is about.
  final earlierLines = <List<String>>[];
  final aboutMessage = <int?>[];
  void Function(NotificationPayload tapped)? onOpen;

  @override
  Future<void> init(void Function(NotificationPayload tapped) onOpen) async =>
      this.onOpen = onOpen;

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
    earlierLines.add([for (final m in earlier) m.text]);
    aboutMessage.add(message);
    shown.add((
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
    ));
  }

  /// What was taken away.
  final gone = <int>{};

  @override
  Future<Set<int>> showing() async => {
    for (final n in shown)
      if (!gone.contains(n.id)) n.id,
  };

  @override
  Future<void> cancel(Iterable<int> ids) async => gone.addAll(ids);
}
