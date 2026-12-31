import 'package:flutter/material.dart';

/// Shows [choices] as a list with [value] marked, and returns the one
/// tapped, or null. A [note] stands above them.
Future<T?> pickChoice<T extends Object>(
  BuildContext context, {
  required String title,
  required T? value,
  required Map<T, String> choices,
  String? note,
}) => showDialog<T>(
  context: context,
  builder: (context) => SimpleDialog(
    title: Text(title),
    children: [
      if (note != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(note),
        ),
      for (final MapEntry(key: choice, value: label) in choices.entries)
        Semantics(
          selected: choice == value,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: Icon(
              choice == value
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
            ),
            title: Text(label),
            onTap: () => Navigator.pop(context, choice),
          ),
        ),
    ],
  ),
);

/// A setting with a few choices: shows the current one, and a list to pick
/// from when tapped. Unlike a drop-down beside the title, it fits long words
/// and large text on a narrow phone.
class ChoiceTile<T extends Object> extends StatelessWidget {
  const ChoiceTile({
    required this.title,
    required this.value,
    required this.choices,
    required this.onChanged,
    this.icon,
    this.detail,
    this.indent = false,
    super.key,
  });

  final String title;

  /// Null when the current choice isn't known.
  final T? value;
  final Map<T, String> choices;
  final ValueChanged<T> onChanged;
  final IconData? icon;

  /// More about the setting, under the current choice.
  final String? detail;

  /// Lines up under a tile with an icon that this one belongs to.
  final bool indent;

  Future<void> _pick(BuildContext context) async {
    final picked = await pickChoice(
      context,
      title: title,
      value: value,
      choices: choices,
    );
    if (picked != null && picked != value) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final lines = [?choices[value], ?detail];
    return ListTile(
      contentPadding: indent
          ? const EdgeInsetsDirectional.only(start: 72, end: 16)
          : null,
      leading: icon == null ? null : Icon(icon),
      title: Text(title),
      subtitle: lines.isEmpty ? null : Text(lines.join('\n')),
      trailing: const Icon(Icons.expand_more),
      onTap: () => _pick(context),
    );
  }
}
