import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/connection.dart';
import '../app/message_paths.dart';
import '../app/node_import.dart' show unprovenKeysProvider;
import '../app/path_walk.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import 'chats_tab.dart' show ChipBar;
import 'map_tab.dart' show mapTilesProvider;
import '../widgets/light_tap.dart';

/// The start or the end of a path: a name, and a place if it has one.
typedef PathEnd = ({String label, LatLng? at});

/// Where this phone's radio says it is.
LatLng? radioSpot(RadioConnectionState state) => switch (state) {
  Connected(:final radio) => usablePosition(
    radio.self.latitude,
    radio.self.longitude,
  ),
  _ => null,
};

/// Paths on a map, with a dot that walks along them stop by stop.
class PathMapScreen extends StatelessWidget {
  const PathMapScreen({
    required this.radioKey,
    required this.title,
    required this.paths,
    required this.start,
    required this.end,
    this.estimate = false,
    super.key,
  });

  final String radioKey;
  final String title;

  /// Each path's repeater IDs in hex, in the order travelled.
  final List<List<String>> paths;
  final PathEnd start;
  final PathEnd end;

  /// Whether to place a hop that shares no position from the contacts
  /// behind it.
  final bool estimate;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: PathMapView(
      radioKey: radioKey,
      paths: [for (final hops in paths) (hops: hops, snr: null, count: 1)],
      start: start,
      end: end,
      estimate: estimate,
    ),
  );
}

/// The ways one channel message came: who sent it and when, and every path
/// this radio heard it on.
class MessagePathScreen extends ConsumerWidget {
  const MessagePathScreen({
    required this.message,
    required this.sender,
    super.key,
  });

  final Message message;

  /// Who wrote it, as the chat shows it.
  final String sender;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final radioKey = message.radioKey;
    final paths = [
      ...?copiesOf(
        message,
        ref.watch(messageCopiesProvider(radioKey)).value ?? const {},
        radioName: ref.watch(radioNameProvider) ?? '',
      )?.ways,
    ]..sort((a, b) => a.hops.length.compareTo(b.hops.length));
    final contacts = ref.watch(contactsProvider(radioKey)).value ?? const [];
    final mine = radioSpot(ref.watch(connectionProvider));
    // A post only says a name, so a place is used only when one person here
    // has that name.
    final people = [
      for (final c in contacts)
        if (c.type == NodeType.chat.value && c.name == message.senderName) c,
    ];
    final sentAt = DateTime.fromMillisecondsSinceEpoch(message.sentAt * 1000);
    final local = MaterialLocalizations.of(context);
    final time =
        '${local.formatShortDate(sentAt)} '
        '${TimeOfDay.fromDateTime(sentAt).format(context)}';
    return Scaffold(
      appBar: AppBar(title: Text(l10n.animTitle)),
      body: PathMapView(
        radioKey: radioKey,
        paths: paths,
        start: message.outgoing
            ? (label: l10n.youLabel, at: mine)
            : (
                label: sender,
                at: people.length == 1
                    ? usablePosition(
                        people.single.latitude,
                        people.single.longitude,
                      )
                    : null,
              ),
        end: (label: l10n.yourRadio, at: mine),
        header: ListTile(
          title: Text(l10n.animSentBy(sender, time)),
          subtitle: Text(
            paths.isEmpty ? l10n.animNoPath : l10n.animWays(paths.length),
          ),
        ),
      ),
    );
  }
}

/// The map, the controls and the list of stops for some paths.
class PathMapView extends ConsumerStatefulWidget {
  const PathMapView({
    required this.radioKey,
    required this.paths,
    required this.start,
    required this.end,
    this.header,
    this.estimate = false,
    super.key,
  });

  final String radioKey;
  final List<({List<String> hops, double? snr, int count})> paths;
  final PathEnd start;
  final PathEnd end;
  final Widget? header;
  final bool estimate;

  @override
  ConsumerState<PathMapView> createState() => _PathMapViewState();
}

