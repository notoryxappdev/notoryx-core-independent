import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/guessed_places.dart';
import '../l10n/l10n.dart';
import 'map_nodes.dart';
import 'node_details.dart';

/// What the details of a guessed node say in place of its position.
String guessText(AppLocalizations l10n, GuessedPlace guess) =>
    '${l10n.gmapGuess} ${guess.digits}\n'
    '${l10n.gmapSeenNear(guess.near.join(', '))}';

/// Nodes whose place is only guessed: a pale ring with a question mark, so
/// that none is taken for a node that shares its position. Drawn from
/// [guessesFromZoom] in. Goes in a [FlutterMap]'s children.
class GuessesLayer extends StatelessWidget {
  const GuessesLayer({required this.guesses, required this.onTap, super.key});

  final List<GuessedNode> guesses;
  final void Function(GuessedNode guessed) onTap;

  @override
  Widget build(BuildContext context) {
    if (MapCamera.of(context).zoom < guessesFromZoom) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return MarkerLayer(
      markers: [
        for (final g in guesses)
          Marker(
            key: ValueKey('guess-${g.node.publicKey}'),
            point: g.guess.about,
            width: 120,
            height: 72,
            child: Semantics(
              button: true,
              label: '${g.node.name}, ${l10n.gmapGuess}',
              excludeSemantics: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onTap(g),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: g.guess.better ? 30 : 36,
                      height: g.guess.better ? 30 : 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: scheme.surface.withValues(alpha: 0.6),
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.tertiary),
                      ),
                      child: Icon(
                        Icons.question_mark,
                        size: 18,
                        color: scheme.tertiary,
                      ),
                    ),
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: Text(
                        '~ ${g.node.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          fontStyle: FontStyle.italic,
                          backgroundColor: scheme.surface.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Shows the details of a node whose place is a guess. They have no
/// position, so nothing in them can lead there or share it.
Future<void> showGuessedNode(
  BuildContext context,
  WidgetRef ref,
  GuessedNode guessed, {
  String? note,
}) => showNodeDetails(
  context,
  ref,
  guessed.node,
  note: note,
  guessed: guessText(context.l10n, guessed.guess),
);
