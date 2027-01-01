import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/hop_names.dart';
import '../app/node_routes.dart';
import '../app/path_graph.dart';
import '../app/path_walk.dart' show usablePosition;
import '../app/route_history.dart';
import '../app/route_planner.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../app/trace.dart';
import '../app/typed_trace.dart' show readTypedPath;
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'flood_confirm.dart';
import 'node_way.dart';
import 'path_map_screen.dart';

/// The route to a contact, hop by hop with how well each link works, and
/// a picker for a more reliable one. Opened from a message (which adds how
/// that message travelled) or from the contact's details.
class RouteScreen extends ConsumerStatefulWidget {
  const RouteScreen({required this.contact, this.message, super.key});

  final Contact contact;
  final Message? message;

  @override
  ConsumerState<RouteScreen> createState() => _RouteScreenState();
}

enum _Measure { idle, running, failed }

enum _Search { idle, running, failed }

class _RouteScreenState extends ConsumerState<RouteScreen> {
  _Measure _measure = _Measure.idle;
  TraceData? _trace;

  /// The route the trace was taken on, so a new route drops old numbers.
  int? _traceRoute;

  _Search _search = _Search.idle;
  PathDiscovered? _found;

  /// Hops of the route being built by hand, or null when not building.
  List<String>? _custom;

  /// Hash size of [_custom], kept while it is being built.
  int? _customSize;
  bool _saving = false;

  Contact _live(List<Contact> contacts) =>
      contacts
          .where((c) => c.publicKey == widget.contact.publicKey)
          .firstOrNull ??
      widget.contact;

  Future<void> _runMeasure(Contact contact) async {
    final connection = ref.read(connectionProvider);
    final plan = planTrace(contact);
    if (connection is! Connected || plan == null) return;
    setState(() => _measure = _Measure.running);
    try {
      final trace = await connection.sync.trace(
        plan.hops,
        hashBytes: plan.hashBytes,
      );
      if (!mounted) return;
      setState(() {
        _trace = trace;
        _traceRoute = contact.outPathLength;
        _measure = trace == null ? _Measure.failed : _Measure.idle;
      });
      if (trace == null) return;
      final measured = measuredLinks(contact, trace);
      final now = ref.read(safetyClockProvider)();
      await changeRouteHistory(
        ref.read(storeProvider),
        connection.radio.key,
        (history) => history.withLinks(measured, now),
      );
    } on RadioRequestException {
      if (mounted) setState(() => _measure = _Measure.failed);
    }
  }

  /// Asks the mesh which way packets travel to [contact].
  Future<void> _runSearch(Contact contact) async {
    final connection = ref.read(connectionProvider);
    if (connection is! Connected) return;
    setState(() {
      _search = _Search.running;
      _found = null;
    });
    PathDiscovered? found;
    try {
      found = await connection.sync.nodes.findPath(
        PublicKey.fromHex(contact.publicKey),
      );
    } on RadioRequestException {
      // Shown as no answer.
    }
    if (!mounted) return;
    setState(() {
      _found = found;
      _search = found == null ? _Search.failed : _Search.idle;
    });
  }

  /// Whether the radio now reports the route it was given.
  Future<bool> _took(Connected radio, List<String>? hops, int size) async {
    final now = await ref
        .read(storeProvider)
        .contact(radio.radio.key, widget.contact.publicKey);
    if (now == null) return false;
    final has = routeHops(now);
    return hops == null
        ? has == null
        : has != null &&
              pathKey(has) == pathKey(hops) &&
              (hops.isEmpty || routeHashBytes(now) == size);
  }

