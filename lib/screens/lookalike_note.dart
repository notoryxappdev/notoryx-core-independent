import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/lookalike.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';

/// Says so when a contact's name could be taken for a favourite's. Shows
/// nothing otherwise.
class LookalikeNote extends ConsumerWidget {
  const LookalikeNote({
    super.key,
    required this.radioKey,
    required this.publicKey,
  });

  final String radioKey;
  final String publicKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favourite = ref.watch(lookalikesProvider(radioKey))[publicKey];
    if (favourite == null) return const SizedBox.shrink();
    final p = CorePalette.of(context);
    final l10n = context.l10n;
    final contact = ref
        .watch(contactsProvider(radioKey))
        .value
        ?.where((c) => c.publicKey == publicKey)
        .firstOrNull;
    return Container(
      margin: const EdgeInsets.fromLTRB(Gap.md, Gap.sm, Gap.md, 0),
      padding: const EdgeInsetsDirectional.fromSTEB(Gap.md, Gap.md, Gap.sm, 2),
      decoration: BoxDecoration(
        color: p.raised,
        border: Border.all(color: p.warn),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Gap.md,
        children: [
          Icon(Icons.people_alt_outlined, color: p.warn),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.lookalikeTitle,
                  style: TextStyle(color: p.ink, fontWeight: FontWeight.w600),
                ),
                Text(
                  l10n.lookalikeBody(favourite.name),
                  style: TextStyle(color: p.inkSoft),
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: contact == null
                        ? null
                        : () => saveKnownName(ref.read(storeProvider), contact),
                    child: Text(l10n.lookalikeKnown),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
