/// The demo: the whole app once more, on a pretend radio.
///
/// It runs on its own set of providers with its own store in memory, so
/// nothing in it can mix with the person's radios, settings or messages. The
/// store is thrown away when the demo ends. Everything that would reach the
/// internet, the phone's secure storage or its notifications is replaced by
/// something that does nothing. The real app stays as it was underneath,
/// with its radio connected.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:latlong2/latlong.dart';

import '../data/data.dart';
import '../demo/demo_mesh.dart' show demoLatitude, demoLongitude;
import '../demo/demo_radio_link.dart';
import '../presets/area_presets_provider.dart';
import '../radio/radio.dart';
import '../screens/troubleshooting_screen.dart' show phoneSettingsProvider;
import 'app_pin.dart';
import 'appearance.dart';
import 'bot_weather.dart' show botWeatherClientProvider;
import 'check_in_alarm.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'coverage_sharing.dart';
import 'coverage_targets.dart';
import 'deep_link_handler.dart';
import 'demo_mode.dart';
import 'elevation.dart';
import 'field_stats.dart' show statsFileSaverProvider;
import 'fleet_station.dart' show stationClientProvider;
import 'fleet_radio.dart';
import 'grid.dart';
import 'keep_alive.dart';
import 'language.dart';
import 'link_preview.dart';
import 'map_download.dart';
import 'mqtt_bridge.dart';
import 'network_stats_sharing.dart';
import 'notifications.dart';
import 'photo_making.dart' show photoPickerProvider;
import 'radio_connector.dart';
import 'repeater_logins.dart';
import 'rule_web.dart';
import 'analyzer_server.dart';
import 'safety.dart';
import 'stay_awake.dart';
import 'sentinel.dart';
import 'support_file.dart' show supportFileSaverProvider;
import 'tak_feed.dart';
import 'trail_store.dart';
import 'app_background.dart';
import 'app_lock.dart';
import 'backup_service.dart';
import 'checklists.dart';
import 'contacts_export.dart';
import 'coverage_gaps.dart';
import 'coverage_report.dart';
import 'db_encryption_control.dart';
import 'gifs.dart';
import 'home_widget.dart';
import 'icon_badge.dart';
import 'bluetooth_switch.dart';
import 'map_cache.dart';
import 'map_packs.dart';
import 'multicast_lock.dart';
import 'node_import.dart';
import 'node_look.dart';
import 'places_io.dart';
import 'position.dart';
import 'repeater_report.dart';
import 'sharing.dart';
import 'track_log.dart';
import 'translate.dart';
import 'trip.dart';
import 'troubleshooting.dart';
import 'updates.dart' show releaseListFetchProvider;
import 'wardrive.dart';
import 'wardrive_files.dart';
import 'weather_warnings.dart' show weatherWarningsClientProvider;
import 'wifi_radios.dart';

export 'demo_mode.dart';

/// The settings the demo starts with, taken over from the real app: how
/// things look and read, and nothing else.
const demoSettingsTaken = [
  languageSetting,
  themeSetting,
  darkThemeOnSetting,
  darkThemeSetting,
  chatScaleSetting,
  coordinateFormatKey,
];

/// One run of the demo.
final class DemoSession {
  DemoSession._(this.container, this._db);

  /// Everything in the demo lives in here.
  final ProviderContainer container;
  final MeshDatabase _db;

  Future<void> _close() async {
    try {
      await container.read(connectionProvider.notifier).disconnect();
    } on Object {
      // It is going away either way.
    }
    container.dispose();
    await _db.close();
  }
}

/// Waits until the demo's screens are gone, before what they stand on goes.
/// Tests replace it.
final demoScreensGoneProvider = Provider<Future<void> Function()>(
  (ref) =>
      () => WidgetsBinding.instance.endOfFrame,
);

/// The demo that is running, or null.
final demoProvider = NotifierProvider<DemoController, DemoSession?>(
  DemoController.new,
);

class DemoController extends Notifier<DemoSession?> {
  DemoSession? _session;
  bool _starting = false;

  @override
  DemoSession? build() {
    // The cover shows an empty app, not a busy pretend one.
    ref.listen(coverModeProvider, (_, up) {
      if (up) stop();
    });
    ref.onDispose(() {
      final session = _session;
      _session = null;
      if (session != null) unawaited(session._close());
    });
    return null;
  }

