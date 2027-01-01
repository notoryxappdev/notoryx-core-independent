import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/demo.dart';
import '../app/radio_connector.dart';
import '../app/radios.dart';
import '../app/saved_radio.dart';
import '../app/troubleshooting.dart' show Trouble;
import 'appearance_screen.dart';
import 'backup_screen.dart';
import 'connect_parts.dart';
import 'connection_card.dart';
import 'connection_error_help.dart';
import 'connection_log_screen.dart';
import 'field_guide_screen.dart';
import '../l10n/l10n.dart';
import 'about_screen.dart';
import 'demo_layer.dart';
import 'radios_section.dart';
import 'setup_guide_screen.dart';
import 'wifi_connect_section.dart';
import 'troubleshooting_screen.dart';
import '../theme/core_palette.dart';
import '../widgets/core_widgets.dart';

/// The connection page: the radio in use or last used, and every way to
/// connect one. Can be opened at any time. Opening or leaving it changes
/// nothing about a connection that works.
class ConnectScreen extends ConsumerStatefulWidget {
  const ConnectScreen({this.wifi = false, super.key});

  /// Opens with the Wi-Fi part unfolded, for someone who chose that already.
  final bool wifi;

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
  Object? _scanError;

  /// Which of the other ways is unfolded.
  late String? _way = widget.wifi ? 'wifi' : null;

  /// While this page is open, no other radio takes the place of the one in
  /// use by itself: the person is choosing.
  late final _choosing = ref.read(choosingRadioProvider.notifier);

  @override
  void initState() {
    super.initState();
    // Not while the page is being built.
    scheduleMicrotask(() => _choosing.show(true));
    // Searching while a radio is in use can disturb it, so then only when
    // asked.
    if (_live(ref.read(connectionProvider))) return;
    _startScan();
    _refreshUsb();
  }

  @override
  void dispose() {
    _scan?.cancel();
    scheduleMicrotask(() => _choosing.show(false));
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
                _scanError = error;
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
    if (!mounted) return;
    setState(() {
      _usb = ports;
      // One that is plugged in is most likely what the person came for.
      if (ports.isNotEmpty) _way ??= 'usb';
    });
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
      _stopScan();
      return controller.switchTo(target);
    }
    _stopScan();
    controller.stopViewingSaved();
    await controller.connect(target);
  }

  /// A search still going on would disturb the connection being made.
  void _stopScan() {
    unawaited(_scan?.cancel());
    if (mounted) setState(() => _scanning = false);
  }

  void _toggleWay(String way) =>
      setState(() => _way = _way == way ? null : way);

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoConnectionPage();
    final state = ref.watch(connectionProvider);
    final connecting = state is Connecting;
    final l10n = context.l10n;
    final live = _live(state);
    final hasCard = live || ref.watch(savedRadioProvider).value != null;
    final error = switch (state) {
      Disconnected(:final error) || ViewingSaved(:final error) => error,
      _ => null,
    };
    final supportsUsb = ref.read(radioConnectorProvider).supportsUsb;

    final search = FilledButton.icon(
      key: const ValueKey('connect-search'),
      icon: const Icon(Icons.search),
      label: Text(_scanned ? l10n.scanAgain : l10n.connSearch),
      onPressed: connecting ? null : _startScan,
    );
    final top = switch (state) {
      // The card of the last radio says the same, and has its own way out.
      Connecting() when hasCard => const SizedBox.shrink(),
      Connecting(:final target) => SearchCard(
        active: true,
        title: l10n.connectingTo(target.label),
        button: OutlinedButton(
          key: const ValueKey('connect-cancel'),
          onPressed: () =>
              unawaited(ref.read(connectionProvider.notifier).disconnect()),
          child: Text(l10n.cancel),
        ),
      ),
      _ when _scanning => SearchCard(
        active: true,
        title: _ble.isEmpty
            ? l10n.lookingForRadios
            : l10n.uishRadiosFound(_ble.length),
        note: _ble.isEmpty ? l10n.uishKeepClose : l10n.uishTapToConnect,
        button: OutlinedButton(
          key: const ValueKey('connect-stop-search'),
          onPressed: _stopScan,
          child: Text(l10n.wifiStop),
        ),
      ),
      _ when _scanError != null => SearchCard(
        key: const ValueKey('connect-bluetooth-trouble'),
        active: false,
        icon: Icons.bluetooth_disabled,
        title: l10n.cantScanForRadios,
        note: scanProblemText(l10n, _scanError!),
        button: Column(
          spacing: Gap.sm,
          children: [
            ScanProblemActions(error: _scanError!, onRetry: _startScan),
            search,
          ],
        ),
      ),
      _ when !_scanned => SearchCard(
        active: false,
        title: live ? l10n.uishOtherRadio : l10n.uishFindRadio,
        note: live ? l10n.uishOtherRadioNote : null,
        button: search,
      ),
      _ when _ble.isEmpty => SearchCard(
        active: false,
        icon: Icons.bluetooth_disabled,
        title: l10n.noRadiosFound,
        button: search,
      ),
      _ => SearchCard(
        active: false,
        icon: Icons.bluetooth,
        title: l10n.uishRadiosFound(_ble.length),
        note: l10n.uishTapToConnect,
        button: search,
      ),
    };
    final ways = <WayTile>[
      if (supportsUsb)
        (
          id: 'usb',
          icon: Icons.usb,
          label: l10n.usbHeader,
          open: _way == 'usb',
          onTap: () => _toggleWay('usb'),
        ),
      (
        id: 'wifi',
        icon: Icons.wifi,
        label: l10n.wifiHeader,
        open: _way == 'wifi',
        onTap: () => _toggleWay('wifi'),
      ),
      if (ref.watch(demoOfferedProvider))
        (
          id: 'demo',
          icon: Icons.science_outlined,
          label: l10n.demoTry,
          open: null,
          onTap: () => ref.read(demoProvider.notifier).start(),
        ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(live ? context.l10n.connTitle : context.l10n.connectARadio),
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
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: EdgeInsets.only(
              top: 8,
              bottom: 24 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              if (!hasCard && error != null)
                _Trouble(message: connectionErrorText(l10n, error)),
              if (!hasCard)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ConnectionErrorHelp(
                    error: error,
                    onBluetoothOn: _startScan,
                  ),
                ),
              if (live) RadioConnectionCard(onConnect: _connect) else top,
              if (!live && hasCard) ...[
                if (!connecting) SectionLabel(l10n.uishLastRadio),
                RadioConnectionCard(onConnect: _connect),
              ],
              if (live) top,
              for (final radio in _ble)
                ListTile(
                  key: ValueKey('connect-found-${radio.deviceId}'),
                  leading: Icon(
                    radio.isMeshCore ? Icons.bluetooth : Icons.device_unknown,
                  ),
                  title: Text(radio.label),
                  subtitle: switch (radio.rssi) {
                    null => null,
                    final dBm => Text(NearbySignal.of(dBm).label(l10n)),
                  },
                  trailing: switch (radio.rssi) {
                    null => null,
                    final dBm => NearbySignalBars(NearbySignal.of(dBm)),
                  },
                  enabled: !connecting,
                  onTap: () => _connect(radio),
                ),
              if (_scanned &&
                  !_scanning &&
                  _ble.isEmpty &&
                  _scanError == null &&
                  !connecting)
                // An error above has the way to the checks already.
                _SearchTips(checks: error == null),
              if (_scanned || live)
                SwitchListTile(
                  title: Text(l10n.showAllBluetoothDevices),
                  subtitle: Text(l10n.forRadioNotShowing),
                  value: _showAll,
                  onChanged: connecting
                      ? null
                      : (value) {
                          setState(() => _showAll = value);
                          _startScan();
                        },
                ),
              const RadiosSection(),
              SectionLabel(l10n.uishOtherWays),
              WayTiles(ways),
              if (_way == 'usb' && supportsUsb) ...[
                _Header(
                  l10n.usbHeader,
                  trailing: TextButton(
                    onPressed: connecting ? null : _refreshUsb,
                    child: Text(l10n.refresh),
                  ),
                ),
                if (_usb.isEmpty)
                  ListTile(
                    leading: const Icon(Icons.usb_off),
                    title: Text(l10n.noUSBDevices),
                  ),
                for (final port in _usb)
                  ListTile(
                    leading: const Icon(Icons.usb),
                    title: Text(port.label),
                    enabled: !connecting,
                    onTap: () => _connect(port),
                  ),
              ],
              if (_way == 'wifi')
                WifiConnectSection(enabled: !connecting, onConnect: _connect),
              const SizedBox(height: Gap.lg),
              const _MoreChips(),
            ],
          ),
        ),
      ),
    );
  }
}

