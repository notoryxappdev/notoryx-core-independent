import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_lock.dart';
import '../app/app_pin.dart';
import '../app/connection.dart' show connectionLogProvider;
import '../app/cover_mode.dart';
import '../app/db_encryption_control.dart';
import '../app/keep_alive.dart';
import '../app/quiet_call.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../widgets/core_widgets.dart';
import 'pin_pad.dart';
import 'quiet_call_screen.dart';
import 'safety_screen.dart';
import 'storage_way_out.dart';
import '../app/demo_mode.dart';
import 'connection_error_help.dart' show showErrorDetails;
import 'demo_gate.dart';
import 'demo_layer.dart' show demoNavigator;

/// Covers the app while it is locked, and asks to unlock at launch.
class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final lock = ref.read(appLockProvider.notifier);
    // The phone may have slept through a moment that was due.
    ref.read(quietCallProvider.notifier).catchUp();
    switch (state) {
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        lock.left();
      case AppLifecycleState.resumed:
        lock.returned();
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(appLockProvider);
    final covered = !lock.loaded || lock.locked;
    return Stack(
      fit: StackFit.expand,
      children: [
        BackStaysOnTop(
          covered: covered,
          child: ExcludeSemantics(excluding: covered, child: widget.child),
        ),
        if (!lock.loaded)
          ColoredBox(color: Theme.of(context).scaffoldBackgroundColor)
        else if (lock.locked)
          // Its own navigator, so SOS can open on top of the lock.
          HeroControllerScope.none(
            child: Navigator(
              key: _lockNavigator,
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => const _LockedScreen(),
              ),
            ),
          ),
      ],
    );
  }
}

/// The pages of the lock itself, for Back.
final _lockNavigator = GlobalKey<NavigatorState>();

