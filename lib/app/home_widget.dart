/// Keeps the Android home-screen widget and quick settings tile up to date.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_lock.dart';
import 'battery_level.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'language.dart';
import '../l10n/l10n.dart';
import 'quiet_call.dart';
import 'safety.dart';
import 'telemetry.dart' show latestTelemetryProvider;

/// What the widget shows.
typedef WidgetLines = ({String status, String detail});

String _clock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The widget's two lines. With the app lock on, [private] leaves out the
/// radio's name and check-in details, since a home screen is on show.
WidgetLines widgetLines(
  RadioConnectionState connection, {
  bool sosActive = false,
  DateTime? lastCheckIn,
  bool private = false,
  AppLocalizations? l10n,
}) {
  String named(String word, String name) => private ? word : '$word: $name';
  final status = switch (connection) {
    Connected(:final radio) => named(
      l10n?.widgetConnected ?? 'Connected',
      radio.self.name,
    ),
    Reconnecting(:final radioName) => named(
      l10n?.widgetReconnecting ?? 'Reconnecting',
      radioName,
    ),
    Connecting() => l10n?.widgetConnecting ?? 'Connecting…',
    Disconnected() ||
    ViewingSaved() => l10n?.widgetNoRadio ?? 'No radio connected',
  };
  final detail = sosActive
      ? l10n?.widgetSosActive ?? 'SOS is active'
      : lastCheckIn == null || private
      ? ''
      : l10n?.widgetLastCheckIn(_clock(lastCheckIn)) ??
            'Last check-in ${_clock(lastCheckIn)}';
  return (status: status, detail: detail);
}

const _channel = MethodChannel('notoryx/widget');

/// Asks to open Safety when the widget is tapped.
void listenForWidgetTaps(void Function() openSafety) {
  if (!Platform.isAndroid) return;
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'openSafety') openSafety();
  });
  _channel.invokeMethod<bool>('takeLaunch').then((opened) {
    if (opened ?? false) openSafety();
  }, onError: (Object _) {});
}

/// Everything the widget and the tile are told. With the app lock on,
/// [private] leaves out the name, the battery and what's unread: both can be
/// looked at by whoever holds the phone.
Map<String, Object> widgetUpdate(
  RadioConnectionState connection, {
  required AppLocalizations l10n,
  bool sosActive = false,
  DateTime? lastCheckIn,
  bool private = false,
  int? battery,
  int unread = 0,
}) {
  final lines = widgetLines(
    connection,
    sosActive: sosActive,
    lastCheckIn: lastCheckIn,
    private: private,
    l10n: l10n,
  );
  final connected = connection is Connected;
  return {
    'status': lines.status,
    'detail': lines.detail,
    'connected': connected,
    'name': switch (connection) {
      Connected(:final radio) when !private => radio.self.name,
      _ => 'NOTORYX Independent',
    },
    'state': connected ? l10n.widgetConnected : lines.status,
    'counts': private
        ? ''
        : [
            if (connected)
              battery == null
                  ? l10n.widBatteryUnknown
                  : l10n.widBattery(battery),
            l10n.widUnread(unread),
          ].join(' · '),
    'checkIn': l10n.widCheckIn,
    'sos': l10n.widSos,
    'closed': l10n.widClosed,
  };
}

/// Passes changes on, at most one every [gap]. One that comes sooner waits
/// for the end of the gap, and more changes never put that off. Without any
/// change the last one is passed on again every [again], so that the time
/// shown stays true.
class WidgetPace {
  WidgetPace(
    this._send, {
    this.gap = const Duration(seconds: 5),
    this.again = const Duration(minutes: 15),
  });

  final void Function(Map<String, Object> update) _send;
  final Duration gap;
  final Duration again;

  Map<String, Object>? _last;
  Map<String, Object>? _waiting;
  Timer? _gap;
  Timer? _again;

  void change(Map<String, Object> next) {
    if (_gap != null) {
      _waiting = next;
      return;
    }
    if (_same(next, _last)) return;
    _now(next);
  }

  void _now(Map<String, Object> next) {
    _last = next;
    _waiting = null;
    _send(next);
    _gap?.cancel();
    _gap = Timer(gap, () {
      _gap = null;
      if (_waiting case final waiting?) {
        _waiting = null;
        change(waiting);
      }
    });
    _again?.cancel();
    _again = Timer(again, () => _now(_waiting ?? next));
  }

  static bool _same(Map<String, Object> a, Map<String, Object>? b) =>
      b != null &&
      a.length == b.length &&
      a.entries.every((e) => b[e.key] == e.value);

  void dispose() {
    _gap?.cancel();
    _again?.cancel();
  }
}

final _widgetPaceProvider = Provider<WidgetPace>((ref) {
  final clock = ref.watch(safetyClockProvider);
  final pace = WidgetPace((update) {
    _channel
        .invokeMethod<void>('update', {
          ...update,
          'updated': ref.read(appL10nProvider).widUpdated(_clock(clock())),
        })
        .catchError((Object e) {
          ref.read(connectionLogProvider).add('home widget: $e');
        });
  });
  ref.onDispose(pace.dispose);
  return pace;
});

/// Sends what the widget shows whenever it changes.
final homeWidgetSyncProvider = Provider<void>((ref) {
  if (!Platform.isAndroid) return;
  final safety = ref.watch(shownSafetyProvider);
  final connection = ref.watch(connectionProvider);
  final cover = ref.watch(coverModeProvider);
  final private = cover || ref.watch(appLockProvider.select((l) => l.enabled));
  final key = ref.watch(radioKeyProvider);
  int? battery;
  var unread = 0;
  if (key != null && !private) {
    final volts = batteryVolts(
      ref.watch(latestTelemetryProvider(key)).value?[key],
    );
    battery = volts == null ? null : batteryPercent(volts);
    // As on the Chats button: chats made quieter don't count.
    final quieter = ref.watch(chatAlertsProvider(key)).value ?? const {};
    final counts = ref.watch(unreadCountsProvider(key)).value ?? const {};
    for (final MapEntry(key: thread, :value) in counts.entries) {
      if (!quieter.containsKey(thread)) unread += value;
    }
  }
  ref
      .watch(_widgetPaceProvider)
      .change(
        widgetUpdate(
          connection,
          l10n: ref.watch(appL10nProvider),
          // Whoever forced the cover up mustn't learn of an SOS here.
          sosActive: !cover && safety.sosActive,
          lastCheckIn: safety.lastCheckIn,
          private: private,
          battery: battery,
          unread: unread,
        ),
      );
});
