import 'dart:async';

import 'package:flutter/material.dart' hide Radio;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/demo.dart';
import '../app/radio_connector.dart';
import '../app/saved_radio.dart';
import '../data/data.dart' show Radio;
import 'appearance_screen.dart';
import 'backup_screen.dart';
import 'connection_card.dart';
import 'connection_log_screen.dart';
import 'field_guide_screen.dart';
import '../l10n/l10n.dart';
import 'about_screen.dart';
import 'setup_guide_screen.dart';
import 'wifi_connect_section.dart';

/// The connection page: the radio in use or last used, and every way to
/// connect one. Can be opened at any time. Opening or leaving it changes
/// nothing about a connection that works.
class ConnectScreen extends ConsumerStatefulWidget {
  const ConnectScreen({super.key});

  @override
  ConsumerState<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends ConsumerState<ConnectScreen> {
  final _ble = <BleTarget>[];
  List<UsbTarget> _usb = const [];
  StreamSubscription<BleTarget>? _scan;
  bool _scanning = false;
  bool _showAll = false;

  /// Whether a Bluetooth search was started on this page.
  bool _scanned = false;
  String? _scanError;

  @override
  void initState() {
    super.initState();
    // Searching while a radio is in use can disturb it, so then only when
    // asked.
    if (_live(ref.read(connectionProvider))) return;
    _startScan();
    _refreshUsb();
  }

  @override
  void dispose() {
    _scan?.cancel();
    super.dispose();
  }

  static bool _live(RadioConnectionState state) =>
      state is Connected || state is Reconnecting;

  void _startScan() {
    _scan?.cancel();
    setState(() {
      _ble.clear();
      _scanning = true;
      _scanned = true;
      _scanError = null;
    });
    _scan = ref
        .read(radioConnectorProvider)
        .scanBluetooth(all: _showAll)
        .listen(
          (radio) {
            if (!mounted) return;
            setState(() {
              _ble.add(radio);
              // Radios first, then the strongest signal.
              _ble.sort((a, b) {
                if (a.isMeshCore != b.isMeshCore) return a.isMeshCore ? -1 : 1;
                return (b.rssi ?? -999).compareTo(a.rssi ?? -999);
              });
            });
          },
          onError: (Object error) {
            if (mounted) {
              setState(() {
                _scanError = '$error';
                _scanning = false;
              });
            }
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

  /// Connects to [target]. Asks first when that means letting go of the
  /// radio in use.
  Future<void> _connect(RadioTarget target) async {
    // This page may be gone by the time the old radio has been let go of.
    final controller = ref.read(connectionProvider.notifier);
    final state = ref.read(connectionProvider);
    if (_live(state)) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.connSwitchTitle(target.label)),
          content: Text(
            context.l10n.connSwitchBody(ref.read(radioNameProvider) ?? ''),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              key: const ValueKey('connection-switch-yes'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.connSwitch),
            ),
          ],
        ),
      );
      if (sure != true) return;
      await controller.disconnect();
    }
    unawaited(_scan?.cancel());
    if (mounted) setState(() => _scanning = false);
    controller.stopViewingSaved();
    await controller.connect(target);
  }

  /// What to say under a saved radio. Two radios can have the same name (a
  /// reset radio comes back with a new key), so those show which is which.
  String _savedDetail(Radio radio, List<Radio> saved) {
    if (saved.where((r) => r.name == radio.name).length < 2) {
      return context.l10n.readChatsContactsAndTheMap;
    }
    return context.l10n.savedRadioDetail(
      radio.publicKey.substring(0, 8),
      MaterialLocalizations.of(context).formatShortDate(
        DateTime.fromMillisecondsSinceEpoch(radio.lastConnectedAt),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(connectionProvider);
    final connecting = state is Connecting;
    final theme = Theme.of(context);
    final saved = ref.watch(savedRadiosProvider).value ?? const [];
    final hasCard =
        _live(state) || ref.watch(savedRadioProvider).value != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _live(state) ? context.l10n.connTitle : context.l10n.connectARadio,
        ),
        actions: [
          const ConnectionLogButton(),
          IconButton(
            tooltip: context.l10n.about,
            icon: const Icon(Icons.info_outline),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const AboutScreen()),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          if (!hasCard) ...[
            if (state
                case Disconnected(:final error?) || ViewingSaved(:final error?))
              _Banner(
                message: connectionErrorText(context.l10n, error),
                color: theme.colorScheme.errorContainer,
              ),
            if (state case Connecting(:final target))
              _Banner(
                message: context.l10n.connectingTo(target.label),
                color: theme.colorScheme.secondaryContainer,
                busy: true,
              ),
          ] else
            const RadioConnectionCard(),
          // The person's radios: for now, those with chats saved on this
          // phone. A list of several radios in use belongs here.
          for (final radio in saved.where(
            (r) =>
                !_live(state) &&
                (state is! ViewingSaved || state.radioKey != r.publicKey),
          ))
            ListTile(
              leading: const Icon(Icons.forum_outlined),
              title: Text(context.l10n.openSavedChats(radio.name)),
              subtitle: Text(_savedDetail(radio, saved)),
              enabled: !connecting,
              onTap: () {
                ref
                    .read(connectionProvider.notifier)
                    .viewSaved(
                      radioKey: radio.publicKey,
                      radioName: radio.name,
                    );
                Navigator.of(context).maybePop();
              },
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  key: const ValueKey('connect-setup-guide'),
                  avatar: const Icon(Icons.flag_outlined, size: 18),
                  label: Text(context.l10n.setupTitle),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SetupGuideScreen(),
                    ),
                  ),
                ),
                if (ref.watch(demoOfferedProvider))
                  ActionChip(
                    key: const ValueKey('connect-demo'),
                    avatar: const Icon(Icons.science_outlined, size: 18),
                    label: Text(context.l10n.demoTry),
                    onPressed: () => ref.read(demoProvider.notifier).start(),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.menu_book_outlined, size: 18),
                  label: Text(context.l10n.fieldGuide),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const FieldGuideScreen(),
                    ),
                  ),
                ),
                ActionChip(
                  avatar: const Icon(Icons.palette_outlined, size: 18),
                  label: Text(context.l10n.appearance),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AppearanceScreen(),
                    ),
                  ),
                ),
                // Left out under the cover: it would ask for the PIN.
                if (!ref.watch(coverModeProvider))
                  ActionChip(
                    avatar: const Icon(Icons.backup_outlined, size: 18),
                    label: Text(context.l10n.backupAndRestore),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const BackupScreen(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          _Header(
            context.l10n.bluetoothHeader,
            trailing: _scanning
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : TextButton(
                    onPressed: connecting ? null : _startScan,
                    child: Text(
                      _scanned
                          ? context.l10n.scanAgain
                          : context.l10n.connSearch,
                    ),
                  ),
          ),
          if (_scanError case final error?)
            ListTile(
              leading: const Icon(Icons.bluetooth_disabled),
              title: Text(context.l10n.cantScanForRadios),
              subtitle: Text(error),
            )
          else if (_ble.isEmpty && _scanned)
            ListTile(
              leading: const Icon(Icons.bluetooth_searching),
              title: Text(
                _scanning
                    ? context.l10n.lookingForRadios
                    : context.l10n.noRadiosFound,
              ),
              subtitle: _scanning
                  ? null
                  : Text(context.l10n.checkTheRadioIsOnAnd),
            ),
          for (final radio in _ble)
            ListTile(
              leading: Icon(
                radio.isMeshCore ? Icons.bluetooth : Icons.device_unknown,
              ),
              title: Text(radio.label),
              subtitle: radio.rssi == null ? null : Text('${radio.rssi} dBm'),
              enabled: !connecting,
              onTap: () => _connect(radio),
            ),
          SwitchListTile(
            title: Text(context.l10n.showAllBluetoothDevices),
            subtitle: Text(context.l10n.forRadioNotShowing),
            value: _showAll,
            onChanged: connecting
                ? null
                : (value) {
                    setState(() => _showAll = value);
                    _startScan();
                  },
          ),
          if (ref.read(radioConnectorProvider).supportsUsb) ...[
            _Header(
              context.l10n.usbHeader,
              trailing: TextButton(
                onPressed: connecting ? null : _refreshUsb,
                child: Text(context.l10n.refresh),
              ),
            ),
            if (_usb.isEmpty)
              ListTile(
                leading: Icon(Icons.usb_off),
                title: Text(context.l10n.noUSBDevices),
              ),
            for (final port in _usb)
              ListTile(
                leading: const Icon(Icons.usb),
                title: Text(port.label),
                enabled: !connecting,
                onTap: () => _connect(port),
              ),
          ],
          WifiConnectSection(enabled: !connecting, onConnect: _connect),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.title, {this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleSmall),
        ),
        ?trailing,
      ],
    ),
  );
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.message,
    required this.color,
    this.busy = false,
  });

  final String message;
  final Color color;
  final bool busy;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        if (busy) ...[
          const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(child: Text(message)),
      ],
    ),
  );
}
