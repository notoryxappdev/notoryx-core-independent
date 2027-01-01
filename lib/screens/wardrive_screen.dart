import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/share_button.dart';
import '../app/distance_text.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/range_rings.dart';
import '../app/wardrive.dart';
import '../app/wardrive_files.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../widgets/choice_tile.dart';
import '../widgets/notice.dart';
import 'coverage_screen.dart';
import 'coverage_share_screen.dart';
import 'wardrive_guide_screen.dart';
import 'wardrive_map.dart';
import 'wardrive_noise.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';
import '../widgets/light_tap.dart';

export 'wardrive_map.dart' show wardriveColor;

/// Asks [body], and says whether the person agreed.
Future<bool> askFirst(
  BuildContext context, {
  required String title,
  required String body,
  required String yes,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(body)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(dialog.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

/// Starts and stops a wardrive, and shows drives on a map.
///
/// With [embedded] it leaves out its own title bar, for a page that has one.
class WardriveScreen extends ConsumerStatefulWidget {
  const WardriveScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<WardriveScreen> createState() => _WardriveScreenState();
}

class _WardriveScreenState extends ConsumerState<WardriveScreen> {
  int? _shown;
  bool _all = false;
  String? _repeater;

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _start({bool makeRoom = false}) async {
    final l10n = context.l10n;
    final result = await ref
        .read(wardriveProvider.notifier)
        .start(makeRoom: makeRoom);
    if (!mounted) return;
    switch (result) {
      case WardriveStart.started || WardriveStart.running:
        setState(() => _all = false);
      case WardriveStart.noRadio:
        showNotice(context, l10n.connectToStartWardrive);
      case WardriveStart.scanning:
        showNotice(context, l10n.wdScanning);
      case WardriveStart.noRepeater:
        showNotice(context, l10n.wdPickRepeater);
      case WardriveStart.noChannel:
        final channel = await _channelName();
        if (mounted) showNotice(context, l10n.wdNoChannel(channel));
      case WardriveStart.askChannel:
        final channel = await _channelName();
        if (!mounted) return;
        final yes = await askFirst(
          context,
          title: l10n.wdChannelAsk(channel),
          body: l10n.wdChannelAskBody(wardrivePingText, channel),
          yes: l10n.wdChannelAgree,
        );
        if (!yes || !mounted) return;
        await ref.read(wardriveProvider.notifier).agreeToChannel();
        if (mounted) await _start(makeRoom: makeRoom);
      case WardriveStart.full:
        final yes = await askFirst(
          context,
          title: l10n.wdFullTitle,
          body: l10n.wdFullBody(maxDrives),
          yes: l10n.delete,
        );
        if (yes && mounted) await _start(makeRoom: true);
    }
  }

  Future<String> _channelName() async =>
      (await ref.read(wardriveSettingsProvider.future)).channel;

  Future<void> _delete(WardriveRow drive) async {
    final yes = await askFirst(
      context,
      title: context.l10n.wdDeleteTitle(drive.name),
      body: context.l10n.wdDeleteBody,
      yes: context.l10n.delete,
    );
    if (!yes || !mounted) return;
    if (_shown == drive.id) setState(() => _shown = null);
    await deleteWardrive(ref.read(databaseProvider), drive.id);
  }

  Future<void> _export(WardriveRow row, [ShareFrom? share]) async {
    final l10n = context.l10n;
    final format = await pickChoice<WardriveFormat>(
      context,
      title: share == null ? l10n.wdExport : l10n.gshrShare,
      value: null,
      choices: {
        WardriveFormat.geoJson: l10n.wdExportGeoJson,
        WardriveFormat.gpx: 'GPX',
        WardriveFormat.kml: 'KML',
        WardriveFormat.csv: 'CSV',
      },
    );
    if (format == null || !mounted) return;
    String said;
    try {
      final db = ref.read(databaseProvider);
      final save = ref.read(wardriveFileSaverProvider);
      final id = await driveFileId(ref.read(storeProvider), row.id);
      final drive = (await loadDrives(db, only: row.id)).single;
      final text = wardriveFile(drive, format, fileId: id);
      final saved = await handOver(
        share,
        save,
        wardriveFileName(drive, format),
        Uint8List.fromList(utf8.encode(text)),
      );
      if (saved == null) return;
      said = saved ? l10n.placesFileSaved : l10n.notSaved;
    } on Object catch (e) {
      said = l10n.exportFailed(e);
    }
    if (mounted) showNotice(context, said);
  }

  Future<void> _import() async {
    final l10n = context.l10n;
    String said;
    try {
      final db = ref.read(databaseProvider);
      final bytes = await ref.read(wardriveFilePickerProvider)();
      if (bytes == null) return;
      final result = await importDrive(
        db,
        bytes,
        name: (at) => l10n.driveNamed(driveTime(at)),
      );
      switch (result) {
        case DriveImported(:final drive, :final points, :final left):
          if (mounted) setState(() => _shown = drive);
          said = [
            l10n.wdImported(points),
            if (left > 0) l10n.wdImportLeft(left),
          ].join(' ');
        case DriveNotImported(:final problem):
          said = switch (problem) {
            WardriveFileProblem.tooBig => l10n.wdImportTooBig,
            WardriveFileProblem.notADrive => l10n.wdImportBad,
            WardriveFileProblem.already => l10n.wdImportAlready,
            WardriveFileProblem.full => l10n.wdImportFull(maxDrives),
          };
      }
    } on Object {
      said = l10n.wdImportBad;
    }
    if (mounted) showNotice(context, said);
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final l10n = context.l10n;
    final active = ref.watch(wardriveProvider);
    final recorder = ref.read(wardriveProvider.notifier);
    final going = recorder.going;
    final connected = ref.watch(connectionProvider) is Connected;
    final covered = ref.watch(coverModeProvider);
    final drives = ref.watch(wardrivesProvider).value ?? const [];
    final saved = ref.watch(wardriveSettingsProvider).value;
    final settings = saved ?? const WardriveSettings();
    final shown = active ?? _shown ?? drives.firstOrNull?.id;
    final data = shown == null
        ? const <DriveData>[]
        : ref.watch(driveDataProvider(_all ? null : shown)).value ?? const [];
    final records = [for (final d in data.reversed) ...d.records];
    final repeaters = {
      for (final r in records)
        for (final reply in r.replies) reply.repeater,
    }.toList()..sort();
    final repeater = repeaters.contains(_repeater) ? _repeater : null;
    final known = ref.watch(knownRepeatersProvider);
    final metas = ref.watch(wardriveMetasProvider).value ?? const {};
    final actions = [
      IconButton(
        tooltip: l10n.wdGuide,
        icon: const Icon(Icons.help_outline),
        onPressed: () => _push(const WardriveGuideScreen()),
      ),
      if (!widget.embedded)
        IconButton(
          tooltip: l10n.coverage,
          icon: const Icon(Icons.hexagon_outlined),
          onPressed: () => _push(const CoverageScreen()),
        ),
    ];
    final list = ListView(
      children: [
        if (widget.embedded)
          Row(mainAxisAlignment: MainAxisAlignment.end, children: actions),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(l10n.wardriveIntro),
        ),
        const CoverageShareTile(),
        if (!going && saved != null) _WardriveOptions(settings: settings),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: going
              ? Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        icon: const Icon(Icons.stop),
                        label: Text(l10n.stopWardrive),
                        onPressed: recorder.stop,
                      ),
                    ),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.cell_tower),
                        label: Text(l10n.wdPingNow),
                        onPressed: connected
                            ? () => recorder.ping(now: true)
                            : null,
                      ),
                    ),
                  ],
                )
              : FilledButton.icon(
                  icon: const Icon(Icons.play_arrow),
                  label: Text(l10n.startWardrive),
                  onPressed: connected ? _start : null,
                ),
        ),
        if (!connected && !going)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.connectToStartWardrive),
          ),
        if (recorder.lastResult case final result?)
          ListTile(title: Text(result)),
        if (drives.isNotEmpty)
          _ViewChips(
            settings: settings,
            all: _all,
            onAll: (all) => setState(() => _all = all),
            repeater: repeater,
            repeaters: {
              for (final id in repeaters) id: repeaterLabel(known, id),
            },
            onRepeater: (id) => setState(() => _repeater = id),
          ),
        if (records.isNotEmpty) ...[
          WardriveMap(
            key: ValueKey('$shown:$_all:${active != null}'),
            records: records,
            square: settings.square,
            live: active != null,
            repeater: repeater,
          ),
          if (repeater == null)
            const _Legend()
          else
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                l10n.wardriveLegend,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (!_all)
            WardriveNoiseCard(
              key: ValueKey('noise:$shown'),
              noise: data.firstOrNull?.noise ?? const [],
              records: records,
            ),
          _StatsTile(records: records, square: settings.square),
        ],
        ListTile(
          title: Text(l10n.savedDrives),
          trailing: covered
              ? null
              : TextButton.icon(
                  icon: const Icon(Icons.file_open_outlined),
                  label: Text(l10n.wdImport),
                  onPressed: _import,
                ),
        ),
        if (drives.isEmpty) ListTile(title: Text(l10n.noDrivesYet)),
        for (final d in drives)
          ListTile(
            selected: d.id == shown,
            title: Text(d.name),
            subtitle: switch (metas[d.id]) {
              WardriveMeta(cutShort: true) => Text(l10n.wdCutShort),
              WardriveMeta(imported: true) => Text(l10n.wdFromFile),
              _ => null,
            },
            onTap: () => setState(() {
              _shown = d.id;
              _all = false;
            }),
            trailing: d.id == active
                ? const Icon(Icons.radio_button_on)
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: l10n.wdExport,
                        icon: const Icon(Icons.save_alt),
                        onPressed: () => _export(d),
                      ),
                      ShareIconButton(onShare: (from) => _export(d, from)),
                      IconButton(
                        tooltip: l10n.deleteDrive,
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _delete(d),
                      ),
                    ],
                  ),
          ),
      ],
    );
    return widget.embedded
        ? list
        : Scaffold(
            appBar: AppBar(title: Text(l10n.wardrive), actions: actions),
            body: list,
          );
  }
}