  Future<void> start() async {
    if (_session != null || _starting || !ref.read(demoOfferedProvider)) {
      return;
    }
    _starting = true;
    try {
      final real = ref.read(storeProvider);
      final taken = {
        for (final key in demoSettingsTaken) key: ?await real.setting(key),
      };
      if (!ref.mounted || ref.read(coverModeProvider)) return;
      // Two stores at once are meant here: they share nothing.
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      final db = MeshDatabase.inMemory();
      final store = MeshStore(db);
      for (final MapEntry(:key, :value) in taken.entries) {
        await store.saveSetting(key, value);
      }
      // The Get started list is about real things.
      await store.saveSetting('getting_started_hidden', '1');
      final session = DemoSession._(
        ProviderContainer(overrides: demoOverrides(db, leave: stop)),
        db,
      );
      if (!ref.mounted || ref.read(coverModeProvider)) {
        await session._close();
        return;
      }
      state = _session = session;
      // Leaving at once can cut this short, which is fine.
      session.container
          .read(connectionProvider.notifier)
          .connect(const DemoTarget())
          .ignore();
    } finally {
      _starting = false;
    }
  }

  /// Leaves the demo and throws away everything in it.
  void stop() {
    final session = _session;
    if (session == null) return;
    final gone = ref.read(demoScreensGoneProvider);
    _session = null;
    state = null;
    unawaited(gone().then((_) => session._close()));
  }
}

