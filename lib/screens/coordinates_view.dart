import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/map_app.dart';
import '../widgets/share_button.dart';
import '../app/connection.dart';
import '../app/grid.dart';
import '../l10n/l10n.dart';

/// What a coordinate format is called. The grid names are the same in
/// every language.
String coordinateFormatName(AppLocalizations l10n, CoordinateFormat format) =>
    switch (format) {
      CoordinateFormat.decimal => l10n.gridDecimal,
      CoordinateFormat.dms => l10n.gridDms,
      CoordinateFormat.utm => 'UTM',
      CoordinateFormat.mgrs => 'MGRS',
      CoordinateFormat.maidenhead => 'Maidenhead',
    };

/// A position written the way the person chose.
class PositionLine extends ConsumerWidget {
  const PositionLine(this.at, {this.selectable = false, super.key});

  final LatLng at;

  /// Whether the text can be selected with a finger.
  final bool selectable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = positionTextFor(ref, at);
    return selectable ? SelectableText(text) : Text(text);
  }
}

/// [at] written the way the person chose, kept up to date.
String positionTextFor(WidgetRef ref, LatLng at) => writePosition(
  at,
  ref.watch(coordinateFormatProvider).value ?? CoordinateFormat.decimal,
);

/// Shows [at] in every format; tapping one copies it.
Future<void> showCoordinatesSheet(BuildContext context, LatLng at) {
  final messenger = ScaffoldMessenger.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _CoordinatesSheet(at: at, messenger: messenger),
  );
}

class _CoordinatesSheet extends ConsumerWidget {
  const _CoordinatesSheet({required this.at, required this.messenger});

  final LatLng at;
  final ScaffoldMessengerState messenger;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final grid = toUtm(at) != null;
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Semantics(
                header: true,
                child: Text(
                  l10n.copyCoordinates,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            for (final format in CoordinateFormat.values)
              _CopyTile(
                format: format,
                text:
                    !grid &&
                        (format == CoordinateFormat.utm ||
                            format == CoordinateFormat.mgrs)
                    ? null
                    : writePosition(at, format),
                messenger: messenger,
              ),
            _MapAppTile(at: at, messenger: messenger),
            ShareTile(
              key: const ValueKey('share-coordinates'),
              onShare: (_) => shareText(
                context,
                ref,
                writePosition(
                  at,
                  ref.read(coordinateFormatProvider).value ??
                      CoordinateFormat.decimal,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CopyTile extends StatelessWidget {
  const _CopyTile({
    required this.format,
    required this.text,
    required this.messenger,
  });

  final CoordinateFormat format;

  /// Null where the format doesn't reach.
  final String? text;
  final ScaffoldMessengerState messenger;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final shown = text;
    return ListTile(
      key: ValueKey('copy-as-${format.name}'),
      enabled: shown != null,
      leading: const Icon(Icons.copy),
      title: Text(coordinateFormatName(l10n, format)),
      subtitle: Text(shown ?? l10n.gridNotHere),
      onTap: shown == null
          ? null
          : () async {
              Navigator.of(context).pop();
              await Clipboard.setData(ClipboardData(text: shown));
              messenger.showSnackBar(
                SnackBar(content: Text(l10n.copied(shown))),
              );
            },
    );
  }
}

/// Opens the position in the phone's map app, after saying once that the
/// other app then knows it.
class _MapAppTile extends ConsumerWidget {
  const _MapAppTile({required this.at, required this.messenger});

  final LatLng at;
  final ScaffoldMessengerState messenger;

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    final failed = context.l10n.gshrMapOpenFailed;
    final navigator = Navigator.of(context);
    final open = ref.read(openInMapAppProvider);
    if (!await mapAppTold(ref.read(storeProvider))) {
      if (!context.mounted) return;
      final go = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(dialog.l10n.gshrMapOpen),
          content: Text(dialog.l10n.gshrMapOpenBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(dialog.l10n.cancel),
            ),
            FilledButton(
              key: const ValueKey('map-app-go'),
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(dialog.l10n.open),
            ),
          ],
        ),
      );
      if (!(go ?? false) || !context.mounted) return;
      await rememberMapAppTold(ref);
    }
    if (!context.mounted) return;
    navigator.pop();
    if (!await open(at)) {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListTile(
    key: const ValueKey('open-in-map-app'),
    leading: const Icon(Icons.map_outlined),
    title: Text(context.l10n.gshrMapOpen),
    onTap: () => _open(context, ref),
  );
}

/// The setting for how positions are written.
class CoordinateFormatTile extends ConsumerWidget {
  const CoordinateFormatTile({super.key});

  /// The place the examples in the list show.
  static const _example = LatLng(48.8582, 2.2945);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final current =
        ref.watch(coordinateFormatProvider).value ?? CoordinateFormat.decimal;
    return ListTile(
      key: const Key('coordinate-format'),
      leading: const Icon(Icons.grid_on),
      title: Text(l10n.gridTitle),
      subtitle: Text(coordinateFormatName(l10n, current)),
      onTap: () async {
        final picked = await showDialog<CoordinateFormat>(
          context: context,
          builder: (dialog) => SimpleDialog(
            title: Text(l10n.gridTitle),
            children: [
              RadioGroup<CoordinateFormat>(
                groupValue: current,
                onChanged: (v) => Navigator.of(dialog).pop(v),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final format in CoordinateFormat.values)
                      RadioListTile<CoordinateFormat>(
                        key: Key('coordinate-format-${format.name}'),
                        value: format,
                        title: Text(coordinateFormatName(l10n, format)),
                        subtitle: Text(writePosition(_example, format)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
        if (picked != null) {
          await setCoordinateFormat(ref.read(storeProvider), picked);
        }
      },
    );
  }
}
