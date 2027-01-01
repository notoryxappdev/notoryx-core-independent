import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_lock.dart';
import '../app/app_pin.dart';
import '../app/cover_mode.dart';
import '../l10n/l10n.dart';

/// A number pad for typing a PIN. It shows a dot for each digit, never the
/// digits, and hands the PIN over when its button is pressed. A keyboard's
/// number keys, Backspace and Enter work too.
class PinPad extends StatefulWidget {
  const PinPad({
    required this.onSubmit,
    required this.submitLabel,
    this.enabled = true,
    this.onPhone,
    super.key,
  });

  /// Called with the digits typed. The pad is empty again afterwards.
  final ValueChanged<String> onSubmit;
  final String submitLabel;

  /// False while a PIN is being checked or a wait is running.
  final bool enabled;

  /// When given, the pad has a key for the phone's own unlock.
  final VoidCallback? onPhone;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  final _focus = FocusNode(debugLabel: 'pin pad');
  String _digits = '';

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _add(String digit) {
    if (!widget.enabled || _digits.length >= pinMaxLength) return;
    setState(() => _digits += digit);
  }

  void _back() {
    if (_digits.isEmpty) return;
    setState(() => _digits = _digits.substring(0, _digits.length - 1));
  }

  void _submit() {
    if (!widget.enabled || _digits.length < pinMinLength) return;
    final pin = _digits;
    setState(() => _digits = '');
    widget.onSubmit(pin);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace) {
      _back();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _submit();
      return KeyEventResult.handled;
    }
    final typed = event.character;
    if (typed != null && RegExp(r'^[0-9]$').hasMatch(typed)) {
      _add(typed);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final onPhone = widget.onPhone;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Dots(count: _digits.length),
            const SizedBox(height: 12),
            for (final row in const ['123', '456', '789'])
              Row(
                children: [
                  for (final d in row.split(''))
                    Expanded(
                      child: _DigitKey(
                        digit: d,
                        onPressed: widget.enabled ? () => _add(d) : null,
                      ),
                    ),
                ],
              ),
            Row(
              children: [
                Expanded(
                  child: onPhone == null
                      ? const SizedBox.shrink()
                      : _IconKey(
                          name: 'phone',
                          icon: Icons.fingerprint,
                          label: l10n.pinUsePhone,
                          onPressed: widget.enabled ? onPhone : null,
                        ),
                ),
                Expanded(
                  child: _DigitKey(
                    digit: '0',
                    onPressed: widget.enabled ? () => _add('0') : null,
                  ),
                ),
                Expanded(
                  child: _IconKey(
                    name: 'delete',
                    icon: Icons.backspace_outlined,
                    label: l10n.pinDelete,
                    onPressed: _digits.isEmpty ? null : _back,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: FilledButton(
                key: const ValueKey('pin-submit'),
                onPressed: widget.enabled && _digits.length >= pinMinLength
                    ? _submit
                    : null,
                child: Text(widget.submitLabel, textAlign: TextAlign.center),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One dot for each digit typed so far.
class _Dots extends StatelessWidget {
  const _Dots({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    return Semantics(
      label: context.l10n.pinDigitsEntered(count),
      liveRegion: true,
      child: ExcludeSemantics(
        child: SizedBox(
          height: 24,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < pinMaxLength; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < count ? color : null,
                      border: Border.all(
                        color: i < count ? color : color.withValues(alpha: .35),
                        width: 1.5,
                      ),
                    ),
                    child: const SizedBox.square(dimension: 12),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DigitKey extends StatelessWidget {
  const _DigitKey({required this.digit, required this.onPressed});

  final String digit;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(4),
    child: FilledButton.tonal(
      key: ValueKey('pin-key-$digit'),
      style: FilledButton.styleFrom(
        minimumSize: const Size(56, 56),
        padding: const EdgeInsets.symmetric(vertical: 8),
      ),
      onPressed: onPressed,
      child: Text(digit, style: Theme.of(context).textTheme.titleLarge),
    ),
  );
}

class _IconKey extends StatelessWidget {
  const _IconKey({
    required this.name,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  /// Names the button's key, for tests.
  final String name;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(4),
    child: IconButton(
      key: ValueKey('pin-$name'),
      constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
      icon: Icon(icon),
      tooltip: label,
      onPressed: onPressed,
    ),
  );
}

/// The wait left, as minutes and seconds.
String pinWaitText(Duration left) {
  final seconds = (left.inMilliseconds / 1000).ceil();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Asks for a PIN and checks it with [check]. It says when a try was wrong
/// and counts down any wait, in the same words whichever PIN was close.
class PinCheckPane extends ConsumerStatefulWidget {
  const PinCheckPane({
    required this.check,
    required this.onMatch,
    required this.submitLabel,
    this.title,
    this.onPhone,
    super.key,
  });

  /// Checks one try.
  final Future<PinAnswer> Function(String pin) check;

  /// Called when a try matched the app PIN or the duress PIN.
  final ValueChanged<PinMatch> onMatch;
  final String submitLabel;
  final String? title;
  final VoidCallback? onPhone;

  @override
  ConsumerState<PinCheckPane> createState() => _PinCheckPaneState();
}

class _PinCheckPaneState extends ConsumerState<PinCheckPane> {
  bool _busy = false;
  bool _wrong = false;
  bool _unreadable = false;
  DateTime? _until;
  Timer? _tick;

  DateTime get _now => ref.read(appLockClockProvider)();

  @override
  void initState() {
    super.initState();
    // A wait can be left over from before the app was closed.
    unawaited(_showWaitLeft());
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _showWaitLeft() async {
    final left = await ref.read(appPinProvider.notifier).waitLeft();
    if (mounted && left > Duration.zero) _wait(left);
  }

  void _wait(Duration left) {
    _tick?.cancel();
    setState(() => _until = _now.add(left));
    _tick = Timer.periodic(const Duration(seconds: 1), (timer) {
      final until = _until;
      if (until != null && until.isAfter(_now)) {
        setState(() {});
        return;
      }
      timer.cancel();
      setState(() => _until = null);
    });
  }

  Future<void> _try(String pin) async {
    setState(() {
      _busy = true;
      _wrong = false;
    });
    final answer = await widget.check(pin);
    if (!mounted) return;
    setState(() => _busy = false);
    switch (answer.match) {
      case PinMatch.real || PinMatch.duress:
        widget.onMatch(answer.match);
      case PinMatch.wrong || PinMatch.waiting:
        setState(() {
          _wrong = answer.match == PinMatch.wrong;
          _unreadable = ref.read(appPinProvider.notifier).unreadable;
        });
        if (answer.wait > Duration.zero) _wait(answer.wait);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final until = _until;
    final left = until == null ? Duration.zero : until.difference(_now);
    final waiting = left > Duration.zero;
    final title = widget.title;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null) ...[
          Text(
            title,
            style: theme.textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
        ],
        Semantics(
          liveRegion: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_wrong)
                Text(
                  _unreadable ? l10n.pdevPinUnreadable : l10n.pinWrong,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              if (waiting)
                Text(
                  l10n.pinTryAgainIn(pinWaitText(left)),
                  key: const ValueKey('pin-wait'),
                  textAlign: TextAlign.center,
                ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        PinPad(
          enabled: !_busy && !waiting,
          submitLabel: widget.submitLabel,
          onSubmit: _try,
          onPhone: widget.onPhone,
        ),
      ],
    );
  }
}

/// How the owner showed it was them.
enum OwnerProof { pin, phone }

/// Asks for the current app PIN before a change to the lock. Closes with
/// how it was shown, or with nothing when the person backs out. The duress
/// PIN counts as wrong here.
class ConfirmPinScreen extends ConsumerWidget {
  const ConfirmPinScreen({this.allowPhone = false, super.key});

  /// Whether the phone's own unlock may stand in for the PIN.
  final bool allowPhone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.appLock)),
      body: _PinPage(
        child: PinCheckPane(
          title: l10n.pinEnterCurrent,
          submitLabel: l10n.pinContinue,
          check: (pin) => checkRealPin(ref, pin),
          onMatch: (_) => Navigator.of(context).pop(OwnerProof.pin),
          onPhone: allowPhone
              ? () async {
                  final nav = Navigator.of(context);
                  final result = await ref
                      .read(appLockProvider.notifier)
                      .askPhone();
                  if (result == AuthResult.success) nav.pop(OwnerProof.phone);
                }
              : null,
        ),
      ),
    );
  }
}

/// One try where only the app PIN will do: the duress PIN is a wrong try
/// here, counted like any other.
Future<PinAnswer> checkRealPin(WidgetRef ref, String pin) =>
    ref.read(appPinProvider.notifier).check(pin, realOnly: true);

/// A PIN pad page that scrolls when the text is large or the screen small.
class _PinPage extends StatelessWidget {
  const _PinPage({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: child,
      ),
    ),
  );
}

/// Chooses a new PIN: typed once, then again to be sure. Closes with true
/// once [save] has taken it.
class NewPinScreen extends StatefulWidget {
  const NewPinScreen({required this.title, required this.save, super.key});

  final String title;

  /// Saves the PIN, or says what is wrong with it.
  final Future<PinProblem?> Function(String pin) save;

  @override
  State<NewPinScreen> createState() => _NewPinScreenState();
}

/// The plain words for why a PIN can't be used.
String pinProblemText(AppLocalizations l10n, PinProblem problem) =>
    switch (problem) {
      PinProblem.length => l10n.pinProblemLength(pinMinLength, pinMaxLength),
      PinProblem.allSame => l10n.pinProblemAllSame,
      PinProblem.run => l10n.pinProblemRun,
      PinProblem.sameAsOther => l10n.pinProblemSameAsOther,
      PinProblem.tooClose => l10n.hpinTooClose,
    };

class _NewPinScreenState extends State<NewPinScreen> {
  String? _first;
  String? _problem;
  bool _saving = false;

  Future<void> _typed(String pin) async {
    final l10n = context.l10n;
    final first = _first;
    if (first == null) {
      final problem = checkNewPin(pin);
      setState(() {
        _problem = problem == null ? null : pinProblemText(l10n, problem);
        if (problem == null) _first = pin;
      });
      return;
    }
    if (pin != first) {
      setState(() {
        _first = null;
        _problem = l10n.pinNoMatch;
      });
      return;
    }
    final nav = Navigator.of(context);
    setState(() {
      _saving = true;
      _problem = null;
    });
    final String? problem;
    try {
      final said = await widget.save(pin);
      problem = said == null ? null : pinProblemText(l10n, said);
    } on Object {
      // Secure storage didn't answer, so the PIN is as it was.
      if (!mounted) return;
      setState(() {
        _saving = false;
        _first = null;
        _problem = l10n.pdevEncryptNoStorage;
      });
      return;
    }
    if (!mounted) return;
    if (problem == null) {
      nav.pop(true);
      return;
    }
    setState(() {
      _saving = false;
      _first = null;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final problem = _problem;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: _PinPage(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _first == null ? l10n.pinChoose : l10n.pinRepeat,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              l10n.pinProblemLength(pinMinLength, pinMaxLength),
              textAlign: TextAlign.center,
            ),
            Semantics(
              liveRegion: true,
              child: problem == null
                  ? const SizedBox(height: 8)
                  : Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        problem,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
            ),
            if (_saving)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            const SizedBox(height: 8),
            PinPad(
              enabled: !_saving,
              submitLabel: _first == null ? l10n.pinContinue : l10n.save,
              onSubmit: _typed,
            ),
          ],
        ),
      ),
    );
  }
}

/// Stands in for a screen that would give the cover away, such as backup or
/// the lock's own settings. It asks for the PIN, and only the real one
/// opens the screen. That also takes the cover down.
class CoverGate extends ConsumerWidget {
  const CoverGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(),
      body: _PinPage(
        child: PinCheckPane(
          title: l10n.pinCoverGateTitle,
          submitLabel: l10n.pinContinue,
          check: (pin) => checkRealPin(ref, pin),
          onMatch: (_) => ref.read(coverModeProvider.notifier).drop(),
        ),
      ),
    );
  }
}
