import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/contact_groups.dart';
import '../app/text_folding.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../widgets/backdrop.dart';
import 'background_layer.dart';
import 'chats_tab.dart';
import 'node_avatar.dart';
import 'node_details.dart';

/// The person's groups for one radio.
class ContactGroupsScreen extends ConsumerWidget {
  const ContactGroupsScreen({super.key, required this.radioKey});

  final String radioKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final groups = ref.watch(contactGroupsProvider(radioKey)).value;
    final contacts = ref.watch(contactsProvider(radioKey)).value ?? const [];
    return BackgroundLayer(
      scene: BackdropScene.nodes,
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.groupTitle)),
        floatingActionButton: FloatingActionButton.extended(
          icon: const Icon(Icons.add),
          label: Text(l10n.groupNew),
          onPressed: () async {
            final id = await _askName(context, radioKey);
            if (id != null && context.mounted) openGroup(context, radioKey, id);
          },
        ),
        body: groups != null && groups.isEmpty
            ? CentredNote(l10n.groupNoneYet)
            : ListView(
                padding: const EdgeInsets.only(top: 4, bottom: 88),
                children: [
                  for (final g in groups ?? const <ContactGroup>[])
                    GlassCard(
                      child: ListTile(
                        leading: const Icon(Icons.group_outlined),
                        title: Text(g.name),
                        subtitle: Text(
                          l10n.groupCount(
                            contacts
                                .where((c) => g.members.contains(c.publicKey))
                                .length,
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => openGroup(context, radioKey, g.id),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

void openGroup(BuildContext context, String radioKey, String id) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ContactGroupScreen(radioKey: radioKey, id: id),
      ),
    );

/// One group: who is in it, and its name.
class ContactGroupScreen extends ConsumerStatefulWidget {
  const ContactGroupScreen({
    super.key,
    required this.radioKey,
    required this.id,
  });

  final String radioKey;
  final String id;

  @override
  ConsumerState<ContactGroupScreen> createState() => _ContactGroupScreenState();
}

class _ContactGroupScreenState extends ConsumerState<ContactGroupScreen> {
  final _search = TextEditingController();

  /// Still here while the page closes after removing it.
  ContactGroup? _group;

  /// Who was in the group when the page opened. They stay at the top, so
  /// that nobody moves away under a finger.
  Set<String>? _atFirst;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _remove(ContactGroup group) async {
    final l10n = context.l10n;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(l10n.groupRemoveQuestion(group.name)),
        content: Text(l10n.groupRemoveBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.remove),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    Navigator.pop(context);
    await ref.read(groupEditorProvider(widget.radioKey)).remove(group.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final radioKey = widget.radioKey;
    final group = _group =
        ref
            .watch(contactGroupsProvider(radioKey))
            .value
            ?.where((g) => g.id == widget.id)
            .firstOrNull ??
        _group;
    if (group == null) return Scaffold(appBar: AppBar()); // still being read

    final contacts = ref.watch(contactsProvider(radioKey)).value ?? const [];
    final first = _atFirst ??= group.members;
    final wanted = foldText(_search.text);
    final shown =
        [
          for (final c in contacts)
            if (foldText(c.name).contains(wanted)) c,
        ]..sort((a, b) {
          final inA = first.contains(a.publicKey);
          if (inA != first.contains(b.publicKey)) return inA ? -1 : 1;
          return foldText(a.name).compareTo(foldText(b.name));
        });
    return BackgroundLayer(
      scene: BackdropScene.nodes,
      child: Scaffold(
        appBar: AppBar(
          title: Text(group.name),
          actions: [
            IconButton(
              tooltip: l10n.groupRename,
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _askName(context, radioKey, group: group),
            ),
            IconButton(
              tooltip: l10n.groupRemove,
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _remove(group),
            ),
          ],
        ),
        body: contacts.isEmpty
            ? CentredNote(l10n.noContactsOnThisRadioYet)
            : ListView(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.paddingOf(context).bottom + 16,
                ),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: l10n.searchNodes,
                        isDense: true,
                      ),
                    ),
                  ),
                  if (shown.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        l10n.mapNoNodesMatch,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  for (final c in shown)
                    CheckboxListTile(
                      key: ValueKey(c.publicKey),
                      secondary: NodeAvatar(
                        publicKey: c.publicKey,
                        name: c.name,
                        type: NodeType.fromByte(c.type),
                      ),
                      title: Text(c.name),
                      subtitle: Text(nodeKind(NodeType.fromByte(c.type), l10n)),
                      value: group.members.contains(c.publicKey),
                      onChanged: (inside) => ref
                          .read(groupEditorProvider(radioKey))
                          .setMember(group.id, c.publicKey, inside: inside!),
                    ),
                ],
              ),
      ),
    );
  }
}

/// Asks which groups a contact is in. Each tick counts at once.
Future<void> showGroupsFor(
  BuildContext context, {
  required String radioKey,
  required String publicKey,
  required String name,
}) => showDialog<void>(
  context: context,
  builder: (_) =>
      _GroupsDialog(radioKey: radioKey, publicKey: publicKey, name: name),
);

class _GroupsDialog extends ConsumerWidget {
  const _GroupsDialog({
    required this.radioKey,
    required this.publicKey,
    required this.name,
  });

  final String radioKey;
  final String publicKey;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final groups = ref.watch(contactGroupsProvider(radioKey)).value;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.groupsFor(name)),
      contentPadding: const EdgeInsets.symmetric(vertical: 16),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (groups != null && groups.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(l10n.groupNoneYet),
            ),
          for (final g in groups ?? const <ContactGroup>[])
            CheckboxListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text(g.name),
              value: g.members.contains(publicKey),
              onChanged: (inside) => ref
                  .read(groupEditorProvider(radioKey))
                  .setMember(g.id, publicKey, inside: inside!),
            ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: const Icon(Icons.add),
            title: Text(l10n.groupNew),
            onTap: () => _askName(context, radioKey, members: {publicKey}),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.close),
        ),
      ],
    );
  }
}

