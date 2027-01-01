import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'time_ago.dart';

/// A plain-language account of where a sent message got to, and why.
typedef DeliveryReport = ({String headline, List<String> details});

/// Explains [message]'s delivery from what the app recorded: its status,
/// how many tries it took or used, whether the last one flooded, and the
/// route the radio knows to [contact]. [mostTries] is how many tries it can
/// come to, for one still being tried. [queued] says that it waits for those
/// before it, and [unreadSlot] that the radio hasn't said yet which channel is
/// in its slot.
DeliveryReport deliveryReport(
  Message message, {
  required AppLocalizations l10n,
  required bool retrying,
  bool queued = false,
  bool unreadSlot = false,
  Contact? contact,
  int? mostTries,
}) {
  if (queued) {
    return (headline: l10n.msndWaitsTurn, details: [l10n.msndWaitsTurnDetail]);
  }
  if (message.status == MessageStatus.waiting && unreadSlot) {
    return (
      headline: l10n.msndWaitsChannel,
      details: [l10n.msndWaitsChannelDetail],
    );
  }
  if (message.status == MessageStatus.waiting) {
    return (
      headline: l10n.deliveryWaitingForRadio,
      details: [l10n.deliveryWaitsDetail],
    );
  }
  if (message.status == MessageStatus.held) {
    return (headline: l10n.deliveryHeld, details: [l10n.msndHeldDetail]);
  }
  if (message.kind == MessageKind.channel) {
    return (
      headline: switch (message.status) {
        MessageStatus.failed => l10n.deliveryRadioDidntSend,
        MessageStatus.pending => l10n.deliveryWaitingForRadio,
        _ => l10n.deliverySentToChannel,
      },
      details: [l10n.deliveryChannelNoConfirmation],
    );
  }

  final tries = message.attempts;
  final triesText = l10n.deliveryTries(tries);
  final route = switch (contact?.outPathLength) {
    null => null,
    pathUnknown => l10n.deliveryNoKnownRoute(contact!.name),
    final len => l10n.deliveryKnownRoute(contact!.name, len & 0x3F),
  };
  // Only messages brought over from another app keep the route they took.
  final went = switch (message.pathLength) {
    null || pathUnknown => null,
    final len when len & 0x3F == 0 => null,
    final len => l10n.cviewWentByRoute(len & 0x3F),
  };
  switch (message.status) {
    case MessageStatus.delivered:
      return (
        headline: l10n.deliveryDeliveredAfter(triesText),
        details: [
          if (message.flooded == true)
            l10n.deliveryLastTryFlooded
          else if (tries > 1)
            l10n.deliveryLaterTryGotThrough,
          ?went,
          ?route,
        ],
      );
    case MessageStatus.pending:
      return (headline: l10n.deliveryWaitingForRadio, details: [?route]);
    case MessageStatus.sent when retrying:
      return (
        headline: l10n.deliveryNotConfirmedYet(triesText, mostTries ?? tries),
        details: [
          message.flooded == true
              ? l10n.deliveryNowFlooding
              : l10n.deliveryTryingKnownRoute,
          ?route,
        ],
      );
    case MessageStatus.sent:
      return (
        headline: l10n.deliverySentNeverConfirmed,
        details: [l10n.deliveryStoppedWatching, ?went, ?route],
      );
    case MessageStatus.failed when tries == 0:
      return (
        headline: l10n.deliveryRadioDidntSend,
        details: [l10n.deliveryRefusedBeforeGoingOut],
      );
    case MessageStatus.failed:
      return (
        headline: l10n.deliveryNoConfirmationAfter(triesText),
        details: [?went, ?route],
      );
    case MessageStatus.received || MessageStatus.waiting || MessageStatus.held:
      return (headline: l10n.receivedStatus, details: const []);
  }
}

/// Whether [message] is still to be sent and has never been on the air.
bool neverSent(Message message) =>
    message.attempts == 0 &&
    (message.status == MessageStatus.waiting ||
        message.status == MessageStatus.held);

/// Something to do about a message that didn't get through.
enum DeliveryAction {
  sendAgain,

  /// Sends your advert, so they can add you.
  advertise,

  /// Lets you pick the route the next try takes.
  chooseRoute,

  /// Gives up the one route that was fixed for them.
  automaticRoute,
}

/// One thing to try, and the button that does it, if any.
typedef DeliveryTip = ({String text, DeliveryAction? action});

/// What to try when [message] failed, the likeliest help first. [wroteBack]
/// says whether anything ever came from them in this chat, and [lastHeard]
/// when their radio was last heard. [keptRoute] says that messages to them
/// keep to one route.
List<DeliveryTip> deliveryTips(
  Message message, {
  required AppLocalizations l10n,
  required bool wroteBack,
  required DateTime now,
  Contact? contact,
  DateTime? lastHeard,
  bool keptRoute = false,
}) {
  if (message.status != MessageStatus.failed) return const [];
  const again = DeliveryAction.sendAgain;
  if (message.kind == MessageKind.channel || message.attempts == 0) {
    return [(text: l10n.deliveryTryAgain, action: again)];
  }
  final name =
      contact?.name ?? l10n.unknownThread(message.thread.substring(2, 8));
  final quietFor = lastHeard == null ? null : now.difference(lastHeard);
  return [
    // The likeliest reason: nothing else was tried.
    if (keptRoute)
      (text: l10n.grepKeptFailed(name), action: DeliveryAction.automaticRoute),
    if (!wroteBack)
      (text: l10n.deliveryTryAdvert(name), action: DeliveryAction.advertise),
    if (quietFor == null)
      (text: l10n.deliveryNeverHeard(name), action: null)
    else if (quietFor > const Duration(hours: 12))
      (
        text: l10n.deliveryQuietSince(
          name,
          timeAgo(lastHeard!.millisecondsSinceEpoch ~/ 1000, now, l10n),
        ),
        action: null,
      ),
    (text: l10n.deliveryTryMoving, action: again),
    if (contact != null)
      (text: l10n.deliveryTryRoute, action: DeliveryAction.chooseRoute),
  ];
}
