import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/appearance.dart';
import 'app/battery_watch.dart';
import 'app/bots.dart';
import 'app/channel_cleanup.dart';
import 'app/check_in_alarm.dart';
import 'app/cover_mode.dart';
import 'app/demo.dart';
import 'app/coverage_gaps.dart';
import 'app/coverage_sharing.dart';
import 'app/gps_advert.dart';
import 'app/heard_limit.dart';
import 'app/home_widget.dart';
import 'app/icon_badge.dart';
import 'app/keep_alive.dart';
import 'app/language.dart';
import 'app/packet_log.dart';
import 'app/quiet_call.dart';
import 'app/radio_stats.dart';
import 'app/rule_runner.dart';
import 'app/radios.dart';
import 'app/safety.dart';
import 'app/sos_relay.dart';
import 'app/scheduled_messages.dart';
import 'app/secret_cleanup.dart';
import 'app/sharing.dart';
import 'app/signal_stats.dart';
import 'app/team_tracking.dart';
import 'app/telemetry.dart';
import 'app/connection.dart';
import 'app/fleet_poll.dart';
import 'app/missed_posts.dart';
import 'app/mqtt_bridge.dart';
import 'app/tak_feed.dart';
import 'app/network_stats_sharing.dart';
import 'app/network_scan.dart';
import 'app/weather_warnings.dart';
import 'app/repeater_changes.dart';
import 'app/repeater_clock.dart';
import 'app/updates.dart';
import 'app/zone_alerts.dart';
import 'app/mesh_alerts.dart';
import 'app/node_cleanup.dart';
import 'app/guessed_places.dart' show nearestHopRecorderProvider;
import 'app/node_journal.dart';
import 'app/message_paths.dart';
import 'app/path_graph.dart';
import 'app/route_history.dart';
import 'app/message_filters.dart';
import 'app/notification_replies.dart';
import 'app/notifications.dart';
import 'app/outbox.dart';
import 'l10n/l10n.dart';
import 'screens/app_lock_screen.dart';
import 'screens/conversation_screen.dart';
import 'screens/demo_layer.dart';
import 'screens/home_screen.dart';
import 'screens/radios_screen.dart' show radioRefusalText;
import 'screens/reading_bar.dart';
import 'app/side_chat.dart';
import 'screens/safety_screen.dart';
import 'screens/storage_problem.dart';
import 'widgets/notice.dart';
import 'widgets/system_bars.dart';
import 'app/telemetry_alerts.dart';
import 'app/db_encryption_control.dart';
import 'data/db_encryption.dart' show EncryptionDefault;
import 'screens/page_ground.dart';

void main() {
  LicenseRegistry.addLicense(_fontLicenses);
  runApp(const AppRoot(child: NotoryxApp()));
}

/// The licences of the bundled fonts, for the licence page.
Stream<LicenseEntry> _fontLicenses() async* {
  for (final (font, file) in [
    ('Inter', 'Inter-OFL.txt'),
    ('JetBrains Mono', 'JetBrainsMono-OFL.txt'),
  ]) {
    yield LicenseEntryWithLineBreaks([
      font,
    ], await rootBundle.loadString('assets/fonts/$file'));
  }
}

/// Lets a notification tap open a chat from outside the widget tree.
final _navigator = GlobalKey<NavigatorState>();

/// Lets the cover take away notices that are still showing.
final _messenger = GlobalKey<ScaffoldMessengerState>();

/// Root widget of the app.
class NotoryxApp extends ConsumerWidget {
  const NotoryxApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Not the chat text size: that would redraw the whole app at each step.
    final themes = appThemes(
      ref.watch(
        appearanceProvider.select(
          (a) => (
            theme: a.theme,
            chatScale: 1.0,
            darkOn: a.darkOn,
            darkTheme: a.darkTheme,
          ),
        ),
      ),
    );
    // The cover opens on the first screen, not on a chat that was left open.
    ref.listen(coverModeProvider, (_, up) {
      if (!up) return;
      _navigator.currentState?.popUntil((route) => route.isFirst);
      // A notice can name a chat or a place, and stays when its screen goes.
      _messenger.currentState
        ?..clearSnackBars()
        ..removeCurrentSnackBar();
    });
    // So Back works in the demo, and leaving it ends on the first screen.
    ref.listen(demoProvider, (before, now) {
      if (before == null && now != null) {
        _navigator.currentState?.popUntil((route) => route.isFirst);
      }
    });
    return LockBackGuard(
      child: MaterialApp(
        title: 'NOTORYX Independent',
        navigatorKey: _navigator,
        scaffoldMessengerKey: _messenger,
        theme: grounded(themes.light),
        darkTheme: grounded(themes.dark),
        themeMode: themes.mode,
        locale: ref.watch(languageProvider).value,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (_, child) => SystemBars(
          child: StorageGate(
            child: AppLockGate(
              child: DemoLayer(child: ReadingBar(child: child!)),
            ),
          ),
        ),
        home: const _RadioGate(),
      ),
    );
  }
}

