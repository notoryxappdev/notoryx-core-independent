import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'region_setup_screen.dart';
import 'repeater_region_switches_card.dart';

import '../app/connection.dart';
import '../app/console_help.dart';
import '../app/repeater_clock.dart';
import '../app/repeater_command_line.dart';
import '../app/repeater_logins.dart';
import '../app/risky_commands.dart';
import '../data/data.dart';
import '../radio/radio.dart';
import 'antenna_hunt_screen.dart';
import 'console_parts.dart';
import 'conversation_screen.dart';
import 'key_loss_guard.dart';
import 'node_details.dart';
import 'node_region_tile.dart';
import 'path_filter_sheet.dart';
import 'ping_card.dart';
import 'repeater_settings_screen.dart';
import 'repeater_report_card.dart';
import 'repeater_tools.dart';
import 'server_cards.dart';
import 'battery_watch_screen.dart';
import 'server_history_card.dart';
import 'server_status_card.dart';
import 'server_top_card.dart';
import '../app/status_check.dart';
import 'telemetry_screen.dart';
import '../l10n/l10n.dart';

/// The parts of a repeater's or room server's page.
enum ServerSection { status, neighbours, settings, commands, more }

/// A repeater or room server. At the top the login and what matters most,
/// and below that one section at a time: status, neighbours, settings, the
/// command line, and everything else.
class ServerScreen extends ConsumerStatefulWidget {
  const ServerScreen({required this.node, super.key});

  final NodeSummary node;

  @override
  ConsumerState<ServerScreen> createState() => _ServerScreenState();
}