/// The choices for the next drive.
class _WardriveOptions extends ConsumerWidget {
  const _WardriveOptions({required this.settings});

  final WardriveSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final save = ref.read(wardriveSettingsProvider.notifier).save;
    final known = ref.watch(knownRepeatersProvider);
    final names = {for (final k in known) k.key: k.name};
    final radioKey = ref.watch(radioKeyProvider);
    final channels = {
      wardriveChannelName,
      if (radioKey != null)
        for (final c
            in ref.watch(channelsProvider(radioKey)).value ?? const <Channel>[])
          if (channelForPings(c)) c.name,
    };
    final posts =
        settings.mode == WardriveMode.channel ||
        settings.mode == WardriveMode.hybrid;
    return Column(
      children: [
        ChoiceTile<WardriveMode>(
          title: l10n.wdMode,
          value: settings.mode,
          choices: {
            WardriveMode.discovery: l10n.wdModeDiscovery,
            WardriveMode.trace: l10n.wdModeTrace,
            WardriveMode.channel: l10n.wdModeChannel,
            WardriveMode.hybrid: l10n.wdModeHybrid,
          },
          onChanged: (mode) => save(settings.copyWith(mode: mode)),
        ),
        if (settings.mode == WardriveMode.trace)
          names.isEmpty
              ? ListTile(title: Text(l10n.wdNoRepeaters))
              : ChoiceTile<String>(
                  title: l10n.wdTraceRepeater,
                  value: settings.traceKey,
                  choices: names,
                  onChanged: (key) => save(settings.copyWith(traceKey: key)),
                ),
        if (posts)
          ChoiceTile<String>(
            title: l10n.wdChannel,
            value: channels.contains(settings.channel)
                ? settings.channel
                : null,
            choices: {for (final name in channels) name: name},
            detail: l10n.wdChannelNote,
            onChanged: (name) => save(settings.copyWith(channel: name)),
          ),
        ChoiceTile<Duration>(
          title: l10n.pingEvery,
          value: settings.every,
          choices: {
            for (final d in wardriveIntervals)
              d: d.inMinutes == 0 ? '${d.inSeconds} s' : '${d.inMinutes} min',
          },
          onChanged: (d) => save(settings.copyWith(every: d)),
        ),
        ExpansionTile(
          title: Text(l10n.wdMore),
          children: [
            ChoiceTile<int>(
              title: l10n.wdQuietDays,
              detail: l10n.wdQuietDaysNote,
              value: settings.quietDays,
              choices: {
                for (final d in wardriveQuietDays)
                  d: d == 0 ? l10n.off : l10n.keepDays(d),
              },
              onChanged: (d) => save(settings.copyWith(quietDays: d)),
            ),
            SwitchListTile(
              title: Text(l10n.wdPassiveSwitch),
              subtitle: Text(l10n.wdPassiveNote),
              value: settings.passive,
              onChanged: (on) => save(settings.copyWith(passive: on)),
            ),
            ChoiceTile<String>(
              title: l10n.wdCar,
              detail: l10n.wdCarNote,
              value: settings.carKey ?? '',
              choices: {'': l10n.wdNone, ...names},
              onChanged: (key) => save(
                settings.copyWith(carKey: () => key.isEmpty ? null : key),
              ),
            ),
            SwitchListTile(
              title: Text(l10n.wdStrong),
              subtitle: Text(l10n.wdStrongNote(wardriveTooStrong)),
              value: settings.ignoreStrong,
              onChanged: (on) => save(settings.copyWith(ignoreStrong: on)),
            ),
            SwitchListTile(
              title: Text(l10n.wdNoiseSwitch),
              value: settings.noise,
              onChanged: (on) => save(settings.copyWith(noise: on)),
            ),
            if (ref.watch(wardriveScreenOffProvider))
              SwitchListTile(
                title: Text(l10n.wdScreenOff),
                subtitle: Text(l10n.wdScreenOffNote),
                value: settings.screenOff,
                onChanged: (on) => save(settings.copyWith(screenOff: on)),
              ),
          ],
        ),
      ],
    );
  }
}

