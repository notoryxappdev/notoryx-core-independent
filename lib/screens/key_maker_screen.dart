import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/key_maker.dart';
import '../app/no_screenshots.dart';
import '../app/radio_stats.dart' show formatAirtime;
import '../app/remembered_nodes.dart';
import '../app/repeater_ids.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'pin_pad.dart';
import 'sarneg/secret_clipboard.dart';

/// How long a copied private key stays on the clipboard.
const keyClipboardFor = Duration(minutes: 1);

/// Copies [secret] so that it's marked as one, and clears it again after
/// [keyClipboardFor] if it's still there. The timer outlives the page.
Future<void> _copySecret(String secret) async {
  await copySecretText(secret, clearAfter: keyClipboardFor);
  _clear?.cancel();
  _clear = Timer(
    keyClipboardFor,
    () => unawaited(clearClipboardIfStill(secret)),
  );
}

Timer? _clear;

/// Makes a new node key whose ID starts with the wanted digits. The key is
/// only on this page: it isn't saved, and goes when the page closes.
class KeyMakerScreen extends ConsumerStatefulWidget {
  const KeyMakerScreen({this.start = '', super.key});

  /// Two, four or six hex digits to begin with.
  final String start;

  @override
  ConsumerState<KeyMakerScreen> createState() => _KeyMakerScreenState();
}

class _KeyMakerScreenState extends ConsumerState<KeyMakerScreen> {
  late final _start = TextEditingController(text: widget.start);
  KeySearch? _search;
  StreamSubscription<KeySearchEvent>? _events;
  int _tries = 0;
  NodeKeys? _found;
  bool _shown = false;
  bool _failed = false;

  @override
  void dispose() {
    _stop();
    _start.dispose();
    super.dispose();
  }

  void _stop() {
    _search?.cancel();
    _search = null;
    unawaited(_events?.cancel());
    _events = null;
  }

  /// The wanted bytes, or null while they aren't one to three whole ones the
  /// firmware takes.
  Uint8List? get _wanted {
    final text = cleanIdQuery(_start.text);
    if (text == null || text.isEmpty || text.length.isOdd) return null;
    final bytes = Uint8List.fromList([
      for (var i = 0; i < text.length; i += 2)
        int.parse(text.substring(i, i + 2), radix: 16),
    ]);
    return idStartAllowed(bytes.first) ? bytes : null;
  }

  void _begin() {
    final wanted = _wanted;
    if (wanted == null) return;
    _stop();
    final search = ref.read(keySearchProvider)(wanted);
    setState(() {
      _search = search;
      _tries = 0;
      _found = null;
      _shown = false;
      _failed = false;
    });
    _events = search.events.listen(
      (event) => setState(() {
        switch (event) {
          case KeysTried(:final tries):
            _tries = tries;
          case KeyFound(:final keys, :final tries):
            _tries = tries;
            _found = keys;
            _search = null;
        }
      }),
      onError: (Object _) => setState(() {
        _failed = true;
        _search = null;
      }),
    );
  }

  Future<void> _copy(String text, {required bool secret}) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    if (secret) {
      await _copySecret(text);
    } else {
      await Clipboard.setData(ClipboardData(text: text));
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(secret ? l10n.ridPrivateCopied : l10n.textCopied),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    // It could show a private key.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final wanted = _wanted;
    final text = cleanIdQuery(_start.text) ?? '';
    final running = _search != null;
    final radioKey = ref.watch(radioKeyProvider) ?? '';
    final users = wanted == null
        ? const <RememberedNode>[]
        : nodesStarting(ref.watch(rememberedNodesProvider(radioKey)), text);
    final speed = ref.watch(keySpeedProvider).value;
    final number = NumberFormat.decimalPattern(l10n.localeName);
    final found = _found;
    return NoScreenshots(
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.ridMakeTitle)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(l10n.ridMakeIntro),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('rid-start'),
              controller: _start,
              enabled: !running,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]')),
                LengthLimitingTextInputFormatter(6),
              ],
              decoration: InputDecoration(
                labelText: l10n.ridStart,
                helperText: l10n.ridStartHelp,
                errorText:
                    wanted == null && text.length >= 2 && text.length.isEven
                    ? l10n.ridReserved
                    : null,
                errorMaxLines: 3,
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (users.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  l10n.ridTaken(
                    text,
                    [for (final n in users.take(3)) n.name].join(', '),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            if (wanted != null)
              Text(
                speed == null
                    ? l10n.ridEstimating
                    : l10n.ridEstimate(
                        number.format(expectedTries(wanted.length)),
                        formatAirtime(
                          (expectedTries(wanted.length) / speed).ceil(),
                        ),
                      ),
                key: const ValueKey('rid-estimate'),
              ),
            const SizedBox(height: 12),
            if (running) ...[
              Semantics(
                liveRegion: true,
                child: Text(l10n.ridTried(number.format(_tries))),
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(semanticsLabel: l10n.ridSearching),
              const SizedBox(height: 12),
              OutlinedButton(
                key: const ValueKey('rid-cancel'),
                onPressed: () => setState(_stop),
                child: Text(l10n.cancel),
              ),
            ] else
              FilledButton.icon(
                key: const ValueKey('rid-begin'),
                onPressed: wanted == null ? null : _begin,
                icon: const Icon(Icons.key),
                label: Text(found == null ? l10n.ridMake : l10n.ridMakeAnother),
              ),
            if (_failed)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  l10n.ridFailed,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            if (found != null)
              _FoundKey(
                keys: found,
                shown: _shown,
                onShow: () => setState(() => _shown = !_shown),
                onCopy: _copy,
              ),
          ],
        ),
      ),
    );
  }
}

/// The two halves of a new key, the private one hidden until asked for.
class _FoundKey extends StatelessWidget {
  const _FoundKey({
    required this.keys,
    required this.shown,
    required this.onShow,
    required this.onCopy,
  });

  final NodeKeys keys;
  final bool shown;
  final VoidCallback onShow;
  final Future<void> Function(String text, {required bool secret}) onCopy;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    const mono = TextStyle(fontFamily: 'monospace', fontSize: 13);
    final secret = toHex(keys.privateKey);
    final public = toHex(keys.publicKey);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 32),
        Text(l10n.fleetKey, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        SelectableText(public, key: const ValueKey('rid-public'), style: mono),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => onCopy(public, secret: false),
            icon: const Icon(Icons.copy),
            label: Text(l10n.copyKey),
          ),
        ),
        const SizedBox(height: 12),
        Text(l10n.ridPrivate, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        // Plain text, not selectable: selecting would copy it the ordinary
        // way, past the clipboard that clears itself.
        if (shown)
          Text(secret, key: const ValueKey('rid-private'), style: mono)
        else
          Text(l10n.ridHidden),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              key: const ValueKey('rid-show'),
              onPressed: onShow,
              icon: Icon(
                shown
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              label: Text(shown ? l10n.ridHide : l10n.showPrivateKey),
            ),
            TextButton.icon(
              key: const ValueKey('rid-copy-private'),
              onPressed: () => onCopy(secret, secret: true),
              icon: const Icon(Icons.copy),
              label: Text(l10n.ridCopyPrivate),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(l10n.ridSecret, style: TextStyle(color: theme.colorScheme.error)),
        const SizedBox(height: 8),
        Text(l10n.ridHowTo),
      ],
    );
  }
}