/// Keeps Back away from the pages under the lock, and from those under the
/// demo. Goes above the app's navigator, which would otherwise be asked first
/// and close a page, or a search on one, that can't be seen.
class LockBackGuard extends ConsumerStatefulWidget {
  const LockBackGuard({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<LockBackGuard> createState() => _LockBackGuardState();
}

class _LockBackGuardState extends ConsumerState<LockBackGuard>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    // Before the navigator below does the same: the first one added is
    // asked first.
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<bool> didPopRoute() async {
    final lock = ref.read(appLockProvider);
    if (!lock.loaded || lock.locked) {
      await _lockNavigator.currentState?.maybePop();
      return true;
    }
    final demo = demoNavigator.currentState;
    if (demo == null) return false;
    // With nothing left to close in the demo, Back closes the app.
    if (!await demo.maybePop()) await SystemNavigator.pop();
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Swallows what a page that is [covered] says about Back, so Android
/// doesn't close the app past the page on top of it.
class BackStaysOnTop extends StatelessWidget {
  const BackStaysOnTop({required this.covered, required this.child, super.key});

  final bool covered;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      NotificationListener<NavigationNotification>(
        onNotification: (said) => covered && !said.canHandlePop,
        child: child,
      );
}

class _LockedScreen extends ConsumerStatefulWidget {
  const _LockedScreen();

  @override
  ConsumerState<_LockedScreen> createState() => _LockedScreenState();
}

class _LockedScreenState extends ConsumerState<_LockedScreen> {
  bool _failed = false;

  /// Whether the PIN couldn't be read for a try, nor when asked once more.
  bool _stuck = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  /// Asks the phone straight away, unless the PIN pad is what opens the
  /// lock. Someone made to unlock needs the chance to type a PIN first.
  Future<void> _start() async {
    final pin = await ref.read(appLockProvider.notifier).pinInUse();
    if (mounted && !pin) await _unlock();
  }

  Future<PinAnswer> _tryPin(String pin) async {
    final answer = await ref.read(appLockProvider.notifier).unlockWithPin(pin);
    if (!mounted) return answer;
    final pins = ref.read(appPinProvider.notifier);
    final stuck = pins.unreadable && await pins.hasPinNow() == null;
    if (mounted) setState(() => _stuck = stuck);
    return answer;
  }

  Future<void> _unlock() async {
    final ok = await ref.read(appLockProvider.notifier).unlock();
    if (mounted) setState(() => _failed = !ok);
  }

  /// Back leaves the app and stays locked. With a radio connected the app
  /// keeps running, so its alerts still come.
  void _leave() {
    final away = ref.read(holdsRadioProvider)
        ? ref.read(toBackgroundProvider)
        : null;
    unawaited(
      (away ?? SystemNavigator.pop)().catchError(
        (Object e) => ref.read(connectionLogProvider).add('leaving: $e'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final method = ref.watch(appLockProvider.select((l) => l.method));
    final pins = ref.watch(appPinProvider);
    final setup = pins.value;
    // PINs that can't be read keep the PIN pad: see [AppLock.pinInUse].
    final usesPin =
        method != LockMethod.phone && (setup?.hasPin ?? pins.hasError);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (left, _) {
        if (!left) _leave();
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_outline, size: 56),
                  const SizedBox(height: 16),
                  Text(
                    l10n.appLocked,
                    style: Theme.of(context).textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  if (_failed) ...[
                    const SizedBox(height: 8),
                    Text(
                      l10n.thatDidnTUnlockItTry,
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 24),
                  if (setup == null && !pins.hasError)
                    const SizedBox.shrink()
                  else if (usesPin)
                    PinCheckPane(
                      title: l10n.pinEnter,
                      submitLabel: l10n.unlock,
                      check: _tryPin,
                      // The lock has opened by then, and this screen is gone.
                      onMatch: (_) {},
                      onPhone: method == LockMethod.either ? _unlock : null,
                    )
                  else
                    FilledButton.icon(
                      icon: const Icon(Icons.fingerprint),
                      label: Text(l10n.unlock),
                      onPressed: _unlock,
                    ),
                  // Also where the phone may open it: one that has no lock
                  // of its own any more can't. The cover shows that the PIN
                  // could be read.
                  if (_stuck &&
                      method != LockMethod.phone &&
                      !ref.watch(coverModeProvider)) ...[
                    const SizedBox(height: 12),
                    TextButton(
                      key: const ValueKey('lock-way-out'),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const LockWayOutScreen(),
                        ),
                      ),
                      child: Text(l10n.pdevStartOver),
                    ),
                  ],
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.health_and_safety_outlined),
                    label: Text(l10n.sosAndCheckIns),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SafetyScreen(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _label(AppLocalizations l10n, Duration d) => d == Duration.zero
    ? l10n.lockRightAway
    : l10n.lockAfterMinutes(d.inMinutes);

/// Checks that the owner is the one changing the lock: by the app PIN when
/// one is set, or by the phone's unlock when the lock uses that. Gives how
/// it was shown, or null when it wasn't. With no lock and no PIN there is
/// nothing to check against yet, which counts as the phone.
Future<OwnerProof?> confirmOwner(BuildContext context, WidgetRef ref) async {
  final lock = ref.read(appLockProvider);
  final PinSetup setup;
  try {
    setup = await ref.read(appPinProvider.future);
  } on Object {
    // PINs that can't be read prove nothing, so nothing changes.
    return null;
  }
  if (!context.mounted) return null;
  if (setup.hasPin) {
    return Navigator.of(context).push<OwnerProof>(
      MaterialPageRoute(
        builder: (_) => ConfirmPinScreen(
          allowPhone: lock.enabled && lock.method != LockMethod.pin,
        ),
      ),
    );
  }
  if (!lock.enabled) return OwnerProof.phone;
  final messenger = ScaffoldMessenger.of(context);
  final l10n = context.l10n;
  final result = await ref.read(appLockProvider.notifier).askPhone();
  if (result == AuthResult.failed) {
    messenger.showSnackBar(
      SnackBar(content: Text(l10n.authFailedNothingChanged)),
    );
    return null;
  }
  return OwnerProof.phone;
}

/// The lock's on/off switch, how it opens, its timeout and the two PINs.
class AppLockSettingsScreen extends ConsumerWidget {
  const AppLockSettingsScreen({super.key});

  Future<void> _toggle(BuildContext context, WidgetRef ref, bool on) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final notifier = ref.read(appLockProvider.notifier);
    if (await notifier.pinInUse()) {
      if (!context.mounted) return;
      if (await confirmOwner(context, ref) == null) return;
      await notifier.apply(enabled: on);
      return;
    }
    final result = await notifier.setEnabled(on);
    final message = switch (result) {
      AuthResult.success => null,
      AuthResult.failed => l10n.authFailedNothingChanged,
      AuthResult.unavailable => on ? l10n.setScreenLockFirst : null,
    };
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    // These settings would show that there is a second PIN.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    final lock = ref.watch(appLockProvider);
    final setup = ref.watch(appPinProvider).value ?? const PinSetup();
    return Scaffold(
      appBar: AppBar(title: Text(l10n.appLock)),
      body: ListView(
        children: [
          SwitchListTile(
            title: Text(l10n.lockTheApp),
            subtitle: Text(l10n.pinLockSubtitle),
            value: lock.enabled,
            onChanged: (on) => _toggle(context, ref, on),
          ),
          if (lock.enabled)
            ListTile(
              title: Text(l10n.lockWhenAway),
              // Under the title, so a long choice fits at any text size.
              subtitle: DropdownButton<Duration>(
                isExpanded: true,
                value: lock.timeout,
                items: [
                  for (final d in appLockChoices)
                    DropdownMenuItem(value: d, child: Text(_label(l10n, d))),
                ],
                onChanged: (d) {
                  if (d != null) {
                    ref.read(appLockProvider.notifier).setTimeout(d);
                  }
                },
              ),
            ),
          if (lock.enabled)
            ListTile(
              key: const ValueKey('pin-lock-now'),
              leading: const Icon(Icons.lock_clock_outlined),
              title: Text(l10n.pinLockNow),
              onTap: () {
                Navigator.of(context).popUntil((route) => route.isFirst);
                ref.read(appLockProvider.notifier).lockNow();
              },
            ),
          SectionLabel(l10n.pinMethodTitle),
          _MethodTiles(lock: lock, hasPin: setup.hasPin),
          SectionLabel(l10n.pinAppPin),
          _PinTiles(setup: setup),
          SectionLabel(l10n.pinDuressTitle),
          _DuressTiles(setup: setup),
          const Divider(),
          if (databaseSetAside)
            ListTile(
              leading: Icon(Icons.warning_amber),
              title: Text(l10n.earlierChatHistoryCouldnTBe),
              subtitle: Text(l10n.pdevAsideWhy),
            ),
          const StorageResetTile(),
          const _EncryptHistoryTile(),
          Padding(
            padding: EdgeInsets.all(16),
            child: Text(l10n.whileLockedTheRadioStaysConnected),
          ),
        ],
      ),
    );
  }
}

/// The three ways to open the lock. The two with a PIN need one set first.
class _MethodTiles extends ConsumerWidget {
  const _MethodTiles({required this.lock, required this.hasPin});

  final AppLockState lock;
  final bool hasPin;

  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    LockMethod method,
  ) async {
    final shown = hasPin ? lock.method : LockMethod.phone;
    if (method == shown) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final notifier = ref.read(appLockProvider.notifier);
    OwnerProof? proof;
    if (lock.enabled) {
      proof = await confirmOwner(context, ref);
      if (proof == null) return;
    }
    // A method with the phone's unlock in it needs that to work here.
    if (method != LockMethod.pin && proof != OwnerProof.phone) {
      final result = await notifier.askPhone();
      if (result != AuthResult.success) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              result == AuthResult.unavailable
                  ? l10n.setScreenLockFirst
                  : l10n.authFailedNothingChanged,
            ),
          ),
        );
        return;
      }
    }
    await notifier.apply(method: method);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return RadioGroup<LockMethod>(
      groupValue: hasPin ? lock.method : LockMethod.phone,
      onChanged: (method) {
        if (method != null) _choose(context, ref, method);
      },
      child: Column(
        children: [
          RadioListTile<LockMethod>(
            key: const ValueKey('pin-method-phone'),
            value: LockMethod.phone,
            title: Text(l10n.pinMethodPhone),
            subtitle: Text(l10n.pinMethodPhoneHint),
          ),
          RadioListTile<LockMethod>(
            key: const ValueKey('pin-method-pin'),
            value: LockMethod.pin,
            enabled: hasPin,
            title: Text(l10n.pinAppPin),
            subtitle: Text(
              hasPin ? l10n.pinMethodPinHint : l10n.pinNeedsPinFirst,
            ),
          ),
          RadioListTile<LockMethod>(
            key: const ValueKey('pin-method-either'),
            value: LockMethod.either,
            enabled: hasPin,
            title: Text(l10n.pinMethodEither),
            subtitle: Text(
              hasPin ? l10n.pinMethodEitherHint : l10n.pinNeedsPinFirst,
            ),
          ),
        ],
      ),
    );
  }
}

/// Setting, changing and removing the app PIN.
class _PinTiles extends ConsumerWidget {
  const _PinTiles({required this.setup});

  final PinSetup setup;

  Future<void> _set(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final nav = Navigator.of(context);
    if (await confirmOwner(context, ref) == null) return;
    // While the second PIN calls for help, the two must stay far apart. That
    // can only be seen with both of them typed.
    String? other;
    if (setup.hasDuress && ref.read(quietCallProvider).on) {
      other = await nav.push<String>(askPinRoute(PinMatch.duress));
      if (other == null) return;
    }
    final saved = await nav.push<bool>(
      MaterialPageRoute(
        builder: (_) => NewPinScreen(
          title: setup.hasPin ? l10n.pinChange : l10n.pinSet,
          save: farFrom(other, ref.read(appPinProvider.notifier).setPin),
        ),
      ),
    );
    if (saved == true) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.pinSaved)));
    }
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    if (await confirmOwner(context, ref) == null) return;
    if (!context.mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.pinRemove),
        content: Text(l10n.pinRemoveBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.remove),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await ref.read(appPinProvider.notifier).removePin();
    await ref.read(appLockProvider.notifier).apply(method: LockMethod.phone);
    messenger.showSnackBar(SnackBar(content: Text(l10n.pinRemoved)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Column(
      children: [
        ListTile(
          key: const ValueKey('pin-set'),
          leading: const Icon(Icons.dialpad),
          title: Text(setup.hasPin ? l10n.pinChange : l10n.pinSet),
          subtitle: Text(
            setup.hasPin
                ? l10n.pinIsSet
                : l10n.pinSetHint(pinMinLength, pinMaxLength),
          ),
          onTap: () => _set(context, ref),
        ),
        if (setup.hasPin)
          ListTile(
            key: const ValueKey('pin-remove'),
            leading: const Icon(Icons.delete_outline),
            title: Text(l10n.pinRemove),
            onTap: () => _remove(context, ref),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text(
            l10n.pinWrongTriesNote(pinFreeTries, pinLongestWait.inMinutes),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(l10n.pinForgotNote),
        ),
      ],
    );
  }
}

/// The duress PIN: what it is for, what the cover hides, and setting it.
class _DuressTiles extends ConsumerWidget {
  const _DuressTiles({required this.setup});

  final PinSetup setup;

  Future<void> _set(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final nav = Navigator.of(context);
    String? other;
    if (setup.hasDuress && ref.read(quietCallProvider).on) {
      other = await nav.push<String>(askPinRoute(PinMatch.real));
      if (other == null) return;
    } else if (await confirmOwner(context, ref) == null) {
      return;
    }
    final saved = await nav.push<bool>(
      MaterialPageRoute(
        builder: (_) => NewPinScreen(
          title: setup.hasDuress ? l10n.pinDuressChange : l10n.pinDuressSet,
          save: farFrom(other, ref.read(appPinProvider.notifier).setDuress),
        ),
      ),
    );
    if (saved == true) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.pinDuressSaved)));
    }
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    if (await confirmOwner(context, ref) == null) return;
    await ref.read(appPinProvider.notifier).removeDuress();
    messenger.showSnackBar(SnackBar(content: Text(l10n.pinDuressRemoved)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(l10n.pinDuressExplain),
        ),
        ListTile(
          key: const ValueKey('pin-duress-set'),
          leading: const Icon(Icons.shield_outlined),
          enabled: setup.hasPin,
          title: Text(
            setup.hasDuress ? l10n.pinDuressChange : l10n.pinDuressSet,
          ),
          subtitle: Text(
            !setup.hasPin
                ? l10n.pinDuressNeedsPin
                : setup.hasDuress
                ? l10n.pinDuressIsSet
                : l10n.pinDuressSetHint,
          ),
          onTap: () => _set(context, ref),
        ),
        if (setup.hasDuress)
          ListTile(
            key: const ValueKey('pin-duress-remove'),
            leading: const Icon(Icons.delete_outline),
            title: Text(l10n.pinDuressRemove),
            onTap: () => _remove(context, ref),
          ),
        if (setup.hasDuress) const QuietCallTile(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(
            l10n.pinCoverHidesTitle,
            style: theme.textTheme.titleSmall,
          ),
        ),
        for (final line in [
          l10n.pinCoverHides1,
          l10n.pinCoverHides2,
          l10n.pinCoverHides3,
          l10n.pinCoverHides4,
          l10n.pinCoverHides5,
          l10n.pinCoverHides6,
          l10n.hpinCoverHidesSos,
        ])
          _Bullet(line),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            l10n.pinCoverShowsTitle,
            style: theme.textTheme.titleSmall,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(l10n.pinCoverShows),
        ),
      ],
    );
  }
}

