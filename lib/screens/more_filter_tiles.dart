import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/internet_posts.dart' show channelMark;
import '../app/message_filters.dart';
import '../app/spam_filter.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../widgets/choice_tile.dart';

/// How many copies of a repeated post stay visible, and the switches for
/// the other signs of spam.
class MoreFilterTiles extends ConsumerWidget {
  const MoreFilterTiles({super.key, required this.setup});

  final FilterSetup setup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final filters = ref.read(messageFiltersProvider);
    return Column(
      children: [
        if (setup.repeats)
          ChoiceTile<int>(
            key: const ValueKey('filter-copies'),
            title: l10n.clangCopies,
            value: setup.copies,
            choices: {for (final n in spamCopyChoices) n: '$n'},
            onChanged: (n) => unawaited(filters.setCopies(n)),
          ),
        SwitchListTile(
          key: const ValueKey('filter-crowds'),
          title: Text(l10n.clangCrowds),
          subtitle: Text(l10n.clangCrowdsDetail),
          value: setup.crowds,
          onChanged: (on) => unawaited(filters.setCrowds(on: on)),
        ),
        SwitchListTile(
          key: const ValueKey('filter-runs'),
          title: Text(l10n.clangRuns),
          subtitle: Text(l10n.clangRunsDetail),
          value: setup.runs,
          onChanged: (on) => unawaited(filters.setRuns(on: on)),
        ),
      ],
    );
  }
}

/// The channels of the radio [radioKey] whose posts are left alone, in one
/// line. Nothing when there are none.
class UnfilteredChannels extends ConsumerWidget {
  const UnfilteredChannels({
    super.key,
    required this.radioKey,
    required this.setup,
  });

  final String radioKey;
  final FilterSetup setup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final names = [
      for (final c in ref.watch(channelsProvider(radioKey)).value ?? const [])
        if (setup.unfiltered.contains(channelMark(c.secret))) c.name,
    ];
    return names.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(context.l10n.clangUnfiltered(names.join(', '))),
          );
  }
}

/// The switch for filtering one channel, the one in [thread].
class ChannelFilterTile extends ConsumerWidget {
  const ChannelFilterTile({
    super.key,
    required this.radioKey,
    required this.thread,
  });

  final String radioKey;
  final String thread;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final setup = ref.watch(filterSetupProvider).value;
    final secret = ref
        .watch(channelsProvider(radioKey))
        .value
        ?.where((c) => Threads.channel(c.slot) == thread)
        .firstOrNull
        ?.secret;
    if (setup == null || secret == null) return const SizedBox.shrink();
    return SwitchListTile(
      key: const ValueKey('filter-here'),
      title: Text(l10n.clangFilterHere),
      subtitle: Text(l10n.clangFilterHereDetail),
      value: !setup.unfiltered.contains(channelMark(secret)),
      onChanged: (on) => unawaited(
        ref.read(messageFiltersProvider).setFiltered(secret, on: on),
      ),
    );
  }
}