  Future<void> _apply(Contact contact, List<String>? hops, int size) async {
    if (hops == null && !await confirmFlood(context, contact.name)) return;
    if (!mounted) return;
    final connection = ref.read(connectionProvider);
    if (connection is! Connected) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final key = PublicKey.fromHex(contact.publicKey);
    final store = ref.read(storeProvider);
    setState(() => _saving = true);
    try {
      if (hops == null) {
        await connection.sync.resetRoute(key);
        await releaseKeptRoute(store, connection.radio.key, contact.publicKey);
      } else {
        await connection.sync.setRoute(key, routeBytes(hops), hashBytes: size);
      }
      final took = await _took(connection, hops, size);
      if (!mounted) return;
      if (!took) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.rankNotSet)));
        return;
      }
      if (hops != null) {
        await _keepUp(connection.radio.key, hops, size);
        if (!mounted) return;
      }
      setState(() {
        _custom = null;
        _customSize = null;
        _trace = null;
        _found = null;
      });
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            hops == null ? l10n.routeResetTheNextMessageFloods : l10n.rankSet,
          ),
        ),
      );
    } on RadioRequestException {
      messenger.showSnackBar(SnackBar(content: Text(l10n.routeSaveFailed)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// A route picked by hand counts for what was chosen too: a fixed route
  /// becomes this one, and always flooding would never use it.
  Future<void> _keepUp(String radioKey, List<String> hops, int size) async {
    final store = ref.read(storeProvider);
    final to = widget.contact.publicKey;
    final next = switch ((await nodeRoute(store, radioKey, to)).mode) {
      RouteMode.keep => NodeRoute.keep(routeBytes(hops), hashBytes: size),
      RouteMode.flood => const NodeRoute.automatic(),
      RouteMode.automatic => null,
    };
    if (next != null) await setNodeRoute(store, radioKey, to, next);
  }

  /// Why [option] is the one to switch to.
  static String _suggestion(
    AppLocalizations l10n,
    RouteOption option,
    List<RouteOption> options,
  ) {
    final now = options
        .where((o) => o.source == RouteSource.current)
        .firstOrNull;
    if (now == null) return l10n.rankSuggestRoute;
    return option.source == RouteSource.flood
        ? l10n.rankSuggestFlood(now.reasons.tries)
        : l10n.rankSuggestBetter(option.score - now.score);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider) ?? widget.contact.radioKey;
    final contacts = ref.watch(contactsProvider(radioKey)).value ?? const [];
    final heard = ref.watch(heardPathsProvider(radioKey)).value ?? const [];
    final connection = ref.watch(connectionProvider);
    final connected = connection is Connected;
    final contact = _live(contacts);
    final customSize =
        _customSize ??
        routeHashBytes(
          contact,
          radioDefault: connection is Connected
              ? connection.radio.device.pathHashBytes
              : null,
        );
    final repeaters = [
      for (final c in contacts)
        if (NodeType.fromByte(c.type) case NodeType.repeater || NodeType.room)
          (name: c.name, publicKey: c.publicKey),
    ];
    final hints = hopHints(
      ref,
      radioKey,
      onlineLabel: context.l10n.foundOnline,
    );
    final unknown = <String>{};
    String name(String hash) {
      final named = hopName(hash, repeaters, hints: hints);
      if (named == hash.toUpperCase()) unknown.add(hash);
      return named;
    }

    afterNamingHops(ref, unknown, hints);

    final trace = _traceRoute == contact.outPathLength ? _trace : null;
    final hops = routeHops(contact);
    final legs = hops == null
        ? const <RouteLeg>[]
        : routeLegs(contact, you: l10n.routeYou, name: name, trace: trace);
    final options = routeOptions(
      contact,
      heard,
      trace: trace,
      history:
          ref.watch(routeHistoryProvider(radioKey)).value ??
          const RouteHistory(),
      now: ref.read(safetyClockProvider)(),
    );
    final person = !const {
      NodeType.repeater,
      NodeType.room,
    }.contains(NodeType.fromByte(contact.type));

    final suggestion = suggestedRoute(options);
    final canMeasure = connected && planTrace(contact) != null;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.routeTo(contact.name))),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          if (widget.message case final message?)
            _MessageNote(message: message),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(switch (hops) {
              null => l10n.routeFloods(contact.name),
              [] => l10n.routeDirect(contact.name),
              _ => l10n.routeIntro(contact.name),
            }),
          ),
          if (legs.isNotEmpty) _RouteChart(legs: legs),
          if (hops != null && hops.isNotEmpty) ...[
            if (person)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(l10n.rankLastLink(contact.name)),
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: TextButton.icon(
                  icon: const Icon(Icons.map_outlined),
                  label: Text(l10n.animShow),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => PathMapScreen(
                        radioKey: radioKey,
                        title: l10n.routeTo(contact.name),
                        paths: [hops],
                        start: (
                          label: l10n.routeYou,
                          at: radioSpot(connection),
                        ),
                        end: (
                          label: contact.name,
                          at: usablePosition(
                            contact.latitude,
                            contact.longitude,
                          ),
                        ),
                        estimate: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (hops != null && hops.isNotEmpty || canMeasure)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: _measure == _Measure.running
                  ? Row(
                      children: [
                        const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: Text(l10n.measuringRoute)),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.network_check),
                          label: Text(l10n.measureEachHop),
                          onPressed: canMeasure
                              ? () => _runMeasure(contact)
                              : null,
                        ),
                        if (!connected)
                          Text(l10n.connectToTheRadioFirst)
                        else if (!canMeasure)
                          Text(l10n.routeCannotMeasure),
                        if (_measure == _Measure.failed)
                          Text(l10n.routeMeasureFailed),
                      ],
                    ),
            ),
          const Divider(height: 32),
          NodeWayChoice(
            radioKey: radioKey,
            contact: contact,
            hops: hops,
            name: name,
          ),
          const Divider(height: 32),
          _PathSearch(
            state: _search,
            found: _found,
            isServer:
                NodeType.fromByte(contact.type) == NodeType.repeater ||
                NodeType.fromByte(contact.type) == NodeType.room,
            name: name,
            onSearch: connected && !_saving ? () => _runSearch(contact) : null,
            onUse: connected && !_saving
                ? (hops, size) => _apply(contact, hops, size)
                : null,
          ),
          const Divider(height: 32),
          ListTile(
            title: Text(
              l10n.chooseARoute,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            subtitle: Text(l10n.routeOptionsIntro),
          ),
          for (final option in options)
            _OptionTile(
              option: option,
              name: name,
              suggestion: !identical(option, suggestion)
                  ? null
                  : _suggestion(l10n, option, options),
              onUse:
                  !connected || _saving || option.source == RouteSource.current
                  ? null
                  : () => _apply(
                      contact,
                      option.source == RouteSource.flood ? null : option.hops,
                      option.hashBytes,
                    ),
            ),
          const Divider(height: 32),
          _CustomRoute(
            hops: _custom,
            hashBytes: customSize,
            repeaters: repeaters,
            heard: heard,
            name: name,
            enabled: connected && !_saving,
            onChanged: (hops) => setState(() {
              _custom = hops;
              _customSize = hops == null ? null : customSize;
            }),
            onTyped: (hops, size) => setState(() {
              _custom = hops;
              _customSize = size;
            }),
            onSave: (hops) => _apply(contact, hops, customSize),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// Asks the mesh for a path, shows the way there and back, and offers it as
/// the route.
class _PathSearch extends StatelessWidget {
  const _PathSearch({
    required this.state,
    required this.found,
    required this.isServer,
    required this.name,
    required this.onSearch,
    required this.onUse,
  });

  final _Search state;
  final PathDiscovered? found;
  final bool isServer;
  final String Function(String hash) name;
  final VoidCallback? onSearch;
  final void Function(List<String> hops, int hashBytes)? onUse;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    String via(List<String> hops) =>
        hops.isEmpty ? l10n.directNoRepeaters : hops.map(name).join(' → ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (state == _Search.running)
            Row(
              children: [
                const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(l10n.askingForPath)),
              ],
            )
          else ...[
            OutlinedButton.icon(
              icon: const Icon(Icons.travel_explore),
              label: Text(l10n.askForPath),
              onPressed: onSearch,
            ),
            Text(l10n.askForPathDetail),
          ],
          if (state == _Search.failed)
            Semantics(
              liveRegion: true,
              child: Text(
                isServer ? l10n.pathNoAnswerServer : l10n.pathNoAnswer,
              ),
            ),
          if (found case final path?)
            Card(
              margin: const EdgeInsets.only(top: 12),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.pathThere(
                        via(splitHops(path.out, path.outHashBytes)),
                      ),
                    ),
                    Text(
                      l10n.pathBack(
                        via(splitHops(path.back, path.backHashBytes)),
                      ),
                    ),
                    TextButton(
                      onPressed: onUse == null
                          ? null
                          : () => onUse!(
                              splitHops(path.out, path.outHashBytes),
                              path.outHashBytes,
                            ),
                      child: Text(l10n.useThisRoute),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// How the message the screen was opened from travelled.
class _MessageNote extends StatelessWidget {
  const _MessageNote({required this.message});

  final Message message;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lines = <String>[
      if (message.outgoing)
        message.flooded == true
            ? l10n.thisMessageFlooded
            : l10n.thisMessageUsedTheRoute
      else if (message.pathLength case final len? when len != pathUnknown)
        l10n.thisMessageFloodedHops(len & 0x3F)
      else
        l10n.thisMessageCameByRoute,
      if (!message.outgoing && message.snr != null)
        l10n.lastHopHeardAt(message.snr!.toStringAsFixed(1)),
    ];
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(lines.join('\n')),
      ),
    );
  }
}

/// Colour, icon and words for a link quality: never colour alone.
({Color color, IconData icon, String label}) _look(
  BuildContext context,
  LinkQuality q,
) {
  final scheme = Theme.of(context).colorScheme;
  final l10n = context.l10n;
  return switch (q) {
    LinkQuality.good => (
      color: scheme.primary,
      icon: Icons.signal_cellular_alt,
      label: l10n.linkGood,
    ),
    LinkQuality.fair => (
      color: scheme.tertiary,
      icon: Icons.signal_cellular_alt_2_bar,
      label: l10n.linkFair,
    ),
    LinkQuality.poor => (
      color: scheme.error,
      icon: Icons.signal_cellular_alt_1_bar,
      label: l10n.linkPoor,
    ),
    LinkQuality.unknown => (
      color: scheme.outline,
      icon: Icons.signal_cellular_null,
      label: l10n.linkNotMeasured,
    ),
  };
}

String _db(BuildContext context, double? snr) =>
    snr == null ? '–' : context.l10n.db2(snr.toStringAsFixed(1));

/// Each node down the left, joined by a bar per link whose colour, icon,
/// words and length all say how good it is.
class _RouteChart extends StatelessWidget {
  const _RouteChart({required this.legs});

  final List<RouteLeg> legs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget node(String name) => Row(
      children: [
        Icon(Icons.radio_button_checked, color: theme.colorScheme.onSurface),
        const SizedBox(width: 12),
        Expanded(child: Text(name, style: theme.textTheme.titleSmall)),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: node(legs.first.from)),
          for (final leg in legs) ...[
            _LegRow(leg: leg),
            ExcludeSemantics(child: node(leg.to)),
          ],
        ],
      ),
    );
  }
}

