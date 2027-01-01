import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/advert_reach.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/contact_room.dart';
import '../app/internet_posts.dart' show channelMark;
import '../app/mesh_links.dart';
import '../app/message_filters.dart';
import '../app/node_import.dart' show maxHeardNodes;
import '../data/data.dart';
import '../radio/radio.dart';
import 'advert_reach_screen.dart';
import 'trusted_console_screen.dart';
import 'channel_directory_screen.dart';
import 'channel_key_dialog.dart';
import 'qr_widgets.dart';
import '../l10n/l10n.dart';
import '../widgets/notice.dart';

/// The live sync, or null with a notice when the radio isn't connected.
MeshSync? _syncOrNotice(BuildContext context, WidgetRef ref) {
  final state = ref.read(connectionProvider);
  if (state is Connected) return state.sync;
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(context.l10n.connectToTheRadioFirst)));
  return null;
}

/// Runs a radio change and reports failures in a snackbar.
Future<bool> _run(
  BuildContext context,
  Future<void> Function() action, {
  String? done,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  try {
    await action();
    if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
    return true;
  } on ChannelsFull catch (e) {
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.channelsAllInUse(e.slots))),
    );
  } on RadioRequestException {
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.theRadioCouldNotMakeThat)),
    );
  }
  return false;
}

/// Asks for one line of text. Returns null if cancelled or left empty.
Future<String?> _ask(
  BuildContext context, {
  required String title,
  required String label,
  String? hint,
  String initial = '',
  String? action,
  bool pasteButton = false,
}) async {
  final value = await showDialog<String>(
    context: context,
    builder: (context) => _TextDialog(
      title: title,
      label: label,
      hint: hint,
      initial: initial,
      action: action ?? MaterialLocalizations.of(context).okButtonLabel,
      pasteButton: pasteButton,
    ),
  );
  return value == null || value.isEmpty ? null : value;
}

/// A one-field dialog. It owns its text controller, so the controller lives
/// until the closing animation has finished.
class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.label,
    required this.initial,
    required this.action,
    required this.pasteButton,
    this.hint,
  });

  final String title;
  final String label;
  final String? hint;
  final String initial;
  final String action;
  final bool pasteButton;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _controller.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        suffixIcon: widget.pasteButton
            ? IconButton(
                tooltip: context.l10n.paste,
                icon: const Icon(Icons.content_paste),
                onPressed: () async {
                  final data = await Clipboard.getData(Clipboard.kTextPlain);
                  _controller.text = data?.text ?? '';
                },
              )
            : null,
      ),
      onSubmitted: (_) => _done(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(onPressed: _done, child: Text(widget.action)),
    ],
  );
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String body,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

Future<T?> _pick<T extends Object>(
  BuildContext context,
  List<(IconData, String, T)> options,
) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (icon, label, value) in options)
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              onTap: () => Navigator.pop(context, value),
            ),
        ],
      ),
    ),
  ),
);

// Chats tab

/// The Chats tab's + button.
Future<void> showAddChannel(BuildContext context, WidgetRef ref) async {
  final choice = await _pick(context, [
    (Icons.travel_explore, context.l10n.findChannels, 'find'),
    (Icons.tag, context.l10n.joinHashtagChannel, 'hashtag'),
    (Icons.lock_outline, context.l10n.createPrivateChannel, 'private'),
    // Typing a key would tell which channels are kept here.
    if (!ref.read(coverModeProvider))
      (Icons.key_outlined, context.l10n.gautKeyAdd, 'key'),
    (Icons.link, context.l10n.addFromALink, 'link'),
    if (canScanQr) (Icons.qr_code_scanner, context.l10n.scanAQRCode, 'scan'),
  ]);
  if (choice == null || !context.mounted) return;
  if (choice == 'find') {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ChannelDirectoryScreen()),
    );
    return;
  }

  if (choice == 'link') return addFromLink(context, ref);
  if (choice == 'scan') return addFromQr(context, ref);
  if (choice == 'key') return _channelKey(context, ref);
  final sync = _syncOrNotice(context, ref);
  if (sync == null) return;

  if (choice == 'hashtag') {
    final input = await _ask(
      context,
      title: context.l10n.joinHashtagChannel,
      label: context.l10n.channelName,
      hint: '#hiking',
      action: context.l10n.join,
    );
    if (input == null || !context.mounted) return;
    await joinHashtag(context, ref, input);
    return;
  }

  final name = await _ask(
    context,
    title: context.l10n.createPrivateChannel,
    label: context.l10n.channelName,
    action: context.l10n.create,
  );
  if (name == null || !context.mounted) return;
  final secret = randomChannelSecret();
  final ok = await _run(context, () => sync.addChannel(name, secret));
  if (!ok || !context.mounted) return;
  await _shareChannel(context, ChannelLink(name: name, secret: secret));
}

