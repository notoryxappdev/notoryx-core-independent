import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/hop_names.dart';
import '../app/node_import.dart' show unprovenKeysProvider;
import '../app/path_walk.dart';
import '../app/trace_card.dart';
import '../app/typed_trace.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'path_map_screen.dart';
import 'trace_card_view.dart';
import 'trace_pick_screen.dart';

/// Sends a trace along repeater IDs the person types in, or picks on the
/// map, and shows how well each one heard the one before. Nothing is sent
/// until Send trace is tapped.
class TypedTraceScreen extends ConsumerStatefulWidget {
  const TypedTraceScreen({this.initial = '', this.roundTrip = true, super.key});

  /// IDs to start with.
  final String initial;
  final bool roundTrip;

  @override
  ConsumerState<TypedTraceScreen> createState() => _TypedTraceScreenState();
}

/// What came back.
typedef _Answer = ({
  TraceCard card,
  List<String> hops,

  /// How many of the typed repeaters answered, when not all did.
  int? only,
});

class _TypedTraceScreenState extends ConsumerState<TypedTraceScreen> {
  late final _text = TextEditingController(text: widget.initial);
  late bool _roundTrip = widget.roundTrip;
  final _cardKey = GlobalKey();

  /// How many repeaters the trace on its way visits, or null when none is.
  int? _trying;
  bool _stop = false;
  String? _trouble;
  _Answer? _answer;

  @override
  void dispose() {
    _stop = true;
    _text.dispose();
    super.dispose();
  }

  Future<void> _send(List<String> ids, Iterable<String> knownKeys) async {
    final connection = ref.read(connectionProvider);
    if (connection is! Connected) return;
    final l10n = context.l10n;
    final roundTrip = _roundTrip;
    FocusScope.of(context).unfocus();
    setState(() {
      _stop = false;
      _trouble = null;
      _answer = null;
    });
    try {
      // A one way trace that isn't heard may have stopped anywhere, so it is
      // tried again without the last repeater until something is heard.
      for (var count = ids.length; count > 0; count--) {
        final plan = planTypedTrace(
          ids.sublist(0, count),
          roundTrip: roundTrip,
          knownKeys: knownKeys,
        );
        if (plan is! TypedTraceReady) return;
        setState(() => _trying = count);
        final sentAt = DateTime.now();
        final trace = await connection.sync.trace(
          plan.hops,
          hashBytes: plan.hashBytes,
          acceptWithin: traceAcceptTime,
        );
        final returnedAt = DateTime.now();
        if (!mounted) return;
        if (trace != null) {
          final self = connection.radio.self;
          setState(
            () => _answer = (
              card: TraceCard.fromTrace(
                trace: trace,
                contacts:
                    ref.read(contactsProvider(connection.radio.key)).value ??
                    const [],
                senderName: self.name,
                sentAt: sentAt,
                returnedAt: returnedAt,
                selfLatitude: self.latitude,
                selfLongitude: self.longitude,
                oneWay: !roundTrip,
              ),
              hops: [for (final h in plan.hops) toHex(h)],
              only: count == ids.length ? null : count,
            ),
          );
          return;
        }
        if (roundTrip || _stop) break;
      }
      setState(
        () => _trouble = _stop ? l10n.ttraceStopped : l10n.ttraceNoAnswer,
      );
    } on RadioRequestException {
      if (mounted) setState(() => _trouble = l10n.radioCouldNotSendTrace);
    } finally {
      if (mounted) setState(() => _trying = null);
    }
  }

