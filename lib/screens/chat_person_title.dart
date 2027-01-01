import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import 'node_details.dart';

/// Opens the details of the person a chat is with: their route, readings and
/// remote commands.
Future<void> openChatPerson(
  BuildContext context,
  WidgetRef ref,
  String radioKey,
  String publicKey,
) async {
  // Looked up now, so that what it says is up to date.
  final contact = await ref.read(storeProvider).contact(radioKey, publicKey);
  if (contact == null || !context.mounted) return;
  await showNodeDetails(
    context,
    ref,
    nodeFromContact(contact),
    fromTheirChat: true,
  );
}

/// The name over a direct chat, with the route to them underneath. Tapping
/// it opens the person's details.
class ChatPersonTitle extends StatelessWidget {
  const ChatPersonTitle({
    required this.title,
    required this.person,
    required this.onOpen,
    super.key,
  });

  final String title;

  /// Null for someone who isn't a contact: then there is nothing to open.
  final Contact? person;
  final ValueChanged<Contact> onOpen;

  @override
  Widget build(BuildContext context) {
    final person = this.person;
    if (person == null) return Text(title);
    return Semantics(
      button: true,
      onTapHint: context.l10n.cviewPersonHint,
      child: InkWell(
        key: const ValueKey('chat-person'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => onOpen(person),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
                  const Icon(Icons.expand_more, size: 20),
                ],
              ),
              Text(
                routeText(person.outPathLength, context.l10n),
                key: const ValueKey('chat-route'),
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
