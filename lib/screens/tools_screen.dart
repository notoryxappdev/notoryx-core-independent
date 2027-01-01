import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/area_messages.dart' show areaOfferedProvider;
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/demo_mode.dart';
import '../app/getting_started.dart';
import '../app/radios.dart' show maxRadios;
import '../app/tools_shown.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/core_widgets.dart';
import '../widgets/search_box.dart';
import 'about_screen.dart';
import 'advert_reach_screen.dart';
import 'alerts_screen.dart';
import 'app_lock_screen.dart';
import 'appearance_screen.dart';
import 'area_messages_screen.dart';
import 'contacts_export_screen.dart';
import 'corridor_preview_screen.dart';
import 'node_import_screen.dart';
import 'signal_stats_screen.dart';
import 'typed_trace_screen.dart';
import 'area_screen.dart';
import 'background_layer.dart';
import 'backup_screen.dart';
import 'battery_watch_screen.dart';
import 'bots_screen.dart';
import 'channel_directory_screen.dart';
import 'checklists_screen.dart';
import 'communities_screen.dart';
import 'community_presets_screen.dart';
import 'connect_screen.dart';
import 'connection_log_screen.dart';
import 'coverage_page.dart';
import 'coverage_screen.dart';
import 'day_replay_screen.dart';
import 'diagnostics_screen.dart';
import 'fhss_screen.dart';
import 'field_guide_screen.dart';
import 'field_stats_screen.dart';
import 'filters_screen.dart';
import 'fleet_screen.dart';
import 'hop_names_screen.dart';
import 'identity_key_screen.dart';
import 'internet_use_screen.dart';
import 'line_of_sight_screen.dart';
import 'map_download_screen.dart';
import 'map_packs_screen.dart';
import 'mqtt_screen.dart';
import 'my_regions_screen.dart';
import 'network_scan_screen.dart';
import 'node_journal_screen.dart';
import 'packet_log_screen.dart';
import 'path_graph_screen.dart';
import 'places_screen.dart';
import 'quick_messages_screen.dart';
import 'radio_console_screen.dart';
import 'radio_noise_screen.dart';
import 'radio_settings_screen.dart';
import 'repeater_changes_screen.dart';
import 'repeater_ids_screen.dart';
import 'repeater_ota_screen.dart';
import 'radios_screen.dart';
import 'repeater_test_screen.dart';
import 'rules_screen.dart';
import 'safety_screen.dart';
import 'saved_logins_screen.dart';
import 'sarneg/sarneg_ui.dart';
import 'saved_networks_screen.dart';
import 'settings_screen.dart';
import 'scheduled_screen.dart';
import 'tak_screen.dart';
import 'team_setup_screen.dart';
import 'team_tracking_screen.dart';
import 'setup_guide_screen.dart';
import 'terrain_coverage_screen.dart';
import 'timeline_screen.dart';
import 'track_log_screen.dart';
import 'trails_screen.dart';
import 'trip_hub_screen.dart';
import 'troubleshooting_screen.dart';
import 'updates_screen.dart';
import 'wardrive_screen.dart';
import 'weather_warnings_screen.dart';
import 'whats_new_screen.dart';
import 'who_repeats_me_screen.dart';
import 'zone_alerts_screen.dart';

/// The groups the Tools page is split into, in the order shown.
enum ToolSection { messages, mapAndField, network, safety, privacy, app }

/// One tool on the Tools page.
class ToolEntry {
  const ToolEntry({
    required this.id,
    required this.section,
    required this.icon,
    required this.title,
    required this.page,
    this.subtitle,
    this.needsRadio = false,
    this.minFirmware,
    this.needsAreaLimits = false,
  });

  /// Stable name, used as the tile's key.
  final String id;
  final ToolSection section;
  final IconData icon;
  final String Function(AppLocalizations l10n) title;
  final String Function(AppLocalizations l10n)? subtitle;
  final Widget Function() page;

  /// Whether the tool only works with a radio connected.
  final bool needsRadio;

  /// The lowest firmware version code the tool works with. A tool with one
  /// is only listed while a radio at least that new is connected.
  final int? minFirmware;

  /// Whether the tool is only listed while a radio with corridor capable
  /// firmware is connected.
  final bool needsAreaLimits;