/// Asks for a name, for a new group with [members] or for [group]. Returns
/// the group's id, or null if it was left as it was.
Future<String?> _askName(
  BuildContext context,
  String radioKey, {
  ContactGroup? group,
  Set<String> members = const {},
}) => showDialog<String>(
  context: context,
  builder: (_) =>
      _NameDialog(radioKey: radioKey, group: group, members: members),
);

class _NameDialog extends ConsumerStatefulWidget {
  const _NameDialog({
    required this.radioKey,
    required this.group,
    required this.members,
  });

  final String radioKey;
  final ContactGroup? group;
  final Set<String> members;

  @override
  ConsumerState<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends ConsumerState<_NameDialog> {
  late final _name = TextEditingController(text: widget.group?.name);
  GroupNameProblem? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final editor = ref.read(groupEditorProvider(widget.radioKey));
    final group = widget.group;
    try {
      final String id;
      if (group == null) {
        id = await editor.add(_name.text, members: widget.members);
      } else {
        id = group.id;
        await editor.rename(id, _name.text);
      }
      if (mounted) Navigator.pop(context, id);
    } on GroupNameProblem catch (problem) {
      if (mounted) setState(() => _problem = problem);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.group == null ? l10n.groupNew : l10n.groupRename),
      content: TextField(
        controller: _name,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        inputFormatters: [LengthLimitingTextInputFormatter(40)],
        decoration: InputDecoration(
          labelText: l10n.groupName,
          errorText: switch (_problem) {
            GroupNameProblem.missing => l10n.groupNameMissing,
            GroupNameProblem.taken => l10n.groupNameTaken(_name.text.trim()),
            null => null,
          },
          errorMaxLines: 6,
        ),
        onChanged: (_) => setState(() => _problem = null),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _save, child: Text(l10n.save)),
      ],
    );
  }
}
