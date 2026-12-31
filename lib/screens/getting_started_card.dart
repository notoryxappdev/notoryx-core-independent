import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/getting_started.dart';
import '../l10n/l10n.dart';
import 'area_screen.dart';
import 'channel_directory_screen.dart';
import 'chats_tab.dart';
import 'radio_settings_screen.dart';
import 'safety_screen.dart';
import 'setup_guide_screen.dart';
import 'tools_screen.dart';

String _stepTitle(AppLocalizations l10n, StartStep step) => switch (step) {
  StartStep.connect => l10n.gsConnect,
  StartStep.area => l10n.gsArea,
  StartStep.profile => l10n.setupNameStep,
  StartStep.channel => l10n.gsChannel,
  StartStep.message => l10n.setupMessageStep,
  StartStep.safety => l10n.gsSafety,
  StartStep.tools => l10n.gsTools,
};

IconData _stepIcon(StartStep step) => switch (step) {
  StartStep.connect => Icons.link,
  StartStep.area => Icons.public,
  StartStep.profile => Icons.badge_outlined,
  StartStep.channel => Icons.travel_explore,
  StartStep.message => Icons.send_outlined,
  StartStep.safety => Icons.health_and_safety_outlined,
  StartStep.tools => Icons.apps,
};

Widget _stepPage(StartStep step) => switch (step) {
  StartStep.connect => const SetupGuideScreen(),
  StartStep.area => const AreaScreen(),
  StartStep.profile => const RadioSettingsScreen(),
  StartStep.channel => const ChannelDirectoryScreen(),
  StartStep.message => const _MessageStepPage(),
  StartStep.safety => const SafetyScreen(),
  StartStep.tools => const ToolsScreen(),
};

/// Steps that only make sense with a radio connected.
bool _needsRadio(StartStep step) =>
    step == StartStep.area ||
    step == StartStep.profile ||
    step == StartStep.message ||
    step == StartStep.channel;

/// A short checklist on Home for someone new: connect, use the
/// area's settings, name the radio, find a channel, send a message, set up
/// safety and look through the tools. A step is ticked by what happened, not
/// by opening it. Folded to one line until opened; gone once every step
/// is done or the person hides it.
class GettingStartedCard extends ConsumerStatefulWidget {
  const GettingStartedCard({super.key});

  @override
  ConsumerState<GettingStartedCard> createState() => _GettingStartedCardState();
}

class _GettingStartedCardState extends ConsumerState<GettingStartedCard> {
  bool _open = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _keep(ref.read(startStepsSeenProvider));
    });
  }

  void _keep(Set<StartStep> seen) {
    if (seen.isEmpty) return;
    unawaited(ref.read(gettingStartedProvider.notifier).markAllDone(seen));
  }

  Future<void> _openStep(StartStep step) async {
    // Looking through the tools is the one step that is only looking.
    if (step == StartStep.tools) {
      unawaited(ref.read(gettingStartedProvider.notifier).markDone(step));
    }
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => _stepPage(step)));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(gettingStartedProvider).value;
    if (state == null || state.hidden) return const SizedBox.shrink();
    // A step done once stays done, also when its radio is put away.
    ref.listen(startStepsSeenProvider, (_, seen) => _keep(seen));
    final done = ref.watch(startStepsDoneProvider);
    final total = StartStep.values.length;
    if (done.length >= total) return const SizedBox.shrink();
    final connected = ref.watch(connectionProvider) is Connected;
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Card(
      key: const ValueKey('getting-started'),
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const ValueKey('getting-started-header'),
            leading: Icon(
              Icons.flag_outlined,
              color: theme.colorScheme.primary,
            ),
            title: Text(l10n.gettingStarted),
            subtitle: Text(l10n.gettingStartedProgress(done.length, total)),
            trailing: Icon(_open ? Icons.expand_less : Icons.expand_more),
            onTap: () => setState(() => _open = !_open),
          ),
          if (_open) ...[
            LinearProgressIndicator(
              value: done.length / total,
              minHeight: 3,
              semanticsLabel: l10n.gettingStarted,
            ),
            for (final step in StartStep.values)
              _StepTile(
                step: step,
                done: done.contains(step),
                enabled: connected || !_needsRadio(step),
                onTap: () => _openStep(step),
              ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                key: const ValueKey('getting-started-hide'),
                onPressed: () =>
                    ref.read(gettingStartedProvider.notifier).setHidden(true),
                child: Text(l10n.gsHideList),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The chats, to send a first message from.
class _MessageStepPage extends ConsumerWidget {
  const _MessageStepPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.chatsTitle)),
    body: ChatsTab(radioKey: ref.watch(radioKeyProvider) ?? ''),
  );
}

class _StepTile extends StatelessWidget {
  const _StepTile({
    required this.step,
    required this.done,
    required this.enabled,
    required this.onTap,
  });

  final StartStep step;
  final bool done;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return ListTile(
      key: ValueKey('getting-started-${step.name}'),
      dense: true,
      enabled: enabled && !done,
      leading: Icon(_stepIcon(step)),
      title: Text(
        _stepTitle(l10n, step),
        style: done
            ? const TextStyle(decoration: TextDecoration.lineThrough)
            : null,
      ),
      subtitle: enabled || done ? null : Text(l10n.connectARadioToUseThis),
      // A tick and the word for it, so done never rests on colour alone.
      trailing: done
          ? Semantics(
              label: l10n.gsDone,
              child: Icon(Icons.check_circle, color: theme.colorScheme.primary),
            )
          : const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}