/// What makes the app a demo: its own [db], the pretend radio, and nothing
/// that reaches outside.
List<Override> demoOverrides(
  MeshDatabase db, {
  required void Function() leave,
}) => [
  demoModeProvider.overrideWithValue(true),
  leaveDemoProvider.overrideWithValue(leave),
  databaseProvider.overrideWithValue(db),
  radioConnectorProvider.overrideWithValue(const DemoConnector()),
  safetyProvider.overrideWith(_DemoSafety.new),
  // The phone: no notifications, alarms, service or links from outside.
  phoneNotifierProvider.overrideWithValue(const _NoNotifications()),
  messageNotifierProvider.overrideWithValue(const _NoNotifications()),
  checkInAlarmProvider.overrideWithValue(const _NoAlarm()),
  keepAliveProvider.overrideWithValue(const NoBackgroundKeeper()),
  stayAwakeProvider.overrideWithValue(const NoStayAwake()),
  deepLinkProvider.overrideWith((ref) => const Stream.empty()),
  homeWidgetSyncProvider.overrideWithValue(null),
  iconBadgeSetterProvider.overrideWithValue(null),
  bluetoothSwitchProvider.overrideWithValue(null),
  notificationSettingsProvider.overrideWithValue(null),
  // Secrets: kept in memory, never in the phone's secure storage.
  pinVaultProvider.overrideWithValue(_MemoryVault()),
  loginVaultProvider.overrideWithValue(_MemoryLogins()),
  fleetSecretsProvider.overrideWithValue(_MemorySecrets()),
  coverageVaultProvider.overrideWithValue(_MemoryVault()),
  mapKeyStoreProvider.overrideWithValue(const _NoMapKey()),
  dbKeyStoreProvider.overrideWithValue(const _NoDbKey()),
  appAuthenticatorProvider.overrideWithValue(
    () async => AuthResult.unavailable,
  ),
  // Folders and files: none, so nothing real can be listed, changed or
  // deleted. Asking for a file to open or save says it isn't in the demo.
  mapPackDirProvider.overrideWith((ref) => throw NotInDemo()),
  mapAreaDirProvider.overrideWith((ref) => throw NotInDemo()),
  trailDirProvider.overrideWith((ref) => throw NotInDemo()),
  backupTempProvider.overrideWith((ref) => throw NotInDemo()),
  mapCacheProvider.overrideWith((ref) => throw NotInDemo()),
  backgroundDirProvider.overrideWithValue(() async => throw NotInDemo()),
  backupFilesProvider.overrideWithValue(const _NoBackupFiles()),
  shareCacheProvider.overrideWithValue(() async => throw NotInDemo()),
  mapPackPickerProvider.overrideWith(_noFile),
  checklistFilePickerProvider.overrideWith(_noFile),
  coverageReportPickerProvider.overrideWith(_noFile),
  nodeFilePickerProvider.overrideWith(_noFile),
  nodePhotoPickerProvider.overrideWith(_noFile),
  backgroundPhotoPickerProvider.overrideWith(_noFile),
  photoPickerProvider.overrideWith(
    (ref) => ({required camera}) async {
      demoRefuses(ref);
      return null;
    },
  ),
  placesFilePickerProvider.overrideWith(_noFile),
  wardriveFilePickerProvider.overrideWith(_noFile),
  checklistFileSaverProvider.overrideWith(_notSaved),
  statsFileSaverProvider.overrideWith(_notSaved),
  contactsFileSaverProvider.overrideWith(_notSaved),
  coverageFileSaverProvider.overrideWith(_notSaved),
  reportFileSaverProvider.overrideWith(_notSaved),
  trackFileSaverProvider.overrideWith(_notSaved),
  tripFileSaverProvider.overrideWith(_notSaved),
  wardriveFileSaverProvider.overrideWith(_notSaved),
  // Where the phone is: beside the pretend radio, never the real place, and
  // without asking for permission.
  phonePositionProvider.overrideWithValue(() async => _demoPlace),
  asksForPositionProvider.overrideWithValue(() async => false),
  allowedPhonePositionProvider.overrideWithValue(() async => _demoPlace),
  knownPhonePositionProvider.overrideWithValue(() async => null),
  gapLastKnownFixProvider.overrideWithValue(() async => null),
  coverageFixesProvider.overrideWithValue(() => const Stream.empty()),
  coverageFixNowProvider.overrideWithValue(() async => null),
  coverageLocationAllowedProvider.overrideWithValue(() async => false),
  trackFixesProvider.overrideWithValue(
    () => Stream.error(const TrackLocationException()),
  ),
  wardriveFixesProvider.overrideWithValue(
    ({required ask, required screenOff}) =>
        Stream.error(const WardriveNoLocation()),
  ),
  // The network.
  areaPresetsFetchProvider.overrideWithValue(() async => null),
  trailClientProvider.overrideWithValue(_noInternet),
  analyzerClientProvider.overrideWithValue(_noInternet),
  ruleWebClientProvider.overrideWithValue(_noInternet),
  botWeatherClientProvider.overrideWithValue(_noInternet),
  weatherWarningsClientProvider.overrideWithValue(_noInternet),
  stationClientProvider.overrideWithValue(_noInternet),
  mapAreaClientProvider.overrideWithValue(_noInternet),
  coveragePostProvider.overrideWithValue(
    (_, _, _) async => (status: 503, body: ''),
  ),
  networkStatsPostProvider.overrideWithValue((_) async => false),
  elevationFetchProvider.overrideWithValue(
    (_, _) async => (status: 503, body: ''),
  ),
  linkPreviewFetcherProvider.overrideWithValue((_) async => null),
  linkImageFetcherProvider.overrideWithValue((_) async => null),
  gifProvider.overrideWith((ref, _) async => null),
  translatorProvider.overrideWithValue(null),
  systemRadioSearchProvider.overrideWithValue(null),
  mdnsSocketProvider.overrideWithValue(() async => throw NotInDemo()),
  multicastSwitchProvider.overrideWithValue((_) {}),
  mqttSinkProvider.overrideWithValue(_NoBroker.new),
  releaseListFetchProvider.overrideWithValue(
    (_) => Future.error(StateError('not in the demo')),
  ),
  supportFileSaverProvider.overrideWithValue((_, _) async => false),
  bluetoothAccessProvider.overrideWithValue(() async => BluetoothAccess.on),
  phoneSettingsProvider.overrideWithValue(() async {}),
  takSocketProvider.overrideWithValue(
    (_) => Future.error(StateError('not in the demo')),
  ),
  sentinelProvider.overrideWith((ref) {
    final store = ref.watch(storeProvider);
    // Not started, so it asks for nothing by itself either.
    final service = SentinelService(
      read: store.setting,
      write: store.saveSetting,
      transport: (_, _, _) async => (status: 503, body: ''),
    );
    ref.onDispose(service.dispose);
    return service;
  }),
];

/// Where the demo says the phone is.
const _demoPlace = LatLng(demoLatitude, demoLongitude);

Future<Never?> Function() _noFile(Ref ref) => () async {
  demoRefuses(ref);
  return null;
};

Future<bool> Function(String, Uint8List) _notSaved(Ref ref) =>
    (_, _) async => !demoRefuses(ref); // false: not saved