/// What the map shows: the size of the squares, one drive or all, and one
/// repeater or all.
class _ViewChips extends ConsumerWidget {
  const _ViewChips({
    required this.settings,
    required this.all,
    required this.onAll,
    required this.repeater,
    required this.repeaters,
    required this.onRepeater,
  });

  final WardriveSettings settings;
  final bool all;
  final ValueChanged<bool> onAll;
  final String? repeater;

  /// Names by id.
  final Map<String, String> repeaters;
  final ValueChanged<String?> onRepeater;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Wrap(
        spacing: 8,
        children: [
          ActionChip(
            avatar: const Icon(Icons.grid_on),
            label: Text(
              shownLimit(
                settings.square.toDouble(),
                ref.watch(distanceUnitProvider),
              ),
            ),
            tooltip: l10n.wdSquareSize,
            onPressed: () => ref
                .read(wardriveSettingsProvider.notifier)
                .save(
                  settings.copyWith(square: settings.square == 100 ? 300 : 100),
                ),
          ),
          FilterChip(
            label: Text(l10n.wdAllDrives),
            selected: all,
            onSelected: ticked(onAll),
          ),
          if (repeaters.isNotEmpty)
            ActionChip(
              avatar: const Icon(Icons.cell_tower),
              label: Text(
                repeater == null
                    ? l10n.wdAllRepeaters
                    : repeaters[repeater] ?? repeater!,
              ),
              onPressed: () async {
                final picked = await pickChoice<String>(
                  context,
                  title: l10n.wdShowRepeater,
                  value: repeater ?? '',
                  choices: {'': l10n.wdAllRepeaters, ...repeaters},
                );
                if (picked != null) onRepeater(picked.isEmpty ? null : picked);
              },
            ),
        ],
      ),
    );
  }
}

