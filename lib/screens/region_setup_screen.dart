import 'package:flutter/material.dart';

import '../app/repeater_regions.dart';
import '../radio/protocol/region_scope.dart';
import '../radio/radio.dart';
import '../l10n/l10n.dart';

enum _Tree {
  us('usa', usRegions),
  canada('canada', canadaRegions),
  own(null, <String>[]);

  const _Tree(this.parent, this.regions);

  String label(AppLocalizations l10n) => switch (this) {
    us => l10n.treeUnitedStates,
    canada => l10n.treeCanada,
    own => l10n.treeMyOwnList,
  };
  final String? parent;
  final List<String> regions;
}

/// Chooses regions for a repeater and sends the commands to set them up.
class RegionSetupScreen extends StatefulWidget {
  const RegionSetupScreen({required this.send, super.key});

  /// Sends one console command to the repeater.
  final Future<void> Function(String command) send;

  @override
  State<RegionSetupScreen> createState() => _RegionSetupScreenState();
}

class _RegionSetupScreenState extends State<RegionSetupScreen> {
  _Tree _tree = _Tree.us;
  final _picked = <String>{};
  final _own = TextEditingController();
  String? _home;
  bool _sending = false;
  int _sent = 0;

  /// Keeps a mesh's airtime clear between commands.
  static const _gap = Duration(seconds: 2);

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  List<String> get _regions => [..._picked, ...regionNames(_own.text)];

  List<String> get _commands =>
      regionSetupCommands(regions: _regions, parent: _tree.parent, home: _home);

  Future<void> _sendAll(List<String> commands) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    setState(() {
      _sending = true;
      _sent = 0;
    });
    try {
      for (final (i, command) in commands.indexed) {
        if (i > 0) await Future<void>.delayed(_gap);
        await widget.send(command);
        if (mounted) setState(() => _sent = i + 1);
      }
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.sentCheckTheConsoleForThe)),
      );
    } on RadioRequestException {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.theRadioCouldNotSendIt)),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final commands = _commands;
    final regions = _regions.toSet().toList();
    final home = regions.contains(_home) ? _home : null;
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.regionSetup)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<_Tree>(
            initialValue: _tree,
            decoration: InputDecoration(labelText: context.l10n.regionsFrom),
            items: [
              for (final t in _Tree.values)
                DropdownMenuItem(value: t, child: Text(t.label(context.l10n))),
            ],
            onChanged: (t) => setState(() {
              _tree = t ?? _tree;
              _picked.clear();
            }),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            children: [
              for (final r in _tree.regions)
                FilterChip(
                  label: Text(r.toUpperCase()),
                  selected: _picked.contains(r),
                  onSelected: (on) => setState(() {
                    if (on) {
                      _picked.add(r);
                    } else {
                      _picked.remove(r);
                    }
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _own,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: context.l10n.otherRegions,
              hintText: context.l10n.hudsonNyc,
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey(regions.join(',')),
            initialValue: home,
            decoration: InputDecoration(labelText: context.l10n.homeRegion),
            items: [
              for (final r in regions)
                DropdownMenuItem(value: r, child: Text(r)),
            ],
            onChanged: (r) => setState(() => _home = r),
          ),
          const SizedBox(height: 16),
          if (commands.isNotEmpty) ...[
            Text(
              context.l10n.willSend,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            for (final c in commands) Text(c),
            const SizedBox(height: 8),
            Text(context.l10n.thisOnlyAddsRegionsAndAllows),
            const SizedBox(height: 16),
          ],
          FilledButton(
            onPressed: commands.isEmpty || _sending
                ? null
                : () => _sendAll(commands),
            child: Text(
              _sending
                  ? context.l10n.sendingProgress(_sent, commands.length)
                  : context.l10n.sendToRepeater,
            ),
          ),
        ],
      ),
    );
  }
}