  /// Whether [query] (already lower-cased) appears in the title or subtitle.
  bool matches(AppLocalizations l10n, String query) =>
      query.isEmpty ||
      title(l10n).toLowerCase().contains(query) ||
      (subtitle?.call(l10n).toLowerCase().contains(query) ?? false);
}

/// Every tool the app has, so none is hidden behind another screen.
final List<ToolEntry> allTools = [
  // Messages
  ToolEntry(
    id: 'quick-messages',
    section: ToolSection.messages,
    icon: Icons.bolt_outlined,
    title: (l) => l.quickMessages,
    page: () => const QuickMessagesScreen(),
  ),
  ToolEntry(
    id: 'scheduled',
    section: ToolSection.messages,
    icon: Icons.schedule_send_outlined,
    title: (l) => l.scheduledMessages,
    page: () => const ScheduledScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'auto-replies',
    section: ToolSection.messages,
    icon: Icons.smart_toy_outlined,
    title: (l) => l.autoReplies,
    subtitle: (l) => l.botsAndAwayMessages,
    page: () => const BotsScreen(),
  ),
  ToolEntry(
    id: 'automation',
    section: ToolSection.messages,
    icon: Icons.auto_mode_outlined,
    title: (l) => l.ruleTitle,
    subtitle: (l) => l.ruleSubtitle,
    page: () => const RulesScreen(),
  ),
  ToolEntry(
    id: 'find-channels',
    section: ToolSection.messages,
    icon: Icons.travel_explore,
    title: (l) => l.findChannels,
    page: () => const ChannelDirectoryScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'sarneg',
    section: ToolSection.messages,
    icon: Icons.dialpad,
    title: (l) => l.sarneg_title,
    subtitle: (l) => l.sarneg_toolSubtitle,
    page: () => const SarnegScreen(),
  ),
  ToolEntry(
    id: 'area-messages',
    section: ToolSection.messages,
    icon: Icons.radar,
    title: (l) => l.areaMessages,
    subtitle: (l) => l.areaMessagesSubtitle,
    page: () => const AreaMessagesScreen(),
    needsAreaLimits: true,
  ),
  ToolEntry(
    id: 'filters',
    section: ToolSection.messages,
    icon: Icons.filter_alt_outlined,
    title: (l) => l.filterTitle,
    subtitle: (l) => l.filterSubtitle,
    page: () => const FiltersScreen(),
  ),
  ToolEntry(
    id: 'communities',
    section: ToolSection.messages,
    icon: Icons.diversity_3_outlined,
    title: (l) => l.communityTitle,
    subtitle: (l) => l.communitySubtitle,
    page: () => const CommunitiesScreen(),
    needsRadio: true,
  ),
  // Map and field
  ToolEntry(
    id: 'day-replay',
    section: ToolSection.mapAndField,
    icon: Icons.history_toggle_off,
    title: (l) => l.replayTitle,
    subtitle: (l) => l.replaySubtitle,
    page: () => const DayReplayScreen(),
  ),
  ToolEntry(
    id: 'map-packs',
    section: ToolSection.mapAndField,
    icon: Icons.layers_outlined,
    title: (l) => l.offlineMapPacks,
    page: () => const MapPacksScreen(),
  ),
  // Files on the phone, which browsers don't have.
  if (!kIsWeb) ...[
    ToolEntry(
      id: 'map-download',
      section: ToolSection.mapAndField,
      icon: Icons.download_outlined,
      title: (l) => l.mapdlTitle,
      subtitle: (l) => l.mapdlSubtitle,
      page: () => const MapDownloadScreen(),
    ),
    ToolEntry(
      id: 'trails',
      section: ToolSection.mapAndField,
      icon: Icons.hiking,
      title: (l) => l.trailTitle,
      subtitle: (l) => l.trailSubtitle,
      page: () => const TrailsScreen(),
    ),
  ],
  ToolEntry(
    id: 'track-log',
    section: ToolSection.mapAndField,
    icon: Icons.timeline,
    title: (l) => l.trackLog,
    page: () => const TrackLogScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'places',
    section: ToolSection.mapAndField,
    icon: Icons.place_outlined,
    title: (l) => l.placesTitle,
    page: () => const PlacesScreen(),
  ),
  ToolEntry(
    id: 'checklists',
    section: ToolSection.mapAndField,
    icon: Icons.checklist,
    title: (l) => l.checklistTitle,
    page: () => const ChecklistsScreen(),
  ),
  ToolEntry(
    id: 'zone-alerts',
    section: ToolSection.mapAndField,
    icon: Icons.fence_outlined,
    title: (l) => l.zoneAlerts,
    page: () => const ZoneAlertsScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'coverage-tools',
    section: ToolSection.mapAndField,
    icon: Icons.hexagon_outlined,
    title: (l) => l.covPageTitle,
    subtitle: (l) => l.covPageSubtitle,
    page: () => const CoveragePage(),
  ),
  ToolEntry(
    id: 'wardrive',
    section: ToolSection.mapAndField,
    icon: Icons.directions_car_outlined,
    title: (l) => l.wardrive,
    page: () => const WardriveScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'coverage',
    section: ToolSection.mapAndField,
    icon: Icons.map_outlined,
    title: (l) => l.coverage,
    page: () => const CoverageScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'terrain-coverage',
    section: ToolSection.mapAndField,
    icon: Icons.settings_input_antenna,
    title: (l) => l.terrainCovTitle,
    subtitle: (l) => l.terrainCovSubtitle,
    page: () => const TerrainCoverageScreen(),
  ),
  ToolEntry(
    id: 'line-of-sight',
    section: ToolSection.mapAndField,
    icon: Icons.terrain,
    title: (l) => l.lineOfSight,
    subtitle: (l) => l.losSubtitle,
    page: () => const LineOfSightScreen(),
  ),
  ToolEntry(
    id: 'field-guide',
    section: ToolSection.mapAndField,
    icon: Icons.menu_book_outlined,
    title: (l) => l.fieldGuide,
    subtitle: (l) => l.shortHelpThatWorksOffline,
    page: () => const FieldGuideScreen(),
  ),
  // Network and repeaters
  ToolEntry(
    id: 'radios',
    section: ToolSection.network,
    icon: Icons.settings_input_antenna,
    title: (l) => l.mradioTitle,
    subtitle: (l) => l.mradioSubtitle(maxRadios),
    page: () => const RadiosScreen(),
  ),
  ToolEntry(
    id: 'repeater-test',
    section: ToolSection.network,
    icon: Icons.cell_tower,
    title: (l) => l.nearbyRepeaterTest,
    subtitle: (l) => l.nearbyRepeaterTestSubtitle,
    page: () => const RepeaterTestScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'who-repeats-me',
    section: ToolSection.network,
    icon: Icons.alt_route,
    title: (l) => l.whoRepeatsMeTitle,
    subtitle: (l) => l.whoRepeatsMeSubtitle,
    page: () => const WhoRepeatsMeScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'advert-reach',
    section: ToolSection.network,
    icon: Icons.campaign_outlined,
    title: (l) => l.reachAdvertTitle,
    subtitle: (l) => l.reachAdvertSubtitle,
    page: () => const AdvertReachScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'network-scan',
    section: ToolSection.network,
    icon: Icons.wifi_find,
    title: (l) => l.networkScan,
    page: () => const NetworkScanScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'saved-networks',
    section: ToolSection.network,
    icon: Icons.bookmark_outline,
    title: (l) => l.netSaved,
    subtitle: (l) => l.netSavedSubtitle,
    page: () => const SavedNetworksScreen(),
  ),
  ToolEntry(
    id: 'repeater-changes',
    section: ToolSection.network,
    icon: Icons.notification_important_outlined,
    title: (l) => l.chgTitle,
    subtitle: (l) => l.chgSubtitle,
    page: () => const RepeaterChangesScreen(),
  ),
  ToolEntry(
    id: 'path-graph',
    section: ToolSection.network,
    icon: Icons.account_tree_outlined,
    title: (l) => l.pathGraph,
    subtitle: (l) => l.pathGraphSubtitle,
    page: () => const PathGraphScreen(),
  ),
  ToolEntry(
    id: 'typed-trace',
    section: ToolSection.network,
    icon: Icons.keyboard_alt_outlined,
    title: (l) => l.ttraceTitle,
    subtitle: (l) => l.ttraceSubtitle,
    page: () => const TypedTraceScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'corridor-preview',
    section: ToolSection.network,
    icon: Icons.linear_scale,
    title: (l) => l.corridorTitle,
    subtitle: (l) => l.corridorSubtitle,
    page: () => const CorridorPreviewScreen(),
    needsRadio: true,
    needsAreaLimits: true,
  ),
  ToolEntry(
    id: 'node-import',
    section: ToolSection.network,
    icon: Icons.file_download_outlined,
    title: (l) => l.nodeioImportTitle,
    subtitle: (l) => l.nodeioImportSubtitle,
    page: () => const NodeImportScreen(),
  ),
  if (!kIsWeb)
    ToolEntry(
      id: 'contacts-export',
      section: ToolSection.network,
      icon: Icons.file_upload_outlined,
      title: (l) => l.nodeioExportTitle,
      subtitle: (l) => l.nodeioExportSubtitle,
      page: () => const ContactsExportScreen(),
    ),
  ToolEntry(
    id: 'node-journal',
    section: ToolSection.network,
    icon: Icons.menu_book_outlined,
    title: (l) => l.nodeJournal,
    subtitle: (l) => l.nodeJournalSubtitle,
    page: () => const NodeJournalScreen(),
  ),
  ToolEntry(
    id: 'timeline',
    section: ToolSection.network,
    icon: Icons.view_timeline_outlined,
    title: (l) => l.timeline,
    subtitle: (l) => l.timelineSubtitle,
    page: () => const TimelineScreen(),
  ),
  ToolEntry(
    id: 'fleet',
    section: ToolSection.network,
    icon: Icons.cell_tower,
    title: (l) => l.fleetTitle,
    subtitle: (l) => l.fleetSubtitle,
    page: () => const FleetScreen(),
  ),
  ToolEntry(
    id: 'repeater-names',
    section: ToolSection.network,
    icon: Icons.alt_route,
    title: (l) => l.repeaterNames,
    subtitle: (l) => l.repeaterNamesSubtitle,
    page: () => const HopNamesScreen(),
  ),
  ToolEntry(
    id: 'repeater-ids',
    section: ToolSection.network,
    icon: Icons.pin_outlined,
    title: (l) => l.repeaterIDs,
    subtitle: (l) => l.whoUsesAnIDAndWhich,
    page: () => const RepeaterIdsScreen(),
  ),
  ToolEntry(
    id: 'my-regions',
    section: ToolSection.network,
    icon: Icons.place_outlined,
    title: (l) => l.rgnMyRegions,
    subtitle: (l) => l.rgnMyRegionsSubtitle,
    page: () => const MyRegionsScreen(),
  ),
  ToolEntry(
    id: 'repeater-update',
    section: ToolSection.network,
    icon: Icons.system_update_alt,
    title: (l) => l.rotaTitle,
    subtitle: (l) => l.rotaSubtitle,
    page: () => const RepeaterOtaScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'packets-heard',
    section: ToolSection.network,
    icon: Icons.podcasts,
    title: (l) => l.packetsHeard,
    page: () => const PacketLogScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'noise-floor',
    section: ToolSection.network,
    icon: Icons.graphic_eq,
    title: (l) => l.noiseFloorHistory,
    page: () => const RadioNoiseScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'field-stats',
    section: ToolSection.network,
    icon: Icons.query_stats,
    title: (l) => l.statFieldTitle,
    subtitle: (l) => l.statFieldSubtitle,
    page: () => const FieldStatsScreen(),
  ),
  ToolEntry(
    id: 'signal-stats',
    section: ToolSection.network,
    icon: Icons.signal_cellular_alt,
    title: (l) => l.statSignalTitle,
    subtitle: (l) => l.statSignalSubtitle,
    page: () => const SignalStatsScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'battery-watch',
    section: ToolSection.network,
    icon: Icons.battery_charging_full,
    title: (l) => l.battTitle,
    subtitle: (l) => l.battSubtitle,
    page: () => const BatteryWatchScreen(),
  ),
  ToolEntry(
    id: 'mqtt',
    section: ToolSection.network,
    icon: Icons.hub_outlined,
    title: (l) => l.mqttBridge,
    subtitle: (l) => l.mqttBridgeSubtitle,
    page: () => const MqttScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'tak',
    section: ToolSection.network,
    icon: Icons.share_location,
    title: (l) => l.takShare,
    subtitle: (l) => l.takShareSubtitle,
    page: () => const TakScreen(),
  ),
  ToolEntry(
    id: 'command-line',
    section: ToolSection.network,
    icon: Icons.terminal,
    title: (l) => l.commandLine,
    subtitle: (l) => l.yourRadioSConsoleAndWi,
    page: () => const RadioConsoleScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'fhss',
    section: ToolSection.network,
    icon: Icons.shuffle,
    title: (l) => l.fhssTitle,
    subtitle: (l) => l.fhssSubtitle,
    page: () => const FhssScreen(),
    needsRadio: true,
    minFirmware: cliMinVersionCode,
  ),
  ToolEntry(
    id: 'connection',
    section: ToolSection.network,
    icon: Icons.settings_input_antenna,
    title: (l) => l.connTitle,
    subtitle: (l) => l.connToolSubtitle,
    page: () => const ConnectScreen(),
  ),
  ToolEntry(
    id: 'setup-guide',
    section: ToolSection.network,
    icon: Icons.flag_outlined,
    title: (l) => l.setupTitle,
    subtitle: (l) => l.setupToolSubtitle,
    page: () => const SetupGuideScreen(),
  ),
  ToolEntry(
    id: 'connection-log',
    section: ToolSection.network,
    icon: Icons.receipt_long_outlined,
    title: (l) => l.connectionLog,
    page: () => const ConnectionLogScreen(),
  ),
  // Safety
  ToolEntry(
    id: 'safety',
    section: ToolSection.safety,
    icon: Icons.health_and_safety_outlined,
    title: (l) => l.safety,
    subtitle: (l) => l.safetyTooltip,
    page: () => const SafetyScreen(),
  ),
  ToolEntry(
    id: 'alerts',
    section: ToolSection.safety,
    icon: Icons.notifications_active_outlined,
    title: (l) => l.alertsTitle,
    subtitle: (l) => l.alertsSubtitle,
    page: () => const AlertsScreen(),
  ),
  ToolEntry(
    id: 'weather-warnings',
    section: ToolSection.safety,
    icon: Icons.thunderstorm_outlined,
    title: (l) => l.gautWarnTitle,
    subtitle: (l) => l.gautWarnSub,
    page: () => const WeatherWarningsScreen(),
  ),
  ToolEntry(
    id: 'trip',
    section: ToolSection.safety,
    icon: Icons.hiking,
    title: (l) => l.tripPlan,
    subtitle: (l) => l.tripToolSubtitle,
    page: () => const TripHubScreen(),
  ),
  ToolEntry(
    id: 'team-tracking',
    section: ToolSection.safety,
    icon: Icons.share_location,
    title: (l) => l.teamTrackingTitle,
    subtitle: (l) => l.teamTrackingSubtitle,
    page: () => const TeamTrackingScreen(),
  ),
  // Files and key work that browsers can't do.
  if (!kIsWeb)
    ToolEntry(
      id: 'team-setup',
      section: ToolSection.safety,
      icon: Icons.qr_code_2,
      title: (l) => l.teamSetupTitle,
      subtitle: (l) => l.teamSetupSubtitle,
      page: () => const TeamSetupScreen(),
    ),
  // Privacy and backup
  ToolEntry(
    id: 'app-lock',
    section: ToolSection.privacy,
    icon: Icons.lock_outline,
    title: (l) => l.appLock,
    subtitle: (l) => l.fingerprintFaceOrScreenLock,
    page: () => const AppLockSettingsScreen(),
  ),
  ToolEntry(
    id: 'backup',
    section: ToolSection.privacy,
    icon: Icons.backup_outlined,
    title: (l) => l.backupAndRestore,
    page: () => const BackupScreen(),
  ),
  ToolEntry(
    id: 'identity-key',
    section: ToolSection.privacy,
    icon: Icons.key,
    title: (l) => l.identityKey,
    subtitle: (l) => l.identityKeySubtitle,
    page: () => const IdentityKeyScreen(),
    needsRadio: true,
  ),
  ToolEntry(
    id: 'saved-logins',
    section: ToolSection.privacy,
    icon: Icons.password,
    title: (l) => l.rloginSavedTitle,
    subtitle: (l) => l.rloginSavedSubtitle,
    page: () => const SavedLoginsScreen(),
  ),
  // App
  ToolEntry(
    id: 'settings',
    section: ToolSection.app,
    icon: Icons.settings_outlined,
    title: (l) => l.setgTitle,
    page: () => const SettingsScreen(),
  ),
  ToolEntry(
    id: 'diagnostics',
    section: ToolSection.app,
    icon: Icons.monitor_heart_outlined,
    title: (l) => l.diagTitle,
    subtitle: (l) => l.diagNote,
    page: () => const DiagnosticsScreen(),
  ),
  ToolEntry(
    id: 'troubleshooting',
    section: ToolSection.app,
    icon: Icons.build_outlined,
    title: (l) => l.trblTitle,
    subtitle: (l) => l.trblNote,
    page: () => const TroubleshootingScreen(),
  ),
  ToolEntry(
    id: 'whats-new',
    section: ToolSection.app,
    icon: Icons.auto_awesome_outlined,
    title: (l) => l.newsTitle,
    page: () => const WhatsNewScreen(),
  ),
  ToolEntry(
    id: 'updates',
    section: ToolSection.app,
    icon: Icons.new_releases_outlined,
    title: (l) => l.newsUpdates,
    subtitle: (l) => l.newsUpdatesNote,
    page: () => const UpdatesScreen(),
  ),
  ToolEntry(
    id: 'privacy',
    section: ToolSection.app,
    icon: Icons.privacy_tip_outlined,
    title: (l) => l.coveragePrivacyTitle,
    subtitle: (l) => l.privNote,
    page: () => const InternetUseScreen(),
  ),
  ToolEntry(
    id: 'radio-settings',
    section: ToolSection.app,
    icon: Icons.tune,
    title: (l) => l.radioSettings,
    page: () => const RadioSettingsScreen(),
  ),
  ToolEntry(
    id: 'local-mesh',
    section: ToolSection.app,
    icon: Icons.public,
    title: (l) => l.localMeshSettings,
    subtitle: (l) => l.useTheSettingsMostRadiosIn,
    page: () => const AreaScreen(),
  ),
  ToolEntry(
    id: 'community-presets',
    section: ToolSection.app,
    icon: Icons.groups_outlined,
    title: (l) => l.communityPresets,
    page: () => const CommunityPresetsScreen(),
  ),
  ToolEntry(
    id: 'appearance',
    section: ToolSection.app,
    icon: Icons.palette_outlined,
    title: (l) => l.appearance,
    subtitle: (l) => l.themeAndChatTextSize,
    page: () => const AppearanceScreen(),
  ),
  ToolEntry(
    id: 'about',
    section: ToolSection.app,
    icon: Icons.info_outline,
    title: (l) => l.aboutThisApp,
    page: () => const AboutScreen(),
  ),
];

