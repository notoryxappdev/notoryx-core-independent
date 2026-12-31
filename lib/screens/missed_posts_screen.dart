import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/demo_mode.dart';
import '../app/missed_posts.dart';
import '../app/observer_reach.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import 'demo_gate.dart';

/// Getting channel posts the radio missed from the analyzer server: what it
/// does and sends, the switch, the area and the server.
class MissedPostsScreen extends ConsumerWidget {
  const MissedPostsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final settings = ref.watch(missedPostsProvider).value;
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.cmsgMissedTitle)),
      body: settings == null
          ? const Center(child: CircularProgressIndicator())
          : _Settings(settings),
    );
  }
}

class _Settings extends ConsumerStatefulWidget {
  const _Settings(this.settings);

  final MissedPosts settings;

  @override
  ConsumerState<_Settings> createState() => _SettingsState();
}

class _SettingsState extends ConsumerState<_Settings> {
  late final TextEditingController _area;
  late final TextEditingController _server;
  bool _badArea = false;
  bool _badServer = false;

  @override
  void initState() {
    super.initState();
    _area = TextEditingController(
      text: widget.settings.area?.replaceAll(',', ', '),
    );
    _server = TextEditingController(
      text: ref.read(observerReachProvider).server,
    );
  }

  @override
  void dispose() {
    _area.dispose();
    _server.dispose();
    super.dispose();
  }

  /// Saves the area as it is typed, on or off as [on] says. Without a good
  /// one it is switched off, so it never goes on asking about another.
  Future<void> _save({required bool on}) async {
    final area = readMissedArea(_area.text);
    setState(() => _badArea = area == null && (on || _area.text.isNotEmpty));
    await saveMissedPosts(
      ref.read(storeProvider),
      MissedPosts(on: on, area: area),
    );
  }

  Future<void> _setServer(String url) async {
    final ok = await ref.read(observerReachProvider.notifier).setServer(url);
    if (mounted) setState(() => _badServer = !ok);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final on = widget.settings.on;
    final host = ref.watch(observerReachProvider).host;
    final server = ref.watch(observerReachProvider).server;
    final pace = ref.watch(missedPostsPaceProvider).value?.on(server);
    final small = Theme.of(context).textTheme.bodySmall;
    ref.listen(observerReachProvider, (old, next) {
      if (old?.server != next.server && _server.text != next.server) {
        _server.text = next.server;
      }
    });
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: Gap.lg),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
          child: Text(l10n.cmsgMissedAbout(host)),
        ),
        const SizedBox(height: Gap.md),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
          child: Text(l10n.cmsgMissedSends, style: small),
        ),
        const SizedBox(height: Gap.md),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
          child: TextField(
            key: const ValueKey('missed-area'),
            controller: _area,
            maxLength: 40,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: l10n.cmsgMissedArea,
              helperText: l10n.cmsgMissedAreaHint,
              helperMaxLines: 6,
              errorText: _badArea ? l10n.cmsgMissedAreaBad : null,
              errorMaxLines: 6,
              counterText: '',
            ),
            onSubmitted: (_) => _save(on: on),
            onTapOutside: (_) {
              FocusScope.of(context).unfocus();
              _save(on: on);
            },
          ),
        ),
        SwitchListTile(
          key: const ValueKey('missed-on'),
          title: Text(l10n.cmsgMissedSwitch),
          value: on,
          onChanged: (on) => _save(on: on),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
          child: TextField(
            key: const ValueKey('missed-server'),
            controller: _server,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: l10n.reachServer,
              errorText: _badServer ? l10n.reachServerInvalid : null,
            ),
            onSubmitted: _setServer,
          ),
        ),
        if (on && pace != null)
          Padding(
            padding: const EdgeInsets.all(Gap.lg),
            child: Semantics(
              liveRegion: true,
              child: Text(_outcome(context, pace)),
            ),
          ),
      ],
    );
  }

  String _outcome(BuildContext context, MissedPostsPace pace) {
    final l10n = context.l10n;
    final local = MaterialLocalizations.of(context);
    return [
      if (pace.okAt case final at?)
        l10n.cmsgMissedOkAt(
          '${local.formatShortMonthDay(at)} '
          '${local.formatTimeOfDay(TimeOfDay.fromDateTime(at))}',
        )
      else
        l10n.cmsgMissedNever,
      if (pace.fails > 0) l10n.cmsgMissedFailed,
    ].join('\n');
  }
}