class _LegRow extends StatelessWidget {
  const _LegRow({required this.leg});

  final RouteLeg leg;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final look = _look(context, leg.quality);
    final signal = l10n.outAndBack(
      _db(context, leg.out),
      _db(context, leg.back),
    );
    // Bar length follows the weaker measured signal: −20 dB or worse is
    // nearly empty, +10 dB or better is full.
    final weaker = switch ((leg.out, leg.back)) {
      (final a?, final b?) => a < b ? a : b,
      (final a?, null) => a,
      (null, final b?) => b,
      (null, null) => null,
    };
    final fill = weaker == null ? 0.0 : ((weaker + 20) / 30).clamp(0.05, 1.0);
    return Semantics(
      container: true,
      label: l10n.linkSemantics(leg.from, leg.to, look.label, signal),
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Center(
                  child: Container(width: 4, height: 44, color: look.color),
                ),
              ),
              const SizedBox(width: 12),
              Icon(look.icon, color: look.color, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${look.label} · $signal'),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: fill,
                        minHeight: 6,
                        color: look.color,
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.option,
    required this.name,
    required this.suggestion,
    required this.onUse,
  });

  final RouteOption option;
  final String Function(String hash) name;

  /// Why to switch to this one, or null when it isn't suggested.
  final String? suggestion;
  final VoidCallback? onUse;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final look = _look(context, option.weakest);
    final title = switch (option.source) {
      RouteSource.flood => l10n.floodTheMesh,
      _ when option.hops.isEmpty => l10n.directNoRepeaters,
      _ => option.hops.map(name).join(' → '),
    };
    final lines = [
      switch (option.source) {
        RouteSource.current => l10n.routeInUseNow,
        RouteSource.heard => l10n.routeHeardOnTheMesh,
        RouteSource.flood => l10n.floodSubtitle,
      },
      if (option.source != RouteSource.flood) ...[
        l10n.routeReliability(option.score),
        if (option.links > 0) ...[
          l10n.linksSeenWorking(option.seenLinks, option.links),
          l10n.weakestLink(look.label),
        ],
        ..._reasons(l10n, option),
      ] else if (option.reasons.tries > 0)
        l10n.rankFlood(option.reasons.tries, option.reasons.worked),
      ?suggestion,
    ];
    final suggested = suggestion != null;
    return MergeSemantics(
      child: ListTile(
        leading: Icon(
          suggested
              ? Icons.recommend
              : option.source == RouteSource.flood
              ? Icons.waves
              : look.icon,
          color: suggested ? Theme.of(context).colorScheme.primary : null,
        ),
        title: Text(title),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(lines.join('\n')),
            if (option.source != RouteSource.current)
              TextButton(onPressed: onUse, child: Text(l10n.useThisRoute)),
          ],
        ),
      ),
    );
  }
}