/// What the squares' colours mean.
class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Wrap(
      spacing: 16,
      runSpacing: 4,
      children: [
        for (final result in SquareResult.values)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Icon(
                result == SquareResult.skipped
                    ? Icons.crop_square
                    : Icons.square,
                size: 16,
                color: squareColor(result),
              ),
              Flexible(
                child: Text(
                  squareResultLabel(context.l10n, result),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
      ],
    ),
  );
}

/// How each repeater did.
class _StatsTile extends ConsumerWidget {
  const _StatsTile({required this.records, required this.square});

  final List<WardriveRecord> records;
  final int square;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final known = ref.watch(knownRepeatersProvider);
    final stats = repeaterStats(records, square, known: known);
    if (stats.isEmpty) return const SizedBox.shrink();
    final unit = ref.watch(distanceUnitProvider);
    return ExpansionTile(
      leading: const Icon(Icons.cell_tower),
      title: Text(l10n.wdStats),
      children: [
        for (final s in stats)
          ListTile(
            title: Text(repeaterLabel(known, s.repeater)),
            subtitle: Text(
              [
                l10n.wdStatsSquares(s.squares),
                if (s.best case final best?)
                  l10n.wdStatsLink(
                    best.toStringAsFixed(1),
                    s.average!.toStringAsFixed(1),
                  ),
                if (s.farthest case final far?)
                  l10n.wdStatsFar(ringLabel(far, unit)),
              ].join(' · '),
            ),
          ),
      ],
    );
  }
}
