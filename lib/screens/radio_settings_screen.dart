import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/backdrop.dart';
import '../widgets/choice_tile.dart';
import '../widgets/utf8_limit.dart';
import 'background_layer.dart';

import '../app/area_messages.dart' show areaOfferedProvider;
import '../app/battery_level.dart';
import '../app/refresh_rate.dart';
import '../app/cover_mode.dart';
import '../app/demo_mode.dart';
import '../app/connection.dart';
import '../app/radio_connector.dart';
import '../radio/radio.dart';
import 'area_screen.dart';
import 'radio_noise_screen.dart';
import 'radio_option_tiles.dart';
import 'battery_type_field.dart';
import 'bots_screen.dart';
import 'buzzer_tile.dart';
import 'app_lock_screen.dart';
import 'repeater_ids_screen.dart';
import 'region_tag_tile.dart';
import 'telemetry_screen.dart';
import 'about_screen.dart';
import 'appearance_screen.dart';
import '../app/channel_cleanup.dart';
import 'radio_console_screen.dart';
import 'fhss_screen.dart';
import 'backup_screen.dart';
import 'area_messages_screen.dart';
import 'hop_names_screen.dart';
import 'observer_reach_screen.dart';
import 'identity_key_screen.dart';
import 'filters_screen.dart';
import '../app/sentinel.dart';
import 'sentinel_screen.dart';
import 'setting_catalog.dart';
import 'settings_screen.dart';
import '../l10n/l10n.dart';
import 'node_journal_screen.dart';
import 'timeline_screen.dart';
import 'path_graph_screen.dart';
import 'repeater_test_screen.dart';
import 'mqtt_screen.dart';
import 'network_stats_tile.dart';
import 'sarneg/sarneg_ui.dart';
import 'ota_update_screen.dart';
import 'who_repeats_me_screen.dart';

/// Standard LoRa bandwidths the firmware accepts, in kHz.
const loraBandwidths = [
  7.8,
  10.4,
  15.6,
  20.8,
  31.25,
  41.7,
  62.5,
  125.0,
  250.0,
  500.0,
];

/// The connected radio's own settings: identity, LoRa, contact handling,
/// and device details. Every change is sent to the radio and the screen
/// shows the values the radio reports back.
class RadioSettingsScreen extends ConsumerStatefulWidget {
  const RadioSettingsScreen({super.key});

  @override
  ConsumerState<RadioSettingsScreen> createState() =>
      _RadioSettingsScreenState();
}

