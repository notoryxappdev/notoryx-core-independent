import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/units.dart';
import '../app/auto_send.dart' show autoSendHourlyLimit;
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/region_tag.dart' show channelMark;
import '../app/rule_runner.dart';
import '../app/rule_text.dart';
import '../app/rules.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/core_widgets.dart';
import 'background_layer.dart';
import 'pin_pad.dart';
import 'rule_edit_screen.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

const _cardMargin = EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm);

/// The chats in [rule] that the radio now showing doesn't have.
List<RuleTarget> missingTargets(WidgetRef ref, AutomationRule rule) {
  final radioKey = ref.watch(radioKeyProvider);
  if (radioKey == null || radioKey.isEmpty) return const [];
  final channels = ref.watch(channelsProvider(radioKey)).value;
  final contacts = ref.watch(contactsProvider(radioKey)).value;
  if (channels == null || contacts == null) return const [];
  return [
    for (final t in rule.targets.toSet())
      if (t.isChannel
          ? !channels.any((c) => channelMark(c.secret) == t.key)
          : !contacts.any((c) => c.publicKey == t.key))
        t,
  ];
}

/// Every automation rule, what goes for all of them, and what they did.
class RulesScreen extends ConsumerWidget {
  const RulesScreen({super.key});

  Future<void> _pickHour(
    BuildContext context,
    WidgetRef ref, {
    required int minute,
    required RuleOptions Function(RuleOptions now, int minute) change,
  }) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
    );
    if (picked == null) return;
    await ref
        .read(ruleStoreProvider)
        .changeOptions((o) => change(o, picked.hour * 60 + picked.minute));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    // This screen would give the cover away, so it asks for the real PIN.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final quiet = TextStyle(color: p.inkSoft);
    final store = ref.read(ruleStoreProvider);
    final rules = ref.watch(rulesProvider).value;
    final options = ref.watch(ruleOptionsProvider).value;
    final log = ref.watch(ruleLogProvider).value ?? const [];
    final top = [
      Padding(
        padding: const EdgeInsets.all(Gap.lg),
        child: Text(l10n.ruleIntro, style: quiet),
      ),
      if (rules != null && rules.isEmpty)
        Padding(padding: _cardMargin, child: Text(l10n.noRulesYet)),
      for (final rule in rules ?? const <AutomationRule>[])
        _RuleCard(key: ValueKey('automation-${rule.id}'), rule: rule),
      Padding(
        padding: _cardMargin,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            key: const ValueKey('automation-add'),
            onPressed: rules == null
                ? null
                : rules.length >= maxRules
                ? () => ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(l10n.ruleFull(maxRules))),
                  )
                : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const RuleEditScreen(),
                    ),
                  ),
            icon: const Icon(Icons.add),
            label: Text(l10n.addARule),
          ),
        ),
      ),
      Padding(
        padding: _cardMargin,
        child: Text(
          l10n.ruleLimits(
            ruleBurstLimit,
            autoSendHourlyLimit,
            ruleRest.inMinutes,
          ),
          style: quiet,
        ),
      ),
      if (options != null)
        GlassCard(
          margin: _cardMargin,
          child: Column(
            children: [
              SwitchListTile(
                key: const ValueKey('automation-web'),
                title: Text(l10n.ruleWebSwitch),
                subtitle: Text(l10n.ruleWebSent),
                value: options.web,
                onChanged: (on) =>
                    store.changeOptions((o) => o.copyWith(web: on)),
              ),
              SwitchListTile(
                key: const ValueKey('automation-quiet'),
                title: Text(l10n.ruleQuietHours),
                subtitle: Text(l10n.ruleQuietHint),
                value: options.quiet,
                onChanged: (on) =>
                    store.changeOptions((o) => o.copyWith(quiet: on)),
              ),
              if (options.quiet) ...[
                ListTile(
                  key: const ValueKey('automation-quiet-from'),
                  title: Text(l10n.ruleQuietFrom(ruleClock(options.quietFrom))),
                  trailing: const Icon(Icons.schedule),
                  onTap: () => _pickHour(
                    context,
                    ref,
                    minute: options.quietFrom,
                    change: (o, m) => o.copyWith(quietFrom: m),
                  ),
                ),
                ListTile(
                  key: const ValueKey('automation-quiet-to'),
                  title: Text(l10n.ruleQuietTo(ruleClock(options.quietTo))),
                  trailing: const Icon(Icons.schedule),
                  onTap: () => _pickHour(
                    context,
                    ref,
                    minute: options.quietTo,
                    change: (o, m) => o.copyWith(quietTo: m),
                  ),
                ),
              ],
            ],
          ),
        ),
      SectionLabel(l10n.ruleLog),
      // On its own line, because beside a title large text has no room.
      if (log.isNotEmpty)
        Padding(
          padding: _cardMargin,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => unawaited(store.clearLog()),
              child: Text(l10n.clearLog),
            ),
          ),
        ),
      if (log.isEmpty)
        Padding(padding: _cardMargin, child: Text(l10n.ruleLogNone)),
    ];
    return BackgroundLayer(
      scene: BackdropScene.more,
      themeOnly: true,
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.ruleTitle)),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView.builder(
              padding: EdgeInsets.only(bottom: roomUnderList(context)),
              itemCount: top.length + log.length,
              itemBuilder: (_, i) =>
                  i < top.length ? top[i] : _LogCard(log[i - top.length]),
            ),
          ),
        ),
      ),
    );
  }
}