/// Adds a channel by the name and key the person types. With [channel] it
/// shows that one's key, and another key makes another channel of it.
Future<void> _channelKey(
  BuildContext context,
  WidgetRef ref, [
  Channel? channel,
]) async {
  final radioKey = channel?.radioKey ?? ref.read(radioKeyProvider);
  if (radioKey == null) {
    _syncOrNotice(context, ref);
    return;
  }
  final known = await ref.read(storeProvider).channels(radioKey);
  if (!context.mounted) return;
  final typed = await askChannelKey(context, known: known, channel: channel);
  if (typed == null || !context.mounted) return;
  final sync = _syncOrNotice(context, ref);
  if (sync == null) return;
  await _run(
    context,
    // In a place of its own, so the messages of the two stay apart.
    () => sync.addChannel(typed.name, typed.key),
    done: context.l10n.joinedChannel(typed.name),
  );
}

/// Joins the hashtag channel [input] (with or without the #).
Future<bool> joinHashtag(
  BuildContext context,
  WidgetRef ref,
  String input,
) async {
  final sync = _syncOrNotice(context, ref);
  if (sync == null) return false;
  final name = hashtagName(input);
  return _run(
    context,
    () => sync.addChannel(name, hashtagSecret(name)),
    done: context.l10n.joinedChannel(name),
  );
}

Future<void> _shareChannel(BuildContext context, ChannelLink link) =>
    showLinkSheet(
      context,
      title: link.name,
      link: link,
      warning: context.l10n.channelLinkWarning,
    );

/// Changes to a channel, from holding it in the Chats tab.
Future<void> showChannelActions(
  BuildContext context,
  WidgetRef ref, {
  required Channel channel,
}) async {
  final filters = ref.read(messageFiltersProvider);
  final filtered = !(await filters.setup()).unfiltered.contains(
    channelMark(channel.secret),
  );
  if (!context.mounted) return;
  final choice = await _pick(context, [
    (Icons.share_outlined, context.l10n.shareChannelLink, 'share'),
    if (!ref.read(coverModeProvider))
      (Icons.key_outlined, context.l10n.gautKeyShow, 'key'),
    (Icons.edit_outlined, context.l10n.renameAction, 'rename'),
    if (filtered)
      (Icons.filter_alt_off_outlined, context.l10n.clangFilterOff, 'filter')
    else
      (Icons.filter_alt_outlined, context.l10n.clangFilterOn, 'filter'),
    (Icons.logout, context.l10n.leaveChannel, 'leave'),
  ]);
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case 'filter':
      await filters.setFiltered(channel.secret, on: !filtered);
    case 'share':
      await _shareChannel(
        context,
        ChannelLink(name: channel.name, secret: channel.secret),
      );
    case 'key':
      await _channelKey(context, ref, channel);
    case 'rename':
      final sync = _syncOrNotice(context, ref);
      if (sync == null) return;
      final name = await _ask(
        context,
        title: context.l10n.renameChannel,
        label: context.l10n.zoneName,
        initial: channel.name,
        action: context.l10n.renameAction,
      );
      if (name == null || !context.mounted) return;
      await _run(context, () => sync.renameChannel(channel.slot, name));
    case 'leave':
      final sync = _syncOrNotice(context, ref);
      if (sync == null) return;
      final sure = await _confirm(
        context,
        context.l10n.leaveChannelQuestion(channel.name),
        context.l10n.leaveChannelBody,
        context.l10n.leaveAction,
      );
      if (!sure || !context.mounted) return;
      await _run(
        context,
        () => sync.leaveChannel(channel.slot),
        done: context.l10n.leftChannel(channel.name),
      );
  }
}