/// What the score of [option] is made of, a line for each part.
List<String> _reasons(AppLocalizations l10n, RouteOption option) {
  final r = option.reasons;
  return [
    switch (r.weakestSnr) {
      null => l10n.rankLinksUnmeasured(r.linkPoints),
      final snr => l10n.rankLinks(r.linkPoints, snr.toStringAsFixed(1)),
    },
    if (r.weakestSnr != null && r.unmeasured > 0)
      l10n.rankUnmeasured(r.unmeasured),
    r.tries == 0
        ? l10n.rankNoDeliveries(r.deliveryPoints)
        : l10n.rankDeliveries(r.deliveryPoints, r.tries, r.worked),
    l10n.rankLength(option.hops.length, r.lengthPoints),
    switch (r.recencyPoints) {
      10 => l10n.rankLatelyDay(r.recencyPoints),
      0 => l10n.rankLatelyNone,
      _ => l10n.rankLatelyWeek(r.recencyPoints),
    },
  ];
}

/// Builds a route by hand from known repeaters, nearest first.
class _CustomRoute extends StatelessWidget {
  const _CustomRoute({
    required this.hops,
    required this.hashBytes,
    required this.repeaters,
    required this.heard,
    required this.name,
    required this.enabled,
    required this.onChanged,
    required this.onTyped,
    required this.onSave,
  });