/// Always shows the full app: the connected radio's chats, or the last
/// radio's saved ones when none is connected. Connecting is a screen opened
/// from there. Also sets up message notifications.
class _RadioGate extends ConsumerStatefulWidget {
  const _RadioGate();

  @override
  ConsumerState<_RadioGate> createState() => _RadioGateState();
}

class _RadioGateState extends ConsumerState<_RadioGate> {
  /// A notification tapped before any radio's chats were showing.
  NotificationPayload? _pending;

  /// What the home screen last showed, kept through a connection attempt.
  ({String key, String name})? _shown;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      listenForWidgetTaps(_openSafety);
      await ref.read(messageNotifierProvider).init(_openChat);
    });
  }

  void _openSafety() {
    if (!mounted) return;
    ref.read(demoProvider.notifier).stop();
    _navigator.currentState?.popUntil((route) => route.isFirst);
    _navigator.currentState?.push(
      MaterialPageRoute<void>(builder: (_) => const SafetyScreen()),
    );
  }

  Future<void> _openChat(NotificationPayload tapped) async {
    if (!mounted) return;
    ref.read(demoProvider.notifier).stop();
    // Under the cover a notification opens no chat and leaves no draft.
    if (ref.read(coverModeProvider)) {
      _pending = null;
      return;
    }
    final replies = ref.read(notificationRepliesProvider);
    await replies.takeDraft(tapped);
    // Alerts about no one chat (your own radio) just bring the app up.
    final chat = tapped.chat;
    if (!mounted || chat.thread.isEmpty) return;
    var showing = ref.read(radioKeyProvider);
    if (showing == null || showing.isEmpty) {
      _pending = tapped; // opened once the chats are showing
      return;
    }
    _pending = null;
    // It came in on another radio: that one has to be in use to show it.
    final radios = ref.read(radiosProvider);
    if (tapped.radioKey case final other?
        when other != showing && await radios.knows(other)) {
      final refused = await radios.useKey(other);
      if (!mounted) return;
      if (refused != null) {
        return showNotice(context, radioRefusalText(context.l10n, refused));
      }
      showing = other;
    }
    if (!mounted) return;
    if (!await replies.canOpen(tapped, showing: showing) || !mounted) return;
    if (chatsSideBySide(context)) {
      final id = await chatIdNow(ref.read(storeProvider), showing, chat.thread);
      if (!mounted) return;
      if (id != null && chatsSideBySide(context)) {
        _navigator.currentState?.popUntil((route) => route.isFirst);
        ref
            .read(sideChatProvider.notifier)
            .open(
              SideChat(
                radioKey: showing,
                thread: chat.thread,
                title: chat.title,
                isChannel: chat.isChannel,
                id: id,
              ),
            );
        return;
      }
    }
    _navigator.currentState?.popUntil((route) => route.isFirst);
    _navigator.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => ConversationScreen(
          thread: chat.thread,
          title: chat.title,
          isChannel: chat.isChannel,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Listened, not watched: a packet mustn't rebuild the whole app, and what
    // is watched stands still while another page covers this one.
    // First: what the cover hides must be known before anything is told.
    ref.listen(quietCallProvider, (_, _) {});
    ref.listen(quietReportProvider, (before, now) {
      if (now == null || before != null) return;
      // The real PIN was used: what its second one did comes first.
      _navigator.currentState?.push(
        MaterialPageRoute<void>(builder: (_) => const SafetyScreen()),
      );
    });
    ref.listen(messageAlertsProvider, (_, _) {});
    ref.listen(keepAliveWatcherProvider, (_, _) {});
    ref.listen(radiosProvider, (_, _) {});
    ref.listen(packetLogProvider, (_, _) {});
    ref.listen(repeaterClocksProvider, (_, _) {});
    ref.listen(signalStatsProvider, (_, _) {});
    ref.listen(selfTelemetrySamplerProvider, (_, _) {});
    ref.listen(radioStatsSamplerProvider, (_, _) {});
    ref.listen(checkInWatchdogProvider, (_, _) {});
    ref.listen(sosWatchdogProvider, (_, _) {});
    ref.listen(safetyAgainProvider, (_, _) {});
    ref.listen(tripQuietWatchdogProvider, (_, _) {});
    ref.listen(tripRunnersProvider, (_, _) {});
    ref.listen(sosRelayRunnerProvider, (_, _) {});
    ref.listen(scanRestoreProvider, (_, _) {});
    ref.listen(pathRecorderProvider, (_, _) {});
    ref.listen(updateRunnerProvider, (_, _) {});
    ref.listen(messagePathRecorderProvider, (_, _) {});
    ref.listen(routeHistoryRecorderProvider, (_, _) {});
    ref.listen(journalRecorderProvider, (_, _) {});
    ref.listen(nearestHopRecorderProvider, (_, _) {});
    ref.listen(zoneWatcherProvider, (_, _) {});
    ref.listen(telemetryAlertWatcherProvider, (_, _) {});
    ref.listen(batteryWatchProvider, (_, _) {});
    ref.listen(meshAlertWatcherProvider, (_, _) {});
    ref.listen(repeaterChangeWatcherProvider, (_, _) {});
    ref.listen(silentLinkProvider, (_, _) {});
    ref.listen(dbEncryptionDefaultProvider, (_, done) {
      if (done.value != EncryptionDefault.failed) return;
      if (ref.read(coverModeProvider)) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.pdevNotEncrypted),
          duration: const Duration(seconds: 8),
        ),
      );
    });
    ref.listen(mqttBridgeProvider, (_, _) {});
    ref.listen(missedPostsRunnerProvider, (_, _) {});
    ref.listen(fleetSchedulerProvider, (_, _) {});
    ref.listen(takRunnerProvider, (_, _) {});
    ref.listen(homeWidgetSyncProvider, (_, _) {});
    ref.listen(iconBadgeProvider, (_, _) {});
    ref.listen(scheduledSenderProvider, (_, _) {});
    ref.listen(outboxSenderProvider, (_, _) {});
    ref.listen(heardLimitProvider, (_, _) {});
    ref.listen(notificationRepliesProvider, (_, _) {});
    ref.listen(filterKeeperProvider, (_, _) {});
    ref.listen(botRunnerProvider, (_, _) {});
    ref.listen(ruleRunnerProvider, (_, _) {});
    ref.listen(weatherWarningsProvider, (_, _) {});
    ref.listen(gpsAdvertRunnerProvider, (_, _) {});
    ref.listen(channelCleanerProvider, (_, _) {});
    ref.listen(nodeCleanerProvider, (_, _) {});
    ref.listen(coverageSharingProvider, (_, _) {});
    ref.listen(gapRecorderProvider, (_, _) {});
    ref.listen(networkStatsRunnerProvider, (_, _) {});
    ref.listen(teamTrackingRunnerProvider, (_, _) {});
    ref.listen(shareCleanupProvider, (_, _) {});
    ref.listen(secretCleanupProvider, (_, _) {});
    // Connecting closes the connect screen, and disconnecting closes any
    // open conversation. While reconnecting the chats stay open.
    ref.listen(connectionProvider, (previous, next) {
      bool showsChats(RadioConnectionState? s) =>
          s is Connected || s is Reconnecting || s is ViewingSaved;
      bool live(RadioConnectionState? s) => s is Connected || s is Reconnecting;
      final hasChats = showsChats(next);
      if (live(previous) != live(next)) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
      if (hasChats && _pending != null) {
        final tapped = _pending!;
        WidgetsBinding.instance.addPostFrameCallback((_) => _openChat(tapped));
      }
    });
    // Said over whatever page is open: the connection page is gone by now.
    ref.listen(switchFailureProvider, (_, failure) {
      if (failure == null) return;
      final l10n = context.l10n;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${l10n.connSwitchFailed(failure.name, failure.back)} '
            '${connectionErrorText(l10n, failure.error)}',
          ),
          duration: const Duration(seconds: 8),
        ),
      );
    });
    final state = ref.watch(connectionProvider);
    final saved = ref.watch(savedRadiosProvider);
    // A radio can appear while none is connected, by restoring a backup.
    final radio = saved.value?.firstOrNull;
    final noRadioYet =
        state is ViewingSaved &&
        !(saved.value ?? const []).any((r) => r.publicKey == state.radioKey);
    if ((state is Disconnected || (noRadioYet && radio != null)) &&
        !saved.isLoading) {
      final error = state is Disconnected ? state.error : null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || ref.read(connectionProvider) != state) return;
        ref
            .read(connectionProvider.notifier)
            .viewSaved(
              radioKey: radio?.publicKey ?? '',
              radioName: radio?.name ?? 'NOTORYX Independent',
              error: error,
            );
      });
    }
    _shown = switch (state) {
      Connected(:final radio) => (key: radio.key, name: radio.self.name),
      Reconnecting(:final radioKey, :final radioName) ||
      ViewingSaved(
        :final radioKey,
        :final radioName,
      ) => (key: radioKey, name: radioName),
      _ => _shown,
    };
    return switch (_shown) {
      (:final key, :final name) => HomeScreen(
        // Another radio in use starts the page anew.
        key: ValueKey(ref.watch(radioSwitchesProvider)),
        radioKey: key,
        radioName: name,
      ),
      null => const Scaffold(body: Center(child: CircularProgressIndicator())),
    };
  }
}
