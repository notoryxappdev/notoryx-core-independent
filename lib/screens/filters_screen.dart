import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/message_filters.dart';
import '../app/spam_filter.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/core_widgets.dart';
import '../widgets/notice.dart';
import 'background_layer.dart';
import 'blocked_screen.dart';
import 'filter_rule_screen.dart';
import 'hidden_posts_screen.dart';
import 'more_filter_tiles.dart';

/// Turns the channel repeat filter on or off.
class SpamFilterTile extends ConsumerWidget {
  const SpamFilterTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => SwitchListTile(
    title: Text(context.l10n.hideRepeatedChannelPosts),
    subtitle: Text(context.l10n.clangRepeatsDetail),
    value: ref.watch(spamFilterProvider).value ?? false,
    onChanged: (on) => setSpamFilter(ref.read(storeProvider), on: on),
  );
}

/// What a rule does, in one line.
String filterRuleText(AppLocalizations l10n, FilterRule rule) =>
    switch ((rule.field, rule.match)) {
      (RuleField.text, RuleMatch.contains) => l10n.filterTextContains,
      (RuleField.text, RuleMatch.word) => l10n.filterTextWord,
      (RuleField.text, RuleMatch.exact) => l10n.filterTextExact,
      (RuleField.sender, RuleMatch.contains) => l10n.filterSenderContains,
      (RuleField.sender, RuleMatch.word) => l10n.filterSenderWord,
      (RuleField.sender, RuleMatch.exact) => l10n.filterSenderExact,
      (RuleField.either, RuleMatch.contains) => l10n.filterEitherContains,
      (RuleField.either, RuleMatch.word) => l10n.filterEitherWord,
      (RuleField.either, RuleMatch.exact) => l10n.filterEitherExact,
    }(rule.words);

const _cardMargin = EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm);

/// Everything that hides channel posts: repeats, the person's own rules and
/// what they marked as spam. Leads on to what is hidden and who is blocked.
class FiltersScreen extends ConsumerWidget {
  const FiltersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final radioKey = ref.watch(radioKeyProvider);
    final setup = ref.watch(filterSetupProvider).value;
    void open(Widget page) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => page));

    return BackgroundLayer(
      scene: BackdropScene.more,
      themeOnly: true,
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.filterTitle)),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: EdgeInsets.only(bottom: roomUnderList(context)),
              children: [
                Padding(
                  padding: const EdgeInsets.all(Gap.lg),
                  child: Text(
                    l10n.filterIntro,
                    style: TextStyle(color: p.inkSoft),
                  ),
                ),
                GlassCard(
                  margin: _cardMargin,
                  child: Column(
                    children: [
                      const SpamFilterTile(),
                      if (setup != null) MoreFilterTiles(setup: setup),
                    ],
                  ),
                ),
                if (setup != null && radioKey != null)
                  UnfilteredChannels(radioKey: radioKey, setup: setup),
                if (setup != null) ...[
                  SectionLabel(l10n.filterRules),
                  if (setup.rules.isEmpty)
                    Padding(
                      padding: _cardMargin,
                      child: Text(l10n.filterRulesNone),
                    ),
                  for (final rule in setup.rules)
                    _RuleCard(key: ValueKey('rule-${rule.id}'), rule: rule),
                  Padding(
                    padding: _cardMargin,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: OutlinedButton.icon(
                        onPressed: () => open(const FilterRuleScreen()),
                        icon: const Icon(Icons.add),
                        label: Text(l10n.addARule),
                      ),
                    ),
                  ),
                  SectionLabel(l10n.filterMarked),
                  _MarkedCard(count: setup.spam.length),
                ],
                const SizedBox(height: Gap.lg),
                if (radioKey != null)
                  ActionRow(
                    key: const ValueKey('filters-hidden'),
                    icon: Icons.visibility_off_outlined,
                    title: l10n.filterHidden,
                    note: switch (watchHiddenPosts(ref, radioKey)) {
                      null => null,
                      (posts: [], mayBeMore: false) => l10n.filterHiddenNone,
                      (:final posts, mayBeMore: false) =>
                        l10n.filterHiddenCount(posts.length),
                      (:final posts, mayBeMore: true) => l10n.filterHiddenFull(
                        posts.length,
                      ),
                    },
                    onTap: () => open(HiddenPostsScreen(radioKey: radioKey)),
                  ),
                // Left out under the cover: it would ask for the PIN.
                if (!ref.watch(coverModeProvider))
                  ActionRow(
                    key: const ValueKey('filters-blocked'),
                    icon: Icons.block,
                    title: l10n.blockedSenders,
                    onTap: () => open(const BlockedScreen()),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One rule: what it does, whether it's on, and a way to delete it. Tapping
/// it opens it for changes.
class _RuleCard extends ConsumerWidget {
  const _RuleCard({super.key, required this.rule});

  final FilterRule rule;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final filters = ref.read(messageFiltersProvider);
    final line = filterRuleText(l10n, rule);
    final text = Padding(
      padding: const EdgeInsets.symmetric(vertical: Gap.md),
      child: Text(line, style: const TextStyle(fontWeight: FontWeight.w600)),
    );
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          label: line,
          child: Switch(
            value: rule.on,
            onChanged: (on) =>
                unawaited(filters.saveRule(rule.copyWith(on: on))),
          ),
        ),
        IconButton(
          tooltip: l10n.deleteRule,
          icon: const Icon(Icons.delete_outline),
          onPressed: () {
            unawaited(filters.removeRule(rule.id));
            showNotice(
              context,
              l10n.filterRuleDeleted,
              undo: () => unawaited(filters.saveRule(rule)),
            );
          },
        ),
      ],
    );
    return GlassCard(
      margin: _cardMargin,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => FilterRuleScreen(rule: rule)),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: Gap.lg, end: Gap.xs),
          // Large text needs the whole width.
          child: MediaQuery.textScalerOf(context).scale(1) > 1.3
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    text,
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: controls,
                    ),
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: text),
                    controls,
                  ],
                ),
        ),
      ),
    );
  }
}

/// How many posts are marked as spam, and a way to forget them all.
class _MarkedCard extends ConsumerWidget {
  const _MarkedCard({required this.count});

  final int count;

  Future<void> _forget(BuildContext context, WidgetRef ref) async {
    final l10n = context.l10n;
    final filters = ref.read(messageFiltersProvider);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.filterForgetTitle),
        content: Text(l10n.filterForgetBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.filterForget),
          ),
        ],
      ),
    );
    if (sure ?? false) await filters.forgetMarked();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    if (count == 0) {
      return Padding(padding: _cardMargin, child: Text(l10n.filterMarkedNone));
    }
    return GlassCard(
      margin: _cardMargin,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Gap.lg,
          vertical: Gap.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Gap.xs,
          children: [
            Text(l10n.filterMarkedCount(count)),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: OutlinedButton(
                onPressed: () => unawaited(_forget(context, ref)),
                child: Text(l10n.filterForget),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