  Future<void> _pick() async {
    final picked = await Navigator.of(context).push<PickedTrace>(
      MaterialPageRoute(builder: (_) => const TracePickScreen(picking: true)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _text.text = picked.ids;
      _roundTrip = picked.roundTrip;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final connection = ref.watch(connectionProvider);
    final radioKey = ref.watch(radioKeyProvider) ?? '';
    final contacts = ref.watch(contactsProvider(radioKey)).value ?? const [];
    final discovered =
        ref.watch(discoveredProvider(radioKey)).value ?? const [];
    final unproven = ref.watch(unprovenKeysProvider(radioKey));
    final known = walkNodes(contacts, discovered, unproven: unproven);
    final keys = [for (final n in known) n.publicKey];
    final idBytes = connection is Connected
        ? connection.radio.device.pathHashBytes ?? 1
        : 1;
    final typed = readTypedPath(_text.text, radioIdBytes: idBytes);
    final plan = typed.ids.isEmpty
        ? null
        : planTypedTrace(typed.ids, roundTrip: _roundTrip, knownKeys: keys);
    final named = ref.watch(hopLabelsProvider(radioKey)).value ?? const {};
    final naming = hopNamer(ref, radioKey, onlineLabel: l10n.foundOnline);
    String name(String id) => named[id] ?? naming(id);
    final trouble =
        switch (typed.problem) {
          TypedPathProblem.notHex => l10n.ttraceNotHex,
          TypedPathProblem.oddLength => l10n.ttraceOddLength(idBytes * 2),
          TypedPathProblem.mixed => l10n.ttraceMixed,
          TypedPathProblem.tooLong => l10n.ttraceTooLong,
          null => null,
        } ??
        switch (plan) {
          TypedTraceRefused(problem: TypedTraceProblem.tooLong) =>
            l10n.ttraceTooLong,
          TypedTraceRefused(problem: TypedTraceProblem.idNotKnown, :final id) =>
            l10n.ttraceNotKnown(id.toUpperCase()),
          TypedTraceRefused(problem: TypedTraceProblem.idShared, :final id) =>
            l10n.ttraceShared(id.toUpperCase()),
          _ => null,
        };
    final running = _trying != null;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.ttraceTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            key: const ValueKey('ttrace-ids'),
            controller: _text,
            enabled: !running,
            autocorrect: false,
            enableSuggestions: false,
            maxLines: null,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: l10n.repeaterIDs,
              helperText: l10n.ttraceHelp,
              helperMaxLines: 4,
              errorText: trouble,
              errorMaxLines: 5,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: running ? null : _pick,
              icon: const Icon(Icons.map_outlined),
              label: Text(l10n.ttracePick),
            ),
          ),
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: true, label: Text(l10n.ttraceThereAndBack)),
              ButtonSegment(value: false, label: Text(l10n.ttraceOneWay)),
            ],
            selected: {_roundTrip},
            onSelectionChanged: running
                ? null
                : (v) => setState(() => _roundTrip = v.first),
          ),
          if (!_roundTrip)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded),
                  const SizedBox(width: 8),
                  Expanded(child: Text(l10n.ttraceOneWayNote)),
                ],
              ),
            ),
          if (plan is TypedTraceReady) ...[
            const SizedBox(height: 16),
            Text(
              l10n.ttraceVisits,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text(
              key: const ValueKey('ttrace-preview'),
              [
                l10n.youLabel,
                ...typed.ids.map(name),
                if (_roundTrip) ...typed.ids.reversed.skip(1).map(name),
                l10n.youLabel,
              ].join(' → '),
            ),
          ],
          const SizedBox(height: 16),
          if (running) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(
                _trying == typed.ids.length
                    ? l10n.tracingTheRoute
                    : l10n.ttraceTrying(_trying!),
              ),
            ),
            if (!_roundTrip)
              TextButton(
                onPressed: _stop ? null : () => setState(() => _stop = true),
                child: Text(l10n.stop),
              ),
          ] else
            FilledButton.icon(
              key: const ValueKey('ttrace-send'),
              onPressed: connection is Connected && plan is TypedTraceReady
                  ? () => _send(typed.ids, keys)
                  : null,
              icon: const Icon(Icons.send),
              label: Text(l10n.ttraceSend),
            ),
          if (connection is! Connected)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(l10n.connectToTheRadioFirst),
            ),
          if (_trouble case final text?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Semantics(liveRegion: true, child: Text(text)),
            ),
          if (_answer case final answer?) ...[
            const SizedBox(height: 16),
            if (answer.only case final count?) Text(l10n.ttraceShorter(count)),
            Text(
              l10n.signalToNoiseForEachHop,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            TraceCardView(card: answer.card, boundaryKey: _cardKey),
            TextButton.icon(
              onPressed: () {
                final me = (
                  label: l10n.yourRadio,
                  at: radioSpot(ref.read(connectionProvider)),
                );
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PathMapScreen(
                      radioKey: radioKey,
                      title: l10n.animTitle,
                      paths: [answer.hops],
                      start: me,
                      end: me,
                      estimate: true,
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.route),
              label: Text(l10n.animShow),
            ),
          ],
        ],
      ),
    );
  }
}