// Links

/// Adds a channel or contact from a pasted `meshcore://` link.
Future<void> addFromLink(BuildContext context, WidgetRef ref) async {
  final text = await _ask(
    context,
    title: context.l10n.addFromALink,
    label: context.l10n.linkAdvertOrKey,
    action: context.l10n.add,
    pasteButton: true,
  );
  if (text == null || !context.mounted) return;
  await addLink(context, ref, MeshLink.parse(text));
}

/// Scans a QR code and adds the channel or contact in it.
Future<void> addFromQr(BuildContext context, WidgetRef ref) async {
  final link = await scanMeshLink(context);
  if (link == null || !context.mounted) return;
  await addLink(context, ref, link);
}

/// Adds the contact or joins the channel in [link].
Future<void> addLink(
  BuildContext context,
  WidgetRef ref,
  MeshLink? link,
) async {
  if (link == null) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.thatIsnTAMeshCoreLink)));
    return;
  }
  final sync = _syncOrNotice(context, ref);
  if (sync == null) return;
  switch (link) {
    case ChannelLink(:final name, :final secret):
      await _run(
        context,
        () => sync.addChannel(name, secret),
        done: context.l10n.added(name),
      );
    case AdvertLink(:final packet):
      await _run(
        context,
        () => sync.importAdvert(packet),
        done: context.l10n.contactAdded,
      );
    case ContactLink(:final name, :final publicKey, :final type):
      await _addMakingRoom(
        context,
        ref,
        sync,
        name,
        () => sync.addContact(publicKey: publicKey, name: name, type: type),
      );
  }
}

// Contacts tab

/// The Contacts tab's + button.
Future<void> showContactsMenu(
  BuildContext context,
  WidgetRef ref, {
  required String radioName,
  required String radioKey,
}) async {
  final choice = await _pick(context, [
    (Icons.link, context.l10n.addFromALink, 'link'),
    if (canScanQr) (Icons.qr_code_scanner, context.l10n.scanAQRCode, 'scan'),
    (Icons.qr_code_2, context.l10n.shareMyContact, 'share'),
    (Icons.verified_outlined, context.l10n.gshrSignedCard, 'signed'),
    (Icons.campaign_outlined, context.l10n.advertiseNearby, 'advert'),
    (Icons.public, context.l10n.advertiseAcrossMesh, 'flood'),
  ]);
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case 'signed':
      final sync = _syncOrNotice(context, ref);
      if (sync == null) return;
      Uint8List? advert;
      final asked = await _run(
        context,
        () async => advert = await sync.exportAdvert(),
      );
      if (!asked || !context.mounted) return;
      if (advert case final packet?) {
        await showLinkSheet(
          context,
          title: context.l10n.gshrSignedCard,
          link: AdvertLink(packet),
          warning: context.l10n.gshrSignedWarning,
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.noAdvertYet(radioName))),
        );
      }
    case 'link':
      await addFromLink(context, ref);
    case 'scan':
      await addFromQr(context, ref);
    case 'share':
      final link = ContactLink(
        name: radioName,
        publicKey: PublicKey.fromHex(radioKey),
        type: NodeType.chat,
      );
      await showLinkSheet(context, title: context.l10n.myContact, link: link);
    case 'advert' || 'flood':
      final sync = _syncOrNotice(context, ref);
      if (sync == null) return;
      if (choice == 'flood') return sendAdvertAcrossMesh(context, ref);
      await _run(context, sync.sendAdvert, done: context.l10n.advertSentNearby);
  }
}

/// Something to do with a contact.
enum ContactAction {
  favourite,
  share,
  card,
  passOn,
  forget,
  readings,
  theirCli,
  allowCli,
  remove,
}

