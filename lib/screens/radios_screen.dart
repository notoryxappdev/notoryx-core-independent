/// The person's radios: which are connected, which one is in use, and the
/// ways to change that from other pages.
library;

import 'dart:async';

import 'package:flutter/material.dart' hide Radio;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/heard_twice.dart';
import '../app/notification_replies.dart';
import '../app/notifications.dart';
import '../app/radio_connector.dart';
import '../app/radios.dart';
import '../app/safety.dart';
import '../app/safety_radios.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import '../widgets/core_widgets.dart';
import '../widgets/notice.dart';
import 'conversation_screen.dart';
import 'safety_screen.dart';
import '../widgets/chip_icon.dart';
import '../widgets/light_tap.dart';

/// Why something with the radios can't be done now, in a sentence.
String radioRefusalText(AppLocalizations l10n, RadioRefusal refusal) =>
    switch (refusal) {
      RadioRefusal.full => l10n.mradioFull(maxRadios),
      RadioRefusal.already => l10n.mradioAlready,
      RadioRefusal.usb => l10n.mradioOneUsb,
      RadioRefusal.sos => l10n.mradioNoSos,
      RadioRefusal.scan => l10n.mradioNoScan,
      RadioRefusal.wardrive => l10n.mradioNoDrive,
      RadioRefusal.firmware => l10n.mradioNoFirmware,
      RadioRefusal.busy => l10n.mradioNoBusy,
      RadioRefusal.notReady => l10n.mradioNotReady,
    };

/// How another radio is doing, in a few words.
String _otherStatus(AppLocalizations l10n, OtherRadio radio) =>
    switch (radio.state) {
      Connected() when radio.away => l10n.mradioAway,
      Connected() => l10n.mradioConnected,
      Connecting() => l10n.mradioConnecting,
      Reconnecting() => l10n.mradioReconnecting,
      Disconnected(:final error?) => otherRadioErrorText(l10n, error),
      _ => l10n.mradioPaused,
    };

/// What to call another radio, also before it has said its name.
String _nameOf(
  AppLocalizations l10n,
  Map<String, String> titles,
  OtherRadio r,
) {
  final name = titles[r.radioKey] ?? r.radioName ?? r.target.label;
  return name.trim().isEmpty ? l10n.mradioNumber(r.id + 1) : name;
}

/// Puts the radio [id] in use, or says why it can't be now.
Future<void> _use(BuildContext context, WidgetRef ref, int id) async {
  // Using another radio closes this page.
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  final refused = await ref.read(radiosProvider).use(id);
  if (refused == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(radioRefusalText(l10n, refused))));
}

Future<void> _open(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

/// The page with all the radios.
class RadiosScreen extends ConsumerWidget {
  const RadiosScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    if (ref.watch(coverModeProvider)) {
      return Scaffold(appBar: AppBar(title: Text(l10n.mradioTitle)));
    }
    final muted = TextStyle(color: CorePalette.of(context).muted);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.mradioTitle)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: Gap.sm),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.md),
            child: Text(l10n.mradioIntro),
          ),
          const _RadioList(),
          const _AddRow(),
          SwitchListTile(
            key: const ValueKey('sos-on-all'),
            title: Text(l10n.mradioSosAll),
            subtitle: Text(l10n.mradioSosAllNote),
            value: ref.watch(sosOnAllProvider).value ?? false,
            onChanged: (on) => ref.read(sosOnAllProvider.notifier).set(on),
          ),
          SectionLabel(l10n.mradioOnlyTitle),
          for (final line in [
            l10n.mradioOnlySafety,
            l10n.mradioOnlyMessages,
            l10n.mradioOnlyAlerts,
            l10n.mradioOnlyInternet,
            l10n.mradioOnlyTools,
            l10n.mradioOnlyRelay,
          ])
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
              child: Text(line, style: muted),
            ),
        ],
      ),
    );
  }
}

