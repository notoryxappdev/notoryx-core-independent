import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/place_post.dart';
import '../l10n/l10n.dart';
import 'coordinates_view.dart';

/// A shared place in a chat: its name and where it is, instead of the text
/// it was sent as.
class PlaceLine extends ConsumerWidget {
  const PlaceLine(this.place, {super.key});

  final PlacePost place;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const ExcludeSemantics(child: Icon(Icons.place, size: 24)),
      const SizedBox(width: 6),
      Flexible(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              place.label.isEmpty ? context.l10n.gmapPlace : place.label,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            Text(positionTextFor(ref, place.at)),
          ],
        ),
      ),
    ],
  );
}
