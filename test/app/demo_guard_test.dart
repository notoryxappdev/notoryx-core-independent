// Finds everything in lib/ that can reach something real: a file or folder,
// the phone's secure storage, the internet, or the phone itself. Each place
// has to say here how the demo stays clear of it. A new one, or one more use
// in a place that is already here, fails this test until it does.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// What reaches out, as it is written in the source.
final _reaches = RegExp(
  [
    // Folders, files and databases.
    r'getApplication\w*Directory\(',
    r'get(Temporary|Downloads)Directory\(',
    r'getExternal\w*\(',
    r'getLibraryDirectory\(',
    r'meshDatabaseFile\(',
    r'sqlite3\.open\(',
    r'\b(File|Directory)\(',
    r'FilePicker\.',
    r'ImagePicker\(',
    // Secrets and settings kept by the phone.
    r'FlutterSecureStorage\(',
    r'= secureStorage\b',
    'SharedPreferences',
    // The internet and the network around.
    r'\bClient\(\)',
    r'http\.Client\.new',
    r'\bHttpClient\(',
    r'RawDatagramSocket\.bind',
    r'\bSocket\.connect',
    r'RawSocket\.connect',
    '(Secure|Server|Web)Socket',
    r'MqttServerClient[.(]',
    r'NetworkTileProvider\(',
    r'Image\.network',
    'NetworkImage',
    'OnDeviceTranslator',
    r'LanguageIdentifier\(',
    // The phone and other apps on it.
    r'(Method|Event)Channel\(',
    'BasicMessageChannel',
    r'FlutterLocalNotificationsPlugin\(',
    r'LocalAuthentication\(',
    r'QuickActions\(',
    r'launchUrl\(',
    r'Geolocator\.',
    r'FlutterTts\(',
    r'MobileScanner(Controller)?\(',
    r'Process\.',
    'SharePlus',
    // Radios.
    r'UniversalBle\.',
    'UsbSerial',
    r'SerialPort\(',
    r'Dfu\w*\(',
  ].join('|'),
);

/// How the demo stays clear of something.
sealed class _How {
  const _How();
}

/// Only reached through [provider], which demoOverrides replaces.
final class _Replaced extends _How {
  const _Replaced(this.provider);
  final String provider;
}

/// Only reached from a page in the same file that shows a DemoGate.
final class _Gated extends _How {
  const _Gated();
}

/// Asks itself whether this is the demo.
final class _ChecksItself extends _How {
  const _ChecksItself();
}

/// Can't harm or give away anything real, because [why].
final class _Harmless extends _How {
  const _Harmless(this.why);
  final String why;
}