/// Holding a contact in the Contacts tab, or right clicking it.
Future<void> showContactActions(
  BuildContext context,
  WidgetRef ref, {
  required Contact contact,
}) async {
  final favourite = contact.flags & 1 == 1;
  final isPerson = contact.type == NodeType.chat.value;
  final remoteAllowed = contact.flags & contactFlagRemoteCommands != 0;
  final l10n = context.l10n;
  final choice = await _pick(context, [
    favourite
        ? (Icons.star, l10n.removeFromFavourites, ContactAction.favourite)
        : (Icons.star_border, l10n.addToFavourites, ContactAction.favourite),
    (Icons.share_outlined, l10n.shareContactLink, ContactAction.share),
    (Icons.verified_outlined, l10n.contactCard, ContactAction.card),
    (Icons.cell_tower, l10n.passOnContact, ContactAction.passOn),
    (Icons.update, l10n.forgetLastAdvertTime, ContactAction.forget),
    if (isPerson) ...[
      (Icons.visibility_outlined, l10n.readingsFor, ContactAction.readings),
      (Icons.terminal, l10n.useTheirCommandLine, ContactAction.theirCli),
      remoteAllowed
          ? (Icons.lock, l10n.stopThemUsingMyCli, ContactAction.allowCli)
          : (Icons.lock_open, l10n.letThemUseMyCli, ContactAction.allowCli),
    ],
    (Icons.person_remove_outlined, l10n.removeContact, ContactAction.remove),
  ]);
  if (choice == null || !context.mounted) return;
  await runContactAction(context, ref, contact, choice);
}

/// Does [action] with [contact], asking first where that is called for.
Future<void> runContactAction(
  BuildContext context,
  WidgetRef ref,
  Contact contact,
  ContactAction action,
) async {
  final favourite = contact.flags & 1 == 1;
  final remoteAllowed = contact.flags & contactFlagRemoteCommands != 0;
  final key = PublicKey.fromHex(contact.publicKey);
  switch (action) {
    case ContactAction.share:
      final link = ContactLink(
        name: contact.name,
        publicKey: key,
        type: NodeType.fromByte(contact.type),
      );
      await showLinkSheet(context, title: contact.name, link: link);
    case ContactAction.card:
      final sync = _syncOrNotice(context, ref);
      if (sync == null) return;
      Uint8List? advert;
      final asked = await _run(
        context,
        () async => advert = await sync.exportAdvert(key),
      );
      if (!asked || !context.mounted) return;
      if (advert case final packet?) {
        await showLinkSheet(
          context,
          title: contact.name,
          link: AdvertLink(packet),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.noAdvertYet(contact.name))),
        );
      }
    case ContactAction.passOn:
      final sync = _syncOrNotice(context, ref);
      if (sync == null) return;
      final messenger = ScaffoldMessenger.of(context);
      final l10n = context.l10n;
      String outcome;
      try {
        await sync.shareContact(key);
        outcome = l10n.passedOnContact(contact.name);
      } on RadioRejected catch (e) {
        // The radio can only pass on an advert it still has.
        outcome = e.code == RadioErrorCode.unsupportedCommand
            ? l10n.theRadioCouldNotMakeThat
            : l10n.noAdvertYet(contact.name);
      } on RadioRequestException {
        outcome = l10n.theRadioCouldNotSendIt;
      }
      messenger.showSnackBar(SnackBar(content: Text(outcome)));
    case ContactAction.readings:
      final sync = _syncOrNotice(context, ref);
      if (sync == null) return;
      final allowed = await showDialog<_Readings>(
        context: context,
        builder: (_) => _ReadingsDialog(contact: contact),
      );
      if (allowed == null || !context.mounted) return;
      await _run(
        context,
        () => sync.setReadingsAllowed(
          key,
          battery: allowed.battery,
          location: allowed.location,
          sensors: allowed.sensors,
        ),
      );
    case ContactAction.favourite:
      final sync = _syncOrNotice(context, ref);
      if (sync == null) return;
      await _run(context, () => sync.setFavourite(key, !favourite));
    case ContactAction.theirCli:
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TrustedConsoleScreen(contact: contact),
        ),
      );
    case ContactAction.allowCli:
      final sync = _syncOrNotice(context, ref);
      if (sync == null) return;
      if (!remoteAllowed) {
        final sure = await _confirm(
          context,
          context.l10n.giveControlTitle(contact.name),
          context.l10n.giveControlBody,
          context.l10n.allow,
        );
        if (!sure || !context.mounted) return;
      }
      await _run(
        context,
        () => sync.setRemoteCommandsAllowed(key, allowed: !remoteAllowed),
        done: remoteAllowed
            ? context.l10n.cliRevoked(contact.name)
            : context.l10n.cliGranted(contact.name),
      );
    case ContactAction.forget:
      final sync = _syncOrNotice(context, ref);
      if (sync == null) return;
      await _run(
        context,
        () => sync.forgetLastAdvert(key),
        done: context.l10n.nextAdvertAccepted(contact.name),
      );
    case ContactAction.remove:
      final sync = _syncOrNotice(context, ref);
      if (sync == null) return;
      final sure = await _confirm(
        context,
        context.l10n.removeNameQuestion(contact.name),
        context.l10n.removeContactBody,
        context.l10n.remove,
      );
      if (!sure || !context.mounted) return;
      await _run(
        context,
        () => sync.removeContact(key),
        done: context.l10n.removedName(contact.name),
      );
  }
}