/// The radios for the connection page: the list when there are several, and
/// the way to add one while one is in use. Takes no room otherwise.
class RadiosCard extends ConsumerWidget {
  const RadiosCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(coverModeProvider)) return const SizedBox.shrink();
    final state = ref.watch(connectionProvider);
    final live = state is Connected || state is Reconnecting;
    if (!live && ref.watch(otherRadiosProvider).isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(context.l10n.mradioTitle),
        const _RadioList(),
        const _AddRow(),
      ],
    );
  }
}

class _AddRow extends ConsumerWidget {
  const _AddRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final full = ref.watch(otherRadiosProvider).length >= maxRadios - 1;
    return ActionRow(
      key: const ValueKey('add-radio'),
      icon: Icons.add,
      title: l10n.mradioAdd,
      note: full ? l10n.mradioFull(maxRadios) : l10n.mradioAddNote,
      onTap: full ? null : () => _open(context, const AddRadioScreen()),
    );
  }
}

/// The radio in use first, then the others.
class _RadioList extends ConsumerWidget {
  const _RadioList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final others = ref.watch(otherRadiosProvider);
    final state = ref.watch(connectionProvider);
    final live = state is Connected || state is Reconnecting;
    return Column(
      children: [
        if (live) _InUseTile(state: state, canRemove: others.isNotEmpty),
        for (final radio in others)
          _OtherTile(key: ValueKey('radio-${radio.id}'), radio: radio),
      ],
    );
  }
}

enum _Choice { use, connect, disconnect, read, remove }

class _InUseTile extends ConsumerWidget {
  const _InUseTile({required this.state, required this.canRemove});

  final RadioConnectionState state;
  final bool canRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final key = ref.watch(radioKeyProvider) ?? '';
    final name =
        ref.watch(radioTitlesProvider)[key] ??
        ref.watch(radioNameProvider) ??
        '';
    return _RadioTile(
      name: name.trim().isEmpty ? l10n.mradioNumber(1) : name,
      status: [
        l10n.mradioInUse,
        state is Connected ? l10n.mradioConnected : l10n.mradioReconnecting,
      ].join(' · '),
      connected: state is Connected,
      inUse: true,
      unread: ref.watch(radioUnreadProvider(key)),
      choices: [
        if (state is Reconnecting) _Choice.connect,
        _Choice.disconnect,
        if (canRemove) _Choice.remove,
      ],
      onChoice: (choice) async {
        final connection = ref.read(connectionProvider.notifier);
        switch (choice) {
          case _Choice.connect:
            connection.retryNow();
          case _Choice.disconnect:
            await connection.disconnect();
          case _Choice.remove:
            if (!await _sureToRemove(context, name) || !context.mounted) {
              return;
            }
            final messenger = ScaffoldMessenger.of(context);
            final refused = await ref.read(radiosProvider).removeInUse();
            if (refused == null) return;
            messenger.showSnackBar(
              SnackBar(content: Text(radioRefusalText(l10n, refused))),
            );
          case _Choice.use || _Choice.read:
        }
      },
    );
  }
}

class _OtherTile extends ConsumerWidget {
  const _OtherTile({required this.radio, super.key});

  final OtherRadio radio;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = _nameOf(l10n, ref.watch(radioTitlesProvider), radio);
    final radioKey = radio.radioKey;
    final unread = radioKey == null
        ? 0
        : ref.watch(radioUnreadProvider(radioKey));
    return _RadioTile(
      name: name,
      status: _otherStatus(l10n, radio),
      connected: radio.connected,
      unread: unread,
      onTap: radioKey == null ? null : () => _use(context, ref, radio.id),
      choices: [
        if (radioKey != null) _Choice.use,
        if (!radio.connected && radio.state is! Connecting) _Choice.connect,
        if (radio.live) _Choice.disconnect,
        if (unread > 0) _Choice.read,
        _Choice.remove,
      ],
      onChoice: (choice) async {
        final radios = ref.read(radiosProvider);
        switch (choice) {
          case _Choice.use:
            await _use(context, ref, radio.id);
          case _Choice.connect:
            radios.resume(radio.id);
          case _Choice.disconnect:
            await radios.pause(radio.id);
          case _Choice.read:
            if (radioKey != null) await _readAll(ref, radioKey);
          case _Choice.remove:
            // One that never connected has nothing to lose.
            if (radioKey == null || await _sureToRemove(context, name)) {
              await radios.remove(radio.id);
            }
        }
      },
    );
  }

  /// Marks every chat of that radio read, without putting it in use.
  Future<void> _readAll(WidgetRef ref, String radioKey) async {
    final store = ref.read(storeProvider);
    final notifier = ref.read(messageNotifierProvider);
    final unread = await store.watchUnreadCounts(radioKey).first;
    for (final thread in unread.keys) {
      await readChat(store, notifier, radioKey, thread);
    }
  }
}

