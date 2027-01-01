import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/region_tag.dart' show channelMark;
import '../app/weather_warnings.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';

/// Official weather warnings: on this phone, and on a channel when the
/// person wants that too.
class WeatherWarningsScreen extends ConsumerWidget {
  const WeatherWarningsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final settings =
        ref.watch(weatherWarningSettingsProvider).value ??
        const WeatherWarningSettings();
    final status = ref.watch(weatherWarningsProvider);
    void change(
      WeatherWarningSettings Function(WeatherWarningSettings now) how,
    ) => unawaited(changeWeatherWarnings(ref.read(storeProvider), how));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.gautWarnTitle)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          SwitchListTile(
            title: Text(l10n.gautWarnOn),
            subtitle: Text('${l10n.gautWarnSub}. ${l10n.gautWarnOnHelp}'),
            isThreeLine: true,
            value: settings.on,
            onChanged: (on) => change((s) => s.copyWith(on: on)),
          ),
          if (settings.on) ...[
            SwitchListTile(
              title: Text(l10n.gautWarnModerate),
              subtitle: Text(l10n.gautWarnModerateHelp),
              value: settings.moderate,
              onChanged: (on) => change((s) => s.copyWith(moderate: on)),
            ),
            SwitchListTile(
              title: Text(l10n.gautWarnPost),
              subtitle: Text(l10n.gautWarnPostHelp),
              isThreeLine: true,
              value: settings.post,
              onChanged: (on) => change((s) => s.copyWith(post: on)),
            ),
            if (settings.post) _ChannelPick(settings: settings),
            const Divider(),
            _Status(status: status),
          ],
        ],
      ),
    );
  }
}

/// Picks the channel of the radio in front for the posts.
class _ChannelPick extends ConsumerWidget {
  const _ChannelPick({required this.settings});

  final WeatherWarningSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider) ?? '';
    final channels = [
      for (final c
          in ref.watch(channelsProvider(radioKey)).value ?? const <Channel>[])
        if (c.name.isNotEmpty) c,
    ];
    final picked = settings.channels[radioKey];
    final there = channels.any((c) => channelMark(c.secret) == picked?.mark);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: Text(l10n.gautWarnChannel),
          subtitle: there
              ? null
              : Text(
                  picked == null
                      ? l10n.gautWarnPickChannel
                      : l10n.gautWarnChannelGone(picked.name),
                ),
        ),
        RadioGroup<String>(
          groupValue: picked?.mark,
          onChanged: (mark) {
            final c = channels
                .where((c) => channelMark(c.secret) == mark)
                .firstOrNull;
            if (c == null || radioKey.isEmpty) return;
            unawaited(
              changeWeatherWarnings(
                ref.read(storeProvider),
                (s) => s.copyWith(
                  channels: {
                    ...s.channels,
                    radioKey: (mark: channelMark(c.secret), name: c.name),
                  },
                ),
              ),
            );
          },
          child: Column(
            children: [
              for (final c in channels)
                RadioListTile<String>(
                  title: Text(c.name),
                  subtitle: mayPostWarnings(c.secret)
                      ? null
                      : Text(l10n.gautWarnNotPublic),
                  value: channelMark(c.secret),
                  enabled: mayPostWarnings(c.secret),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// How the last look went, and the warnings that hold now.
class _Status extends ConsumerWidget {
  const _Status({required this.status});

  final WarningStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final words = MaterialLocalizations.of(context);
    String time(DateTime at) =>
        '${words.formatShortMonthDay(at.toLocal())} '
        '${words.formatTimeOfDay(TimeOfDay.fromDateTime(at.toLocal()))}';
    final trouble = switch (status.look) {
      WarningLook.noPosition => l10n.gautWarnNoPosition,
      WarningLook.noCoverage => l10n.gautWarnNoCoverage,
      WarningLook.unreachable => l10n.gautWarnUnreachable(status.failures),
      WarningLook.ok || null => null,
    };
    final unposted = switch (status.problem) {
      WarningPostProblem.limited => l10n.ruleHeldArea,
      WarningPostProblem.hourFull => l10n.ruleHeldLimit,
      WarningPostProblem.notSent => l10n.gautWarnNotSent,
      // The channel list above says these.
      WarningPostProblem.noChannel ||
      WarningPostProblem.channelGone ||
      null => null,
    };
    final connected = ref.watch(connectionProvider) is Connected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: Icon(
            trouble == null ? Icons.schedule : Icons.warning_amber_outlined,
          ),
          title: Text(switch (status.at) {
            null => l10n.gautWarnNoLook,
            final at => l10n.gautWarnLooked(time(at)),
          }),
          subtitle: trouble == null
              ? null
              : Text(
                  [
                    trouble,
                    if (status.look == WarningLook.unreachable)
                      if (status.answeredAt case final at?)
                        l10n.gautWarnLastAnswer(time(at)),
                  ].join('\n'),
                ),
        ),
        if (unposted != null)
          ListTile(
            leading: const Icon(Icons.warning_amber_outlined),
            title: Text(unposted),
          ),
        if (status.look == WarningLook.ok && status.warnings.isEmpty)
          ListTile(
            leading: const Icon(Icons.check),
            title: Text(l10n.gautWarnNone),
          ),
        for (final w in status.warnings)
          ListTile(
            leading: const Icon(Icons.thunderstorm_outlined),
            title: Text(w.event),
            subtitle: Text('${l10n.gautWarnUntil(time(w.ends))}\n${w.area}'),
          ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextButton(
              onPressed: connected
                  ? () => unawaited(
                      ref.read(weatherWarningsProvider.notifier).lookNow(),
                    )
                  : null,
              child: Text(l10n.gautWarnLookNow),
            ),
          ),
        ),
      ],
    );
  }
}
