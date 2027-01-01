import 'package:flutter/material.dart';

import '../app/channel_cleanup.dart';
import '../app/open_at_new.dart';
import '../app/refresh_rate.dart';
import '../l10n/l10n.dart';
import 'alerts_screen.dart';
import 'appearance_screen.dart';
import 'bots_screen.dart';
import 'coordinates_view.dart';
import 'coverage_share_screen.dart';
import 'filters_screen.dart';
import 'gif_view.dart';
import 'map_view_screen.dart';
import 'message_options_screen.dart';
import 'network_stats_tile.dart';
import 'missed_posts_screen.dart';
import 'radio_settings_screen.dart';
import 'region_tag_tile.dart';
import 'safety_screen.dart';
import 'setting_spot.dart';
import 'tools_screen.dart';
import 'units_tiles.dart';

/// The groups on the Settings page, in the order shown.
enum SettingGroup {
  radio(Icons.settings_input_antenna),
  chats(Icons.forum_outlined),
  location(Icons.share_location),
  alerts(Icons.notifications_outlined),
  look(Icons.palette_outlined),
  backup(Icons.backup_outlined),
  diagnostics(Icons.monitor_heart_outlined);

  const SettingGroup(this.icon);

  final IconData icon;

  String title(AppLocalizations l10n) => switch (this) {
    radio => l10n.setgRadioNode,
    chats => l10n.setgChats,
    location => l10n.setgLocation,
    alerts => l10n.setgAlerts,
    look => l10n.setgLook,
    backup => l10n.setgBackup,
    diagnostics => l10n.diagTitle,
  };
}

/// One setting. It is either a tile that changes the setting right there, a
/// page of its own, or a row on a longer page, which then opens at it.
final class SettingEntry {
  /// A page with several settings, or one of its own.
  const SettingEntry.page(
    this.id,
    this.group,
    this.icon,
    this.title,
    this.page, {
    this.subtitle,
    this.needsRadio = false,
    this.minFirmware,
    this.needsAreaLimits = false,
  }) : tile = null,
       isRow = false;

  /// A row called [title] on [page].
  const SettingEntry.row(
    this.id,
    this.group,
    this.icon,
    this.title,
    this.page, {
    this.needsRadio = false,
  }) : tile = null,
       subtitle = null,
       minFirmware = null,
       needsAreaLimits = false,
       isRow = true;

  /// A tile that works by itself wherever it is shown.
  const SettingEntry.tile(this.id, this.group, this.title, this.tile)
    : icon = Icons.tune,
      page = null,
      subtitle = null,
      needsRadio = false,
      minFirmware = null,
      needsAreaLimits = false,
      isRow = false;

  /// The page of tool [id], with the name, icon and needs it has on the
  /// Tools page.
  factory SettingEntry.tool(String id, SettingGroup group) {
    final t = allTools.firstWhere((t) => t.id == id);
    return SettingEntry.page(
      id,
      group,
      t.icon,
      t.title,
      t.page,
      subtitle: t.subtitle,
      needsRadio: t.needsRadio,
      minFirmware: t.minFirmware,
      needsAreaLimits: t.needsAreaLimits,
    );
  }

  /// Stable name, used as the row's key. A tool's id is the same as on the
  /// Tools page, which is how the cover knows what to leave out.
  final String id;
  final SettingGroup group;
  final IconData icon;
  final String Function(AppLocalizations) title;
  final String Function(AppLocalizations)? subtitle;
  final Widget Function()? page;
  final Widget? tile;
  final bool isRow;
  final bool needsRadio;
  final int? minFirmware;
  final bool needsAreaLimits;

  /// Whether every word of [query], in lower case, is in its texts or the
  /// name of its group.
  bool matches(AppLocalizations l10n, String query) {
    final text = [
      title(l10n),
      subtitle?.call(l10n) ?? '',
      group.title(l10n),
    ].join(' ').toLowerCase();
    return query.split(RegExp(r'\s+')).every(text.contains);
  }

