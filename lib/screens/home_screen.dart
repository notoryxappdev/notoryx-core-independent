import 'dart:async';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quick_actions/quick_actions.dart';

import '../app/app_lock.dart';
import '../app/incoming_link.dart';
import 'link_question.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/demo.dart';
import '../app/getting_started.dart';
import '../app/keep_alive.dart';
import '../app/side_chat.dart';
import '../app/troubleshooting.dart' show Trouble;
import '../l10n/l10n.dart';
import '../widgets/backdrop.dart';
import '../widgets/core_nav_bar.dart';
import 'area_screen.dart';
import 'away_banner.dart';
import 'background_layer.dart';
import 'battery_banner.dart';
import 'bookmarks_screen.dart';
import 'chats_tab.dart';
import 'connect_screen.dart';
import 'connection_error_help.dart';
import 'contacts_full_banner.dart';
import 'home_tab.dart';
import 'manage_actions.dart';
import 'map_tab.dart';
import 'nodes_tab.dart';
import 'quiet_call_screen.dart';
import 'radio_check_banner.dart';
import 'radios_screen.dart';
import 'safety_screen.dart';
import 'search_screen.dart';
import 'silent_link_banner.dart';
import 'tools_screen.dart';
import 'troubleshooting_screen.dart';
import '../widgets/read_again.dart';

/// The main tabs, in the order of the bar along the bottom.
enum HomeSection { home, chats, nodes, map, more }

