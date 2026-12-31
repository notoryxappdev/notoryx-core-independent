import 'package:flutter/material.dart';

import '../app/path_filter.dart';
import '../l10n/l10n.dart';

/// Opens the path width filter helper. Returns the command to put in the
/// console's input box, or null when closed. Sends nothing itself.
Future<String?> showPathFilterSheet(BuildContext context) =>
    showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const PathFilterSheet(),
    );

/// Picks a path width, the traffic and what to do with it, and hands back
/// the matching command.
class PathFilterSheet extends StatefulWidget {
  const PathFilterSheet({super.key});

  @override
  State<PathFilterSheet> createState() => _PathFilterSheetState();
}

class _PathFilterSheetState extends State<PathFilterSheet> {
  PathWidth _width = PathWidth.any;
  PathTraffic _traffic = PathTraffic.radioFloods;
  bool _limit = false;
  final _perMinute = TextEditingController(text: '$pathLimitSuggested');

  @override
  void dispose() {
    _perMinute.dispose();
    super.dispose();
  }

  String? get _command {
    final limit = _limit ? parsePathLimit(_perMinute.text) : null;
    if (_limit && limit == null) return null;
    return pathFilterCommand(
      width: _width,
      traffic: _traffic,
      perMinute: limit,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final command = _command;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.pathFilterTitle, style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber, color: theme.colorScheme.error),
                const SizedBox(width: 8),
                Expanded(child: Text(l10n.pathFilterWarning('get fr'))),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<PathWidth>(
              key: const Key('path-filter-width'),
              initialValue: _width,
              isExpanded: true,
              decoration: InputDecoration(labelText: l10n.pathFilterWidth),
              items: [
                for (final w in PathWidth.values)
                  DropdownMenuItem(
                    value: w,
                    child: Text(switch (w) {
                      PathWidth.any => l10n.pathFilterWidthAny,
                      PathWidth.one => l10n.pathFilterWidth1,
                      PathWidth.two => l10n.pathFilterWidth2,
                      PathWidth.three => l10n.pathFilterWidth3,
                      PathWidth.twoAndUp => l10n.pathFilterWidth2Up,
                    }),
                  ),
              ],
              onChanged: (w) => setState(() => _width = w ?? _width),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<PathTraffic>(
              key: const Key('path-filter-traffic'),
              initialValue: _traffic,
              isExpanded: true,
              decoration: InputDecoration(labelText: l10n.pathFilterTraffic),
              items: [
                for (final t in PathTraffic.values)
                  DropdownMenuItem(
                    value: t,
                    child: Text(switch (t) {
                      PathTraffic.radioFloods => l10n.pathFilterRadioFloods,
                      PathTraffic.bridge => l10n.pathFilterBridge,
                      PathTraffic.crossover => l10n.pathFilterCrossover,
                      PathTraffic.bridgeAndCrossover => l10n.pathFilterBoth,
                    }),
                  ),
              ],
              onChanged: (t) => setState(() => _traffic = t ?? _traffic),
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(l10n.pathFilterDrop)),
                ButtonSegment(value: true, label: Text(l10n.pathFilterLimit)),
              ],
              selected: {_limit},
              onSelectionChanged: (s) => setState(() => _limit = s.first),
            ),
            if (_limit) ...[
              const SizedBox(height: 12),
              TextField(
                key: const Key('path-filter-limit'),
                controller: _perMinute,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: l10n.pathFilterPerMinute,
                  errorText: command == null
                      ? l10n.pathFilterLimitError(pathLimitMin, pathLimitMax)
                      : null,
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (command != null)
              SelectableText(
                command,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
            const SizedBox(height: 4),
            Text(l10n.pathFilterNothingSent, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: command == null
                  ? null
                  : () => Navigator.of(context).pop(command),
              child: Text(l10n.pathFilterWrite),
            ),
          ],
        ),
      ),
    );
  }
}
