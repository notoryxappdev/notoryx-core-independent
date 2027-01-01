import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/repeater_clock.dart';
import '../app/repeater_command_line.dart' show splitTag;
import '../app/repeater_logins.dart';
import '../app/repeater_report.dart' show spanText;
import '../app/safety.dart' show safetyClockProvider;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'node_details.dart';
import 'repeater_clock_row.dart';
import 'repeater_login_dialog.dart';
import 'server_top_card.dart' show serverRoleText;

/// The login part of a repeater's or room server's page: logging in and
/// out, logging back in when the radio link returns, offering to log in
/// again when the server stops answering, and keeping its clock right. The
/// page puts what else belongs at its top around it.
class RepeaterLoginCard extends ConsumerStatefulWidget {
  const RepeaterLoginCard({
    required this.node,
    this.header,
    this.details,
    this.onLoggedIn,
    super.key,
  });

  final NodeSummary node;

  /// Stands above the login.
  final Widget? header;

  /// Stands below the login.
  final Widget? details;

  /// Called after each login that worked, once the clock has been seen to.
  final VoidCallback? onLoggedIn;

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

  /// Goes up whenever the link drops or the person logs out, so a try at
  /// logging back in that is still waiting gives up.
  int _linkEpoch = 0;
  String? _note;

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
    _skipOldConsole();
  }

  @override
  void dispose() {
    _passwordChanges.cancel();
    super.dispose();
  }

  /// Console text from before this page opened says nothing about now.
  Future<void> _skipOldConsole() async {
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
    });
    // After the dialog has closed, so the login itself is not held up.
    unawaited(_afterLogin(role, serverTime));
  }

  Future<void> _afterLogin(ServerRole role, int? serverTime) async {
    await _checkClock(role, serverTime);
    // The clock can take a while, and the person may have logged out.
    if (mounted && _loggedInHere) widget.onLoggedIn?.call();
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
        break; // the notice follows the clock reading
      case ClockAction.sync:
        await _setClock(quietWhenSet: serverTime == null);
    }
  }

  Future<void> _setClock({bool quietWhenSet = false}) => setClockFromPage(
    context,
    ref,
    widget.node.publicKey,
    quietWhenSet: quietWhenSet,
  );

  /// How far off the clock is now, when that is worth pointing out here.
  Duration? _clockOff(String? radioKey) {
    if (radioKey == null) return null;
    final now = ref.read(safetyClockProvider)();
    final reading = ref.watch(
      clockReadingProvider((radioKey: radioKey, publicKey: _hex)),
    );
    return reading == null || !reading.holdsAt(now)
        ? null
        : reading.offBy(now, limit: clockNoticeAbove);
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
    final clockWork = ref.watch(clockWorkProvider(_hex));
    final syncsClock = ref.watch(clockSwitchProvider(_hex)).value ?? true;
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
            if (widget.header case final header?) ...[
              header,
              const SizedBox(height: 12),
            ],
            if (role != null)
              Row(
                children: [
                  const Icon(Icons.verified_user_outlined),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(l10n.loggedInAs(serverRoleText(role, l10n))),
                  ),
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
            if (role == ServerRole.admin && !syncsClock)
              if (_clockOff(radioKey) case final off?)
                _Notice(
                  key: const ValueKey('rclock-notice'),
                  text: off.isNegative
                      ? l10n.rclockBehind(spanText(off.inSeconds.abs()))
                      : l10n.rclockAhead(spanText(off.inSeconds)),
                  action: l10n.rclockSync,
                  busy: clockWork == ClockWork.setting,
                  onAction: _setClock,
                ),
            if (widget.details case final details?) ...[
              const SizedBox(height: 8),
              details,
            ],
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