/// The app's main screen: a radio's overview, chats, nodes, map and tools. While the radio is being reconnected a
/// banner says so and the stored chats stay readable.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({
    required this.radioKey,
    required this.radioName,
    super.key,
  });

  final String radioKey;
  final String radioName;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  /// A notification can have picked a chat before this page is there.
  late HomeSection _tab =
      ref.read(sideChatProvider)?.radioKey == widget.radioKey
      ? HomeSection.chats
      : HomeSection.home;

  bool _shortcutsSet = false;

  @override
  void initState() {
    super.initState();
    // A link that opened the app can be here before this page is.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _offerLink();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Titles need the app's language, which isn't known until now.
    if (!_shortcutsSet && Platform.isAndroid && !ref.read(demoModeProvider)) {
      _shortcutsSet = true;
      _setUpShortcuts();
    }
  }

  /// Long-press shortcuts on the app icon. Safety only opens the screen:
  /// sending an SOS always takes the deliberate hold there.
  void _setUpShortcuts() {
    const actions = QuickActions();
    actions.initialize((type) {
      if (!mounted) return;
      ref.read(demoProvider.notifier).stop();
      switch (type) {
        case 'safety':
          Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const SafetyScreen()));
        case 'map':
          setState(() => _tab = HomeSection.map);
        case 'search':
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SearchScreen(radioKey: widget.radioKey),
            ),
          );
      }
    });
    actions
        .setShortcutItems([
          ShortcutItem(
            type: 'safety',
            localizedTitle: context.l10n.shortcutSafety,
          ),
          ShortcutItem(type: 'map', localizedTitle: context.l10n.shortcutMap),
          ShortcutItem(
            type: 'search',
            localizedTitle: context.l10n.shortcutSearch,
          ),
        ])
        .catchError((Object e) {
          ref.read(connectionLogProvider).add('app shortcuts: $e');
        });
  }

  /// Unread messages outside the quieter chats.
  int _unreadTotal() {
    final unread =
        ref.watch(unreadCountsProvider(widget.radioKey)).value ?? const {};
    final quieter =
        ref.watch(chatAlertsProvider(widget.radioKey)).value ?? const {};
    return unread.entries
        .where((e) => !quieter.containsKey(e.key))
        .fold(0, (sum, e) => sum + e.value);
  }

  void _show(HomeSection tab) {
    setState(() => _tab = tab);
    if (tab == HomeSection.more) {
      ref.read(gettingStartedProvider.notifier).markDone(StartStep.tools);
    }
  }

  /// Back closes what a tab has open first, such as a search. Then it leads
  /// to Home from the other tabs. From there it puts the app away without
  /// closing it, when closing would end the link to a radio.
  void _back() {
    if (ModalRoute.of(context)?.willHandlePopInternally ?? false) {
      return Navigator.of(context).pop();
    }
    if (_tab != HomeSection.home) return _show(HomeSection.home);
    final away = ref.read(toBackgroundProvider);
    if (away == null) return;
    unawaited(
      away().catchError(
        (Object e) => ref.read(connectionLogProvider).add('to background: $e'),
      ),
    );
  }

  void _offerLink() {
    final link = ref.read(incomingLinkProvider.notifier).take();
    if (link != null) unawaited(askAboutLink(context, ref, link));
  }

  PreferredSizeWidget? _appBar(AppLocalizations l10n) {
    final title = switch (_tab) {
      HomeSection.home => null,
      HomeSection.chats => l10n.chatsTitle,
      HomeSection.nodes => l10n.navNodes,
      HomeSection.map => l10n.navMap,
      HomeSection.more => l10n.navMore,
    };
    if (title == null) return null;
    return AppBar(
      title: Text(title),
      actions: [
        if (_tab == HomeSection.chats) ...[
          IconButton(
            tooltip: l10n.bookmarksTitle,
            icon: const Icon(Icons.bookmarks_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BookmarksScreen(radioKey: widget.radioKey),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget? _addButton(AppLocalizations l10n) => switch (_tab) {
    HomeSection.chats => FloatingActionButton(
      tooltip: l10n.addAChannel,
      onPressed: () => showAddChannel(context, ref),
      child: const Icon(Icons.add_comment_outlined),
    ),
    HomeSection.nodes => FloatingActionButton(
      tooltip: l10n.addOrShareContacts,
      onPressed: () => showContactsMenu(
        context,
        ref,
        radioName: widget.radioName,
        radioKey: widget.radioKey,
      ),
      child: const Icon(Icons.person_add_alt),
    ),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final key = widget.radioKey;
    final l10n = context.l10n;
    // A link opened from outside is asked about once the lock is open.
    ref.listen(incomingLinkProvider, (_, _) => _offerLink());
    ref.listen(appLockProvider, (_, _) => _offerLink());
    // A chat can open beside the list from a notification.
    ref.listen(sideChatProvider, (_, chat) {
      if (chat != null && _tab != HomeSection.chats) _show(HomeSection.chats);
    });
    // With a chat beside the list, the button mustn't cover where it is
    // written.
    final sideBySide = _tab == HomeSection.chats && chatsSideBySide(context);
    final connection = ref.watch(connectionProvider);
    final onHome = _tab == HomeSection.home;
    final appBar = _appBar(l10n);
    final keepsRunning =
        ref.watch(toBackgroundProvider) != null &&
        ref.watch(holdsRadioProvider);
    return PopScope(
      // While the demo is on top, Back belongs to it.
      canPop: ref.watch(demoProvider) != null || (onHome && !keepsRunning),
      onPopInvokedWithResult: (left, _) {
        if (!left) _back();
      },
      child: BackgroundLayer(
        scene: BackdropScene.values.byName(_tab.name),
        child: Scaffold(
          // The bar floats over the lists. The map keeps clear of it, since
          // its own buttons sit along the bottom.
          extendBody: _tab != HomeSection.map,
          appBar: appBar,
          body: SafeArea(
            top: appBar == null,
            bottom: false,
            child: Column(
              children: [
                const SosBanner(),
                const QuietReportBanner(),
                const SosRadioOffer(),
                const SafetyMovedBanner(),
                if (connection case Reconnecting(:final attempt, :final error))
                  _ReconnectBanner(attempt: attempt, error: error),
                // Home says the same in its own connect row.
                if (connection is ViewingSaved && !onHome)
                  const _ViewingSavedBanner(),
                const SilentLinkBanner(),
                const BatteryBanner(),
                const ContactsFullBanner(),
                const AwayBanner(),
                const AreaBanner(),
                const RadioCheckBanner(),
                Expanded(
                  child: switch (_tab) {
                    HomeSection.home => HomeTab(
                      radioKey: key,
                      radioName: widget.radioName,
                      onShowNodes: () => _show(HomeSection.nodes),
                      onShowChats: () => _show(HomeSection.chats),
                    ),
                    HomeSection.chats => ReadAgain(
                      read: (sync) => sync.readAllChannels(),
                      child: ChatsTab(radioKey: key),
                    ),
                    HomeSection.nodes => ReadAgain(
                      read: (sync) => sync.readAllContacts(),
                      child: NodesTab(radioKey: key),
                    ),
                    // Anew with the cover, so nothing that was open stays.
                    HomeSection.map => MapTab(
                      key: ValueKey(ref.watch(coverModeProvider)),
                      radioKey: key,
                    ),
                    HomeSection.more => const ToolsList(),
                  },
                ),
              ],
            ),
          ),
          floatingActionButton: _addButton(l10n),
          floatingActionButtonLocation: sideBySide
              ? FloatingActionButtonLocation.startFloat
              : null,
          bottomNavigationBar: CoreNavBar(
            selected: _tab.index,
            onSelected: (i) => _show(HomeSection.values[i]),
            items: [
              (icon: Icons.speed_rounded, label: l10n.navHome, unread: 0),
              (
                icon: Icons.chat_bubble_rounded,
                label: l10n.navChats,
                unread: _unreadTotal(),
              ),
              (icon: Icons.cell_tower_rounded, label: l10n.navNodes, unread: 0),
              (icon: Icons.map_rounded, label: l10n.navMap, unread: 0),
              (icon: Icons.grid_view_rounded, label: l10n.navMore, unread: 0),
            ],
          ),
        ),
      ),
    );
  }
}

/// Says no radio is attached, and leads back to connecting one.
void _openConnect(BuildContext context) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const ConnectScreen()));

class _ViewingSavedBanner extends ConsumerWidget {
  const _ViewingSavedBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Material(
    color: Theme.of(context).colorScheme.secondaryContainer,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: Row(
        children: [
          const Icon(Icons.link_off, size: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Text(savedViewNote(context, ref.watch(connectionProvider))),
          ),
          TextButton(
            onPressed: () => _openConnect(context),
            child: Text(context.l10n.connect),
          ),
        ],
      ),
    ),
  );
}

class _ReconnectBanner extends ConsumerWidget {
  const _ReconnectBanner({required this.attempt, this.error});

  final int attempt;
  final String? error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    attempt == 0
                        ? context.l10n.reconnectingToRadio
                        : context.l10n.reconnectingToRadioTry(attempt + 1),
                  ),
                  if (error case final error?)
                    Text(
                      connectionErrorText(context.l10n, error),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (isBluetoothOff(error))
                    BluetoothOnButton(
                      onDone: ref.read(connectionProvider.notifier).retryNow,
                    ),
                ],
              ),
            ),
            if (error != null)
              IconButton(
                tooltip: context.l10n.trblTitle,
                icon: const Icon(Icons.help_outline),
                onPressed: () => openTrouble(context, Trouble.cannotConnect),
              ),
            TextButton(
              onPressed: () => ref.read(connectionProvider.notifier).retryNow(),
              child: Text(context.l10n.tryNow),
            ),
          ],
        ),
      ),
    );
  }
}