/// Every place that reaches out: file#declaration, how often, and how the
/// demo stays clear of it.
const _known = <String, (int, _How)>{
  'app/bluetooth_switch.dart#_channel': (
    1,
    _Replaced('bluetoothSwitchProvider'),
  ),
  'app/storage_check.dart#setChatsAsideProvider': (1, _ChecksItself()),
  'app/storage_check.dart#leaveLockedChatsProvider': (1, _ChecksItself()),
  'app/storage_check.dart#resetSecretsProvider': (1, _ChecksItself()),
  'data/secure_storage.dart#AppSecureStorage': (
    1,
    _Harmless('only resetSecretsProvider calls it, which refuses there'),
  ),
  'data/secrets_file.dart#SecretsFile': (
    1,
    _Harmless('only names files, for AppSecureStorage'),
  ),
  'data/secrets_file.dart#_Files': (
    3,
    _Harmless('only names files, for AppSecureStorage'),
  ),
  'data/db_encryption.dart#_unfinishedCopy': (1, _Replaced('databaseProvider')),
  'data/secure_storage.dart#_plugin': (
    1,
    _Harmless('reached only by what stands here itself'),
  ),
  'app/bluetooth_switch.dart#bluetoothSwitchProvider': (
    2,
    _Replaced('bluetoothSwitchProvider'),
  ),
  'app/icon_badge.dart#iconBadgeSetterProvider': (
    1,
    _Replaced('iconBadgeSetterProvider'),
  ),
  'app/analyzer_server.dart#analyzerClientProvider': (
    1,
    _Replaced('analyzerClientProvider'),
  ),
  'app/weather_warnings.dart#weatherWarningsClientProvider': (
    1,
    _Replaced('weatherWarningsClientProvider'),
  ),
  'app/bot_weather.dart#botWeatherClientProvider': (
    1,
    _Replaced('botWeatherClientProvider'),
  ),
  'app/field_stats.dart#statsFileSaverProvider': (
    1,
    _Replaced('statsFileSaverProvider'),
  ),
  'app/photo_making.dart#photoCameraProvider': (
    1,
    _Harmless('only asks whether there is a camera'),
  ),
  'app/photo_making.dart#photoPickerProvider': (
    2,
    _Replaced('photoPickerProvider'),
  ),
  'screens/sarneg/sarneg_ui.dart#_SmallMapTilesState': (2, _Gated()),
  'app/sharing.dart#_SystemSheet': (
    1,
    _Harmless('only reached through Sharing, which refuses in the demo'),
  ),
  'app/sharing.dart#shareCleanupProvider': (1, _ChecksItself()),
  'app/sharing.dart#Sharing': (2, _ChecksItself()),
  'app/support_file.dart#supportFileSaverProvider': (
    1,
    _Replaced('supportFileSaverProvider'),
  ),
  'app/troubleshooting.dart#bluetoothAccessProvider': (
    2,
    _Replaced('bluetoothAccessProvider'),
  ),
  'app/updates.dart#releaseListFetchProvider': (
    1,
    _Replaced('releaseListFetchProvider'),
  ),
  'screens/mqtt_server_screen.dart#_MqttServerScreenState': (
    2,
    _Harmless('only the name of a choice; its page has a gate before it'),
  ),
  'screens/troubleshooting_screen.dart#phoneSettingsProvider': (
    1,
    _Replaced('phoneSettingsProvider'),
  ),
  'app/app_background.dart#AppBackgroundNotifier': (
    3,
    _Replaced('backgroundDirProvider'),
  ),
  'app/app_background.dart#backgroundDirProvider': (
    2,
    _Replaced('backgroundDirProvider'),
  ),
  'app/app_background.dart#backgroundPhotoPickerProvider': (
    1,
    _Replaced('backgroundPhotoPickerProvider'),
  ),
  'app/app_background.dart#powerSaveProvider': (
    1,
    _Harmless('only looks whether the phone saves power'),
  ),
  'app/app_lock.dart#_askPhone': (1, _Replaced('appAuthenticatorProvider')),
  'app/app_pin.dart#SecurePinVault': (1, _Replaced('pinVaultProvider')),
  'app/backup_service.dart#SystemBackupFiles': (
    2,
    _Replaced('backupFilesProvider'),
  ),
  'app/backup_service.dart#backupTempProvider': (
    1,
    _Replaced('backupTempProvider'),
  ),
  'app/check_in_alarm.dart#LocalCheckInAlarm': (
    1,
    _Replaced('checkInAlarmProvider'),
  ),
  'app/checklists.dart#checklistFileSaverProvider': (
    1,
    _Replaced('checklistFileSaverProvider'),
  ),
  'app/checklists.dart#checklistFilePickerProvider': (
    1,
    _Replaced('checklistFilePickerProvider'),
  ),
  'app/compass.dart#DeviceCompass': (2, _Harmless('only reads the compass')),
  'app/contacts_export.dart#contactsFileSaverProvider': (
    1,
    _Replaced('contactsFileSaverProvider'),
  ),
  'app/coverage_gaps.dart#gapLastKnownFixProvider': (
    2,
    _Replaced('gapLastKnownFixProvider'),
  ),
  'app/coverage_report.dart#coverageFileSaverProvider': (
    1,
    _Replaced('coverageFileSaverProvider'),
  ),
  'app/coverage_report.dart#coverageReportPickerProvider': (
    1,
    _Replaced('coverageReportPickerProvider'),
  ),
  'app/coverage_sharing.dart#coverageFixesProvider': (
    1,
    _Replaced('coverageFixesProvider'),
  ),
  'app/coverage_sharing.dart#coverageFixNowProvider': (
    1,
    _Replaced('coverageFixNowProvider'),
  ),
  'app/coverage_sharing.dart#coverageLocationAllowedProvider': (
    3,
    _Replaced('coverageLocationAllowedProvider'),
  ),
  'app/coverage_sharing.dart#coverageHttpPost': (
    1,
    _Replaced('coveragePostProvider'),
  ),
  'app/coverage_targets.dart#SecureCoverageVault': (
    1,
    _Replaced('coverageVaultProvider'),
  ),
  'app/db_encryption_control.dart#DbEncryption': (1, _ChecksItself()),
  'app/db_encryption_control.dart#dbEncryptionDefaultProvider': (
    1,
    _ChecksItself(),
  ),
  'app/deep_link_handler.dart#_channel': (1, _Replaced('deepLinkProvider')),
  'app/elevation.dart#_askOpenMeteo': (1, _Replaced('elevationFetchProvider')),
  'app/fleet_radio.dart#SecureFleetSecrets': (
    1,
    _Replaced('fleetSecretsProvider'),
  ),
  'app/home_widget.dart#_channel': (1, _Replaced('homeWidgetSyncProvider')),
  'app/hop_names.dart#HopNamesNotifier': (1, _ChecksItself()),
  'app/keep_alive.dart#AndroidBackgroundKeeper': (
    1,
    _Replaced('keepAliveProvider'),
  ),
  'app/link_preview.dart#fetchLinkPreview': (
    1,
    _Replaced('linkPreviewFetcherProvider'),
  ),
  'app/link_preview.dart#fetchLinkImage': (
    1,
    _Replaced('linkImageFetcherProvider'),
  ),
  'app/map_app.dart#mapAppLauncherProvider': (1, _ChecksItself()),
  'app/map_cache.dart#mapCacheProvider': (1, _Replaced('mapCacheProvider')),
  'app/map_cache.dart#OfflineTileClient': (1, _Replaced('mapCacheProvider')),
  'app/map_download.dart#_SecureMapKey': (1, _Replaced('mapKeyStoreProvider')),
  'app/map_download.dart#mapAreaDirProvider': (
    2,
    _Replaced('mapAreaDirProvider'),
  ),
  'app/map_download.dart#mapAreaClientProvider': (
    1,
    _Replaced('mapAreaClientProvider'),
  ),
  'app/map_download.dart#readMapArea': (1, _Replaced('mapAreaDirProvider')),
  'app/map_download.dart#_recover': (1, _Replaced('mapAreaDirProvider')),
  'app/map_download.dart#deleteMapArea': (2, _ChecksItself()),
  'app/map_download.dart#_AreaFile': (2, _Replaced('mapAreaDirProvider')),
  'app/map_packs.dart#readMapPack': (2, _Replaced('mapPackDirProvider')),
  'app/map_packs.dart#mapPackDirProvider': (2, _Replaced('mapPackDirProvider')),
  'app/map_packs.dart#mapPackPickerProvider': (
    1,
    _Replaced('mapPackPickerProvider'),
  ),
  'app/map_packs.dart#activeMapPackPathProvider': (
    1,
    _Replaced('mapPackDirProvider'),
  ),
  'app/map_packs.dart#deleteMapPack': (1, _ChecksItself()),
  'app/map_packs.dart#importMapPack': (2, _Replaced('mapPackDirProvider')),
  'app/map_packs.dart#MapPackTileProvider': (
    1,
    _Replaced('mapPackDirProvider'),
  ),
  'app/mqtt_bridge.dart#BrokerSink': (1, _Replaced('mqttSinkProvider')),
  'app/stay_awake.dart#AndroidStayAwake': (1, _Replaced('stayAwakeProvider')),
  'app/multicast_lock.dart#multicastSwitchProvider': (
    1,
    _Replaced('multicastSwitchProvider'),
  ),
  'app/network_stats_sharing.dart#_ioPost': (
    1,
    _Replaced('networkStatsPostProvider'),
  ),
  'app/node_import.dart#nodeFilePickerProvider': (
    1,
    _Replaced('nodeFilePickerProvider'),
  ),
  'app/node_look.dart#nodePhotoPickerProvider': (
    1,
    _Replaced('nodePhotoPickerProvider'),
  ),
  'app/notifications.dart#LocalMessageNotifier': (
    1,
    _Replaced('messageNotifierProvider'),
  ),
  'app/notifications.dart#notificationsAllowedProvider': (
    1,
    _Harmless('only looks whether notifications are allowed'),
  ),
  'app/notifications.dart#notificationSettingsProvider': (
    1,
    _Replaced('notificationSettingsProvider'),
  ),
  'app/observer_reach.dart#ReachNotifier': (1, _ChecksItself()),
  'app/places_io.dart#placesFilePickerProvider': (
    1,
    _Replaced('placesFilePickerProvider'),
  ),
  'app/position.dart#asksForPositionProvider': (
    1,
    _Replaced('asksForPositionProvider'),
  ),
  'app/position.dart#phonePositionProvider': (
    4,
    _Replaced('phonePositionProvider'),
  ),
  'app/position.dart#knownPhonePositionProvider': (
    2,
    _Replaced('knownPhonePositionProvider'),
  ),
  'app/position.dart#allowedPhonePositionProvider': (
    3,
    _Replaced('allowedPhonePositionProvider'),
  ),
  'app/read_aloud.dart#DeviceVoice': (
    1,
    _Harmless('speaks on the phone itself'),
  ),
  'app/repeater_logins.dart#SecureLoginVault': (
    1,
    _Replaced('loginVaultProvider'),
  ),
  'app/repeater_report.dart#reportFileSaverProvider': (
    1,
    _Replaced('reportFileSaverProvider'),
  ),
  'app/fleet_station.dart#stationClientProvider': (
    1,
    _Replaced('stationClientProvider'),
  ),
  'app/rule_web.dart#ruleWebClientProvider': (
    1,
    _Replaced('ruleWebClientProvider'),
  ),
  'app/screen_privacy.dart#ScreenPrivacy': (
    1,
    _Harmless('only keeps screenshots off, and lets go again'),
  ),
  'app/sentinel.dart#_ioTransport': (1, _Replaced('sentinelProvider')),
  'app/tak_feed.dart#UdpTakSocket': (1, _Replaced('takSocketProvider')),
  'app/track_log.dart#trackFixesProvider': (4, _Replaced('trackFixesProvider')),
  'app/track_log.dart#trackFileSaverProvider': (
    1,
    _Replaced('trackFileSaverProvider'),
  ),
  'app/trail_store.dart#trailDirProvider': (2, _Replaced('trailDirProvider')),
  'app/trail_store.dart#trailClientProvider': (
    1,
    _Replaced('trailClientProvider'),
  ),
  'app/trail_store.dart#_write': (1, _Replaced('trailDirProvider')),
  'app/trail_store.dart#_deleteFiles': (2, _Replaced('trailDirProvider')),
  'app/trail_store.dart#_readLines': (1, _Replaced('trailDirProvider')),
  'app/trail_store.dart#_loadPlaces': (1, _Replaced('trailDirProvider')),
  'app/translate.dart#MlKitTranslator': (3, _Replaced('translatorProvider')),
  'app/trip.dart#tripFileSaverProvider': (
    1,
    _Replaced('tripFileSaverProvider'),
  ),
  'app/wardrive.dart#wardriveFixesProvider': (
    4,
    _Replaced('wardriveFixesProvider'),
  ),
  'app/wardrive_files.dart#wardriveFileSaverProvider': (
    1,
    _Replaced('wardriveFileSaverProvider'),
  ),
  'app/wardrive_files.dart#wardriveFilePickerProvider': (
    1,
    _Replaced('wardriveFilePickerProvider'),
  ),
  'app/wifi_radios.dart#_systemSearch': (
    1,
    _Replaced('systemRadioSearchProvider'),
  ),
  'app/wifi_radios.dart#UdpMdnsSocket': (2, _Replaced('mdnsSocketProvider')),
  'data/backup.dart#backupPayload': (2, _Replaced('backupTempProvider')),
  'data/backup.dart#_restore': (1, _Replaced('backupTempProvider')),
  'data/database.dart#meshDatabaseFile': (3, _Replaced('databaseProvider')),
  'data/database.dart#MeshDatabase': (1, _Replaced('databaseProvider')),
  'data/db_encryption.dart#SecureDbKeyStore': (
    1,
    _Replaced('dbKeyStoreProvider'),
  ),
  'data/db_encryption.dart#dbSafetyCopy': (1, _Replaced('databaseProvider')),
  'data/db_encryption.dart#prepareDatabase': (1, _Replaced('databaseProvider')),
  'data/db_encryption.dart#setAsideDatabase': (
    1,
    _Harmless('only storage_check.dart calls it, which refuses there'),
  ),
  'presets/area_presets_provider.dart#_download': (
    1,
    _Replaced('areaPresetsFetchProvider'),
  ),
  'radio/link/ble_radio_link.dart#BleRadioScanner': (
    3,
    _Replaced('radioConnectorProvider'),
  ),
  'radio/link/ble_radio_link.dart#_readyState': (
    4,
    _Replaced('radioConnectorProvider'),
  ),
  'radio/link/ble_radio_link.dart#BleRadioLink': (
    8,
    _Replaced('radioConnectorProvider'),
  ),
  'radio/link/tcp_radio_link.dart#TcpRadioLink': (
    1,
    _Replaced('radioConnectorProvider'),
  ),
  'radio/link/usb_radio_ports.dart#UsbRadioPorts': (
    3,
    _Replaced('radioConnectorProvider'),
  ),
  'radio/link/usb_radio_ports.dart#linuxUsbIdentity': (
    3,
    _Replaced('radioConnectorProvider'),
  ),
  'radio/link/usb_radio_ports.dart#_AndroidUsbChannel': (
    1,
    _Replaced('radioConnectorProvider'),
  ),
  'radio/link/usb_radio_ports.dart#_TtyChannel': (
    3,
    _Replaced('radioConnectorProvider'),
  ),
  'screens/background_layer.dart#BackgroundPaint': (
    1,
    _Replaced('backgroundDirProvider'),
  ),
  'screens/coverage_share_screen.dart#_CoverageShareScreenState': (1, _Gated()),
  'screens/gif_picker.dart#_GifSheetState': (1, _ChecksItself()),
  'screens/home_screen.dart#_HomeScreenState': (1, _ChecksItself()),
  'screens/map_tab.dart#mapTilesProvider': (1, _ChecksItself()),
  'screens/ota_update_screen.dart#_OtaUpdateScreenState': (7, _Gated()),
  'screens/qr_widgets.dart#_QrScanScreenState': (
    3,
    _Harmless('reads a code from the camera or a photo and keeps nothing'),
  ),
  'screens/sarneg/sarneg_ui.dart#SecureSarnegStorage': (1, _Gated()),
  'screens/sarneg/sarneg_ui.dart#_SarnegImportScreenState': (1, _Gated()),
  'screens/sarneg/sarneg_ui.dart#_phonePosition': (4, _Gated()),
  'screens/sarneg/secret_clipboard.dart#_channel': (
    1,
    _Harmless('used by sarneg_ui.dart alone, which refuses in the demo'),
  ),
  'screens/team_setup_screen.dart#teamFilesProvider': (2, _ChecksItself()),
  'screens/trace_screen.dart#traceCardSaverProvider': (1, _ChecksItself()),
  'widgets/linked_text.dart#pageOpenerProvider': (1, _ChecksItself()),
};