/// Saves which readings [contact] may ask for, by the bits in [flags].
Future<void> setContactReadings(
  BuildContext context,
  WidgetRef ref,
  Contact contact,
  int flags,
) async {
  final sync = _syncOrNotice(context, ref);
  if (sync == null) return;
  await _run(
    context,
    () => sync.setReadingsAllowed(
      PublicKey.fromHex(contact.publicKey),
      battery: flags & contactFlagBattery != 0,
      location: flags & contactFlagLocation != 0,
      sensors: flags & contactFlagSensors != 0,
    ),
  );
}

typedef _Readings = ({bool battery, bool location, bool sensors});

/// Which of this radio's readings one contact may ask for.
class _ReadingsDialog extends StatefulWidget {
  const _ReadingsDialog({required this.contact});

  final Contact contact;

  @override
  State<_ReadingsDialog> createState() => _ReadingsDialogState();
}

class _ReadingsDialogState extends State<_ReadingsDialog> {
  late bool _battery = widget.contact.flags & contactFlagBattery != 0;
  late bool _location = widget.contact.flags & contactFlagLocation != 0;
  late bool _sensors = widget.contact.flags & contactFlagSensors != 0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.readingsForTitle(widget.contact.name)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.infoBattery),
              value: _battery,
              onChanged: (on) => setState(() => _battery = on),
            ),
            // The radio sends these two only along with the battery level.
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.position),
              value: _location,
              onChanged: (on) => setState(() {
                _location = on;
                _battery |= on;
              }),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.filterSensors),
              value: _sensors,
              onChanged: (on) => setState(() {
                _sensors = on;
                _battery |= on;
              }),
            ),
            const SizedBox(height: 8),
            Text(
              l10n.readingsForNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            battery: _battery,
            location: _location,
            sensors: _sensors,
          )),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

/// Adds a node from "heard nearby".
Future<void> addDiscovered(
  BuildContext context,
  WidgetRef ref,
  DiscoveredData node,
) async {
  final sync = _syncOrNotice(context, ref);
  if (sync == null) return;
  final store = ref.read(storeProvider);
  await _addMakingRoom(
    context,
    ref,
    sync,
    node.name,
    () => sync.addContact(
      publicKey: PublicKey.fromHex(node.publicKey),
      name: node.name,
      type: NodeType.fromByte(node.type),
      latitude: node.latitude,
      longitude: node.longitude,
      lastAdvert: node.lastAdvert,
    ),
    undo: () => _unadd(sync, store, [node]),
  );
}

/// Takes nodes just added off the radio again and puts them back in the list
/// of nodes heard nearby.
Future<void> _unadd(
  MeshSync sync,
  MeshStore store,
  List<DiscoveredData> nodes,
) async {
  for (final node in nodes) {
    await sync.removeContact(PublicKey.fromHex(node.publicKey));
    await store.mergeDiscovered(node.radioKey, [node], keep: maxHeardNodes);
  }
}

