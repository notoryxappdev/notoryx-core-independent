import 'package:flutter/material.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import 'search_box.dart';

/// With more people than this, the list can be searched.
const searchPeopleFrom = 8;

/// Asks which of [choices] becomes a trip contact. Returns the public key,
/// or null when nobody was picked.
Future<String?> pickTripContact(BuildContext context, List<Contact> choices) =>
    showDialog<String>(
      context: context,
      builder: (_) => _TripContactPicker(choices: choices),
    );

class _TripContactPicker extends StatefulWidget {
  const _TripContactPicker({required this.choices});

  final List<Contact> choices;

  @override
  State<_TripContactPicker> createState() => _TripContactPickerState();
}

class _TripContactPickerState extends State<_TripContactPicker> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final wanted = _search.text.trim().toLowerCase();
    final shown = [
      for (final c in widget.choices)
        if (c.name.toLowerCase().contains(wanted)) c,
    ];
    Widget note(String text) =>
        Padding(padding: const EdgeInsets.all(Gap.lg), child: Text(text));
    // In the list, so that it fits above the keyboard with large text too.
    final top = [
      Padding(
        padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.md, Gap.lg, Gap.sm),
        child: Semantics(
          header: true,
          child: Text(
            l10n.addATripContact,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        ),
      ),
      if (widget.choices.length >= searchPeopleFrom)
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Gap.lg,
            vertical: Gap.sm,
          ),
          child: SearchBox(
            controller: _search,
            label: l10n.search,
            onChanged: (_) => setState(() {}),
          ),
        ),
      if (widget.choices.isEmpty)
        note(l10n.noOtherPeopleInYourContacts)
      else if (shown.isEmpty)
        note(l10n.noMatches),
    ];
    return AlertDialog(
      semanticLabel: l10n.addATripContact,
      contentPadding: const EdgeInsets.symmetric(vertical: Gap.md),
      content: SizedBox(
        width: 400,
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: top.length + shown.length,
          itemBuilder: (context, i) {
            if (i < top.length) return top[i];
            final person = shown[i - top.length];
            return SimpleDialogOption(
              onPressed: () => Navigator.pop(context, person.publicKey),
              child: Text(person.name),
            );
          },
        ),
      ),
    );
  }
}
