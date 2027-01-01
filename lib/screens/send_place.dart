import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/area_messages.dart';
import '../app/chat_send.dart';
import '../app/connection.dart';
import '../app/place_post.dart';
import '../app/quiet_call.dart' show quietHushProvider;
import '../app/safety.dart' show callingForHelpProvider;
import '../app/team_bundle.dart' show isOpenChannel;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';

/// Lets the person pick a chat and sends it the place [at] called [name].
/// Asks first when everyone can read the chat. Calls [onSending] once it is
/// decided, so the page this began on can close.
Future<void> sendPlace(
  BuildContext context,
  WidgetRef ref, {
  required LatLng at,
  required String name,
  VoidCallback? onSending,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  final store = ref.read(storeProvider);
  final calling = ref.read(callingForHelpProvider);
  final app = ProviderScope.containerOf(context, listen: false);
  final radioKey = ref.read(radioKeyProvider);
  if (radioKey == null) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.placesNoRadio)));
    return;
  }
  final channels = await store.channels(radioKey);
  final contacts = await store.contacts(radioKey);
  if (!context.mounted) return;
  final picked = await showModalBottomSheet<(String, String)>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ChatPicker(channels: channels, contacts: contacts),
  );
  if (picked == null || !context.mounted) return;
  final (thread, title) = picked;
  final channel = channels
      .where((c) => Threads.channel(c.slot) == thread)
      .firstOrNull;
  if (channel != null && isOpenChannel(channel.name, channel.secret)) {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.gmapOpenChannel),
        content: Text(l10n.gmapOpenChannelBody(channel.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('send-place-anyway'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n.sendNow),
          ),
        ],
      ),
    );
    if (sure != true) return;
  }
  onSending?.call();
  if (app.read(chatLimitedProvider((radioKey: radioKey, thread: thread)))) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.areaCantLimit)));
    return;
  }
  final text = await shortenedToFit(
    store,
    thread,
    name,
    (name) => placePostText(at, name),
    radioKey: radioKey,
    radioName: app.read(radioNameProvider) ?? '',
  );
  if (text == null) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.tooLongForOneMessage)));
    return;
  }
  // A call for help that is being made goes first, however long it takes.
  // Not one that the cover hides: waiting for it would tell of it, and it
  // goes before everything else at the radio anyway.
  while (calling.underWay && !app.read(quietHushProvider)) {
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  String said;
  try {
    final state = app.read(connectionProvider);
    if (state is Connected && state.radio.key == radioKey) {
      await sendToThread(state, store, thread, text, waitIfGone: true);
      said = l10n.placesSentTo(title);
    } else {
      await store.saveWaiting(radioKey, thread: thread, body: text);
      said = l10n.goesOutWhenBack;
    }
  } on RadioAway {
    said = l10n.netWaitsForHome;
  } on RadioDisconnected {
    said = l10n.goesOutWhenBack;
  } on RadioRequestException {
    said = l10n.theRadioCouldNotSendIt;
  }
  messenger.showSnackBar(SnackBar(content: Text(said)));
  return;
}

/// Picks the channel or person a place is sent to.
class _ChatPicker extends StatelessWidget {
  const _ChatPicker({required this.channels, required this.contacts});

  final List<Channel> channels;
  final List<Contact> contacts;

  @override
  Widget build(BuildContext context) {
    final named = [
      for (final c in channels)
        if (c.name.isNotEmpty) c,
    ];
    final people = [
      for (final c in contacts)
        if (c.type == NodeType.chat.value) c,
    ];
    return SafeArea(
      child: ListView.builder(
        shrinkWrap: true,
        itemCount: 1 + named.length + people.length,
        itemBuilder: (context, i) {
          if (i == 0) {
            return ListTile(title: Text(context.l10n.placesSendToChat));
          }
          if (i <= named.length) {
            final c = named[i - 1];
            return ListTile(
              leading: const Icon(Icons.tag),
              title: Text(c.name),
              onTap: () =>
                  Navigator.pop(context, (Threads.channel(c.slot), c.name)),
            );
          }
          final c = people[i - named.length - 1];
          return ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(c.name),
            onTap: () =>
                Navigator.pop(context, (Threads.direct(c.publicKey), c.name)),
          );
        },
      ),
    );
  }
}
