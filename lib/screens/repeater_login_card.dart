import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/repeater_command_line.dart' show splitTag;
import '../app/repeater_logins.dart';
import '../app/repeater_report.dart' show spanText;
import '../app/safety.dart' show safetyClockProvider;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'node_details.dart';
import 'node_region_tile.dart';
import 'repeater_login_dialog.dart';

/// The login part of a repeater's or room server's page: logging in and
/// out, logging back in when the radio link returns, offering to log in
/// again when the server stops answering, and keeping its clock right.
class RepeaterLoginCard extends ConsumerStatefulWidget {
  const RepeaterLoginCard({required this.node, super.key});

  final NodeSummary node;

  @override
  ConsumerState<RepeaterLoginCard> createState() => _RepeaterLoginCardState();
}

class _RepeaterLoginCardState extends ConsumerState<RepeaterLoginCard>
    with AutomaticKeepAliveClientMixin {
  /// Scrolled out of view, the card still has to log back in.
  @override
  bool get wantKeepAlive => true;

  /// The password that last worked on this page, kept only while it is
  /// open, for logging back in.
  String _password = '';
  bool _loggedInHere = false;
  bool _syncClock = true;
  bool _clockBusy = false;

  /// Goes up whenever the link drops or the person logs out, so a try at
  /// logging back in that is still waiting gives up.
  int _linkEpoch = 0;
  String? _note;

  /// How far ahead the repeater's clock was at login, when that is worth
  /// pointing out.
  Duration? _clockOff;
  int _consoleSeen = -1;
  late final StreamSubscription<PasswordChange> _passwordChanges;

  String get _hex => widget.node.publicKey;
  PublicKey get _key => PublicKey.fromHex(_hex);
  MeshStore get _store => ref.read(storeProvider);
  LoginDoubtNotifier get _doubt => ref.read(loginDoubtProvider(_hex).notifier);

  @override
  void initState() {
    super.initState();
    // The settings page over this one may change the password.
    _passwordChanges = ref.read(passwordChangesProvider).stream.listen((
      change,
    ) {
      if (_loggedInHere && change.publicKey == _hex.toLowerCase()) {
        _password = change.password;
      }
    });
    _loadSwitch();
  }

  @override
  void dispose() {
    _passwordChanges.cancel();
    super.dispose();
  }

  Future<void> _loadSwitch() async {
    final on = await syncsClockAfterLogin(_store, _hex);
    if (mounted) setState(() => _syncClock = on);
    // Console text from before this page opened says nothing about now.
    final radioKey = ref.read(radioKeyProvider);
    if (radioKey == null) return;
    final lines = await _store
        .watchThread(radioKey, Threads.direct(_hex), console: true, newest: 1)
        .first;
    if (mounted && _consoleSeen < 0) {
      _consoleSeen = lines.isEmpty ? 0 : lines.last.id;
    }
  }

  MeshSync? _sync() => switch (ref.read(connectionProvider)) {
    Connected(:final sync) => sync,
    _ => null,
  };

  void _say(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _login({String? password}) async {
    final done = await showRepeaterLogin(
      context,
      node: widget.node,
      password: password,
    );
    if (done == null || !mounted) return;
    _accepted(done.role, done.password, done.serverTime);
    if (!done.saved) _say(context.l10n.rloginNotSaved);
  }

  void _accepted(ServerRole role, String password, int? serverTime) {
    ref.read(serverRolesProvider.notifier).set(_hex, role);
    _doubt.loggedIn();
    setState(() {
      _password = password;
      _loggedInHere = true;
      _clockOff = null;
    });
    // After the dialog has closed, so the login itself is not held up.
    unawaited(_checkClock(role, serverTime));
  }

  Future<void> _logout() async {
    _linkEpoch++;
    try {
      await _sync()?.logout(_key);
    } on RadioRequestException {
      // Forget the role either way.
    }
    if (!mounted) return;
    ref.read(serverRolesProvider.notifier).set(_hex, null);
    _doubt.loggedOut();
    setState(() {
      _loggedInHere = false;
      _password = '';
      _note = null;
      _clockOff = null;
    });
  }

  // Logging back in

  Future<void> _linkReturned() async {
    if (!_loggedInHere) return;
    var password = _password;
    if (password.isEmpty) {
      password =
          await ref.read(savedLoginsProvider.notifier).passwordFor(_hex) ?? '';
    }
    // A blank password is never sent again by itself.
    if (password.isEmpty || !mounted) return;
    final epoch = _linkEpoch;
    setState(() => _note = context.l10n.rloginBackTrying);
    final outcome = await logBackIn(
      password: password,
      delays: ref.read(reloginDelaysProvider),
      stop: () => !mounted || epoch != _linkEpoch,
      attempt: () async {
        final sync = _sync();
        if (sync == null) return null;
        var flooded = false;
        final result = await sync.login(
          _key,
          password,
          maxWait: reloginWait,
          onSent: (sent) => flooded = sent.flooded,
        );
        return (result: result, flooded: flooded);
      },
    );
    if (!mounted || epoch != _linkEpoch || outcome == null) return;
    switch (outcome) {
      case LoginAccepted(:final role, :final serverTime):
        _accepted(role, password, serverTime);
        setState(() => _note = context.l10n.rloginBackDone);
      case LoginGaveUp():
        setState(() => _note = context.l10n.rloginBackFailed);
    }
  }

  // Clock

  Future<void> _checkClock(ServerRole role, int? serverTime) async {
    // Only an admin may set the clock.
    if (role != ServerRole.admin) return;
    final now = ref.read(safetyClockProvider)();
    final action = clockActionAfterLogin(
      repeaterTime: serverTime,
      now: now,
      autoSync: await syncsClockAfterLogin(_store, _hex),
    );
    if (!mounted) return;
    switch (action) {
      case ClockAction.nothing:
        break;
      case ClockAction.offer:
        setState(() => _clockOff = clockDrift(serverTime, now));
      case ClockAction.sync:
        await _setClock(quietWhenSet: serverTime == null);
    }
  }

  Future<void> _setClock({bool quietWhenSet = false}) async {
    final sync = _sync();
    final l10n = context.l10n;
    if (sync == null) {
      _say(l10n.connectToTheRadioFirst);
      return;
    }
    setState(() => _clockBusy = true);
    final result = await syncRepeaterClock(
      sync,
      _store,
      _key,
      now: ref.read(safetyClockProvider)(),
      wait: ref.read(clockReplyWaitProvider),
    );
    if (!mounted) return;
    switch (result) {
      case ClockSyncResult.noReply:
        _doubt.missed();
      case ClockSyncResult.set || ClockSyncResult.backwards:
        _doubt.answered();
      case ClockSyncResult.failed || ClockSyncResult.notSent:
        break;
    }
    setState(() {
      _clockBusy = false;
      if (result == ClockSyncResult.set) _clockOff = null;
    });
    final text = switch (result) {
      ClockSyncResult.set => quietWhenSet ? null : l10n.rclockSet,
      ClockSyncResult.backwards => l10n.rclockBackwards,
      ClockSyncResult.failed => l10n.rclockFailed,
      ClockSyncResult.noReply => l10n.rclockNoReply,
      ClockSyncResult.notSent => l10n.theRadioCouldNotSendIt,
    };
    if (text != null) _say(text);
  }

  Future<void> _setSwitch(bool on) async {
    setState(() => _syncClock = on);
    await setSyncClockAfterLogin(_store, _hex, on: on);
  }

  /// Console answers that read like a dropped login count as misses.
  void _watchConsole(List<Message> lines) {
    final newest = lines.isEmpty ? 0 : lines.last.id;
    if (_consoleSeen < 0) {
      _consoleSeen = newest;
      return;
    }
    final fresh = [
      for (final m in lines)
        if (m.id > _consoleSeen &&
            !m.outgoing &&
            _doubt.takeTyped(splitTag(m.body).tag))
          looksLoggedOut(m.body),
    ];
    _consoleSeen = newest;
    if (fresh.isEmpty) return;
    // Not while the page is being built.
    Future.microtask(() {
      if (!mounted) return;
      for (final refused in fresh) {
        refused ? _doubt.missed() : _doubt.answered();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final role = ref.watch(serverRolesProvider)[_hex];
    final doubt = ref.watch(loginDoubtProvider(_hex));
    final radioKey = ref.watch(radioKeyProvider);
    final isRoom = widget.node.type == NodeType.room;

    ref.listen(connectionProvider, (before, now) {
      if (now is! Connected) {
        _linkEpoch++;
      } else if (before != null && before is! Connected) {
        unawaited(_linkReturned());
      }
    });
    if (radioKey != null) {
      ref.listen(
        consoleProvider((radioKey: radioKey, thread: Threads.direct(_hex))),
        (_, lines) {
          if (lines.value case final list?) _watchConsole(list);
        },
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (role != null)
              Row(
                children: [
                  const Icon(Icons.verified_user_outlined),
                  const SizedBox(width: 12),
                  Expanded(child: Text(l10n.loggedInAs(role.label))),
                  TextButton(onPressed: _logout, child: Text(l10n.logOut)),
                ],
              )
            else ...[
              Text(l10n.logIn, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(isRoom ? l10n.roomPasswordHint : l10n.adminOrGuestPassword),
              const SizedBox(height: 12),
              FilledButton(
                key: const ValueKey('rlogin-open'),
                onPressed: _login,
                child: Text(l10n.logIn),
              ),
            ],
            if (_note case final note?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(liveRegion: true, child: Text(note)),
              ),
            if (role != null && doubt)
              _Notice(
                key: const ValueKey('rlogin-doubt'),
                text: l10n.rloginDoubt,
                action: l10n.rloginAgain,
                onAction: () =>
                    _login(password: _password.isEmpty ? null : _password),
              ),
            if (role != null)
              if (_clockOff case final off?)
                _Notice(
                  key: const ValueKey('rclock-notice'),
                  text: off.isNegative
                      ? l10n.rclockBehind(spanText(off.inSeconds.abs()))
                      : l10n.rclockAhead(spanText(off.inSeconds)),
                  action: l10n.rclockSync,
                  busy: _clockBusy,
                  onAction: _setClock,
                ),
            SwitchListTile(
              key: const ValueKey('rclock-switch'),
              contentPadding: EdgeInsets.zero,
              value: _syncClock,
              onChanged: _setSwitch,
              title: Text(l10n.rclockSwitch),
              subtitle: Text(l10n.rclockSwitchHint),
            ),
            if (radioKey != null)
              NodeRegionTile(radioKey: radioKey, node: widget.node),
          ],
        ),
      ),
    );
  }
}

/// A line of news with one thing to do about it.
class _Notice extends StatelessWidget {
  const _Notice({
    required this.text,
    required this.action,
    required this.onAction,
    this.busy = false,
    super.key,
  });

  final String text;
  final String action;
  final VoidCallback onAction;
  final bool busy;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(liveRegion: true, child: Text(text)),
        TextButton(onPressed: busy ? null : onAction, child: Text(action)),
      ],
    ),
  );
}