  /// Opens it, at the right place on its page.
  void open(BuildContext context) {
    final page = this.page;
    if (page == null) return;
    final title = this.title(context.l10n);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            isRow ? SettingSpot(title: title, child: page()) : page(),
      ),
    );
  }
}

Widget _radioPage() => const RadioSettingsScreen();

/// Every setting the groups and the search know. To add one, add a line to
/// its group here; nothing else needs to change. Leave it out of
/// [onLongPage] unless you also put it on the long page by hand.
final List<SettingEntry> allSettings = [
  // Radio and node
  SettingEntry.row(
    'name',
    SettingGroup.radio,
    Icons.badge_outlined,
    (l) => l.name,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.tool('local-mesh', SettingGroup.radio),
  SettingEntry.row(
    'lora',
    SettingGroup.radio,
    Icons.tune,
    (l) => l.loraSettings,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.row(
    'power',
    SettingGroup.radio,
    Icons.bolt_outlined,
    (l) => l.transmitPower,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.tool('community-presets', SettingGroup.radio),
  SettingEntry.row(
    'repeat',
    SettingGroup.radio,
    Icons.repeat,
    (l) => l.repeatForOthers,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.row(
    'path-id-size',
    SettingGroup.radio,
    Icons.pin_outlined,
    (l) => l.pathIdSize,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.row(
    'extra-receipts',
    SettingGroup.radio,
    Icons.done_all,
    (l) => l.extraReceipts,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.row(
    'add-nodes',
    SettingGroup.radio,
    Icons.person_add_alt,
    (l) => l.addNewNodesAutomatically,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.tool('fhss', SettingGroup.radio),
  SettingEntry.tool('command-line', SettingGroup.radio),
  SettingEntry.tool('repeater-names', SettingGroup.radio),
  SettingEntry.tool('saved-logins', SettingGroup.radio),
  SettingEntry.tool('identity-key', SettingGroup.radio),
  SettingEntry.row(
    'reboot',
    SettingGroup.radio,
    Icons.restart_alt,
    (l) => l.rebootRadio,
    _radioPage,
    needsRadio: true,
  ),
  // Chats and messages
  SettingEntry.tool('filters', SettingGroup.chats),
  SettingEntry.row(
    'repeated-posts',
    SettingGroup.chats,
    Icons.content_copy_outlined,
    (l) => l.hideRepeatedChannelPosts,
    () => const FiltersScreen(),
  ),
  SettingEntry.row(
    'filter-crowds',
    SettingGroup.chats,
    Icons.groups_outlined,
    (l) => l.clangCrowds,
    () => const FiltersScreen(),
  ),
  SettingEntry.row(
    'filter-runs',
    SettingGroup.chats,
    Icons.repeat_on_outlined,
    (l) => l.clangRuns,
    () => const FiltersScreen(),
  ),
  SettingEntry.page(
    'message-options',
    SettingGroup.chats,
    Icons.forward_to_inbox_outlined,
    (l) => l.clangMsgOptions,
    () => const MessageOptionsScreen(),
    subtitle: (l) => l.clangMsgOptionsDetail,
  ),
  SettingEntry.row(
    'tries-route',
    SettingGroup.chats,
    Icons.route_outlined,
    (l) => l.clangTriesRoute,
    () => const MessageOptionsScreen(),
  ),
  SettingEntry.row(
    'tries-flood',
    SettingGroup.chats,
    Icons.cell_tower,
    (l) => l.clangTriesFlood,
    () => const MessageOptionsScreen(),
  ),
  SettingEntry.row(
    'read-new',
    SettingGroup.chats,
    Icons.record_voice_over_outlined,
    (l) => l.clangRead,
    () => const MessageOptionsScreen(),
  ),
  SettingEntry.row(
    'translate-read',
    SettingGroup.chats,
    Icons.translate,
    (l) => l.clangTrRead,
    () => const MessageOptionsScreen(),
  ),
  SettingEntry.row(
    'translate-write',
    SettingGroup.chats,
    Icons.edit_note,
    (l) => l.clangTrWrite,
    () => const MessageOptionsScreen(),
  ),
  SettingEntry.tile(
    'channel-cleanup',
    SettingGroup.chats,
    (l) => l.keepChannelMessages,
    const ChannelCleanupTile(),
  ),
  SettingEntry.tile(
    'open-at-new',
    SettingGroup.chats,
    (l) => l.cviewOpenAtNew,
    const OpenAtNewTile(),
  ),
  SettingEntry.tile(
    'region-tag',
    SettingGroup.chats,
    (l) => l.channelPostRegion,
    const RegionTagTile(),
  ),
  SettingEntry.tool('area-messages', SettingGroup.chats),
  SettingEntry.tool('quick-messages', SettingGroup.chats),
  SettingEntry.tool('auto-replies', SettingGroup.chats),
  SettingEntry.row(
    'bot-commands',
    SettingGroup.chats,
    Icons.terminal,
    (l) => l.botCommandsTitle,
    () => const BotsScreen(),
  ),
  SettingEntry.row(
    'link-previews',
    SettingGroup.chats,
    Icons.link,
    (l) => l.linkPreviewsAuto,
    () => const AppearanceScreen(),
  ),
  SettingEntry.tile(
    'gifs',
    SettingGroup.chats,
    (l) => l.gifShow,
    const GifTile(),
  ),
  SettingEntry.row(
    'sign-all',
    SettingGroup.chats,
    Icons.draw_outlined,
    (l) => l.signAllTitle,
    () => const SafetyScreen(),
  ),
  SettingEntry.tool('sarneg', SettingGroup.chats),
  // Location and sharing
  SettingEntry.row(
    'position',
    SettingGroup.location,
    Icons.place_outlined,
    (l) => l.position,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.row(
    'share-position',
    SettingGroup.location,
    Icons.share_location,
    (l) => l.sharePositionInAdverts,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.row(
    'radio-gps',
    SettingGroup.location,
    Icons.satellite_alt_outlined,
    (l) => l.radioGps,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.row(
    'gps-advert',
    SettingGroup.location,
    Icons.cell_tower,
    (l) => l.gautGpsAdvert,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.row(
    'readings',
    SettingGroup.location,
    Icons.visibility_outlined,
    (l) => l.sectionReadings,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.tile(
    'coordinates',
    SettingGroup.location,
    (l) => l.gridTitle,
    const CoordinateFormatTile(),
  ),
  SettingEntry.tool('tak', SettingGroup.location),
  SettingEntry.tool('mqtt', SettingGroup.location),
  SettingEntry.page(
    'coverage-share',
    SettingGroup.location,
    Icons.hexagon_outlined,
    (l) => l.coverageShareTitle,
    () => const CoverageShareScreen(),
  ),
  SettingEntry.tile(
    'network-stats',
    SettingGroup.location,
    (l) => l.networkStatsShare,
    const NetworkStatsShareTile(),
  ),
  SettingEntry.row(
    'observer-reach',
    SettingGroup.location,
    Icons.hearing,
    (l) => l.observerReach,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.page(
    'missed-posts',
    SettingGroup.location,
    Icons.cloud_download_outlined,
    (l) => l.cmsgMissedTitle,
    () => const MissedPostsScreen(),
  ),
  SettingEntry.row(
    'moderation',
    SettingGroup.location,
    Icons.shield_outlined,
    (l) => l.sntTitle,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.page(
    'map-view',
    SettingGroup.location,
    Icons.map_outlined,
    (l) => l.gmapViewTitle,
    () => const MapViewScreen(),
  ),
  SettingEntry.tool('map-packs', SettingGroup.location),
  SettingEntry.tool('map-download', SettingGroup.location),
  SettingEntry.tool('privacy', SettingGroup.location),
  // Notifications and battery
  SettingEntry.tool('alerts', SettingGroup.alerts),
  SettingEntry.row(
    'alerts-direct',
    SettingGroup.alerts,
    Icons.chat_bubble_outline,
    (l) => l.clangAlertDirect,
    () => const AlertsScreen(),
  ),
  SettingEntry.row(
    'alerts-channels',
    SettingGroup.alerts,
    Icons.tag,
    (l) => l.clangAlertChannels,
    () => const AlertsScreen(),
  ),
  SettingEntry.row(
    'alerts-shows',
    SettingGroup.alerts,
    Icons.visibility_outlined,
    (l) => l.clangShows,
    () => const AlertsScreen(),
  ),
  SettingEntry.row(
    'busy-channels',
    SettingGroup.alerts,
    Icons.summarize_outlined,
    (l) => l.notifyBusy,
    () => const AlertsScreen(),
  ),
  SettingEntry.tool('safety', SettingGroup.alerts),
  SettingEntry.row(
    'relay-sos',
    SettingGroup.alerts,
    Icons.sos,
    (l) => l.relaySosTitle,
    () => const SafetyScreen(),
  ),
  SettingEntry.tool('zone-alerts', SettingGroup.alerts),
  SettingEntry.tool('battery-watch', SettingGroup.alerts),
  SettingEntry.tool('weather-warnings', SettingGroup.alerts),
  SettingEntry.tool('repeater-changes', SettingGroup.alerts),
  SettingEntry.tile(
    'refresh-rate',
    SettingGroup.alerts,
    (l) => l.refreshRate,
    const RefreshRateTile(),
  ),
  // Appearance and language
  SettingEntry.tool('appearance', SettingGroup.look),
  SettingEntry.row(
    'language',
    SettingGroup.look,
    Icons.language,
    (l) => l.language,
    () => const AppearanceScreen(),
  ),
  SettingEntry.row(
    'text-size',
    SettingGroup.look,
    Icons.format_size,
    (l) => l.chatTextSize,
    () => const AppearanceScreen(),
  ),
  SettingEntry.row(
    'background',
    SettingGroup.look,
    Icons.wallpaper,
    (l) => l.background,
    () => const AppearanceScreen(),
  ),
  SettingEntry.row(
    'stale-after',
    SettingGroup.look,
    Icons.hourglass_bottom,
    (l) => l.staleAfterSetting,
    () => const AppearanceScreen(),
  ),
  SettingEntry.tile(
    'distance-unit',
    SettingGroup.look,
    (l) => l.gshrUnits,
    const DistanceUnitTile(),
  ),
  SettingEntry.tile(
    'temperature-unit',
    SettingGroup.look,
    (l) => l.gshrTemperature,
    const TemperatureUnitTile(),
  ),
  // Backup and export
  SettingEntry.tool('backup', SettingGroup.backup),
  SettingEntry.tool('app-lock', SettingGroup.backup),
  SettingEntry.tool('contacts-export', SettingGroup.backup),
  // Diagnostics
  SettingEntry.tool('diagnostics', SettingGroup.diagnostics),
  SettingEntry.tool('troubleshooting', SettingGroup.diagnostics),
  SettingEntry.tool('updates', SettingGroup.diagnostics),
  SettingEntry.tool('connection-log', SettingGroup.diagnostics),
  SettingEntry.tool('packets-heard', SettingGroup.diagnostics),
  SettingEntry.tool('noise-floor', SettingGroup.diagnostics),
  SettingEntry.row(
    'battery-history',
    SettingGroup.diagnostics,
    Icons.show_chart,
    (l) => l.batteryAndSensorHistory,
    _radioPage,
    needsRadio: true,
  ),
  SettingEntry.tool('repeater-test', SettingGroup.diagnostics),
  SettingEntry.tool('who-repeats-me', SettingGroup.diagnostics),
];

/// What the long page shows by hand with a radio connected, and without.
/// It lists everything else at its end, so nothing can be missing from it.
const onLongPage = {
  'local-mesh',
  'fhss',
  'command-line',
  'repeater-names',
  'identity-key',
  'filters',
  'channel-cleanup',
  'region-tag',
  'area-messages',
  'auto-replies',
  'sarneg',
  'mqtt',
  'network-stats',
  'refresh-rate',
  'appearance',
  'backup',
  'app-lock',
  'noise-floor',
  'repeater-test',
  'who-repeats-me',
};
const onLongPageOffline = {
  'repeater-names',
  'filters',
  'area-messages',
  'auto-replies',
  'sarneg',
  'network-stats',
  'appearance',
  'backup',
  'app-lock',
};