class _RadioSettingsScreenState extends ConsumerState<RadioSettingsScreen> {
  AutoAddConfig? _autoAdd;
  BatteryAndStorage? _battery;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadExtras());
  }

  Future<void> _loadExtras() async {
    final state = ref.read(connectionProvider);
    if (state is! Connected) return;
    try {
      final autoAdd = await state.sync.autoAddConfig();
      final battery = await state.sync.batteryAndStorage();
      if (mounted) {
        setState(() {
          _autoAdd = autoAdd;
          _battery = battery;
        });
      }
    } on RadioRequestException {
      // Shown as unknown.
    }
  }

  /// Sends [commands] and reports the outcome. True when the radio took them.
  Future<bool> _change(List<RadioCommand> commands, {String? done}) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    setState(() => _busy = true);
    try {
      await ref.read(connectionProvider.notifier).changeRadio(commands);
      if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
      return true;
    } on RadioAway {
      messenger.showSnackBar(SnackBar(content: Text(l10n.netNotDuringScan)));
    } on RadioRejected {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.theRadioRefusedThatSetting)),
      );
    } on RadioRequestException {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.theRadioDidNotAnswer)),
      );
    } on StateError {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.connectToTheRadioFirst)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    return false;
  }

  SetOtherParams _otherParams(
    SelfInfo self, {
    bool? manualAdd,
    int? locationPolicy,
    int? multiAcks,
    ({int base, int location, int environment})? telemetryModes,
  }) => SetOtherParams(
    manualAddContacts: manualAdd ?? self.manualAddContacts,
    telemetryModes: telemetryModes ?? self.telemetryModes,
    advertLocationPolicy: locationPolicy ?? self.advertLocationPolicy,
    multiAcks: multiAcks ?? self.multiAcks,
  );

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(connectionProvider);
    if (state is! Connected) return const _OfflineSettings();
    final self = state.radio.self;
    final device = state.radio.device;
    final contacts = ref.watch(contactsProvider(state.radio.key)).value ?? [];
    final channels = ref.watch(channelsProvider(state.radio.key)).value ?? [];
    final autoAdd = _autoAdd;
    final theme = Theme.of(context);

    return BackgroundLayer(
      scene: BackdropScene.more,
      themeOnly: true,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.l10n.radioSettings),
          bottom: _busy
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(2),
                  child: LinearProgressIndicator(minHeight: 2),
                )
              : null,
        ),
        body: AbsorbPointer(
          absorbing: _busy,
          child: ListView(
            children: withoutHidden(ref.watch(hiddenSettingsProvider), [
              _Section(context.l10n.sectionThisRadio),
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: Text(context.l10n.name),
                subtitle: Text(self.name),
                onTap: () async {
                  final name = await _askText(
                    context,
                    title: context.l10n.radioName,
                    initial: self.name,
                    maxBytes: 31,
                  );
                  if (name != null) await _change([SetAdvertName(name)]);
                },
              ),
              ListTile(
                leading: const Icon(Icons.place_outlined),
                title: Text(context.l10n.position),
                subtitle: Text(
                  self.latitude == null
                      ? context.l10n.notSet
                      : '${self.latitude!.toStringAsFixed(5)}, '
                            '${self.longitude!.toStringAsFixed(5)}',
                ),
                onTap: () async {
                  final position = await showDialog<(double, double)>(
                    context: context,
                    builder: (_) => _PositionDialog(
                      latitude: self.latitude,
                      longitude: self.longitude,
                    ),
                  );
                  if (position != null) {
                    await _change([
                      SetAdvertPosition(
                        latitude: position.$1,
                        longitude: position.$2,
                      ),
                    ]);
                  }
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.share_location_outlined),
                title: Text(context.l10n.sharePositionInAdverts),
                subtitle: Text(context.l10n.othersSeeWhereThisRadioIs),
                // Anything but 0 can put it in adverts.
                value: self.advertLocationPolicy != 0,
                onChanged: (on) =>
                    _change([_otherParams(self, locationPolicy: on ? 1 : 0)]),
              ),
              RadioGpsTiles(radioKey: state.radio.key, onChange: _change),
              const BuzzerTile(),

              _Section(context.l10n.sectionRadio),
              ListTile(
                leading: const Icon(Icons.settings_input_antenna),
                title: Text(context.l10n.transmitPower),
                subtitle: Text(
                  context.l10n.dbmMostThisRadioAllowsDBm(
                    self.txPowerDbm,
                    self.maxTxPowerDbm,
                  ),
                ),
                onTap: () async {
                  final dbm = await showDialog<int>(
                    context: context,
                    builder: (_) => _PowerDialog(
                      current: self.txPowerDbm,
                      max: self.maxTxPowerDbm,
                    ),
                  );
                  if (dbm != null) await _change([SetTxPower(dbm)]);
                },
              ),
              ListTile(
                leading: const Icon(Icons.graphic_eq),
                title: Text(context.l10n.loraSettings),
                subtitle: Text(_lora(self)),
                onTap: () async {
                  final changed = context.l10n.loraSettingsChanged;
                  final params = await showDialog<SetRadioParams>(
                    context: context,
                    builder: (_) => _LoraDialog(
                      self: self,
                      clientRepeat: device.clientRepeat,
                    ),
                  );
                  if (params != null) {
                    await _change([
                      await keepRepeatingIfAllowed(state.sync, params),
                    ], done: changed);
                  }
                },
              ),
              ListTile(
                key: const ValueKey('settings-local-mesh'),
                leading: const Icon(Icons.public),
                title: Text(context.l10n.localMeshSettings),
                subtitle: Text(context.l10n.useTheSettingsMostRadiosIn),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const AreaScreen()),
                ),
              ),
              if (device.clientRepeat case final repeating?)
                RepeatForOthersTile(
                  radio: state.radio,
                  repeating: repeating,
                  onChange: _change,
                ),
              if (device.pathHashBytes case final bytes?)
                PathIdSizeTile(
                  key: const ValueKey('settings-path-id-size'),
                  bytes: bytes,
                  onChange: _change,
                ),
              SwitchListTile(
                key: const ValueKey('settings-extra-receipts'),
                secondary: const Icon(Icons.done_all),
                title: Text(context.l10n.extraReceipts),
                subtitle: Text(context.l10n.extraReceiptsDetail),
                value: self.multiAcks > 0,
                onChanged: (on) =>
                    _change([_otherParams(self, multiAcks: on ? 1 : 0)]),
              ),

              _Section(context.l10n.sectionReadings),
              ReadingsTiles(
                modes: self.telemetryModes,
                onChanged: (modes) =>
                    _change([_otherParams(self, telemetryModes: modes)]),
              ),

              _Section(context.l10n.navContacts),
              SwitchListTile(
                secondary: const Icon(Icons.person_add_alt),
                title: Text(context.l10n.addNewNodesAutomatically),
                subtitle: Text(context.l10n.whenOffNewNodesWaitUnder),
                value: !self.manualAddContacts,
                onChanged: (on) =>
                    _change([_otherParams(self, manualAdd: !on)]),
              ),
              if (self.manualAddContacts && autoAdd != null) ...[
                for (final (flag, label) in [
                  (AutoAddConfig.companions, context.l10n.stillAddPeople),
                  (AutoAddConfig.repeaters, context.l10n.stillAddRepeaters),
                  (AutoAddConfig.roomServers, context.l10n.stillAddRooms),
                  (AutoAddConfig.sensors, context.l10n.stillAddSensors),
                  (
                    AutoAddConfig.replaceOldest,
                    context.l10n.whenFullReplaceOldest,
                  ),
                ])
                  SwitchListTile(
                    contentPadding: const EdgeInsets.only(left: 72, right: 16),
                    title: Text(label),
                    value: autoAdd.has(flag),
                    onChanged: (on) async {
                      final next = autoAdd.withFlag(flag, on);
                      await _change([SetAutoAddConfig(next)]);
                      setState(() => _autoAdd = next);
                    },
                  ),
                ChoiceTile<int>(
                  indent: true,
                  title: context.l10n.onlyNodesWithin,
                  value: autoAdd.maxHops.clamp(0, 8),
                  choices: {
                    0: context.l10n.anyDistance,
                    for (var h = 1; h <= 8; h++)
                      h: context.l10n.hopsLimit(h - 1),
                  },
                  onChanged: (hops) async {
                    final next = AutoAddConfig(
                      flags: autoAdd.flags,
                      maxHops: hops,
                    );
                    await _change([SetAutoAddConfig(next)]);
                    setState(() => _autoAdd = next);
                  },
                ),
              ],

              _Section(context.l10n.sectionAboutRadio),
              _Info(
                context.l10n.infoModel,
                device.manufacturer ?? context.l10n.unknownValue,
              ),
              _Info(
                context.l10n.infoFirmware,
                context.l10n.firmwareVersionText(
                  device.firmwareVersion ?? context.l10n.unknownValue,
                  device.firmwareVersionCode,
                ),
              ),
              if (device.buildDate case final date? when date.isNotEmpty)
                _Info(context.l10n.infoBuilt, date),
              if (state.target case BleTarget(:final deviceId)
                  when canUpdateFirmwareOverBle) ...[
                ListTile(
                  key: const ValueKey('settings-ota-update'),
                  leading: const Icon(Icons.system_update_alt),
                  title: Text(context.l10n.otaTitle),
                  subtitle: Text(context.l10n.otaSubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => OtaUpdateScreen(
                        deviceId: deviceId,
                        deviceName: state.target.label,
                        firmwareVersionCode: device.firmwareVersionCode,
                      ),
                    ),
                  ),
                ),
              ],
              _Info(
                context.l10n.infoCapacity,
                [
                  context.l10n.contactsOfMax(
                    contacts.length,
                    device.maxContacts ?? '?',
                  ),
                  context.l10n.channelsOfMax(
                    // Chats say there are none under the cover.
                    ref.watch(coverModeProvider) ? 0 : channels.length,
                    device.maxChannels ?? '?',
                  ),
                ].join('\n'),
              ),
              if (_battery case final battery?) ...[
                _Info(
                  context.l10n.infoBattery,
                  [
                    '${(battery.millivolts / 1000).toStringAsFixed(2)} V',
                    if (ref.watch(ownBatteryTypeProvider(state.radio.key)).value
                        case final type?)
                      if (batteryPercent(battery.millivolts / 1000, type)
                          case final percent?)
                        context.l10n.battPercent(percent),
                  ].join(' · '),
                ),
                OwnBatteryTypeTile(radioKey: state.radio.key),
                if (battery.usedKb != null && battery.totalKb != null)
                  _Info(
                    context.l10n.infoStorage,
                    context.l10n.storageUsed(battery.usedKb!, battery.totalKb!),
                  ),
              ],
              ListTile(
                leading: const Icon(Icons.sensors),
                title: Text(context.l10n.batteryAndSensorHistory),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => TelemetryScreen(
                      nodeKey: self.publicKey.hex,
                      name: self.name,
                      isSelf: true,
                    ),
                  ),
                ),
              ),
              if (!ref.watch(demoModeProvider))
                ListTile(
                  key: const ValueKey('settings-repeater-names'),
                  leading: const Icon(Icons.alt_route),
                  title: Text(context.l10n.repeaterNames),
                  subtitle: Text(context.l10n.repeaterNamesSubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const HopNamesScreen(),
                    ),
                  ),
                ),
              if (!ref.watch(demoModeProvider))
                ListTile(
                  key: const ValueKey('settings-observer-reach'),
                  leading: const Icon(Icons.cell_tower),
                  title: Text(context.l10n.observerReach),
                  subtitle: Text(context.l10n.observerReachSubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ObserverReachScreen(
                        nodeKey: self.publicKey.hex,
                        name: self.name,
                      ),
                    ),
                  ),
                ),
              if (ref.watch(areaOfferedProvider))
                ListTile(
                  key: const ValueKey('settings-area-messages'),
                  leading: const Icon(Icons.radar),
                  title: Text(context.l10n.areaMessages),
                  subtitle: Text(context.l10n.areaMessagesSubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const AreaMessagesScreen(),
                    ),
                  ),
                ),
              ListTile(
                key: const ValueKey('settings-identity-key'),
                leading: const Icon(Icons.key),
                title: Text(context.l10n.identityKey),
                subtitle: Text(context.l10n.identityKeySubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const IdentityKeyScreen(),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-backup'),
                leading: const Icon(Icons.backup_outlined),
                title: Text(context.l10n.backupAndRestore),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const BackupScreen()),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-filters'),
                leading: const Icon(Icons.filter_alt_outlined),
                title: Text(context.l10n.filterTitle),
                subtitle: Text(context.l10n.filterSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const FiltersScreen(),
                  ),
                ),
              ),
              if (!ref.watch(demoModeProvider))
                ListTile(
                  key: const ValueKey('settings-sentinel'),
                  leading: const Icon(Icons.shield_outlined),
                  title: Text(context.l10n.sntTitle),
                  subtitle: Text(context.l10n.sntToolSubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SentinelPage(
                        sentinel: ref.read(sentinelProvider),
                        selfKey: self.publicKey.hex,
                        selfName: self.name,
                      ),
                    ),
                  ),
                ),
              if (!ref.watch(demoModeProvider)) const NetworkStatsShareTile(),
              ListTile(
                key: const ValueKey('settings-about'),
                leading: const Icon(Icons.info_outline),
                title: Text(context.l10n.aboutThisApp),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const AboutScreen()),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-app-lock'),
                leading: const Icon(Icons.lock_outline),
                title: Text(context.l10n.appLock),
                subtitle: Text(context.l10n.fingerprintFaceOrScreenLock),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const AppLockSettingsScreen(),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-command-line'),
                leading: const Icon(Icons.terminal),
                title: Text(context.l10n.commandLine),
                subtitle: Text(context.l10n.yourRadioSConsoleAndWi),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RadioConsoleScreen(),
                  ),
                ),
              ),
              if (device.firmwareVersionCode >= cliMinVersionCode)
                ListTile(
                  key: const ValueKey('settings-fhss'),
                  leading: const Icon(Icons.shuffle),
                  title: Text(context.l10n.fhssTitle),
                  subtitle: Text(context.l10n.fhssSubtitle),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const FhssScreen()),
                  ),
                ),
              ListTile(
                key: const ValueKey('settings-mqtt'),
                leading: const Icon(Icons.hub_outlined),
                title: Text(context.l10n.mqttBridge),
                subtitle: Text(context.l10n.mqttBridgeSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const MqttScreen()),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-repeater-test'),
                leading: const Icon(Icons.cell_tower),
                title: Text(context.l10n.nearbyRepeaterTest),
                subtitle: Text(context.l10n.nearbyRepeaterTestSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RepeaterTestScreen(),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-path-graph'),
                leading: const Icon(Icons.account_tree_outlined),
                title: Text(context.l10n.pathGraph),
                subtitle: Text(context.l10n.pathGraphSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PathGraphScreen(),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-who-repeats-me'),
                leading: const Icon(Icons.cell_tower),
                title: Text(context.l10n.whoRepeatsMeTitle),
                subtitle: Text(context.l10n.whoRepeatsMeSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const WhoRepeatsMeScreen(),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-node-journal'),
                leading: const Icon(Icons.menu_book_outlined),
                title: Text(context.l10n.nodeJournal),
                subtitle: Text(context.l10n.nodeJournalSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const NodeJournalScreen(),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-timeline'),
                leading: const Icon(Icons.view_timeline_outlined),
                title: Text(context.l10n.timeline),
                subtitle: Text(context.l10n.timelineSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const TimelineScreen(),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-sarneg'),
                leading: const Icon(Icons.dialpad),
                title: Text(context.l10n.sarneg_title),
                subtitle: Text(context.l10n.sarneg_toolSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const SarnegScreen()),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-repeater-ids'),
                leading: const Icon(Icons.pin_outlined),
                title: Text(context.l10n.repeaterIDs),
                subtitle: Text(context.l10n.whoUsesAnIDAndWhich),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RepeaterIdsScreen(),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-auto-replies'),
                leading: const Icon(Icons.smart_toy_outlined),
                title: Text(context.l10n.autoReplies),
                subtitle: Text(context.l10n.botsAndAwayMessages),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const BotsScreen()),
                ),
              ),
              const ChannelCleanupTile(),
              const RegionTagTile(),
              const RefreshRateTile(),
              ListTile(
                key: const ValueKey('settings-appearance'),
                leading: const Icon(Icons.palette_outlined),
                title: Text(context.l10n.appearance),
                subtitle: Text(context.l10n.themeAndChatTextSize),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const AppearanceScreen(),
                  ),
                ),
              ),
              ListTile(
                key: const ValueKey('settings-noise-floor'),
                leading: const Icon(Icons.graphic_eq),
                title: Text(context.l10n.noiseFloorHistory),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RadioNoiseScreen(),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                child: OutlinedButton.icon(
                  icon: Icon(Icons.restart_alt, color: theme.colorScheme.error),
                  label: Text(context.l10n.rebootRadio),
                  onPressed: () async {
                    final sure = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: Text(context.l10n.rebootTheRadio),
                        content: Text(context.l10n.theRadioRestartsAndTheApp),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: Text(context.l10n.cancel),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: Text(context.l10n.reboot),
                          ),
                        ],
                      ),
                    );
                    if (sure == true) await state.sync.reboot();
                  },
                ),
              ),
              const RemainingSettings(shown: onLongPage),
            ]),
          ),
        ),
      ),
    );
  }

  static String _lora(SelfInfo s) {
    String trim(double v) =>
        v == v.roundToDouble() ? v.toStringAsFixed(0) : '$v';
    return '${s.frequencyMhz.toStringAsFixed(3)} MHz · BW ${trim(s.bandwidthKhz)} kHz'
        ' · SF${s.spreadingFactor} · CR 4/${s.codingRate}';
  }
}