Future<bool> _sureToRemove(BuildContext context, String name) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.mradioRemoveTitle(name)),
        content: Text(context.l10n.mradioRemoveBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.remove),
          ),
        ],
      ),
    ) ??
    false;

class _RadioTile extends StatelessWidget {
  const _RadioTile({
    required this.name,
    required this.status,
    required this.connected,
    required this.unread,
    required this.choices,
    required this.onChoice,
    this.inUse = false,
    this.onTap,
  });

  final String name;
  final String status;
  final bool connected;
  final bool inUse;
  final int unread;
  final List<_Choice> choices;
  final ValueChanged<_Choice> onChoice;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListTile(
      minTileHeight: 56,
      selected: inUse,
      leading: Icon(connected ? Icons.sensors : Icons.sensors_off),
      title: Text(name),
      subtitle: Text(status),
      onTap: onTap,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (unread > 0) _Unread(unread),
          PopupMenuButton<_Choice>(
            tooltip: l10n.mradioMenu(name),
            onSelected: onChoice,
            itemBuilder: (_) => [
              for (final choice in choices)
                PopupMenuItem(
                  value: choice,
                  child: Text(switch (choice) {
                    _Choice.use => l10n.mradioUse,
                    _Choice.connect => l10n.connect,
                    _Choice.disconnect => l10n.disconnect,
                    _Choice.read => l10n.mradioMarkAllRead,
                    _Choice.remove => l10n.remove,
                  }),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Unread extends StatelessWidget {
  const _Unread(this.count);

  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.l10n.unreadCount(count),
    excludeSemantics: true,
    child: Badge(label: Text(count > 99 ? '99+' : '$count')),
  );
}

/// Switches between the radios from Home, with what is unread on each. Only
/// there with two or more, and not under the cover.
class RadioSwitcher extends ConsumerWidget {
  const RadioSwitcher({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final others = ref.watch(otherRadiosProvider);
    if (others.isEmpty || ref.watch(coverModeProvider)) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    final titles = ref.watch(radioTitlesProvider);
    final key = ref.watch(radioKeyProvider) ?? '';
    final unread = ref.watch(allUnreadProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.xs, Gap.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                if (key.isNotEmpty)
                  _SwitchChip(
                    name: titles[key] ?? ref.watch(radioNameProvider) ?? '',
                    connected: ref.watch(connectionProvider) is Connected,
                    unread: ref.watch(radioUnreadProvider(key)),
                    selected: true,
                    onTap: () => _open(context, const RadiosScreen()),
                  ),
                for (final r in others)
                  if (r.radioKey case final other?)
                    _SwitchChip(
                      key: ValueKey('use-radio-${r.id}'),
                      name: _nameOf(l10n, titles, r),
                      connected: r.connected,
                      unread: ref.watch(radioUnreadProvider(other)),
                      onTap: () => _use(context, ref, r.id),
                    ),
                IconButton(
                  tooltip: l10n.mradioTitle,
                  icon: const Icon(Icons.settings_input_antenna),
                  onPressed: () => _open(context, const RadiosScreen()),
                ),
              ],
            ),
          ),
          if (unread > 0)
            Text(
              l10n.mradioAllUnread(unread),
              style: TextStyle(
                color: CorePalette.of(context).muted,
                fontSize: 13,
              ),
            ),
        ],
      ),
    );
  }
}

class _SwitchChip extends StatelessWidget {
  const _SwitchChip({
    required this.name,
    required this.connected,
    required this.unread,
    required this.onTap,
    this.selected = false,
    super.key,
  });

