import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

/// What the plus button beside the message box offers, in the order listed.
enum PlusChoice { quick, position, contact, photo, gif, area }

/// How the limit to an area stands: whether it is [on], what to say about
/// it, and whether it [canChange] now.
typedef AreaChoice = ({bool on, bool canChange, String note});

/// Asks what to put in or do with the next message. Only what is [offered]
/// is listed, and the [area] limit when there is one.
Future<PlusChoice?> showPlusMenu(
  BuildContext context, {
  required Set<PlusChoice> offered,
  AreaChoice? area,
}) => showModalBottomSheet<PlusChoice>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => SafeArea(
    child: ListView(
      shrinkWrap: true,
      children: [
        for (final choice in PlusChoice.values)
          if (offered.contains(choice)) _PlusRow(choice),
        if (area != null)
          MergeSemantics(
            child: Semantics(
              toggled: area.on,
              child: ListTile(
                key: const ValueKey('area-toggle'),
                enabled: area.canChange,
                selected: area.on,
                leading: Icon(area.on ? Icons.radar : Icons.public),
                title: Text(context.l10n.uichAreaLimit),
                subtitle: Text(area.note),
                trailing: area.on ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(context, PlusChoice.area),
              ),
            ),
          ),
      ],
    ),
  ),
);

class _PlusRow extends StatelessWidget {
  const _PlusRow(this.choice);

  final PlusChoice choice;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (icon, label, note) = switch (choice) {
      PlusChoice.quick => (Icons.bolt, l10n.quickMessages, null),
      PlusChoice.position => (
        Icons.my_location,
        l10n.myPosition,
        l10n.fromThePhoneOrElseThe,
      ),
      PlusChoice.contact => (
        Icons.contact_page_outlined,
        l10n.aContact,
        l10n.theyCanAddItInOne,
      ),
      PlusChoice.photo => (
        Icons.photo_outlined,
        l10n.photo,
        l10n.cphotoSubtitle,
      ),
      PlusChoice.gif => (Icons.gif_box_outlined, l10n.gifShare, null),
      PlusChoice.area => throw ArgumentError.value(choice),
    };
    return ListTile(
      key: ValueKey('plus-${choice.name}'),
      leading: Icon(icon),
      title: Text(label),
      subtitle: note == null ? null : Text(note),
      onTap: () => Navigator.pop(context, choice),
    );
  }
}