/// Radio settings with no radio connected: the radio's own settings wait
/// for a connection, but everything kept on this device still opens.
class _OfflineSettings extends ConsumerWidget {
  const _OfflineSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    Widget open(
      String key,
      IconData icon,
      String title,
      String? subtitle,
      Widget Function() page,
    ) => ListTile(
      key: ValueKey('offline-$key'),
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () =>
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => page())),
    );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.radioSettings)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            children: withoutHidden(ref.watch(hiddenSettingsProvider), [
              ListTile(
                key: const ValueKey('offline-note'),
                leading: Icon(
                  Icons.link_off,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                title: Text(l10n.connectToTheRadioToChange),
              ),
              const Divider(),
              open(
                'appearance',
                Icons.palette_outlined,
                l10n.appearance,
                l10n.themeAndChatTextSize,
                () => const AppearanceScreen(),
              ),
              open(
                'sarneg',
                Icons.dialpad,
                l10n.sarneg_title,
                l10n.sarneg_toolSubtitle,
                () => const SarnegScreen(),
              ),
              open(
                'app-lock',
                Icons.lock_outline,
                l10n.appLock,
                l10n.fingerprintFaceOrScreenLock,
                () => const AppLockSettingsScreen(),
              ),
              open(
                'backup',
                Icons.backup_outlined,
                l10n.backupAndRestore,
                null,
                () => const BackupScreen(),
              ),
              open(
                'filters',
                Icons.filter_alt_outlined,
                l10n.filterTitle,
                l10n.filterSubtitle,
                () => const FiltersScreen(),
              ),
              open(
                'auto-replies',
                Icons.smart_toy_outlined,
                l10n.autoReplies,
                l10n.botsAndAwayMessages,
                () => const BotsScreen(),
              ),
              open(
                'node-journal',
                Icons.menu_book_outlined,
                l10n.nodeJournal,
                l10n.nodeJournalSubtitle,
                () => const NodeJournalScreen(),
              ),
              open(
                'timeline',
                Icons.view_timeline_outlined,
                l10n.timeline,
                l10n.timelineSubtitle,
                () => const TimelineScreen(),
              ),
              open(
                'path-graph',
                Icons.account_tree_outlined,
                l10n.pathGraph,
                l10n.pathGraphSubtitle,
                () => const PathGraphScreen(),
              ),
              open(
                'repeater-names',
                Icons.alt_route,
                l10n.repeaterNames,
                l10n.repeaterNamesSubtitle,
                () => const HopNamesScreen(),
              ),
              open(
                'repeater-ids',
                Icons.pin_outlined,
                l10n.repeaterIDs,
                l10n.whoUsesAnIDAndWhich,
                () => const RepeaterIdsScreen(),
              ),
              if (ref.watch(areaOfferedProvider))
                open(
                  'area-messages',
                  Icons.radar,
                  l10n.areaMessages,
                  l10n.areaMessagesSubtitle,
                  () => const AreaMessagesScreen(),
                ),
              const NetworkStatsShareTile(),
              open(
                'about',
                Icons.info_outline,
                l10n.aboutThisApp,
                null,
                () => const AboutScreen(),
              ),
              const RemainingSettings(shown: onLongPageOffline),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Text(title, style: Theme.of(context).textTheme.titleSmall),
  );
}

class _Info extends StatelessWidget {
  const _Info(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    // Side by side when they fit, one under the other when they don't.
    title: Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 16,
      children: [
        Text(label),
        Text(value, style: Theme.of(context).textTheme.bodyMedium),
      ],
    ),
  );
}

