/// Offering names while someone types an @ in a channel or room.
library;

import 'package:flutter/services.dart' show TextEditingValue, TextSelection;

import 'reactions.dart';
import 'text_folding.dart';

/// How many names are offered at once.
const mentionsOffered = 8;

/// A mention being typed: where its @ is, and what follows it so far.
typedef OpenMention = ({int start, String typed});

// Names can have spaces in them, so a space doesn't end one. Once no name
// matches what was typed, nothing is offered any more.
final _openMention = RegExp(r'(?:^|[\s(])@([^@\[\]\n]{0,32})$');

/// The mention being typed at the cursor, or null.
OpenMention? openMention(TextEditingValue value) {
  final cursor = value.selection;
  if (!cursor.isValid || !cursor.isCollapsed) return null;
  final before = value.text.substring(0, cursor.start);
  final typed = _openMention.firstMatch(before)?.group(1);
  if (typed == null) return null;
  return (start: before.length - typed.length - 1, typed: typed);
}

/// Names that match what was [typed]: those who wrote here lately first, as
/// [recent] lists them, then [others] by name. A match at the start of a
/// name comes before one further in.
List<String> mentionNames(
  String typed, {
  required Iterable<String> recent,
  required Iterable<String> others,
}) {
  final wanted = foldText(typed);
  final byName = [...others]
    ..sort((a, b) => foldText(a).compareTo(foldText(b)));
  final atStart = <String>[], further = <String>[];
  final seen = <String>{};
  for (final name in recent.followedBy(byName)) {
    if (!canMention(name) || !seen.add(name)) continue;
    // Without emoji and punctuation, so that `@ri` finds "🏔 Ridge".
    final words = foldedWords(name).join(' ');
    if (words.startsWith(wanted) || foldText(name).startsWith(wanted)) {
      atStart.add(name);
    } else if (' $words'.contains(' $wanted')) {
      further.add(name);
    }
  }
  return [...atStart, ...further].take(mentionsOffered).toList();
}

/// [value] with the mention being typed replaced by [name]'s.
TextEditingValue completeMention(
  TextEditingValue value,
  OpenMention open,
  String name,
) {
  final before = '${value.text.substring(0, open.start)}${mention(name)} ';
  final after = value.text.substring(value.selection.start).trimLeft();
  return TextEditingValue(
    text: '$before$after',
    selection: TextSelection.collapsed(offset: before.length),
  );
}
