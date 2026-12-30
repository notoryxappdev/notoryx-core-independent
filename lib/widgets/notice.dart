import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

/// Shows [text] at the bottom of the screen for a few seconds, with a way to
/// take back what was done when there is an [undo].
void showNotice(BuildContext context, String text, {VoidCallback? undo}) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: Duration(seconds: undo == null ? 4 : 6),
          // A notice with a button would stay until it's tapped, covering the
          // message box in the next chat. Only with a screen reader, which
          // takes longer to get to it, is that wanted.
          persist: undo != null && MediaQuery.accessibleNavigationOf(context),
          action: undo == null
              ? null
              : SnackBarAction(label: context.l10n.undo, onPressed: undo),
        ),
      );