/// Asks for a short name, trimmed and cut to [maxBytes] of UTF-8.
Future<String?> _askText(
  BuildContext context, {
  required String title,
  required String initial,
  required int maxBytes,
}) => showDialog<String>(
  context: context,
  builder: (_) =>
      _NameDialog(title: title, initial: initial, maxBytes: maxBytes),
);

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.initial,
    required this.maxBytes,
  });

  final String title;
  final String initial;
  final int maxBytes;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final name = _controller.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      inputFormatters: [Utf8LimitFormatter(widget.maxBytes)],
      decoration: InputDecoration(labelText: context.l10n.name),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(onPressed: _save, child: Text(context.l10n.save)),
    ],
  );
}

class _PositionDialog extends StatefulWidget {
  const _PositionDialog({this.latitude, this.longitude});

  final double? latitude;
  final double? longitude;

  @override
  State<_PositionDialog> createState() => _PositionDialogState();
}

class _PositionDialogState extends State<_PositionDialog> {
  late final _lat = TextEditingController(
    text: widget.latitude?.toString() ?? '',
  );
  late final _lon = TextEditingController(
    text: widget.longitude?.toString() ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _lat.dispose();
    _lon.dispose();
    super.dispose();
  }

  void _save() {
    final lat = double.tryParse(_lat.text.trim());
    final lon = double.tryParse(_lon.text.trim());
    if (lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180) {
      setState(() => _error = context.l10n.decimalDegreesHint);
      return;
    }
    Navigator.pop(context, (lat, lon));
  }

