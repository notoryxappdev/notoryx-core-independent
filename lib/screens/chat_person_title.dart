import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../l10n/l10n.dart';
import 'node_details.dart';

/// The name over a direct chat. Tapping it opens the person's details, with
/// their route, readings and remote commands.
class ChatPersonTitle extends ConsumerWidget {
  const ChatPersonTitle({
    required this.title,
    required this.radioKey,
    required this.publicKey,
    super.key,
  });

  final String title;
  final String radioKey;

  /// The contact, on the radio [radioKey]. Null for someone who isn't one:
  /// then there is nothing to open.
  final String? publicKey;

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    // Looked up now, so that what it says is up to date.
    final contact = await ref.read(storeProvider).contact(radioKey, publicKey!);
    if (contact == null || !context.mounted) return;
    FocusScope.of(context).unfocus();
    await showNodeDetails(
      context,
      ref,
      nodeFromContact(contact),
      fromTheirChat: true,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (publicKey == null) return Text(title);
    return Semantics(
      button: true,
      onTapHint: context.l10n.cviewPersonHint,
      child: InkWell(
        key: const ValueKey('chat-person'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => _open(context, ref),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
              const Icon(Icons.expand_more, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}
