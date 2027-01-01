import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/repeater_logins.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'node_details.dart';

/// What the login dialog gives back once the server let the person in.
typedef LoginDone = ({
  ServerRole role,

  /// The server's clock in seconds since 1970, if it said.
  int? serverTime,
  String password,

  /// False when the person asked to save the password and this phone
  /// could not keep it safely.
  bool saved,
});

/// Asks for [node]'s password and logs in, trying again while no answer
/// comes. Gives null when the person backs out.
Future<LoginDone?> showRepeaterLogin(
  BuildContext context, {
  required NodeSummary node,
  String? password,
}) => showDialog<LoginDone>(
  context: context,
  barrierDismissible: false,
  builder: (_) => RepeaterLoginDialog(node: node, password: password),
);

/// The login dialog: password with show and hide, a box to save it, the
/// choice between the saved path and a flood, and help when it fails.
class RepeaterLoginDialog extends ConsumerStatefulWidget {
  const RepeaterLoginDialog({required this.node, this.password, super.key});

  final NodeSummary node;

  /// Filled in to start with, in place of a saved one.
  final String? password;

  @override
  ConsumerState<RepeaterLoginDialog> createState() =>
      _RepeaterLoginDialogState();
}

class _RepeaterLoginDialogState extends ConsumerState<RepeaterLoginDialog> {
  final _password = TextEditingController();
  bool _show = false;
  bool _save = false;
  bool _flood = false;
  bool _busy = false;
  bool _closed = false;
  int _attempt = 0;
  LoginTrouble? _trouble;

  PublicKey get _key => PublicKey.fromHex(widget.node.publicKey);

  @override
  void initState() {
    super.initState();
    _password.text = widget.password ?? '';
    _fillSaved();
  }

  Future<void> _fillSaved() async {
    final saved = await ref
        .read(savedLoginsProvider.notifier)
        .passwordFor(widget.node.publicKey);
    if (!mounted || saved == null) return;
    setState(() {
      // What the person has typed meanwhile wins.
      if (_password.text.isEmpty) _password.text = saved;
      _save = true;
    });
  }

  @override
  void dispose() {
    _closed = true;
    _password.dispose();
    super.dispose();
  }

  Contact? _find(List<Contact>? contacts) =>
      contacts?.where((c) => c.publicKey == widget.node.publicKey).firstOrNull;

  Contact? _contact() {
    final radioKey = ref.watch(radioKeyProvider);
    if (radioKey == null) return null;
    return _find(ref.watch(contactsProvider(radioKey)).value);
  }

  Future<void> _login() async {
    final password = _password.text;
    // Cancel closes the dialog at once, but a request may still be out and
    // a path to put back, so this must not need the dialog any more.
    final container = ProviderScope.containerOf(context, listen: false);
    final flood = _flood;
    final radioKey = ref.read(radioKeyProvider);
    final contact = radioKey == null
        ? null
        : _find(ref.read(contactsProvider(radioKey)).value);
    final hadPath = contact != null && contact.outPathLength != pathUnknown;
    final extra = ref.read(loginExtraWaitProvider);
    setState(() {
      _busy = true;
      _attempt = 0;
      _trouble = null;
    });

    MeshSync? sync() => switch (container.read(connectionProvider)) {
      Connected(:final sync) => sync,
      _ => null,
    };

    LoginOutcome outcome;
    try {
      // A flood only happens while the radio has no path, so forget it.
      if (flood && hadPath) await sync()?.resetRoute(_key);
      outcome = await tryLogin(
        () async {
          final radio = sync();
          if (radio == null) return null;
          var flooded = false;
          final result = await radio.login(
            _key,
            password,
            // Dropped above, so it mustn't be put back for the flood.
            asItIs: flood,
            extraWait: extra,
            onSent: (sent) => flooded = sent.flooded,
          );
          return (result: result, flooded: flooded);
        },
        onAttempt: (n) {
          if (mounted) setState(() => _attempt = n);
        },
        stop: () => _closed,
      );
    } on RadioDisconnected {
      outcome = const LoginGaveUp(LoginTrouble.notConnected, 0);
    } on RadioRequestException {
      outcome = const LoginGaveUp(LoginTrouble.radioRefused, 0);
    }

    switch (outcome) {
      case LoginAccepted(:final role, :final serverTime):
        // Let in after Cancel: nothing to save, and nobody to tell.
        if (_closed) return;
        final logins = container.read(savedLoginsProvider.notifier);
        var saved = true;
        if (_save) {
          saved = await logins.save(
            widget.node.publicKey,
            password,
            container.read(safetyClockProvider)(),
          );
        } else {
          await logins.forget(widget.node.publicKey);
        }
        if (!mounted) return;
        Navigator.of(context).pop((
          role: role,
          serverTime: serverTime,
          password: password,
          saved: saved,
        ));
      case LoginGaveUp(:final trouble):
        // The flood did not get us in: give the radio its old path back.
        if (flood && hadPath) {
          final length = contact.outPathLength;
          final hashBytes = (length >> 6) + 1;
          try {
            await sync()?.setRoute(
              _key,
              contact.outPath.sublist(0, (length & 0x3F) * hashBytes),
              hashBytes: hashBytes,
            );
          } on Object {
            // The next message will find a path again.
          }
        }
        if (!mounted) return;
        setState(() {
          _busy = false;
          _trouble = trouble;
        });
    }
  }