  @override
  Widget build(BuildContext context) {
    const numbers = TextInputType.numberWithOptions(
      decimal: true,
      signed: true,
    );
    return AlertDialog(
      title: Text(context.l10n.radioPosition),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _lat,
            keyboardType: numbers,
            decoration: InputDecoration(
              labelText: context.l10n.latitude,
              hintText: '35.22709',
            ),
          ),
          TextField(
            controller: _lon,
            keyboardType: numbers,
            decoration: InputDecoration(
              labelText: context.l10n.longitude,
              hintText: '-80.84313',
            ),
          ),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(onPressed: _save, child: Text(context.l10n.save)),
      ],
    );
  }
}

class _PowerDialog extends StatefulWidget {
  const _PowerDialog({required this.current, required this.max});

  final int current;
  final int max;

  @override
  State<_PowerDialog> createState() => _PowerDialogState();
}

class _PowerDialogState extends State<_PowerDialog> {
  // The firmware accepts -9 dBm up to the radio's own maximum.
  static const _min = -9;
  late double _value = widget.current.clamp(_min, widget.max).toDouble();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.transmitPower),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          context.l10n.dbm3(_value.round()),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        Slider(
          min: _min.toDouble(),
          max: widget.max.toDouble(),
          divisions: widget.max - _min,
          value: _value,
          label: '${_value.round()} dBm',
          onChanged: (v) => setState(() => _value = v),
        ),
        Text(context.l10n.higherPowerReachesFurtherButUses),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _value.round()),
        child: Text(context.l10n.save),
      ),
    ],
  );
}