class _PathMapViewState extends ConsumerState<PathMapView>
    with SingleTickerProviderStateMixin {
  final _map = MapController();
  late final Ticker _ticker = createTicker(_tick);

  /// How far along the walk is, in time at normal speed.
  final _at = ValueNotifier(Duration.zero);
  Duration _last = Duration.zero;
  double _speed = 1;
  bool _follow = false;
  bool _mapReady = false;

  /// The path shown, or null for all of them.
  int? _chosen = 0;
  List<PathWalk> _shown = const [];

  @override
  void dispose() {
    _ticker.dispose();
    _at.dispose();
    _map.dispose();
    super.dispose();
  }

  Duration get _length => _shown.fold(
    Duration.zero,
    (longest, w) => w.length > longest ? w.length : longest,
  );

  void _tick(Duration elapsed) {
    final step = elapsed - _last;
    _last = elapsed;
    final next = _at.value + step * _speed;
    if (next >= _length) {
      _at.value = _length;
      setState(_ticker.stop);
    } else {
      _at.value = next;
    }
    _keepInView();
  }

  void _keepInView() {
    if (!_follow || !_mapReady || _shown.isEmpty) return;
    if (_shown.first.momentAt(_at.value).at case final at?) {
      _map.move(at, _map.camera.zoom);
    }
  }

  void _pause() {
    if (_ticker.isActive) setState(_ticker.stop);
  }

  void _play({bool fromStart = false}) => setState(() {
    _ticker.stop();
    if (fromStart || _at.value >= _length) _at.value = Duration.zero;
    _last = Duration.zero;
    unawaited(_ticker.start());
  });

  /// Rests the dot at the stop before or after the one it is at.
  void _step(int by) {
    _pause();
    if (_shown.isEmpty) return;
    final longest = _shown.reduce((a, b) => b.legs > a.legs ? b : a);
    final now = longest.momentAt(_at.value);
    final from = now.resting || by < 0 ? now.stop : now.stop - 1;
    _at.value = longest.timeOf(from + by);
    _keepInView();
    setState(() {});
  }

  void _choose(int? path) {
    _ticker.stop();
    _at.value = Duration.zero;
    setState(() => _chosen = path);
    WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
  }

  void _fit() {
    if (!mounted || !_mapReady) return;
    final camera = _cameraFit();
    if (camera != null) _map.fitCamera(camera);
  }

  CameraFit? _cameraFit() {
    final places = {
      for (final w in _shown)
        for (final s in w.stops)
          if (s.at != null) s.at!,
    }.toList();
    return places.length < 2
        ? null
        : CameraFit.coordinates(
            coordinates: places,
            padding: const EdgeInsets.all(48),
            maxZoom: 15,
          );
  }

  Future<void> _name(WalkStop stop, String? now) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameHopDialog(id: stop.id, initial: now ?? ''),
    );
    if (name == null) return;
    await nameHop(ref.read(storeProvider), widget.radioKey, stop.id, name);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final radioKey = widget.radioKey;
    final contacts = ref.watch(contactsProvider(radioKey)).value ?? const [];
    final discovered =
        ref.watch(discoveredProvider(radioKey)).value ?? const [];
    final unproven = ref.watch(unprovenKeysProvider(radioKey));
    final named = ref.watch(hopLabelsProvider(radioKey)).value ?? const {};
    final still = MediaQuery.disableAnimationsOf(context);
    final off = ref.watch(walkAnimationOffProvider).value ?? false;
    final nodes = walkNodes(contacts, discovered, unproven: unproven);
    final walks = [
      for (final p in widget.paths)
        buildWalk(
          start: widget.start,
          hops: p.hops,
          end: widget.end,
          nodes: nodes,
          named: named,
          estimate: widget.estimate
              ? (id) => estimatedHopPosition(id, contacts)
              : null,
        ),
    ];
    final chosen = _chosen?.clamp(0, math.max<int>(0, walks.length - 1));
    _shown = walks.isEmpty
        ? const []
        : chosen == null
        ? walks
        : [walks[chosen]];
    if ((still || off) && _ticker.isActive) _ticker.stop();
    final drawable = _shown.any((w) => w.places >= 2);
    final list = ListView(
      key: const ValueKey('anim-list'),
      children: [
        ?widget.header,
        if (walks.length > 1)
          ChipBar(
            children: [
              for (final (i, p) in widget.paths.indexed)
                ChoiceChip(
                  key: ValueKey('anim-path-$i'),
                  label: Text(l10n.animPath(i + 1)),
                  tooltip: l10n.hopsCount(p.hops.length),
                  selected: chosen == i,
                  onSelected: ticked((_) => _choose(i)),
                ),
              ChoiceChip(
                key: const ValueKey('anim-path-all'),
                label: Text(l10n.filterAll),
                selected: chosen == null,
                onSelected: ticked((_) => _choose(null)),
              ),
            ],
          ),
        if (walks.isNotEmpty && !drawable)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.animNotPlaced),
          ),
        if (drawable) ...[
          SwitchListTile(
            key: const ValueKey('anim-on'),
            title: Text(l10n.animOn),
            subtitle: still ? Text(l10n.animStill) : null,
            value: !off && !still,
            onChanged: still
                ? null
                : (on) =>
                      setWalkAnimationOff(ref.read(storeProvider), off: !on),
          ),
          const _Legend(),
        ],
        for (final (i, walk) in _shown.indexed) ...[
          if (chosen == null)
            ListTile(
              title: Text(
                l10n.animPath(i + 1),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
          if (widget.paths[chosen ?? i].snr case final snr?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                l10n.animHeard(
                  widget.paths[chosen ?? i].count,
                  snr.toStringAsFixed(1),
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ValueListenableBuilder(
            valueListenable: _at,
            builder: (context, at, _) {
              final now = walk.momentAt(at).stop;
              return Column(
                children: [
                  for (final (n, stop) in walk.stops.indexed)
                    _StopTile(
                      number: n,
                      last: walk.legs,
                      stop: stop,
                      current: drawable && n == now,
                      onTap: stop.match == StopMatch.unknown
                          ? () => _name(stop, named[stop.id])
                          : null,
                    ),
                ],
              );
            },
          ),
        ],
      ],
    );
    if (!drawable) return SafeArea(child: list);
    return SafeArea(
      child: Column(
        children: [
          Expanded(
            flex: 5,
            child: Semantics(
              label: l10n.animMap(
                {for (final w in _shown) ...w.stops.map((s) => s.at)}
                    .nonNulls
                    .length,
              ),
              child: FlutterMap(
                mapController: _map,
                options: MapOptions(
                  initialCameraFit: _cameraFit(),
                  onMapReady: () => _mapReady = true,
                ),
                children: [
                  ?ref.watch(mapTilesProvider),
                  _WalkLines(walks: _shown),
                  ValueListenableBuilder(
                    valueListenable: _at,
                    builder: (context, at, _) =>
                        _WalkDots(walks: _shown, at: at),
                  ),
                  const RichAttributionWidget(
                    attributions: [
                      TextSourceAttribution('OpenStreetMap contributors'),
                    ],
                  ),
                ],
              ),
            ),
          ),
          _Controls(
            playing: _ticker.isActive,
            moves: !still && !off,
            speed: _speed,
            follow: _follow,
            onPlay: _ticker.isActive ? _pause : _play,
            onReplay: () => _play(fromStart: true),
            onStep: _step,
            onSpeed: (s) => setState(() => _speed = s),
            onFollow: () {
              setState(() => _follow = !_follow);
              _keepInView();
            },
          ),
          Expanded(flex: 4, child: list),
        ],
      ),
    );
  }
}