/// One rule: what sets it off, what it does, what is wrong with it, and its
/// switch. Tapping it opens it for changes.
class _RuleCard extends ConsumerWidget {
  const _RuleCard({super.key, required this.rule});

  final AutomationRule rule;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final small = TextStyle(color: p.muted, fontSize: 13);
    final missing = missingTargets(ref, rule);
    return GlassCard(
      margin: _cardMargin,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => RuleEditScreen(rule: rule)),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(
            start: Gap.lg,
            end: Gap.sm,
            top: Gap.md,
            bottom: Gap.md,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Gap.xs,
                  children: [
                    Text(
                      rule.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      ruleConditionsText(
                        l10n,
                        rule,
                        ref.watch(distanceUnitProvider),
                      ),
                      style: small,
                    ),
                    Text(
                      '→ ${[for (final a in rule.actions) ruleActionText(l10n, a)].join(', ')}',
                      semanticsLabel: [
                        for (final a in rule.actions) ruleActionText(l10n, a),
                      ].join(', '),
                      style: small,
                    ),
                    if (rule.tripOnly) Text(l10n.ruleTripOnly, style: small),
                    if (rule.needsWeb)
                      _Remark(Icons.public, l10n.ruleNeedsWeb, p.muted),
                    for (final t in missing)
                      _Remark(
                        Icons.warning_amber_rounded,
                        l10n.ruleTargetMissing(t.name),
                        p.warn,
                      ),
                  ],
                ),
              ),
              Semantics(
                label: rule.name,
                child: Switch(
                  value: rule.on,
                  onChanged: (on) => unawaited(
                    ref.read(ruleStoreProvider).setOn(rule.id, on: on),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Remark extends StatelessWidget {
  const _Remark(this.icon, this.text, this.colour);

  final IconData icon;
  final String text;
  final Color colour;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: Gap.xs,
    children: [
      Icon(icon, size: 16, color: colour),
      Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
    ],
  );
}

/// One run in the log: when, which rule, and how each action went.
class _LogCard extends StatelessWidget {
  const _LogCard(this.entry);

  final RuleLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final words = MaterialLocalizations.of(context);
    final at = entry.at;
    return GlassCard(
      margin: _cardMargin,
      child: MergeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Gap.lg,
            vertical: Gap.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Gap.xs,
            children: [
              Text(
                entry.rule,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                [
                  '${words.formatShortDate(at)} '
                      '${ruleClock(at.hour * 60 + at.minute)}',
                  if (entry.byHand) l10n.ruleByHand,
                  if (entry.count > 1) '${entry.count}×',
                ].join(' · '),
                style: TextStyle(color: p.muted, fontSize: 13),
              ),
              for (final r in entry.results)
                Text(
                  r.outcome == RuleOutcome.missed
                      ? ruleOutcomeText(l10n, r.outcome)
                      : '${ruleActionKind(l10n, r.action)}: '
                            '${ruleOutcomeText(l10n, r.outcome)}',
                ),
            ],
          ),
        ),
      ),
    );
  }
}