  final String name;
  final bool connected;
  final int unread;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: Gap.sm),
      child: ChoiceChip(
        materialTapTargetSize: MaterialTapTargetSize.padded,
        selected: selected,
        showCheckmark: false,
        avatar: ChipIcon(
          connected ? Icons.sensors : Icons.sensors_off,
          picked: selected,
        ),
        tooltip: connected ? l10n.mradioConnected : l10n.mradioPaused,
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Text(name, overflow: TextOverflow.ellipsis),
            ),
            if (unread > 0) ...[const SizedBox(width: Gap.sm), _Unread(unread)],
          ],
        ),
        onSelected: ticked((_) => onTap()),
      ),
    );
  }
}

/// Says that calls for help go to someone else since another radio was put
/// in use, until the person has looked.
class SafetyMovedBanner extends ConsumerWidget {
  const SafetyMovedBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final moved = ref.watch(safetyMovedProvider);
    if (moved == null ||
        moved != ref.watch(radioKeyProvider) ||
        ref.watch(coverModeProvider)) {
      return const SizedBox.shrink();
    }
    final colours = Theme.of(context).colorScheme;
    return Material(
      color: colours.errorContainer,
      child: ListTile(
        minTileHeight: 48,
        leading: Icon(Icons.sos, color: colours.onErrorContainer),
        title: Text(
          !(ref.watch(safetyProvider).value?.sosActive ?? false)
              ? context.l10n.mradioSafetyMoved
              : ref.watch(callsReachSomeoneProvider)
              ? context.l10n.mradioSosElsewhere
              : context.l10n.mradioSosNobody,
          style: TextStyle(color: colours.onErrorContainer),
        ),
        trailing: IconButton(
          tooltip: context.l10n.close,
          icon: Icon(Icons.close, color: colours.onErrorContainer),
          onPressed: () => ref.read(safetyMovedProvider.notifier).seen(),
        ),
        onTap: () {
          ref.read(safetyMovedProvider.notifier).seen();
          unawaited(_open(context, const SafetyScreen()));
        },
      ),
    );
  }
}

