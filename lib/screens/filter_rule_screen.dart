import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/message_filters.dart';
import '../app/place_post.dart';
import '../app/safety.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/choice_tile.dart';
import '../widgets/core_nav_bar.dart';
import 'background_layer.dart';

/// Writes a filter rule. While it's being written, the page shows what it
/// would hide, so nobody hides a whole channel by accident.
class FilterRuleScreen extends ConsumerStatefulWidget {
  const FilterRuleScreen({super.key, this.rule});

  /// The rule to change. Null for a new one.
  final FilterRule? rule;

  @override
  ConsumerState<FilterRuleScreen> createState() => _FilterRuleScreenState();
}

class _FilterRuleScreenState extends ConsumerState<FilterRuleScreen> {
  late FilterRule _rule =
      widget.rule ??
      FilterRule(
        id: ref.read(safetyClockProvider)().microsecondsSinceEpoch,
        words: '',
      );
  late final _words = TextEditingController(text: _rule.words);
  late final _posts = ref.read(messageFiltersProvider).postsToTry();
  Timer? _pause;

  /// What the rule would hide, once it has been tried.
  RuleTrial? _trial;

  @override
  void initState() {
    super.initState();
    _change(_rule);
  }

  @override
  void dispose() {
    _pause?.cancel();
    _words.dispose();
    super.dispose();
  }

  /// Takes the changed [rule], and tries it when the person pauses.
  void _change(FilterRule rule) {
    _pause?.cancel();
    setState(() {
      _rule = rule;
      if (rule.isEmpty) _trial = null;
    });
    if (rule.isEmpty) return;
    _pause = Timer(const Duration(milliseconds: 300), () async {
      final trial = await (await _posts).tryOut(rule);
      if (mounted && rule == _rule) setState(() => _trial = trial);
    });
  }

  void _save() {
    unawaited(ref.read(messageFiltersProvider).saveRule(_rule));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return BackgroundLayer(
      scene: BackdropScene.more,
      themeOnly: true,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.rule == null ? l10n.newRule : l10n.filterEditRule),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                Gap.lg,
                Gap.lg,
                Gap.lg,
                roomUnderList(context),
              ),
              children: [
                TextField(
                  key: const ValueKey('rule-words'),
                  controller: _words,
                  autofocus: widget.rule == null,
                  // No post is longer.
                  maxLength: 200,
                  decoration: InputDecoration(
                    labelText: l10n.filterWords,
                    helperText: l10n.filterWordsHelp,
                    helperMaxLines: 4,
                    counterText: '',
                  ),
                  onChanged: (text) =>
                      _change(_rule.copyWith(words: text.trim())),
                ),
                const SizedBox(height: Gap.md),
                // Up here, where the keyboard doesn't cover it.
                if (_trial case final trial?) ...[
                  _TrialCard(trial),
                  const SizedBox(height: Gap.md),
                ],
                GlassCard(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      ChoiceTile(
                        key: const ValueKey('rule-where'),
                        title: l10n.filterWhere,
                        value: _rule.field,
                        choices: {
                          RuleField.text: l10n.filterWhereText,
                          RuleField.sender: l10n.filterWhereSender,
                          RuleField.either: l10n.filterWhereEither,
                        },
                        onChanged: (v) => _change(_rule.copyWith(field: v)),
                      ),
                      ChoiceTile(
                        key: const ValueKey('rule-match'),
                        title: l10n.filterMatch,
                        value: _rule.match,
                        choices: {
                          RuleMatch.contains: l10n.filterMatchAnywhere,
                          RuleMatch.word: l10n.filterMatchWord,
                          RuleMatch.exact: l10n.filterMatchExact,
                        },
                        onChanged: (v) => _change(_rule.copyWith(match: v)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Gap.md),
                FilledButton(
                  onPressed: _rule.isEmpty ? null : _save,
                  child: Text(l10n.save),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// How many of the posts on this phone a rule would hide, a warning when
/// it's most of them, and a few of them.
class _TrialCard extends StatelessWidget {
  const _TrialCard(this.trial);

  final RuleTrial trial;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final quiet = TextStyle(color: p.muted, fontSize: 13);
    return GlassCard(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(Gap.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Gap.sm,
          children: [
            Semantics(
              container: true,
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Gap.sm,
                children: [
                  if (trial.total == 0)
                    Text(l10n.filterTryNone)
                  else ...[
                    Text(
                      l10n.filterTryCount(trial.hidden),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(l10n.filterTryTotal(trial.total), style: quiet),
                  ],
                  if (trial.hidden * 2 > trial.total)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Gap.sm,
                      children: [
                        Icon(Icons.warning_amber_rounded, color: p.warn),
                        Expanded(child: Text(l10n.filterTryMany)),
                      ],
                    ),
                ],
              ),
            ),
            for (final m in trial.examples)
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '${m.senderName ?? l10n.someone}\n',
                      style: quiet,
                    ),
                    TextSpan(text: placeWords(m.body) ?? m.body),
                  ],
                ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
      ),
    );
  }
}