String toolSectionTitle(AppLocalizations l10n, ToolSection section) =>
    switch (section) {
      ToolSection.messages => l10n.toolsSectionMessages,
      ToolSection.mapAndField => l10n.toolsSectionMapAndField,
      ToolSection.network => l10n.toolsSectionNetwork,
      ToolSection.safety => l10n.safety,
      ToolSection.privacy => l10n.toolsSectionPrivacy,
      ToolSection.app => l10n.toolsSectionApp,
    };

/// Every tool in one place, as its own page.
class ToolsScreen extends StatelessWidget {
  const ToolsScreen({super.key});

  @override
  Widget build(BuildContext context) => BackgroundLayer(
    scene: BackdropScene.more,
    child: Scaffold(
      appBar: AppBar(title: Text(context.l10n.allTools)),
      body: const ToolsList(),
    ),
  );
}

/// Every tool, grouped, with a search box. The home screen's More tab and
/// [ToolsScreen] both show this.
class ToolsList extends ConsumerStatefulWidget {
  const ToolsList({super.key});

  @override
  ConsumerState<ToolsList> createState() => _ToolsListState();
}

class _ToolsListState extends ConsumerState<ToolsList> {
  var _search = TextEditingController();
  String _query = '';

  /// Whether the cover was up when this was last built.
  bool? _covered;