/// Offers another radio while an SOS is on and the one in use is out of
/// reach, so the SOS can go on. Takes no room otherwise.
class SosRadioOffer extends ConsumerWidget {
  const SosRadioOffer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(connectionProvider);
    final others = ref
        .watch(otherRadiosProvider)
        .where((r) => r.connected)
        .toList();
    if (others.isEmpty ||
        state is Connected ||
        state is Connecting ||
        !(ref.watch(safetyProvider).value?.sosActive ?? false) ||
        ref.watch(coverModeProvider)) {
      return const SizedBox.shrink();
    }
    final l10n = context.l10n;
    final titles = ref.watch(radioTitlesProvider);
    final colours = Theme.of(context).colorScheme;
    return Material(
      color: colours.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(Gap.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.mradioSosOffer,
              style: TextStyle(color: colours.onErrorContainer),
            ),
            for (final r in others)
              Padding(
                padding: const EdgeInsets.only(top: Gap.sm),
                child: FilledButton.icon(
                  key: ValueKey('sos-use-${r.id}'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: () => _use(context, ref, r.id),
                  icon: const Icon(Icons.sensors),
                  label: Text(l10n.mradioSosUse(_nameOf(l10n, titles, r))),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The same chat on another connected radio.
typedef ChatElsewhere = ({
  OtherRadio radio,
  String thread,
  String title,

  /// The person, for their route. Null for a channel.
  Contact? contact,
});

/// Where else [thread] of the radio in use can go on: on each connected
/// radio that has the same person or a channel with the same key.
final chatElsewhereProvider = Provider.autoDispose
    .family<List<ChatElsewhere>, String>((ref, thread) {
      final others = ref
          .watch(otherRadiosProvider)
          .where((r) => r.connected && r.radioKey != null);
      if (others.isEmpty || ref.watch(coverModeProvider)) return const [];
      final inUse = ref.watch(radioKeyProvider);
      if (inUse == null) return const [];
      final id = thread.substring(2);
      if (thread.startsWith('d:')) {
        return [
          for (final r in others)
            for (final c
                in ref.watch(contactsProvider(r.radioKey!)).value ??
                    const <Contact>[])
              if (c.publicKey == id)
                (radio: r, thread: thread, title: c.name, contact: c),
        ];
      }
      final channel =
          (ref.watch(channelsProvider(inUse)).value ?? const <Channel>[])
              .where((c) => '${c.slot}' == id)
              .firstOrNull;
      if (channel == null) return const [];
      return [
        for (final r in others)
          if ((ref.watch(channelsProvider(r.radioKey!)).value ??
                      const <Channel>[])
                  .where((c) => sameSecret(c.secret, channel.secret))
                  .firstOrNull
              case final same?)
            (
              radio: r,
              thread: Threads.channel(same.slot),
              title: same.name,
              contact: null,
            ),
      ];
    });

/// Goes on with a chat on another radio, with what's in the message box.
/// Only there when another connected radio has the same chat.
class ContinueElsewhereButton extends ConsumerWidget {
  const ContinueElsewhereButton({
    required this.thread,
    required this.title,
    required this.takeText,
    required this.putBack,
    super.key,
  });

  final String thread;
  final String title;

  /// Empties the message box and gives what was in it.
  final String Function() takeText;

  /// Puts text back in the box, when this chat stays after all.
  final ValueChanged<String> putBack;

  static String _route(AppLocalizations l10n, Contact? contact) =>
      switch (contact) {
        null => l10n.mradioSameChannel,
        Contact(outPathLength: pathUnknown) => l10n.mradioRouteNone,
        Contact(:final outPathLength) when outPathLength & 0x3F == 0 =>
          l10n.mradioRouteDirect,
        Contact(:final outPathLength) => l10n.mradioRouteVia(
          outPathLength & 0x3F,
        ),
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final places = ref.watch(chatElsewhereProvider(thread));
    if (places.isEmpty) return const SizedBox.shrink();
    return IconButton(
      key: const ValueKey('continue-elsewhere'),
      tooltip: context.l10n.mradioContinue,
      icon: const Icon(Icons.swap_horiz),
      onPressed: () => _choose(context, ref, places),
    );
  }

  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    List<ChatElsewhere> places,
  ) async {
    final titles = ref.read(radioTitlesProvider);
    final chosen = await showModalBottomSheet<ChatElsewhere>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            SectionLabel(context.l10n.mradioContinue),
            for (final place in places)
              ListTile(
                minTileHeight: 56,
                leading: const Icon(Icons.sensors),
                title: Text(_nameOf(context.l10n, titles, place.radio)),
                subtitle: Text(_route(context.l10n, place.contact)),
                onTap: () => Navigator.pop(context, place),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !context.mounted) return;
    // This page closes on the way, so keep hold of what comes after.
    final navigator = Navigator.of(context);
    final drafts = ref.read(chatDraftsProvider);
    final radios = ref.read(radiosProvider);
    final from = ref.read(radioKeyProvider);
    final l10n = context.l10n;
    final text = takeText();
    final refused = await radios.use(chosen.radio.id);
    if (refused != null) {
      if (context.mounted) {
        putBack(text);
        showNotice(context, radioRefusalText(l10n, refused));
      } else if (from != null && text.trim().isNotEmpty) {
        await drafts.add(from, thread, text);
      }
      return;
    }
    if (text.trim().isNotEmpty) {
      await drafts.add(chosen.radio.radioKey!, chosen.thread, text);
    }
    if (!navigator.mounted) return;
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => ConversationScreen(
            thread: chosen.thread,
            title: chosen.title,
            isChannel: chosen.contact == null,
          ),
        ),
      ),
    );
  }
}

/// Finds a radio to connect beside the one in use.
class AddRadioScreen extends ConsumerStatefulWidget {
  const AddRadioScreen({super.key});