/// One line of a list, with its mark.
class _Bullet extends StatelessWidget {
  const _Bullet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ExcludeSemantics(child: Text('•  ')),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

/// Encrypts chat history on this device, after saying what could go wrong.
class _EncryptHistoryTile extends ConsumerStatefulWidget {
  const _EncryptHistoryTile();

  @override
  ConsumerState<_EncryptHistoryTile> createState() =>
      _EncryptHistoryTileState();
}

class _EncryptHistoryTileState extends ConsumerState<_EncryptHistoryTile> {
  bool _working = false;

  Future<void> _change(bool on) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    if (on) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.encryptChatHistory),
          content: Text(context.l10n.theKeyStaysInThisDevice),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.encrypt),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    setState(() => _working = true);
    try {
      await ref.read(dbEncryptionProvider.notifier).set(on);
    } on DbEncryptionException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(switch (e.problem) {
            DbEncryptionProblem.noSecureStorage => l10n.pdevEncryptNoStorage,
            DbEncryptionProblem.notChanged => l10n.pdevEncryptFailed,
          }),
        ),
      );
    } on Object catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.pdevEncryptFailed),
          action: SnackBarAction(
            label: l10n.pdevDetails,
            onPressed: () {
              if (mounted) showErrorDetails(context, '$e');
            },
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final encrypted = ref.watch(dbEncryptionProvider).value;
    final failed = switch (ref.watch(dbEncryptionDefaultProvider).value) {
      EncryptionDefault.failed || EncryptionDefault.failedBefore => true,
      _ => false,
    };
    if (encrypted == null) {
      if (!failed) return const SizedBox.shrink();
      return ListTile(
        leading: const Icon(Icons.warning_amber),
        title: Text(l10n.encryptChatHistory2),
        subtitle: Text(l10n.pdevNotEncrypted),
      );
    }
    return SwitchListTile(
      title: Text(l10n.encryptChatHistory2),
      subtitle: Text(
        failed && !encrypted
            ? l10n.pdevNotEncrypted
            : l10n.protectsChatsStoredOnThisDevice,
      ),
      value: encrypted,
      onChanged: _working ? null : _change,
    );
  }
}