  /// What was typed on one side of the cover doesn't show on the other.
  void _atCover(bool up) {
    final before = _covered;
    _covered = up;
    if (before == null || before == up) return;
    final typed = _search;
    _search = TextEditingController();
    _query = '';
    // The box still uses it in this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => typed.dispose());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final connection = ref.watch(connectionProvider);
    final connected = connection is Connected;
    final int? firmware = switch (connection) {
      Connected(:final radio) => radio.device.firmwareVersionCode,
      _ => null,
    };
    final listHidden = ref.watch(gettingStartedProvider).value?.hidden ?? false;
    bool runsOn(ToolEntry t) => switch (t.minFirmware) {
      null => true,
      final min => firmware != null && firmware >= min,
    };
    final cover = ref.watch(coverModeProvider);
    _atCover(cover);
    final demo = ref.watch(demoModeProvider);
    final areaLimits = ref.watch(areaOfferedProvider);
    final usable = [
      for (final t in allTools)
        if (runsOn(t) &&
            (areaLimits || !t.needsAreaLimits) &&
            !(cover && coverHiddenTools.contains(t.id)) &&
            !(demo && demoHiddenTools.contains(t.id)))
          t,
    ];
    final all = ref.watch(showAllToolsProvider).value ?? false;
    // Settings has its own place at the top, until something is searched.
    final shown = [
      for (final t in usable)
        if (_query.isEmpty
            ? t.id != 'settings' && (all || commonTools.contains(t.id))
            : t.matches(l10n, _query))
          t,
    ];
    final rare = usable.where((t) => !commonTools.contains(t.id)).length;
    final found = {for (final t in shown) t.id};
    final settings = [
      if (_query.isNotEmpty)
        for (final s in ref.watch(usableSettingsProvider))
          if (!found.contains(s.id) && s.matches(l10n, _query)) s,
    ];
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          key: const ValueKey('tools-list'),
          padding: EdgeInsets.only(bottom: roomUnderList(context)),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: SearchBox(
                key: const ValueKey('tools-search'),
                controller: _search,
                onChanged: (v) =>
                    setState(() => _query = v.trim().toLowerCase()),
                label: l10n.uishSearchAll,
              ),
            ),
            if (_query.isEmpty)
              for (final tool in usable)
                if (tool.id == 'settings')
                  Padding(
                    padding: const EdgeInsets.only(top: Gap.sm),
                    child: _ToolTile(tool: tool, enabled: true),
                  ),
            if (shown.isEmpty && settings.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(l10n.noToolsMatch, textAlign: TextAlign.center),
              ),
            for (final section in ToolSection.values)
              if (shown.any((t) => t.section == section)) ...[
                SectionLabel(toolSectionTitle(l10n, section)),
                for (final tool in shown)
                  if (tool.section == section)
                    _ToolTile(
                      tool: tool,
                      enabled: connected || !tool.needsRadio,
                    ),
              ],
            if (settings.isNotEmpty) ...[
              SectionLabel(l10n.setgTitle),
              for (final s in settings) SettingRow(s, showGroup: true),
            ],
            if (_query.isEmpty && rare > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Gap.lg,
                  Gap.sm,
                  Gap.lg,
                  Gap.sm,
                ),
                child: OutlinedButton.icon(
                  key: const ValueKey('tools-show-all'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  icon: Icon(all ? Icons.unfold_less : Icons.unfold_more),
                  label: Text(
                    all ? l10n.uishFewerTools : l10n.uishMoreTools(rare),
                  ),
                  onPressed: () =>
                      ref.read(showAllToolsProvider.notifier).set(!all),
                ),
              ),
            if (listHidden && _query.isEmpty)
              ListTile(
                key: const ValueKey('tools-show-getting-started'),
                leading: const Icon(Icons.flag_outlined),
                title: Text(l10n.gsShowListAgain),
                onTap: () =>
                    ref.read(gettingStartedProvider.notifier).setHidden(false),
              ),
          ],
        ),
      ),
    );
  }
}

class _ToolTile extends StatelessWidget {
  const _ToolTile({required this.tool, required this.enabled});

  final ToolEntry tool;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final subtitle = enabled
        ? tool.subtitle?.call(l10n)
        : l10n.connectARadioToUseThis;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
      child: CoreTile(
        child: ListTile(
          key: ValueKey('tool-${tool.id}'),
          enabled: enabled,
          leading: Icon(tool.icon),
          title: Text(
            tool.title(l10n),
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
          ),
          subtitle: subtitle == null ? null : Text(subtitle),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => tool.page())),
        ),
      ),
    );
  }
}
