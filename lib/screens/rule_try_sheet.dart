import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/rule_runner.dart';
import '../app/rule_text.dart';
import '../app/rules.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';

/// Shows what [rule] would do now, without doing any of it.
Future<void> showRuleTry(BuildContext context, AutomationRule rule) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _RuleTrySheet(rule),
    );

class _RuleTrySheet extends ConsumerStatefulWidget {
  const _RuleTrySheet(this.rule);

  final AutomationRule rule;

  @override
  ConsumerState<_RuleTrySheet> createState() => _RuleTrySheetState();
}

class _RuleTrySheetState extends ConsumerState<_RuleTrySheet> {
  late final _plans = ref.read(ruleRunnerProvider).preview(widget.rule);

  Future<void> _forReal() async {
    final l10n = context.l10n;
    final runner = ref.read(ruleRunnerProvider);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.ruleForRealTitle),
        content: Text(l10n.ruleForRealBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('automation-real-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.ruleForReal),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    unawaited(runner.runByHand(widget.rule));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    return FutureBuilder(
      future: _plans,
      builder: (context, asked) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Gap.md,
          children: [
            Text(l10n.ruleTryIntro),
            for (final plan in asked.data ?? const <RulePlan>[])
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    ruleActionText(l10n, plan.action),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (plan.text case final text? when text.isNotEmpty)
                    Text('“$text”'),
                  Row(
                    spacing: Gap.xs,
                    children: [
                      Icon(
                        plan.held == null
                            ? Icons.check_circle_outline
                            : Icons.pause_circle_outline,
                        size: 16,
                        color: plan.held == null ? p.signal : p.warn,
                      ),
                      Expanded(
                        child: Text(
                          plan.held == null
                              ? l10n.ruleWouldRun
                              : ruleOutcomeText(l10n, plan.held!),
                          style: TextStyle(color: p.inkSoft),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            OutlinedButton(
              key: const ValueKey('automation-real'),
              onPressed: asked.hasData ? _forReal : null,
              child: Text(l10n.ruleForReal),
            ),
          ],
        ),
      ),
    );
  }
}