/// The name declared by a line that begins at the left edge.
String _declared(String line) {
  for (final pattern in [
    r'^(?:(?:abstract|final|sealed|base|interface|mixin) )*'
        r'(?:class|mixin|enum|extension|typedef) (\w+)',
    r'^(?:late |final |const |var )+(?:.*\s)?(\w+)\s*=',
    r'^.*?(\w+)\s*(?:<[^(]*>)?\(',
  ]) {
    if (RegExp(pattern).firstMatch(line)?.group(1) case final name?) {
      return name;
    }
  }
  return line.trim();
}

void main() {
  final found = <String, int>{};
  final bodies = <String, StringBuffer>{};
  for (final file
      in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path))) {
    final path = file.path.replaceAll(r'\', '/').substring('lib/'.length);
    if (path.startsWith('l10n/')) continue;
    var place = path;
    for (final line in file.readAsLinesSync()) {
      if (line.startsWith('import ') || line.startsWith('export ')) continue;
      if (line.startsWith(RegExp('[A-Za-z_]'))) {
        place = '$path#${_declared(line)}';
      }
      if (line.trimLeft().startsWith('//')) continue;
      (bodies[place] ??= StringBuffer()).writeln(line);
      final hits = _reaches.allMatches(line).length;
      if (hits > 0) found[place] = (found[place] ?? 0) + hits;
    }
  }

  test('the demo deals with everything that reaches something real', () {
    final expected = {
      for (final MapEntry(:key, :value) in _known.entries) key: value.$1,
    };
    final fresh = {
      for (final MapEntry(:key, :value) in found.entries)
        if (expected[key] != value) key: value,
    };
    expect(
      fresh,
      isEmpty,
      reason:
          'New ways to something real. Replace the provider in demoOverrides, '
          'or refuse in the demo, then add it to _known here.',
    );
    expect(
      expected.keys.toSet().difference(found.keys.toSet()),
      isEmpty,
      reason: 'No longer there; take it out of _known.',
    );
  });

  final overrides = File('lib/app/demo.dart').readAsStringSync();
  for (final MapEntry(key: place, value: (_, how)) in _known.entries) {
    test('$place stays out of the demo', () {
      final body = bodies[place].toString();
      switch (how) {
        case _Replaced(:final provider):
          expect(
            overrides,
            matches(RegExp('^  $provider\\.override', multiLine: true)),
          );
        case _Gated():
          final file = File('lib/${place.split('#').first}');
          expect(file.readAsStringSync(), contains('const DemoGate()'));
        case _ChecksItself():
          expect(body, matches('demoModeProvider|demoRefuses|inDemo'));
        case _Harmless(:final why):
          expect(why, isNotEmpty);
      }
    });
  }
}