  final List<String>? hops;
  final int hashBytes;
  final List<({String name, String publicKey})> repeaters;
  final List<HeardPathRow> heard;
  final String Function(String hash) name;
  final bool enabled;
  final ValueChanged<List<String>?> onChanged;

  /// IDs typed in place of picking, and how many bytes each has.
  final void Function(List<String> hops, int hashBytes) onTyped;
  final ValueChanged<List<String>> onSave;

  /// Every repeater hash this route could use: contacts first, then
  /// repeaters only seen on heard paths.
  List<String> _choices() {
    final out = <String>{
      for (final r in repeaters)
        r.publicKey.substring(0, hashBytes * 2).toLowerCase(),
    };
    for (final p in heard) {
      if (p.hashBytes != hashBytes) continue;
      out.addAll(pathHops(p.hops).map((h) => h.toLowerCase()));
    }
    return out.toList();
  }

  Future<void> _pick(BuildContext context, List<String> current) async {
    final choices = _choices();
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text(sheet.l10n.pickARepeater)),
            if (choices.isEmpty)
              ListTile(subtitle: Text(sheet.l10n.noRepeatersKnownYet)),
            for (final h in choices)
              ListTile(
                leading: const Icon(Icons.cell_tower),
                title: Text(name(h)),
                subtitle: Text(h.toUpperCase()),
                onTap: () => Navigator.pop(sheet, h),
              ),
          ],
        ),
      ),
    );
    if (picked != null) onChanged([...current, picked]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final hops = this.hops;
    if (hops == null) {
      return ListTile(
        leading: const Icon(Icons.edit_road),
        title: Text(l10n.buildYourOwnRoute),
        subtitle: Text(l10n.buildRouteIntro),
        onTap: () => onChanged(const []),
      );
    }
    final fits = routeFits(hops, hashBytes);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.buildYourOwnRoute,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(l10n.buildRouteIntro),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (hops.isEmpty) Chip(label: Text(l10n.directNoRepeaters)),
              for (final (i, h) in hops.indexed)
                InputChip(
                  label: Text('${i + 1}. ${name(h)}'),
                  deleteButtonTooltipMessage: l10n.removeHop(name(h)),
                  onDeleted: () => onChanged([...hops]..removeAt(i)),
                ),
              ActionChip(
                avatar: const Icon(Icons.add),
                label: Text(l10n.addHop),
                onPressed: hops.length < maxRouteHops(hashBytes)
                    ? () => _pick(context, hops)
                    : null,
              ),
              ActionChip(
                key: const ValueKey('route-type-ids'),
                avatar: const Icon(Icons.keyboard_outlined),
                label: Text(l10n.grepTypeIds),
                onPressed: () async {
                  final typed =
                      await showDialog<({List<String> ids, int size})>(
                        context: context,
                        builder: (_) =>
                            _TypeIdsDialog(hops: hops, hashBytes: hashBytes),
                      );
                  if (typed != null) onTyped(typed.ids, typed.size);
                },
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            l10n.repeatersOfMax(hops.length, maxRouteHops(hashBytes)),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (!fits && hops.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(l10n.routeTooLong),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              FilledButton(
                onPressed: enabled && fits ? () => onSave(hops) : null,
                child: Text(l10n.useThisRoute),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: () => onChanged(null),
                child: Text(l10n.cancel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Takes the repeaters of a route as typed IDs.
class _TypeIdsDialog extends StatefulWidget {
  const _TypeIdsDialog({required this.hops, required this.hashBytes});

  final List<String> hops;
  final int hashBytes;

  @override
  State<_TypeIdsDialog> createState() => _TypeIdsDialogState();
}

class _TypeIdsDialogState extends State<_TypeIdsDialog> {
  late final _text = TextEditingController(text: widget.hops.join(', '));

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ValueListenableBuilder(
      valueListenable: _text,
      builder: (context, value, _) {
        final typed = readTypedPath(value.text, radioIdBytes: widget.hashBytes);
        final problem =
            typedPathProblemText(l10n, typed.problem, widget.hashBytes) ??
            (routeFits(typed.ids, typed.idBytes) ? null : l10n.routeTooLong);
        void done() =>
            Navigator.pop(context, (ids: typed.ids, size: typed.idBytes));
        return AlertDialog(
          title: Text(l10n.grepTypeIds),
          content: TextField(
            key: const ValueKey('route-ids'),
            controller: _text,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            style: const TextStyle(fontFamily: 'monospace'),
            decoration: InputDecoration(
              helperText: l10n.grepTypeIdsHint,
              helperMaxLines: 4,
              errorText: typed.ids.isEmpty && typed.problem == null
                  ? null
                  : problem,
              errorMaxLines: 4,
            ),
            onSubmitted: problem == null ? (_) => done() : null,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: problem == null ? done : null,
              child: Text(MaterialLocalizations.of(context).okButtonLabel),
            ),
          ],
        );
      },
    );
  }
}
