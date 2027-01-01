import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/appearance.dart';
import '../app/connection.dart';
import '../app/incoming_link.dart';
import '../app/demo.dart';
import '../app/language.dart';
import '../app/message_filters.dart';
import '../app/message_paths.dart';
import '../app/network_scan.dart';
import '../app/guessed_places.dart' show nearestHopRecorderProvider;
import '../app/node_journal.dart';
import '../app/outbox.dart';
import '../app/packet_log.dart';
import '../app/path_graph.dart';
import '../app/radio_stats.dart';
import '../app/route_history.dart';
import '../app/scheduled_messages.dart';
import '../app/telemetry.dart';
import '../l10n/l10n.dart';
import '../widgets/system_bars.dart';
import 'app_lock_screen.dart' show BackStaysOnTop;
import 'home_screen.dart';
import 'page_ground.dart';

/// The pages of the demo, for Back.
final demoNavigator = GlobalKey<NavigatorState>();

/// Shows the demo over the app while it runs. The app under it keeps its
/// state and its radio, but can't be seen, tapped or read out.
class DemoLayer extends ConsumerWidget {
  const DemoLayer({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(demoProvider);
    // A link opened from outside is meant for the real app.
    ref.listen(incomingLinkProvider, (_, link) {
      if (link != null) ref.read(demoProvider.notifier).stop();
    });
    final running = session != null;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Always the same widgets around it, so it is never built anew.
        BackStaysOnTop(
          covered: running,
          child: ExcludeFocus(
            excluding: running,
            child: TickerMode(
              enabled: !running,
              child: Offstage(offstage: running, child: child),
            ),
          ),
        ),
        if (session != null)
          UncontrolledProviderScope(
            key: ObjectKey(session),
            container: session.container,
            child: const _DemoApp(),
          ),
      ],
    );
  }
}

class _DemoApp extends ConsumerStatefulWidget {
  const _DemoApp();

  @override
  ConsumerState<_DemoApp> createState() => _DemoAppState();
}

class _DemoAppState extends ConsumerState<_DemoApp> {
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  @override
  Widget build(BuildContext context) {
    ref.listen(demoRefusalsProvider, (_, _) {
      final messenger = _messenger.currentState;
      if (messenger == null) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(messenger.context.l10n.demoGateBody)),
        );
    });
    final themes = appThemes(ref.watch(appearanceProvider));
    return MaterialApp(
      navigatorKey: demoNavigator,
      scaffoldMessengerKey: _messenger,
      theme: grounded(themes.light),
      darkTheme: grounded(themes.dark),
      themeMode: themes.mode,
      locale: ref.watch(languageProvider).value,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      // Above every page and dialog of the demo.
      builder: (context, child) => SystemBars(
        child: Column(
          children: [
            const DemoBanner(),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: child!,
              ),
            ),
          ],
        ),
      ),
      home: const _DemoHome(),
    );
  }
}

/// Says all the time that this is a demo, with the way out.
class DemoBanner extends ConsumerWidget {
  const DemoBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('demo-banner'),
      color: scheme.tertiaryContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 8, 4),
          child: Row(
            children: [
              Icon(
                Icons.science_outlined,
                size: 20,
                color: scheme.onTertiaryContainer,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  context.l10n.demoBanner,
                  style: TextStyle(color: scheme.onTertiaryContainer),
                ),
              ),
              TextButton(
                key: const ValueKey('demo-leave'),
                style: TextButton.styleFrom(
                  foregroundColor: scheme.onTertiaryContainer,
                  minimumSize: const Size(48, 48),
                ),
                onPressed: ref.read(leaveDemoProvider),
                child: Text(context.l10n.demoLeave),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The demo radio's home screen, once it is connected.
class _DemoHome extends ConsumerWidget {
  const _DemoHome();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Those of the app's own that only record or send to the radio. The
    // ones that warn, share or upload are left out.
    ref.listen(packetLogProvider, (_, _) {});
    ref.listen(selfTelemetrySamplerProvider, (_, _) {});
    ref.listen(radioStatsSamplerProvider, (_, _) {});
    ref.listen(scanRestoreProvider, (_, _) {});
    ref.listen(pathRecorderProvider, (_, _) {});
    ref.listen(messagePathRecorderProvider, (_, _) {});
    ref.listen(routeHistoryRecorderProvider, (_, _) {});
    ref.listen(journalRecorderProvider, (_, _) {});
    ref.listen(nearestHopRecorderProvider, (_, _) {});
    ref.listen(outboxSenderProvider, (_, _) {});
    ref.listen(scheduledSenderProvider, (_, _) {});
    ref.listen(filterKeeperProvider, (_, _) {});
    ref.listen(connectionProvider, (before, now) {
      // Letting go of the only radio there is ends the demo.
      if (now is Disconnected && before is! Disconnected) {
        ref.read(leaveDemoProvider)();
      }
    });
    final (key, name) = switch (ref.watch(connectionProvider)) {
      Connected(:final radio) => (radio.key, radio.self.name),
      Reconnecting(:final radioKey, :final radioName) => (radioKey, radioName),
      _ => (null, ''),
    };
    if (key == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return HomeScreen(radioKey: key, radioName: name);
  }
}

/// What the connection page says in the demo.
class DemoConnectionPage extends ConsumerWidget {
  const DemoConnectionPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.connTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.demoTitle, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(l10n.demoAbout),
          const SizedBox(height: 16),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton(
              onPressed: ref.read(leaveDemoProvider),
              child: Text(l10n.demoLeave),
            ),
          ),
        ],
      ),
    );
  }
}
