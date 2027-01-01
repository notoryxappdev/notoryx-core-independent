import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/distance_text.dart';
import '../app/area_messages.dart';
import '../app/connection.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/protocol/region_scope.dart';
import '../radio/radio.dart';
import '../widgets/utf8_limit.dart';

/// Area-limited messages (experimental): on or off, the circle's size, and
/// whether the connected radio's firmware can do it.
class AreaMessagesScreen extends ConsumerWidget {
  const AreaMessagesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final settings = ref.watch(areaMessagesProvider);
    final notifier = ref.read(areaMessagesProvider.notifier);
    final support = ref.watch(areaSupportProvider);
    final small = Theme.of(context).textTheme.bodySmall;
    final code = settings.radiusCode;
    final radius = areaRadiusLabel(ref);

    final (IconData icon, String status) = switch (support) {
      AsyncData(value: AreaSupport.supported) => (
        Icons.check_circle_outline,
        l.areaSupportYes,
      ),
      AsyncData(value: AreaSupport.unsupported) => (
        Icons.block,
        l.areaSupportNo,
      ),
      AsyncData() || AsyncError() => (Icons.help_outline, l.areaSupportUnknown),
      _ => (Icons.hourglass_empty, l.areaSupportChecking),
    };

    return Scaffold(
      appBar: AppBar(title: Text(l.areaMessages)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(l.areaMessagesExplainer, style: small),
          ),
          SwitchListTile(
            key: const ValueKey('area-on'),
            title: Text(l.areaMessagesSwitch),
            subtitle: Text(l.areaMessagesSwitchDetail),
            value: settings.on,
            onChanged: notifier.setOn,
          ),
          ListTile(
            key: const ValueKey('area-support'),
            leading: Icon(icon),
            title: Text(l.areaFirmwareSupport),
            subtitle: Semantics(liveRegion: true, child: Text(status)),
          ),
          ListTile(
            key: const ValueKey('area-radius'),
            leading: const Icon(Icons.radar),
            title: Text(l.areaRadius),
            subtitle: Text(l.areaRadiusValue(radius)),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: l.areaSmaller,
                  onPressed: code > 0
                      ? () => notifier.setRadius(code - 1)
                      : null,
                  icon: const Icon(Icons.remove),
                ),
                IconButton(
                  tooltip: l.areaLarger,
                  onPressed: code < areaRadiusKm.length - 1
                      ? () => notifier.setRadius(code + 1)
                      : null,
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
          ),
          if (support case AsyncData(value: AreaSupport.supported))
            const _RegionTile(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l.areaMessagesHowTo, style: small),
          ),
        ],
      ),
    );
  }
}

/// The region name area messages go out in, kept by the radio.
class _RegionTile extends ConsumerStatefulWidget {
  const _RegionTile();

  @override
  ConsumerState<_RegionTile> createState() => _RegionTileState();
}

class _RegionTileState extends ConsumerState<_RegionTile> {
  /// Empty for the firmware's own; null until the radio has said.
  String? _name;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  MeshSync? get _sync => switch (ref.read(connectionProvider)) {
    Connected(:final sync) => sync,
    _ => null,
  };

  Future<void> _load() async {
    if (!mounted) return;
    final name = await _sync?.areaRegion();
    if (mounted) setState(() => _name = name);
  }

  Future<void> _edit() async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final picked = await showDialog<String>(
      context: context,
      builder: (_) => _RegionNameDialog(initial: _name ?? ''),
    );
    final sync = _sync;
    if (picked == null || sync == null) return;
    try {
      await sync.setAreaRegion(picked);
    } on RadioRequestException {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.theRadioRefusedThatSetting)),
      );
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) => ListTile(
    key: const ValueKey('area-region'),
    leading: const Icon(Icons.label_outline),
    title: Text(context.l10n.areaRegion),
    subtitle: Text(switch (_name) {
      null => '…',
      '' => context.l10n.areaRegionDefault,
      final name => name,
    }),
    onTap: _name == null ? null : _edit,
  );
}

class _RegionNameDialog extends StatefulWidget {
  const _RegionNameDialog({required this.initial});

  final String initial;

  @override
  State<_RegionNameDialog> createState() => _RegionNameDialogState();
}

class _RegionNameDialogState extends State<_RegionNameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(context, cleanRegionName(_name.text) ?? '');

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.areaRegion),
    content: TextField(
      controller: _name,
      autofocus: true,
      autocorrect: false,
      inputFormatters: [Utf8LimitFormatter(SetAreaRegion.maxNameBytes)],
      decoration: InputDecoration(
        helperText: context.l10n.areaRegionHelp,
        helperMaxLines: 6,
      ),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(onPressed: _save, child: Text(context.l10n.save)),
    ],
  );
}

/// How far area messages go, as the person reads it: "50 km", "31.1 mi".
String areaRadiusLabel(WidgetRef ref) => shownDistance(
  ref.watch(areaMessagesProvider).radiusKm * 1000,
  ref.watch(distanceUnitProvider),
);