/// The button that takes back what was just added.
SnackBarAction _undoAction(
  ScaffoldMessengerState messenger,
  AppLocalizations l10n,
  Future<void> Function() undo,
) => SnackBarAction(
  label: l10n.undo,
  onPressed: () async {
    try {
      await undo();
    } on Object {
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.theRadioCouldNotMakeThat)),
        );
      }
    }
  },
);

/// Empties the list of nodes heard nearby, after asking. It can be undone.
Future<void> deleteAllHeard(
  BuildContext context,
  WidgetRef ref,
  String radioKey,
) async {
  final store = ref.read(storeProvider);
  final l10n = context.l10n;
  final shown = (await store.watchDiscovered(radioKey).first).length;
  if (!context.mounted) return;
  final sure = await _confirm(
    context,
    l10n.gautHeardDeleteAll,
    l10n.gautHeardDeleteBody(shown),
    l10n.delete,
  );
  if (!sure || !context.mounted) return;
  final gone = await store.watchDiscovered(radioKey).first;
  await store.inOneStep(() async {
    for (final node in gone) {
      await store.removeDiscovered(radioKey, node.publicKey);
    }
  });
  if (!context.mounted) return;
  showNotice(
    context,
    l10n.gautHeardDeleted(gone.length),
    undo: () =>
        unawaited(store.mergeDiscovered(radioKey, gone, keep: maxHeardNodes)),
  );
}

/// Asks which of [heard] to add, up to [room] of them, and adds them.
Future<void> addSeveralDiscovered(
  BuildContext context,
  WidgetRef ref,
  List<DiscoveredData> heard,
  int room,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  final picked = await showDialog<List<DiscoveredData>>(
    context: context,
    builder: (_) => _AddSeveralDialog(heard: heard, room: room),
  );
  if (picked == null || picked.isEmpty || !context.mounted) return;
  final sync = _syncOrNotice(context, ref);
  if (sync == null) return;
  var added = 0;
  final readAloud = MediaQuery.accessibleNavigationOf(context);
  final store = ref.read(storeProvider);
  try {
    for (final node in picked) {
      await sync.addContact(
        publicKey: PublicKey.fromHex(node.publicKey),
        name: node.name,
        type: NodeType.fromByte(node.type),
        latitude: node.latitude,
        longitude: node.longitude,
        lastAdvert: node.lastAdvert,
      );
      added++;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.added2(added)),
        // Stays only with a screen reader, which takes longer to get to it.
        persist: readAloud,
        action: _undoAction(messenger, l10n, () => _unadd(sync, store, picked)),
      ),
    );
  } on RadioRequestException {
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.addedOfTheRadioRefusedThe(added, picked.length)),
      ),
    );
  }
}

class _AddSeveralDialog extends StatefulWidget {
  const _AddSeveralDialog({required this.heard, required this.room});

  final List<DiscoveredData> heard;
  final int room;

  @override
  State<_AddSeveralDialog> createState() => _AddSeveralDialogState();
}

class _AddSeveralDialogState extends State<_AddSeveralDialog> {
  late final Set<DiscoveredData> _picked = widget.heard
      .take(widget.room)
      .toSet();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.addContactsOfFree(_picked.length, widget.room)),
    content: SizedBox(
      width: double.maxFinite,
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final node in widget.heard)
            CheckboxListTile(
              value: _picked.contains(node),
              title: Text(node.name),
              onChanged:
                  !_picked.contains(node) && _picked.length >= widget.room
                  ? null
                  : (on) => setState(
                      () =>
                          on == true ? _picked.add(node) : _picked.remove(node),
                    ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.l10n.cancel),
      ),
      TextButton(
        onPressed: _picked.isEmpty
            ? null
            : () => Navigator.of(context).pop(_picked.toList()),
        child: Text(context.l10n.add),
      ),
    ],
  );
}

