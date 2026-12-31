import 'package:flutter/material.dart';

import '../widgets/backdrop.dart';
import '../widgets/core_nav_bar.dart';
import 'background_layer.dart';

/// The frame the help pages share: a title, and one list in the middle that
/// isn't stretched on a wide screen.
class HelpPage extends StatelessWidget {
  const HelpPage({
    super.key,
    required this.title,
    required this.children,
    this.actions,
    this.onRefresh,
  });

  final String title;
  final List<Widget> children;
  final List<Widget>? actions;

  /// What pulling the list down does.
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final list = ListView(
      physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: 8, bottom: roomUnderList(context)),
      children: children,
    );
    return BackgroundLayer(
      scene: BackdropScene.more,
      child: Scaffold(
        appBar: AppBar(title: Text(title), actions: actions),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: switch (onRefresh) {
              final refresh? => RefreshIndicator(
                onRefresh: refresh,
                child: list,
              ),
              null => list,
            },
          ),
        ),
      ),
    );
  }
}

/// Text between the cards of a help page.
class HelpText extends StatelessWidget {
  const HelpText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
    child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
  );
}
