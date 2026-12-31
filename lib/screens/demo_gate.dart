import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/demo_mode.dart';
import '../l10n/l10n.dart';

/// What a page that isn't part of the demo shows there instead of itself.
/// Every page behind a tool in [demoHiddenTools] starts with
/// `if (ref.watch(demoModeProvider)) return const DemoGate();`.
class DemoGate extends ConsumerWidget {
  const DemoGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.demoGateTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.demoGateBody),
          const SizedBox(height: 16),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton(
              onPressed: ref.read(leaveDemoProvider),
              child: Text(l10n.demoLeave),
            ),
          ),
        ],
      ),
    );
  }
}

/// Stands in for the map's tiles in the demo, which downloads nothing.
class DemoMapNote extends StatelessWidget {
  const DemoMapNote({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: ColoredBox(
        color: scheme.surfaceContainerHigh,
        child: Align(
          alignment: AlignmentDirectional.bottomStart,
          child: Padding(
            // Clear of the attribution below and the buttons to the right.
            padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 88, 40),
            child: Text(
              context.l10n.demoMapEmpty,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }
}
