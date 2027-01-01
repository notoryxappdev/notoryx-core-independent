import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/connection.dart';
import '../app/day_replay.dart';
import '../l10n/l10n.dart';
import 'map_tab.dart' show mapTilesProvider;
import '../theme/core_palette.dart';
import '../widgets/light_tap.dart';

/// Replays a day: trails that grow up to the chosen time on a map, with a
/// list underneath that says the same in words. Reads stored positions
/// only; nothing is sent.
class DayReplayScreen extends ConsumerStatefulWidget {
  const DayReplayScreen({super.key});

  @override
  ConsumerState<DayReplayScreen> createState() => _DayReplayScreenState();
}

class _DayReplayScreenState extends ConsumerState<DayReplayScreen> {
  final _map = MapController();
  Timer? _ticker;
  bool _everyone = false;
  int _speed = replaySpeedDefault;
  final _hidden = <String>{};

  /// The day shown; today until another is picked.
  DateTime? _day;

  /// The moment shown; null means the end of the day's positions.
  DateTime? _time;

  /// The day and span the map was last fitted to.
  Object? _fitted;

  @override
  void dispose() {
    _ticker?.cancel();
    _map.dispose();
    super.dispose();
  }

  bool get _playing => _ticker != null;

  void _pause() {
    _ticker?.cancel();
    setState(() => _ticker = null);
  }

  void _play(({DateTime start, DateTime end}) span) {
    final tick = ref.read(replayTickProvider);
    // Playing from the end starts the day again.
    if (!(_time ?? span.end).isBefore(span.end)) _time = span.start;
    setState(() {
      _ticker = Timer.periodic(tick, (_) {
        if (!mounted) return;
        final step = Duration(milliseconds: tick.inMilliseconds * _speed * 60);
        final next = (_time ?? span.end).add(step);
        if (next.isBefore(span.end)) {
          setState(() => _time = next);
        } else {
          _ticker?.cancel();
          setState(() {
            _time = null;
            _ticker = null;
          });
        }
      });
    });
  }

  void _pickDay(DateTime day) {
    _ticker?.cancel();
    setState(() {
      _ticker = null;
      _day = day;
      _time = null;
    });
  }