/// What to try when no radio was found.
class _SearchTips extends StatelessWidget {
  const _SearchTips({required this.checks});

  /// Whether to offer the checks for a radio that won't connect.
  final bool checks;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (icon, tip) in [
            (Icons.power_settings_new, l10n.checkTheRadioIsOnAnd),
            (Icons.social_distance_outlined, l10n.uishTipClose),
            (Icons.manage_search, l10n.uishTipAll),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Gap.md,
                children: [
                  Icon(icon, size: 20, color: CorePalette.of(context).muted),
                  Expanded(child: Text(tip)),
                ],
              ),
            ),
          if (checks)
            TextButton(
              key: const ValueKey('connect-trouble'),
              onPressed: () => openTrouble(context, Trouble.cannotConnect),
              child: Text(l10n.trblTitle),
            ),
        ],
      ),
    );
  }
}

/// Things that don't need a radio, out of the way of finding one.
class _MoreChips extends ConsumerWidget {
  const _MoreChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    void open(Widget page) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => page));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        children: [
          ActionChip(
            key: const ValueKey('connect-setup-guide'),
            avatar: const Icon(Icons.flag_outlined, size: 18),
            label: Text(l10n.setupTitle),
            onPressed: () => open(const SetupGuideScreen()),
          ),
          ActionChip(
            avatar: const Icon(Icons.menu_book_outlined, size: 18),
            label: Text(l10n.fieldGuide),
            onPressed: () => open(const FieldGuideScreen()),
          ),
          ActionChip(
            avatar: const Icon(Icons.palette_outlined, size: 18),
            label: Text(l10n.appearance),
            onPressed: () => open(const AppearanceScreen()),
          ),
          // Left out under the cover: it would ask for the PIN.
          if (!ref.watch(coverModeProvider))
            ActionChip(
              avatar: const Icon(Icons.backup_outlined, size: 18),
              label: Text(l10n.backupAndRestore),
              onPressed: () => open(const BackupScreen()),
            ),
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

/// Why connecting failed, with the way to the checks.
class _Trouble extends StatelessWidget {
  const _Trouble({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(message, style: TextStyle(color: scheme.onErrorContainer)),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed: () => openTrouble(context, Trouble.cannotConnect),
              child: Text(context.l10n.trblTitle),
            ),
          ),
        ],
      ),
    );
  }
}