class _LoraDialog extends StatefulWidget {
  const _LoraDialog({required this.self, this.clientRepeat});

  final SelfInfo self;
  final bool? clientRepeat;

  @override
  State<_LoraDialog> createState() => _LoraDialogState();
}

class _LoraDialogState extends State<_LoraDialog> {
  late final _frequency = TextEditingController(
    text: widget.self.frequencyMhz.toStringAsFixed(3),
  );
  late double _bandwidth = loraBandwidths.firstWhere(
    (b) => (b - widget.self.bandwidthKhz).abs() < 0.1,
    orElse: () => 62.5,
  );
  late int _sf = widget.self.spreadingFactor.clamp(5, 12);
  late int _cr = widget.self.codingRate.clamp(5, 8);
  String? _error;

  @override
  void dispose() {
    _frequency.dispose();
    super.dispose();
  }

  void _save() {
    final mhz = double.tryParse(_frequency.text.trim());
    // The firmware's accepted range: 150 MHz to 2.5 GHz.
    if (mhz == null || mhz < 150 || mhz > 2500) {
      setState(() => _error = context.l10n.frequencyRange);
      return;
    }
    Navigator.pop(
      context,
      SetRadioParams(
        frequencyMhz: mhz,
        bandwidthKhz: _bandwidth,
        spreadingFactor: _sf,
        codingRate: _cr,
        clientRepeat: widget.clientRepeat,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.loraSettings),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.everyRadioYouTalkToMust),
          const SizedBox(height: 12),
          TextField(
            controller: _frequency,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: context.l10n.frequencyMHz),
          ),
          _picker<double>(context.l10n.bandwidth, _bandwidth, {
            for (final b in loraBandwidths) b: '$b kHz',
          }, (v) => setState(() => _bandwidth = v)),
          _picker<int>(context.l10n.spreadingFactor, _sf, {
            for (var i = 5; i <= 12; i++) i: 'SF$i',
          }, (v) => setState(() => _sf = v)),
          _picker<int>(context.l10n.codingRate, _cr, {
            for (var i = 5; i <= 8; i++) i: '4/$i',
          }, (v) => setState(() => _cr = v)),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(onPressed: _save, child: Text(context.l10n.apply)),
    ],
  );

  Widget _picker<T>(
    String label,
    T value,
    Map<T, String> options,
    ValueChanged<T> onChanged,
  ) => Row(
    children: [
      Expanded(child: Text(label)),
      DropdownButton<T>(
        value: value,
        items: [
          for (final e in options.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    ],
  );
}
