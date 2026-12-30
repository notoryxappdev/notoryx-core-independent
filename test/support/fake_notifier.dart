import 'package:notoryx_core/app/notifications.dart';

typedef ShownNotification = ({
  int id,
  String title,
  String body,
  ChatLink chat,
  String? radioKey,
  bool canReply,
  String? sender,
  String? draft,
});

/// Records notifications instead of showing them.
class FakeNotifier implements MessageNotifier {
  final shown = <ShownNotification>[];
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
    String? radioKey,
    bool canReply = false,
    String? sender,
    String? draft,
  }) async => shown.add((
    id: id,
    title: title,
    body: body,
    chat: chat,
    radioKey: radioKey,
    canReply: canReply,
    sender: sender,
    draft: draft,
  ));
}