http.Client _noInternet() => MockClient((_) async => http.Response('', 503));

/// Finds no real radios and opens only the pretend one.
final class DemoConnector implements RadioConnector {
  const DemoConnector();

  @override
  bool get supportsUsb => false;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) => const Stream.empty();

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) async => target is DemoTarget
      ? DemoRadioLink()
      : throw const LinkClosedException('only the demo radio, in the demo');
}

/// A call for help that goes nowhere must not look like one that was sent.
class _DemoSafety extends Safety {
  Never _refuse() =>
      throw SafetyException(ref.read(appL10nProvider).demoNoSafety);

  @override
  Future<bool> sendSos({
    bool Function()? go,
    bool reopen = false,
    bool look = true,
  }) async => _refuse();

  @override
  Future<bool> sendHelpOnce(
    String? own, {
    bool Function()? go,
    bool again = false,
    bool look = true,
  }) async => _refuse();

  @override
  Future<bool> checkIn([CheckInKind kind = CheckInKind.ok]) async => _refuse();

  @override
  Future<void> startTimer(Duration every) async => _refuse();

  @override
  Future<bool> resendCheckIn(Set<String> threads) async => _refuse();

  @override
  Future<int> sendTripBrief(String text) async => _refuse();
}

final class _NoNotifications implements MessageNotifier {
  const _NoNotifications();

  @override
  Future<void> init(void Function(NotificationPayload tapped) onOpen) async {}

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    required ChatLink chat,
    required AlertKind kind,
    String? radioKey,
    bool canReply = false,
    String? sender,
    String? draft,
    bool offLockScreen = false,
    SpokenMessage? spoken,
    int? message,
    List<SpokenMessage> earlier = const [],
  }) async {}

  @override
  Future<Set<int>> showing() async => const {};

  @override
  Future<void> cancel(Iterable<int> ids) async {}
}

final class _NoAlarm implements CheckInAlarm {
  const _NoAlarm();

  @override
  Future<void> schedule({
    required DateTime at,
    required String title,
    required String body,
    required ChatLink chat,
    String? radioKey,
  }) async {}

  @override
  Future<void> cancel() async {}

  @override
  Future<bool> waiting() async => true;
}

final class _MemoryVault implements PinVault, CoverageVault {
  final _kept = <String, String>{};

  @override
  Future<String?> read(String name) async => _kept[name];

  @override
  Future<void> write(String name, String value) async => _kept[name] = value;

  @override
  Future<void> delete(String name) async => _kept.remove(name);
}

final class _MemoryLogins implements LoginVault {
  final _kept = <String, String>{};

  @override
  Future<Map<String, String>> readAll(String prefix) async => {
    for (final e in _kept.entries)
      if (e.key.startsWith(prefix)) e.key: e.value,
  };

  @override
  Future<void> write(String name, String value) async => _kept[name] = value;

  @override
  Future<void> delete(String name) async => _kept.remove(name);
}

final class _MemorySecrets implements FleetSecrets {
  final _kept = <String, String>{};

  @override
  Future<String?> read(String key) async => _kept[key];

  @override
  Future<bool> write(String key, String password) async {
    _kept[key] = password;
    return true;
  }

  @override
  Future<void> delete(String key) async => _kept.remove(key);
}

final class _NoMapKey implements MapKeyStore {
  const _NoMapKey();

  @override
  Future<String?> read() async => null;

  @override
  Future<bool> write(String? key) async => false;
}

final class _NoDbKey implements DbKeyStore {
  const _NoDbKey();

  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String key) async => throw NotInDemo();

  @override
  Future<void> delete() async => throw NotInDemo();

  @override
  Future<void> putAside(String at) async => throw NotInDemo();
}

final class _NoBackupFiles implements BackupFiles {
  const _NoBackupFiles();

  @override
  Future<bool> save(String name, Uint8List bytes) async => false;

  @override
  Future<Uint8List?> pick() async => null;
}

final class _NoBroker implements MqttSink {
  @override
  Stream<({String topic, Uint8List payload})> get messages =>
      const Stream.empty();

  @override
  Future<void> get lost => Completer<void>().future;

  @override
  Future<void> connect(MqttDial dial) =>
      Future.error(StateError('not in the demo'));

  @override
  void publish(String topic, String message, {bool retain = false}) {}

  @override
  void subscribe(String topic) {}

  @override
  Future<void> close() async {}
}