class _ServerScreenState extends ConsumerState<ServerScreen>
    with SingleTickerProviderStateMixin {
  final _command = TextEditingController();
  bool _sending = false;

  /// Asks for the neighbours again when the page is pulled down there.
  final _askNeighbours = _Again();

  PublicKey get _key => PublicKey.fromHex(widget.node.publicKey);
  bool get _isRoom => widget.node.type == NodeType.room;

  @override
  void initState() {
    super.initState();
    // Once for each time the page opens, and only when the time isn't known.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref
            .read(clockWorkProvider(widget.node.publicKey).notifier)
            .askOnOpening(),
      );
    });
  }

  @override
  void dispose() {
    _command.dispose();
    _tabs.dispose();
    _askNeighbours.dispose();
    super.dispose();
  }

  MeshSync? _sync() {
    final state = ref.read(connectionProvider);
    if (state is Connected) return state.sync;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.l10n.connectToTheRadioFirst)),
    );
    return null;
  }

  Future<void> _sendCommand() async {
    final text = _command.text.trim();
    final sync = _sync();
    if (text.isEmpty || sync == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    if (commandLosesKey(text)) {
      if (!await confirmRemoteKeyLoss(context, widget.node.name)) return;
      if (!mounted) return;
    } else if (isDestructiveCommand(text)) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.cliDestructiveTitle),
          content: Text(l10n.cliDestructiveBody(riskyCommandName(text))),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              key: const ValueKey('console-risky-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.cliRunIt),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    if (_sending) return;
    setState(() => _sending = true);
    ref.read(consoleHistoryProvider(ConsoleKind.repeater).notifier).add(text);
    try {
      await sendTypedCommand(
        sync,
        ref.read(loginDoubtProvider(widget.node.publicKey).notifier),
        _key,
        text,
      );
      _command.clear();
    } on ArgumentError {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.thatCommandIsTooLong)),
      );
    } on RadioRequestException {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.theRadioCouldNotSendIt)),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  late final _sections = [
    for (final s in ServerSection.values)
      // Room servers pass nothing on, so they keep no neighbours.
      if (s != ServerSection.neighbours || !_isRoom) s,
  ];
  late final _tabs = TabController(
    length: _sections.length,
    vsync: this,
    animationDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : null,
  )..addListener(_openSection);

  /// Sections that were opened. They stay as they are behind the one that
  /// shows, so a list that took a minute to arrive is not asked for again
  /// and a repeating check goes on.
  final _opened = {ServerSection.status};

  ServerSection get _section => _sections[_tabs.index];

  void _openSection() => setState(() => _opened.add(_section));

  Future<void> _pulledDown() async {
    final loggedIn =
        ref.read(serverRolesProvider)[widget.node.publicKey] != null;
    if (_section == ServerSection.neighbours && loggedIn) {
      _askNeighbours.ask();
    } else {
      unawaited(_checkStatus());
    }
    // How it is getting on shows on the page, so the spinner can go.
  }

  Future<void> _checkStatus({int tries = statusTries}) => ref
      .read(statusCheckProvider(widget.node.publicKey).notifier)
      .check(tries: tries);

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final publicKey = widget.node.publicKey;
    final checks = ref.watch(
      statusCheckProvider(publicKey).select((s) => s.kept),
    );
    final role = ref.watch(serverRolesProvider)[publicKey];
    final radioKey = ref.watch(radioKeyProvider);

    return Scaffold(
      appBar: AppBar(title: Text(widget.node.name)),
      body: RefreshIndicator(
        onRefresh: _pulledDown,
        // Not a lazy list: what was asked for stays when it scrolls away.
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ServerTopCard(
                node: widget.node,
                onLoggedIn: () => unawaited(
                  ref
                      .read(statusCheckProvider(publicKey).notifier)
                      .afterLogin(),
                ),
              ),
              if (_isRoom)
                _LinkCard(
                  icon: Icons.forum_outlined,
                  title: l10n.openTheRoom,
                  subtitle: l10n.postsArriveAfterYouLogIn,
                  onTap: () => _push(
                    ConversationScreen(
                      thread: Threads.direct(publicKey),
                      title: widget.node.name,
                    ),
                  ),
                ),
              TabBar(
                key: const ValueKey('uipg-sections'),
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  for (final s in _sections)
                    Tab(
                      key: ValueKey('uipg-${s.name}'),
                      text: switch (s) {
                        ServerSection.status => l10n.status,
                        ServerSection.neighbours => l10n.neighbors,
                        ServerSection.settings => l10n.setgTitle,
                        ServerSection.commands => l10n.commandLine,
                        ServerSection.more => l10n.more,
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              for (final s in _sections)
                if (_opened.contains(s))
                  Visibility(
                    key: ValueKey('uipg-section-${s.name}'),
                    visible: s == _section,
                    maintainState: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: switch (s) {
                        ServerSection.status => _statusCards(radioKey, checks),
                        ServerSection.neighbours => _neighbourCards(
                          radioKey,
                          role,
                        ),
                        ServerSection.settings => _settingCards(radioKey, role),
                        ServerSection.commands => _commandCards(radioKey, role),
                        ServerSection.more => _moreCards(radioKey, role),
                      },
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _statusCards(String? radioKey, int checks) => [
    ServerStatusCard(publicKey: widget.node.publicKey),
    if (radioKey != null) ...[
      ServerHistoryCard(
        radioKey: radioKey,
        nodeKey: widget.node.publicKey,
        version: checks,
      ),
      RepeaterReportCard(
        radioKey: radioKey,
        nodeKey: widget.node.publicKey,
        name: widget.node.name,
        version: checks,
        // Goes on by itself, so a silent repeater is asked once a round.
        onCheck: () => _checkStatus(tries: 1),
      ),
      BatteryWatchCard(
        radioKey: radioKey,
        nodeKey: widget.node.publicKey,
        name: widget.node.name,
        title: context.l10n.battTitle,
      ),
    ],
  ];

  List<Widget> _neighbourCards(String? radioKey, ServerRole? role) => [
    if (radioKey == null || role == null)
      _HintCard(context.l10n.uipgNeighboursLogin)
    else
      NeighboursCard(
        radioKey: radioKey,
        repeater: _key,
        refresh: _askNeighbours,
      ),
  ];

  List<Widget> _settingCards(String? radioKey, ServerRole? role) {
    final l10n = context.l10n;
    final admin = radioKey != null && role == ServerRole.admin;
    return [
      if (!admin) _HintCard(l10n.uipgSettingsAdmin),
      if (admin && !_isRoom)
        _LinkCard(
          icon: Icons.tune,
          title: l10n.rsetTitle,
          onTap: () => _push(
            RepeaterSettingsScreen(
              publicKey: widget.node.publicKey,
              name: widget.node.name,
            ),
          ),
        ),
      if (admin)
        _LinkCard(
          icon: Icons.map_outlined,
          title: l10n.regionSetup,
          onTap: () =>
              _push(RegionSetupScreen(publicKey: widget.node.publicKey)),
        ),
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            children: [
              SwitchListTile(
                key: const ValueKey('rclock-switch'),
                contentPadding: EdgeInsets.zero,
                value:
                    ref
                        .watch(clockSwitchProvider(widget.node.publicKey))
                        .value ??
                    true,
                onChanged: (on) => ref
                    .read(clockSwitchProvider(widget.node.publicKey).notifier)
                    .set(on: on),
                title: Text(l10n.rclockSwitch),
                subtitle: Text(l10n.rclockSwitchHint),
              ),
              if (radioKey != null)
                NodeRegionTile(radioKey: radioKey, node: widget.node),
            ],
          ),
        ),
      ),
      if (admin) AccessListCard(radioKey: radioKey, server: _key),
      if (admin && !_isRoom)
        RepeaterRegionSwitchesCard(publicKey: widget.node.publicKey),
    ];
  }

  List<Widget> _commandCards(String? radioKey, ServerRole? role) {
    final l10n = context.l10n;
    if (radioKey == null || role != ServerRole.admin) {
      return [_HintCard(l10n.uipgCommandsAdmin)];
    }
    final thread = Threads.direct(widget.node.publicKey);
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              RepeaterAdminTools(
                radioKey: radioKey,
                server: _key,
                lines:
                    ref
                        .watch(
                          consoleProvider((radioKey: radioKey, thread: thread)),
                        )
                        .value ??
                    const [],
              ),
              if (!_isRoom)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    icon: const Icon(Icons.filter_alt_outlined),
                    label: Text(l10n.pathFilterTitle),
                    onPressed: () async {
                      final command = await showPathFilterSheet(context);
                      if (command != null && mounted) _command.text = command;
                    },
                  ),
                ),
              _Console(radioKey: radioKey, thread: thread),
              const SizedBox(height: 8),
              ConsoleInput(
                kind: ConsoleKind.repeater,
                controller: _command,
                busy: _sending,
                hint: l10n.commandEGVerOrClock,
                onSend: _sendCommand,
              ),
            ],
          ),
        ),
      ),
    ];
  }

  List<Widget> _moreCards(String? radioKey, ServerRole? role) {
    final l10n = context.l10n;
    return [
      _LinkCard(
        icon: Icons.sensors,
        title: l10n.telemetry,
        subtitle: l10n.batteryAndSensorsOverTime,
        onTap: () => _push(
          TelemetryScreen(
            nodeKey: widget.node.publicKey,
            name: widget.node.name,
            type: widget.node.type,
          ),
        ),
      ),
      if (radioKey != null && !_isRoom) ...[
        if (role != null) RepeaterInfoCard(repeater: _key),
        RepeaterRegionsCard(repeater: _key),
      ],
      RepeaterPingCard(publicKey: widget.node.publicKey),
      _LinkCard(
        icon: Icons.settings_input_antenna,
        title: l10n.antennaHunt,
        subtitle: l10n.clicksFasterAsThisOneGets,
        onTap: () => _push(
          AntennaHuntScreen(
            publicKey: widget.node.publicKey,
            name: widget.node.name,
          ),
        ),
      ),
    ];
  }
}

/// Tells a card to ask again.
class _Again extends ChangeNotifier {
  void ask() => notifyListeners();
}

/// A card that leads to another page.
class _LinkCard extends StatelessWidget {
  const _LinkCard({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    ),
  );
}

/// Says what has to happen before a section has anything in it.
class _HintCard extends StatelessWidget {
  const _HintCard(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: const EdgeInsets.all(16), child: Text(text)),
  );
}

class _Console extends ConsumerWidget {
  const _Console({required this.radioKey, required this.thread});

  final String radioKey;
  final String thread;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines =
        ref
            .watch(consoleProvider((radioKey: radioKey, thread: thread)))
            .value ??
        const [];
    if (lines.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(bottom: 8),
        child: Text(context.l10n.commandsAndRepliesShowHere),
      );
    }
    final shown = consoleLines(lines);
    return Container(
      constraints: const BoxConstraints(maxHeight: 260),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.all(8),
      child: ListView.builder(
        reverse: true,
        shrinkWrap: true,
        itemCount: shown.length,
        itemBuilder: (context, i) {
          return ConsoleLineText(shown[shown.length - 1 - i], size: 12);
        },
      ),
    );
  }
}
