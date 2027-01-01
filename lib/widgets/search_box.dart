import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

/// A search field with a button that empties it once something is typed.
class SearchBox extends StatelessWidget {
  const SearchBox({
    super.key,
    required this.controller,
    required this.label,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String label;

  /// Called with the text, also when the button empties it.
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller,
    builder: (context, value, _) => TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search),
        labelText: label,
        suffixIcon: value.text.isEmpty
            ? null
            : IconButton(
                key: const ValueKey('search-clear'),
                tooltip: context.l10n.uishClearSearch,
                icon: const Icon(Icons.close),
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
              ),
      ),
    ),
  );
}