  String _help(LoginTrouble trouble) {
    final l10n = context.l10n;
    return switch (trouble) {
      LoginTrouble.notConnected => l10n.rloginHelpNotConnected,
      LoginTrouble.radioRefused => l10n.rloginHelpRadioRefused,
      LoginTrouble.passwordRefused => l10n.rloginHelpRefused,
      LoginTrouble.silentOnPath => l10n.rloginHelpSilentPath,
      LoginTrouble.silentOnFlood => l10n.rloginHelpSilentFlood,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final pathLength =
        _contact()?.outPathLength ?? widget.node.outPathLength ?? pathUnknown;
    final hasPath = pathLength != pathUnknown;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.rloginTitle(widget.node.name)),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.node.type == NodeType.room
                ? l10n.roomPasswordHint
                : l10n.adminOrGuestPassword,
          ),
          TextField(
            key: const ValueKey('rlogin-password'),
            controller: _password,
            obscureText: !_show,
            enabled: !_busy,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: l10n.password,
              suffixIcon: IconButton(
                tooltip: _show
                    ? l10n.rloginHidePassword
                    : l10n.rloginShowPassword,
                icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => _show = !_show),
              ),
            ),
            onSubmitted: (_) => _busy ? null : _login(),
          ),
          CheckboxListTile(
            key: const ValueKey('rlogin-save'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _save,
            onChanged: _busy ? null : (v) => setState(() => _save = v ?? false),
            title: Text(l10n.rloginSave),
          ),
          Text(l10n.rloginSendBy, style: theme.textTheme.titleSmall),
          RadioGroup<bool>(
            groupValue: _flood || !hasPath,
            onChanged: (v) {
              if (!_busy) setState(() => _flood = v ?? false);
            },
            child: Column(
              children: [
                RadioListTile<bool>(
                  key: const ValueKey('rlogin-saved-path'),
                  contentPadding: EdgeInsets.zero,
                  value: false,
                  enabled: hasPath && !_busy,
                  title: Text(l10n.rloginRouteSaved),
                ),
                RadioListTile<bool>(
                  key: const ValueKey('rlogin-flood'),
                  contentPadding: EdgeInsets.zero,
                  value: true,
                  enabled: !_busy,
                  title: Text(l10n.rloginRouteFlood),
                ),
              ],
            ),
          ),
          Text(
            l10n.rloginCurrentPath(routeText(pathLength, l10n)),
            style: theme.textTheme.bodySmall,
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
            const SizedBox(height: 4),
            if (_attempt > 0)
              Semantics(
                liveRegion: true,
                child: Text(l10n.rloginAttempt(_attempt, loginAttempts)),
              ),
          ],
          if (_trouble case final trouble?) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline, color: theme.colorScheme.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _help(trouble),
                      key: ValueKey('rlogin-help-${trouble.name}'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            _closed = true;
            Navigator.of(context).pop();
          },
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('rlogin-go'),
          onPressed: _busy ? null : _login,
          child: Text(l10n.loggingInOrLogIn('$_busy')),
        ),
      ],
    );
  }
}