/// Adds a contact. When the radio's table is full, offers to swap out the
/// contact heard longest ago (never a favourite) and tries once more.
Future<void> _addMakingRoom(
  BuildContext context,
  WidgetRef ref,
  MeshSync sync,
  String name,
  Future<void> Function() add, {
  Future<void> Function()? undo,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final readAloud = MediaQuery.accessibleNavigationOf(context);
  final l10n = context.l10n;
  try {
    await add();
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.added(name)),
        // Stays only with a screen reader, which takes longer to get to it.
        persist: readAloud,
        action: undo == null ? null : _undoAction(messenger, l10n, undo),
      ),
    );
    return;
  } on RadioRejected catch (e) {
    if (e.code != RadioErrorCode.tableFull) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.theRadioCouldNotMakeThat)),
      );
      return;
    }
  } on RadioRequestException {
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.theRadioCouldNotMakeThat)),
    );
    return;
  }
  final radioKey = ref.read(radioKeyProvider);
  final contacts = radioKey == null
      ? const <Contact>[]
      : await ref.read(storeProvider).watchContacts(radioKey).first;
  final out = removalCandidates(contacts).firstOrNull;
  if (!context.mounted) return;
  if (out == null) {
    messenger.showSnackBar(
      SnackBar(content: Text(context.l10n.theRadioSContactsAreFull)),
    );
    return;
  }
  final swap = await _confirm(
    context,
    context.l10n.contactsAreFull,
    context.l10n.swapContactBody(
      name,
      out.name,
      lastHeard(out.lastAdvert, DateTime.now(), context.l10n),
    ),
    context.l10n.swapAction,
  );
  if (!swap || !context.mounted) return;
  await _run(context, () async {
    await sync.removeContact(PublicKey.fromHex(out.publicKey));
    await add();
  }, done: context.l10n.swappedContacts(out.name, name));
}

/// Asks whether to announce this radio to its neighbours or across the
/// mesh, then does.
Future<void> showAdvertChoice(BuildContext context, WidgetRef ref) async {
  final l10n = context.l10n;
  final flood = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const Key('advert-nearby'),
            leading: const Icon(Icons.campaign_outlined),
            title: Text(l10n.advertiseNearby),
            onTap: () => Navigator.pop(sheet, false),
          ),
          ListTile(
            key: const Key('advert-flood'),
            leading: const Icon(Icons.public),
            title: Text(l10n.advertiseAcrossMesh),
            onTap: () => Navigator.pop(sheet, true),
          ),
        ],
      ),
    ),
  );
  if (flood == null || !context.mounted) return;
  final sync = _syncOrNotice(context, ref);
  if (sync == null) return;
  if (flood) return sendAdvertAcrossMesh(context, ref);
  await _run(context, sync.sendAdvert, done: l10n.advertSentNearby);
}

/// Sends this radio's advert across the mesh, and offers the page that lists
/// who passes it on. The app listens from the moment it's sent, so opening
/// the page later misses nothing and sends nothing.
Future<void> sendAdvertAcrossMesh(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  final l10n = context.l10n;
  final theme = Theme.of(context);
  final readAloud = MediaQuery.accessibleNavigationOf(context);
  try {
    await ref.read(advertReachProvider.notifier).sendInPassing();
  } on RadioRequestException {
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.theRadioCouldNotSendIt)),
    );
    return;
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        // A button of the notice's own kind can't wrap, and would run off a
        // narrow phone with large text.
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.advertSentAcrossMesh),
            TextButton(
              key: const ValueKey('advert-see-who'),
              style: TextButton.styleFrom(
                foregroundColor:
                    theme.snackBarTheme.actionTextColor ??
                    theme.colorScheme.inversePrimary,
                padding: EdgeInsets.zero,
              ),
              onPressed: () {
                messenger.hideCurrentSnackBar();
                if (!navigator.mounted) return;
                navigator.push(
                  MaterialPageRoute<void>(
                    builder: (_) => const AdvertReachScreen(),
                  ),
                );
              },
              child: Text(l10n.uindSeeWho),
            ),
          ],
        ),
        duration: const Duration(seconds: 8),
        // Stays only with a screen reader, which takes longer to get to it.
        persist: readAloud,
      ),
    );
}
