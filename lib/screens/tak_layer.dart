import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/tak_cot.dart';
import '../app/cover_mode.dart';
import '../app/tak_feed.dart';
import '../l10n/l10n.dart';

/// Draws the positions TAK users sent, each as a diamond with its callsign.
/// Goes in a [FlutterMap]'s children. Tap one for what is known about it.
/// Draws nothing while showing them is off.
class TakLayer extends ConsumerWidget {
  const TakLayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contacts = ref.watch(takHeardProvider.select((h) => h.contacts));
    // Where other people are would give the cover away.
    if (contacts.isEmpty || ref.watch(coverModeProvider)) {
      return const SizedBox.shrink();
    }
    return MarkerLayer(
      markers: [
        for (final c in contacts)
          Marker(
            key: ValueKey('tak-${c.uid}'),
            point: LatLng(c.latitude, c.longitude),
            width: 120,
            height: 84,
            child: TakMarker(
              contact: c,
              onTap: () => showTakContact(context, c),
            ),
          ),
      ],
    );
  }
}

/// One TAK position on the map: a diamond, so it can't be taken for a mesh
/// node's circle, with the callsign under it.
class TakMarker extends StatelessWidget {
  const TakMarker({required this.contact, required this.onTap, super.key});

  final TakContact contact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The diamond stays centred on the position; the name hangs below it.
    return Stack(
      alignment: Alignment.center,
      children: [
        Semantics(
          button: true,
          label: context.l10n.takMarkerLabel(contact.callsign),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: Transform.rotate(
                  angle: math.pi / 4,
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: scheme.tertiaryContainer,
                      border: Border.all(color: scheme.tertiary, width: 2),
                    ),
                    child: Transform.rotate(
                      angle: -math.pi / 4,
                      child: Icon(
                        Icons.gps_fixed,
                        size: 14,
                        color: scheme.onTertiaryContainer,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 64,
          child: ExcludeSemantics(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 116),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: scheme.surface.withAlpha(220),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                contact.callsign,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Shows what is known about a TAK position.
Future<void> showTakContact(BuildContext context, TakContact contact) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final l10n = context.l10n;
        final until = contact.stale.toLocal();
        return SafeArea(
          child: ListView(
            key: const Key('tak-contact'),
            shrinkWrap: true,
            children: [
              ListTile(
                leading: const Icon(Icons.gps_fixed),
                title: Text(contact.callsign),
                subtitle: Text(l10n.takFromTak),
              ),
              if (contact.type.isNotEmpty)
                ListTile(
                  dense: true,
                  title: Text(l10n.takDetailType(contact.type)),
                ),
              ListTile(
                dense: true,
                title: SelectableText(
                  l10n.takDetailPosition(
                    '${contact.latitude.toStringAsFixed(6)}, '
                    '${contact.longitude.toStringAsFixed(6)}',
                  ),
                ),
              ),
              ListTile(
                dense: true,
                title: Text(
                  l10n.takDetailValidUntil(
                    TimeOfDay.fromDateTime(until).format(context),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