  void _fit(List<ReplayPerson> people, DateTime day) {
    final points = [
      for (final p in people)
        for (final f in p.fixes)
          if (dayOf(f.at) == day) f.where,
    ];
    final mark = (day, points.length, _everyone);
    if (points.isEmpty || mark == _fitted) return;
    _fitted = mark;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        if (points.length == 1) {
          _map.move(points.single, 14);
        } else {
          _map.fitCamera(
            CameraFit.coordinates(
              coordinates: points,
              padding: const EdgeInsets.all(40),
              maxZoom: 16,
            ),
          );
        }
      } on Object {
        // The map isn't on screen yet; it opens on the first point anyway.
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider);
    if (radioKey == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.replayTitle)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(l10n.replayNoRadio, textAlign: TextAlign.center),
          ),
        ),
      );
    }
    final today = dayOf(ref.watch(replayClockProvider)());
    final people =
        ref
            .watch(
              replayPeopleProvider((radioKey: radioKey, everyone: _everyone)),
            )
            .value ??
        const <ReplayPerson>[];
    final days = replayDays(people, today);
    final day = days.contains(_day) ? _day! : today;
    final span = replaySpan(people, day);
    final time = span == null
        ? null
        : switch (_time) {
            null => span.end,
            final t when t.isBefore(span.start) => span.start,
            final t when t.isAfter(span.end) => span.end,
            final t => t,
          };
    final seconds = span == null
        ? 0.0
        : span.end.difference(span.start).inSeconds.toDouble();
    final onDay = replayPeopleOn(people, day);
    final listed = [
      for (final p in onDay)
        if (!_hidden.contains(p.id)) p,
    ];
    final views = time == null
        ? const <ReplayView>[]
        : replayAt(people, day, time, hidden: _hidden);
    _fit(people, day);
    final material = MaterialLocalizations.of(context);
    String clock(DateTime at) =>
        TimeOfDay.fromDateTime(at.toLocal()).format(context);
    String dayName(DateTime d) =>
        d == today ? l10n.replayToday : material.formatMediumDate(d);
    final scheme = Theme.of(context).colorScheme;
    final tiles = ref.watch(mapTilesProvider);
    final colours = [
      scheme.primary,
      scheme.tertiary,
      scheme.secondary,
      scheme.error,
    ];
    Color colourOf(ReplayPerson p) =>
        colours[onDay.indexOf(p) % colours.length];

    return Scaffold(
      appBar: AppBar(title: Text(l10n.replayTitle)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 200,
                  child: InputDecorator(
                    decoration: InputDecoration(labelText: l10n.replayDay),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<DateTime>(
                        key: const Key('replay-day'),
                        value: day,
                        isExpanded: true,
                        isDense: true,
                        items: [
                          for (final d in days)
                            DropdownMenuItem(value: d, child: Text(dayName(d))),
                        ],
                        onChanged: (d) {
                          if (d != null) _pickDay(d);
                        },
                      ),
                    ),
                  ),
                ),
                SegmentedButton<bool>(
                  key: const Key('replay-who'),
                  segments: [
                    ButtonSegment(value: false, label: Text(l10n.replayTeam)),
                    ButtonSegment(
                      value: true,
                      label: Text(l10n.replayEveryone),
                    ),
                  ],
                  selected: {_everyone},
                  onSelectionChanged: (s) {
                    _ticker?.cancel();
                    setState(() {
                      _ticker = null;
                      _everyone = s.single;
                    });
                  },
                ),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              // The list underneath says everything the map shows.
              child: ExcludeSemantics(
                child: FlutterMap(
                  mapController: _map,
                  options: MapOptions(
                    initialCenter: views.isEmpty
                        ? const LatLng(20, 0)
                        : views.first.trail.last.where,
                    initialZoom: views.isEmpty ? 2 : 13,
                  ),
                  children: [
                    ?tiles,
                    PolylineLayer(
                      polylines: [
                        for (final v in views)
                          if (v.trail.length > 1)
                            Polyline(
                              points: [for (final f in v.trail) f.where],
                              strokeWidth: 3,
                              color: colourOf(v.person),
                            ),
                      ],
                    ),
                    MarkerLayer(
                      markers: [
                        for (final v in views)
                          Marker(
                            key: ValueKey('replay-pin-${v.person.id}'),
                            point: v.trail.last.where,
                            width: 130,
                            height: 56,
                            alignment: Alignment.topCenter,
                            child: _ReplayPin(
                              name: v.person.name,
                              colour: colourOf(v.person),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (span == null || time == null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(l10n.replayNoData, key: const Key('replay-empty')),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  IconButton(
                    key: const Key('replay-play'),
                    tooltip: _playing ? l10n.replayPause : l10n.replayPlay,
                    iconSize: 32,
                    icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                    onPressed: seconds == 0
                        ? null
                        : () => _playing ? _pause() : _play(span),
                  ),
                  Expanded(
                    // One moment only: there is nothing to move through.
                    child: seconds == 0
                        ? const SizedBox(height: 48)
                        : Slider(
                            key: const Key('replay-slider'),
                            min: 0,
                            max: seconds,
                            value: time
                                .difference(span.start)
                                .inSeconds
                                .toDouble()
                                .clamp(0, seconds),
                            semanticFormatterCallback: (v) => clock(
                              span.start.add(Duration(seconds: v.round())),
                            ),
                            onChanged: (v) => setState(
                              () => _time = span.start.add(
                                Duration(seconds: v.round()),
                              ),
                            ),
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      clock(time),
                      key: const Key('replay-time'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  SizedBox(
                    width: 190,
                    child: DropdownButtonFormField<int>(
                      key: const Key('replay-speed'),
                      initialValue: _speed,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: l10n.replaySpeed),
                      items: [
                        for (final s in replaySpeeds)
                          DropdownMenuItem(
                            value: s,
                            child: Text(l10n.replaySpeedValue(s)),
                          ),
                      ],
                      onChanged: (s) => setState(() => _speed = s ?? _speed),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 56,
              child: ListView.separated(
                key: const Key('replay-chips'),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                itemCount: onDay.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  final p = onDay[i];
                  return FilterChip(
                    key: ValueKey('replay-chip-${p.id}'),
                    // The avatar says shown or hidden, so no tick is drawn.
                    showCheckmark: false,
                    // Quieter than other chips, as the dot's colour counts.
                    selectedColor: CorePalette.of(context).accentBox,
                    labelStyle: TextStyle(color: CorePalette.of(context).ink),
                    avatar: _hidden.contains(p.id)
                        ? const Icon(Icons.visibility_off, size: 16)
                        : Icon(Icons.circle, size: 12, color: colourOf(p)),
                    label: Text(p.name),
                    selected: !_hidden.contains(p.id),
                    onSelected: ticked(
                      (show) => setState(
                        () => show ? _hidden.remove(p.id) : _hidden.add(p.id),
                      ),
                    ),
                  );
                },
              ),
            ),
            Expanded(
              flex: 2,
              child: ListView.builder(
                key: const Key('replay-list'),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                itemCount: listed.length + 1,
                itemBuilder: (context, i) {
                  if (i == listed.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        l10n.replayNothingSent,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    );
                  }
                  final p = listed[i];
                  final view = views
                      .where((v) => v.person.id == p.id)
                      .firstOrNull;
                  final last = view?.trail.last;
                  final text = last == null
                      ? l10n.replayPersonNotYet(p.name)
                      : l10n.replayPersonLine(
                          p.name,
                          clock(last.at),
                          '${last.where.latitude.toStringAsFixed(5)}, '
                          '${last.where.longitude.toStringAsFixed(5)}',
                        );
                  return Semantics(
                    container: true,
                    label: text,
                    child: ExcludeSemantics(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 4, right: 8),
                              child: Icon(
                                p.team ? Icons.groups_2_outlined : Icons.router,
                                size: 18,
                                color: colourOf(p),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                text,
                                key: ValueKey('replay-line-${p.id}'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ReplayPin extends StatelessWidget {
  const _ReplayPin({required this.name, required this.colour});

  final String name;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: scheme.onSurface),
            ),
          ),
        ),
        Icon(Icons.location_on, size: 30, color: colour),
      ],
    );
  }
}