/// The lines between stops. A guessed one is dashed, and one that several
/// paths use has a white edge.
class _WalkLines extends StatelessWidget {
  const _WalkLines({required this.walks});

  final List<PathWalk> walks;

  @override
  Widget build(BuildContext context) {
    final colour = Theme.of(context).colorScheme.primary;
    final shared = sharedLines(walks);
    final drawn = <String>{};
    return PolylineLayer(
      polylines: [
        for (final walk in walks)
          for (final line in walk.lines)
            if (drawn.add('${walkLineKey(line)} ${line.guessed}'))
              Polyline(
                points: [line.from, line.to],
                strokeWidth: 4,
                color: colour,
                pattern: line.guessed
                    ? StrokePattern.dashed(segments: const [12, 8])
                    : const StrokePattern.solid(),
                borderStrokeWidth: shared.contains(walkLineKey(line)) ? 3 : 0,
                borderColor: Colors.white,
              ),
      ],
    );
  }
}

/// The stops, and the dot of each path where it is now.
class _WalkDots extends StatelessWidget {
  const _WalkDots({required this.walks, required this.at});

  final List<PathWalk> walks;
  final Duration at;

  @override
  Widget build(BuildContext context) {
    final palette = CorePalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final stops = {
      for (final w in walks)
        for (final s in w.stops)
          if (s.at != null) s.at!: s,
    };
    return MarkerLayer(
      markers: [
        for (final MapEntry(key: place, value: stop) in stops.entries)
          Marker(
            point: place,
            width: 32,
            height: 32,
            child: Semantics(
              label: stop.label,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: palette.page,
                  border: Border.all(
                    width: 3,
                    color: stop.isSure ? palette.signal : palette.warn,
                  ),
                ),
                child: Icon(
                  _icon(stop),
                  size: 18,
                  color: stop.isSure ? palette.signal : palette.warn,
                ),
              ),
            ),
          ),
        for (final walk in walks)
          if (walk.momentAt(at) case (
            at: final place?,
            :final resting,
            stop: _,
          ))
            Marker(
              point: place,
              width: 48,
              height: 48,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: resting
                          ? Border.all(color: scheme.primary, width: 4)
                          : null,
                    ),
                    child: Center(
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: scheme.primary,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

IconData _icon(WalkStop stop) => switch (stop.match) {
  StopMatch.end => Icons.settings_input_antenna,
  StopMatch.confirmed => Icons.check,
  StopMatch.likely => Icons.help_outline,
  StopMatch.noPosition => Icons.location_off_outlined,
  StopMatch.unknown => Icons.question_mark,
};

class _Controls extends StatelessWidget {
  const _Controls({
    required this.playing,
    required this.moves,
    required this.speed,
    required this.follow,
    required this.onPlay,
    required this.onReplay,
    required this.onStep,
    required this.onSpeed,
    required this.onFollow,
  });

  final bool playing;

  /// Whether the dot may move by itself.
  final bool moves;
  final double speed;
  final bool follow;
  final VoidCallback onPlay;
  final VoidCallback onReplay;
  final ValueChanged<int> onStep;
  final ValueChanged<double> onSpeed;
  final VoidCallback onFollow;

  static String _times(double speed) =>
      '${speed == speed.roundToDouble() ? speed.round() : speed}×';

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Material(
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          IconButton(
            tooltip: l10n.animStepBack,
            onPressed: () => onStep(-1),
            icon: const Icon(Icons.skip_previous),
          ),
          if (moves)
            IconButton.filled(
              key: const ValueKey('anim-play'),
              tooltip: playing ? l10n.pauseAction : l10n.animPlay,
              onPressed: onPlay,
              icon: Icon(playing ? Icons.pause : Icons.play_arrow),
            ),
          IconButton(
            tooltip: l10n.animStepOn,
            onPressed: () => onStep(1),
            icon: const Icon(Icons.skip_next),
          ),
          if (moves) ...[
            IconButton(
              tooltip: l10n.animReplay,
              onPressed: onReplay,
              icon: const Icon(Icons.replay),
            ),
            PopupMenuButton<double>(
              key: const ValueKey('anim-speed'),
              tooltip: l10n.animSpeed(_times(speed)),
              initialValue: speed,
              onSelected: onSpeed,
              itemBuilder: (_) => [
                for (final s in walkSpeeds)
                  PopupMenuItem(value: s, child: Text(_times(s))),
              ],
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(child: Text(_times(speed))),
              ),
            ),
          ],
          IconButton(
            tooltip: l10n.animFollow,
            isSelected: follow,
            onPressed: onFollow,
            icon: const Icon(Icons.gps_not_fixed),
            selectedIcon: const Icon(Icons.gps_fixed),
          ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Text(
        '${l10n.animLineSure} ${l10n.animLineGuess} ${l10n.animLineShared}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

class _StopTile extends StatelessWidget {
  const _StopTile({
    required this.number,
    required this.last,
    required this.stop,
    required this.current,
    this.onTap,
  });

  final int number;
  final int last;
  final WalkStop stop;
  final bool current;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final at = stop.at;
    final lines = [
      switch (stop.match) {
        StopMatch.end => number == 0 ? l10n.animStart : l10n.animEnd,
        StopMatch.confirmed => l10n.animSure,
        StopMatch.likely when stop.unproven => l10n.animUnproven,
        StopMatch.likely => l10n.animLikely,
        StopMatch.noPosition when stop.unproven =>
          '${l10n.animNoPosition} · ${l10n.nodeioMark}',
        StopMatch.noPosition => l10n.animNoPosition,
        StopMatch.unknown => l10n.animUnknown,
      },
      if (stop.estimated) l10n.animEstimated,
      if (at != null)
        '${at.latitude.toStringAsFixed(4)}, ${at.longitude.toStringAsFixed(4)}'
      else if (stop.match == StopMatch.end)
        l10n.animNoPosition,
    ];
    final id = stop.id.toUpperCase();
    return ListTile(
      key: ValueKey('anim-stop-$number'),
      selected: current,
      leading: Icon(_icon(stop)),
      title: Text(
        id.isEmpty || id == stop.label
            ? '$number. ${stop.label}'
            : '$number. ${stop.label} ($id)',
      ),
      subtitle: Text(lines.join('\n')),
      trailing: current
          ? Icon(
              Icons.circle,
              size: 14,
              color: Theme.of(context).colorScheme.primary,
            )
          : null,
      onTap: onTap,
    );
  }
}

class _NameHopDialog extends StatefulWidget {
  const _NameHopDialog({required this.id, required this.initial});

  final String id;
  final String initial;

  @override
  State<_NameHopDialog> createState() => _NameHopDialogState();
}

class _NameHopDialogState extends State<_NameHopDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.animNameHop(widget.id.toUpperCase())),
    content: TextField(
      controller: _name,
      autofocus: true,
      maxLength: maxHopLabelLength,
      decoration: InputDecoration(
        helperText: context.l10n.animNameHopHelp,
        helperMaxLines: 3,
      ),
      onSubmitted: (_) => Navigator.pop(context, _name.text),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _name.text),
        child: Text(context.l10n.save),
      ),
    ],
  );
}
