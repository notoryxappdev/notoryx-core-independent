import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/repeater_command_line.dart';
import '../app/repeater_region_list.dart';
import '../app/repeater_regions.dart';
import '../app/repeater_settings_form.dart' show repeaterSaveGapProvider;
import '../app/risky_commands.dart';
import '../l10n/l10n.dart';
import '../radio/protocol/region_scope.dart';
import 'command_result_lines.dart';
import '../widgets/light_tap.dart';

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

/// Chooses regions for a repeater and sends the commands that set them
/// up, one at a time, showing what the repeater said to each.
class RegionSetupScreen extends ConsumerStatefulWidget {
  const RegionSetupScreen({required this.publicKey, super.key});

  /// The repeater's public key in hex.
  final String publicKey;

  @override
  ConsumerState<RegionSetupScreen> createState() => _RegionSetupScreenState();
}

class _RegionSetupScreenState extends ConsumerState<RegionSetupScreen> {
  _Tree _tree = _Tree.us;
  final _picked = <String>{};
  final _own = TextEditingController();
  final _chain = TextEditingController();
  String? _home;
  String? _default;
  bool _allowFlood = false;
  bool _denyNoRegion = false;
  bool _sending = false;
  List<CommandLineResult> _lines = const [];
  int _total = 0;

  @override
  void dispose() {
    _own.dispose();
    _chain.dispose();
    super.dispose();
  }

  List<String> get _chainNames => regionNames(_chain.text);

  List<String> get _regions => [..._picked, ...regionNames(_own.text)];

  /// Every region this setup puts on the repeater.
  List<String> get _all =>
      {?_tree.parent, ..._chainNames, ..._regions}.toList();

  List<String> get _commands => regionSetupCommands(
    regions: _regions,
    parent: _tree.parent,
    chain: _chainNames,
    home: _home,
    allowFlood: _allowFlood,
    defaultRegion: _default,
    denyNoRegion: _denyNoRegion,
  );

  Future<void> _sendAll(List<String> commands) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final line = ref.read(repeaterCommandLineProvider(widget.publicKey));
    if (line == null) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.connectToTheRadioFirst)),
      );
      return;
    }
    if (commands.any(isDestructiveCommand)) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.rgnNoRegionOffTitle),
          content: Text(l10n.rgnNoRegionOffBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
            TextButton(
              key: const ValueKey('region-star-off-confirm'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.rgnNoRegionOffConfirm),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    setState(() {
      _sending = true;
      _lines = const [];
      _total = commands.length;
    });
    final lines = await runRegionSetup(
      line,
      commands,
      gap: ref.read(repeaterSaveGapProvider),
      onProgress: (soFar) {
        if (mounted) setState(() => _lines = soFar);
      },
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      _lines = lines;
    });
    final failed = lines
        .where((l) => l.outcome != null && l.outcome != CommandOutcome.ok)
        .length;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          failed == 0
              ? l10n.rgnSetupAllWorked
              : l10n.rgnSetupSomeFailed(failed),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Watched so the line, and its ear for replies, lives as long as
    // this page does.
    ref.watch(repeaterCommandLineProvider(widget.publicKey));
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final commands = _commands;
    final all = _all;
    final home = all.contains(_home) ? _home : null;
    final defaultRegion = all.contains(_default) ? _default : null;
    final problem = regionSetupProblem(all);
    final heldBack = !_sending && regionRunHeldBack(_lines);
    final saveFailed =
        !_sending &&
        !heldBack &&
        _lines.any((l) => l.outcome == CommandOutcome.ok) &&
        _lines.lastOrNull?.outcome != CommandOutcome.ok;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.regionSetup)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<_Tree>(
            initialValue: _tree,
            decoration: InputDecoration(labelText: l10n.regionsFrom),
            items: [
              for (final t in _Tree.values)
                DropdownMenuItem(value: t, child: Text(t.label(l10n))),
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
                  onSelected: ticked(
                    (on) => setState(() {
                      if (on) {
                        _picked.add(r);
                      } else {
                        _picked.remove(r);
                      }
                    }),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('region-setup-chain'),
            controller: _chain,
            autocorrect: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: l10n.rgnSetupChain,
              helperText: l10n.rgnSetupChainHelp,
              helperMaxLines: 4,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('region-setup-other'),
            controller: _own,
            autocorrect: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: l10n.otherRegions,
              hintText: l10n.hudsonNyc,
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            key: ValueKey('home-${all.join(',')}'),
            initialValue: home,
            decoration: InputDecoration(labelText: l10n.homeRegion),
            items: [
              DropdownMenuItem(child: Text(l10n.rgnSetupLeaveAsIs)),
              for (final r in all) DropdownMenuItem(value: r, child: Text(r)),
            ],
            onChanged: (r) => setState(() => _home = r),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            key: ValueKey('default-${all.join(',')}'),
            initialValue: defaultRegion,
            decoration: InputDecoration(
              labelText: l10n.rgnSetupDefault,
              helperText: l10n.rgnSetupDefaultHelp,
              helperMaxLines: 3,
            ),
            items: [
              DropdownMenuItem(child: Text(l10n.rgnSetupLeaveAsIs)),
              for (final r in all) DropdownMenuItem(value: r, child: Text(r)),
            ],
            onChanged: (r) => setState(() => _default = r),
          ),
          SwitchListTile(
            key: const ValueKey('region-setup-allow'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.rgnSetupAllowFlood),
            value: _allowFlood,
            onChanged: (on) => setState(() => _allowFlood = on),
          ),
          SwitchListTile(
            key: const ValueKey('region-setup-deny-star'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.rgnSetupDenyNoRegion),
            subtitle: Text(l10n.rgnSetupDenyNoRegionHelp),
            value: _denyNoRegion,
            onChanged: (on) => setState(() => _denyNoRegion = on),
          ),
          const SizedBox(height: 8),
          if (problem != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                switch (problem.problem) {
                  RegionSetupProblem.nameTooLong => l10n.rgnSetupNameTooLong(
                    problem.name ?? '',
                    maxRepeaterRegionNameLength,
                  ),
                  RegionSetupProblem.tooMany => l10n.rgnSetupTooMany(
                    all.length,
                    maxRepeaterRegions,
                  ),
                },
                key: const ValueKey('region-setup-problem'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (commands.isNotEmpty && _lines.isEmpty) ...[
            Text(l10n.willSend, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            for (final c in commands) Text(c),
            const SizedBox(height: 8),
            Text(l10n.thisOnlyAddsRegionsAndAllows),
            const SizedBox(height: 16),
          ],
          if (_lines.isNotEmpty) ...[
            CommandResultLines(lines: _lines),
            const SizedBox(height: 8),
          ],
          if (heldBack)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                l10n.rgnHeldBack,
                key: const ValueKey('region-held-back'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (saveFailed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                l10n.rgnAdminSaveFailed,
                key: const ValueKey('region-admin-save-failed'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          FilledButton(
            key: const ValueKey('region-setup-send'),
            onPressed: commands.isEmpty || _sending || problem != null
                ? null
                : () => _sendAll(commands),
            child: Text(
              _sending
                  ? l10n.sendingProgress(_lines.length, _total)
                  : l10n.sendToRepeater,
            ),
          ),
        ],
      ),
    );
  }
}