  @override
  ConsumerState<AddRadioScreen> createState() => _AddRadioScreenState();
}

class _AddRadioScreenState extends ConsumerState<AddRadioScreen> {
  final _found = <BleTarget>[];
  List<UsbTarget> _usb = const [];
  StreamSubscription<BleTarget>? _scan;
  bool _scanning = false;
  bool _showAll = false;
  String? _scanError;
  final _host = TextEditingController();

  @override
  void initState() {
    super.initState();
    _startScan();
    unawaited(_refreshUsb());
  }

  @override
  void dispose() {
    unawaited(_scan?.cancel());
    _host.dispose();
    super.dispose();
  }

  void _startScan() {
    unawaited(_scan?.cancel());
    setState(() {
      _found.clear();
      _scanning = true;
      _scanError = null;
    });
    _scan = ref
        .read(radioConnectorProvider)
        .scanBluetooth(all: _showAll)
        .listen(
          (radio) {
            if (!mounted) return;
            setState(() {
              _found
                ..removeWhere((r) => r.deviceId == radio.deviceId)
                ..add(radio)
                ..sort((a, b) => (b.rssi ?? -999).compareTo(a.rssi ?? -999));
            });
          },
          onError: (Object error) {
            if (!mounted) return;
            setState(() {
              _scanError = '$error';
              _scanning = false;
            });
          },
          onDone: () {
            if (mounted) setState(() => _scanning = false);
          },
        );
  }

  Future<void> _refreshUsb() async {
    final connector = ref.read(radioConnectorProvider);
    if (!connector.supportsUsb) return;
    final ports = await connector.listUsb();
    if (mounted) setState(() => _usb = ports);
  }

  /// Adds it, and goes back to the list, which shows how it goes.
  void _add(RadioTarget target) {
    final refused = ref.read(radiosProvider).add(target);
    if (refused != null) {
      showNotice(context, radioRefusalText(context.l10n, refused));
      return;
    }
    unawaited(_scan?.cancel());
    Navigator.of(context).maybePop();
  }

  void _addWifi() {
    final parts = _host.text.trim().split(':');
    if (parts.first.isEmpty) return;
    final port = parts.length == 2 ? int.tryParse(parts[1]) : null;
    _add(TcpTarget(host: parts.first, port: port ?? 5000));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.mradioAdd)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: Gap.lg),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.sm, Gap.lg, 0),
            child: Text(l10n.mradioAddNote),
          ),
          SectionLabel(
            l10n.bluetoothHeader,
            trailing: _scanning
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : TextButton(
                    onPressed: _startScan,
                    child: Text(l10n.scanAgain),
                  ),
          ),
          if (_scanError case final error?)
            ListTile(
              leading: const Icon(Icons.bluetooth_disabled),
              title: Text(l10n.cantScanForRadios),
              subtitle: Text(error),
            )
          else if (_found.isEmpty)
            ListTile(
              leading: const Icon(Icons.bluetooth_searching),
              title: Text(
                _scanning ? l10n.lookingForRadios : l10n.noRadiosFound,
              ),
            ),
          for (final radio in _found)
            ListTile(
              leading: Icon(
                radio.isMeshCore ? Icons.bluetooth : Icons.device_unknown,
              ),
              title: Text(radio.label),
              subtitle: radio.rssi == null ? null : Text('${radio.rssi} dBm'),
              onTap: () => _add(radio),
            ),
          SwitchListTile(
            title: Text(l10n.showAllBluetoothDevices),
            subtitle: Text(l10n.forRadioNotShowing),
            value: _showAll,
            onChanged: (all) {
              setState(() => _showAll = all);
              _startScan();
            },
          ),
          if (_usb.isNotEmpty) ...[
            SectionLabel(l10n.usbHeader),
            for (final port in _usb)
              ListTile(
                leading: const Icon(Icons.usb),
                title: Text(port.label),
                onTap: () => _add(port),
              ),
          ],
          SectionLabel(l10n.wifiHeader),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _host,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: l10n.radioAddress,
                      hintText: l10n.t192168150OrHost,
                    ),
                    onSubmitted: (_) => _addWifi(),
                  ),
                ),
                const SizedBox(width: Gap.md),
                FilledButton(onPressed: _addWifi, child: Text(l10n.connect)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
