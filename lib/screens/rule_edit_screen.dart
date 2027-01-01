import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/distance_text.dart';
import '../app/range_rings.dart' show DistanceUnit;
import '../app/automated_text.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/mesh_alerts.dart' show alertTime;
import '../app/own_position.dart';
import '../app/rule_engine.dart' show rulePlaceholders;
import '../app/rule_text.dart';
import '../app/rule_web.dart';
import '../app/rules.dart';
import '../app/safety.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/choice_tile.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/core_widgets.dart';
import 'background_layer.dart';
import 'pin_pad.dart';
import 'rule_try_sheet.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

/// Why [rule] can't be saved yet, or null when it can.
String? ruleProblemText(
  AppLocalizations l10n,
  AutomationRule rule,
  DistanceUnit unit,
) {
  switch (rule.problem) {
    case null:
      return null;
    case RuleProblem.name:
      return l10n.ruleNeedName;
    case RuleProblem.condition:
      return l10n.ruleNeedCondition;
    case RuleProblem.oneEvent:
      return l10n.ruleOneEvent;
    case RuleProblem.action:
      return l10n.ruleNeedAction;
    case RuleProblem.conditionDetails:
      return l10n.ruleNeedDetails(
        ruleConditionText(
          l10n,
          rule.conditions.firstWhere((c) => !c.isComplete),
          unit,
        ),
      );
    case RuleProblem.details:
      return l10n.ruleNeedDetails(
        ruleActionText(l10n, rule.actions.firstWhere((a) => !a.isComplete)),
      );
  }
}

/// Writes an automation rule, tries it out and deletes it.
class RuleEditScreen extends ConsumerStatefulWidget {
  const RuleEditScreen({super.key, this.rule});

  /// The rule to change. Null for a new one, which starts off.
  final AutomationRule? rule;

  @override
  ConsumerState<RuleEditScreen> createState() => _RuleEditScreenState();
}

/// A part of the rule with a number of its own, so that its text boxes stay
/// with it when another part is removed.
typedef _Part<T> = ({int id, T value});

class _RuleEditScreenState extends ConsumerState<RuleEditScreen> {
  late AutomationRule _rule =
      widget.rule ??
      AutomationRule(
        id: ref.read(safetyClockProvider)().microsecondsSinceEpoch,
      );
  late final _name = TextEditingController(text: _rule.name);
  int _lastId = 0;

  @override
  void initState() {
    super.initState();
    _name; // Made now: behind a gate it's not used before dispose.
  }

  late var _conditions = <_Part<RuleCondition>>[
    for (final c in _rule.conditions) (id: ++_lastId, value: c),
  ];
  late var _actions = <_Part<RuleAction>>[
    for (final a in _rule.actions) (id: ++_lastId, value: a),
  ];

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _setConditions(List<_Part<RuleCondition>> parts) => setState(() {
    _conditions = parts;
    _rule = _rule.copyWith(conditions: [for (final p in parts) p.value]);
  });

  void _setActions(List<_Part<RuleAction>> parts) => setState(() {
    _actions = parts;
    _rule = _rule.copyWith(actions: [for (final p in parts) p.value]);
  });

  static List<_Part<T>> _with<T>(List<_Part<T>> parts, int id, T value) => [
    for (final p in parts) p.id == id ? (id: id, value: value) : p,
  ];

  static List<_Part<T>> _without<T>(List<_Part<T>> parts, int id) => [
    for (final p in parts)
      if (p.id != id) p,
  ];

  Future<void> _addCondition() async {
    final l10n = context.l10n;
    const kinds = <RuleCondition>[
      BatteryCondition(),
      BatteryCondition(percent: 80, below: false),
      DailyCondition(),
      EveryCondition(),
      AreaCondition(),
      AreaCondition(enter: false),
      NodeCondition(),
      NodeCondition(quiet: true),
      MessageCondition(),
      RadioCondition(),
      RadioCondition(connected: false),
      NewNodeCondition(),
      NewNodeCondition(repeatersOnly: true),
    ];
    final picked = await pickChoice<RuleCondition>(
      context,
      title: l10n.ruleAddCondition,
      value: null,
      choices: {
        for (final c in kinds)
          c: ruleConditionText(l10n, c, ref.read(distanceUnitProvider)),
      },
    );
    if (picked == null || !mounted) return;
    _setConditions([..._conditions, (id: ++_lastId, value: picked)]);
  }

  Future<void> _addAction() async {
    final l10n = context.l10n;
    const kinds = <RuleAction>[
      NotifyAction(),
      SendAction(),
      JoinAction(),
      SoundAction(),
      WebAction(),
    ];
    final picked = await pickChoice<RuleAction>(
      context,
      title: l10n.ruleAddAction,
      value: null,
      choices: {for (final a in kinds) a: ruleActionKind(l10n, a.type)},
    );
    if (picked == null || !mounted) return;
    _setActions([..._actions, (id: ++_lastId, value: picked)]);
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final saved = await ref.read(ruleStoreProvider).save(_rule);
    if (!saved) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.ruleFull(maxRules))));
    } else if (mounted) {
      navigator.pop();
    }
  }

  Future<void> _delete() async {
    final l10n = context.l10n;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.ruleDeleteTitle(widget.rule!.name)),
        content: Text(l10n.ruleDeleteBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('automation-delete-yes'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    unawaited(ref.read(ruleStoreProvider).remove(_rule.id));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    // This screen would give the cover away, so it asks for the real PIN.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    final p = CorePalette.of(context);
    final problem = ruleProblemText(
      l10n,
      _rule,
      ref.watch(distanceUnitProvider),
    );
    return BackgroundLayer(
      scene: BackdropScene.more,
      themeOnly: true,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.rule == null ? l10n.newRule : l10n.filterEditRule),
          actions: [
            if (widget.rule != null)
              IconButton(
                tooltip: l10n.deleteRule,
                icon: const Icon(Icons.delete_outline),
                onPressed: _delete,
              ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            // Few parts, and their text boxes must not lose what was typed,
            // so all of it stays built.
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                0,
                Gap.lg,
                0,
                roomUnderList(context),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Gap.lg),
                    child: TextField(
                      key: const ValueKey('automation-name'),
                      controller: _name,
                      maxLength: maxRuleName,
                      decoration: InputDecoration(
                        labelText: l10n.name,
                        counterText: '',
                      ),
                      onChanged: (text) => setState(
                        () => _rule = _rule.copyWith(name: text.trim()),
                      ),
                    ),
                  ),
                  SectionLabel(l10n.ruleWhen),
                  for (final part in _conditions)
                    _PartCard(
                      key: ValueKey('part-${part.id}'),
                      title: ruleConditionText(
                        l10n,
                        part.value,
                        ref.watch(distanceUnitProvider),
                      ),
                      onRemove: () =>
                          _setConditions(_without(_conditions, part.id)),
                      child: _ConditionFields(
                        condition: part.value,
                        onChanged: (c) =>
                            _setConditions(_with(_conditions, part.id, c)),
                      ),
                    ),
                  if (_conditions.length > 1)
                    GlassCard(
                      margin: _cardMargin,
                      child: ChoiceTile<bool>(
                        key: const ValueKey('automation-match'),
                        title: l10n.ruleMatch,
                        value: _rule.matchAll,
                        choices: {false: l10n.ruleAny, true: l10n.ruleAll},
                        onChanged: (v) =>
                            setState(() => _rule = _rule.copyWith(matchAll: v)),
                      ),
                    ),
                  _AddButton(
                    key: const ValueKey('automation-add-condition'),
                    label: l10n.ruleAddCondition,
                    onPressed: _conditions.length < maxRuleParts
                        ? _addCondition
                        : null,
                  ),
                  SectionLabel(l10n.ruleThen),
                  for (final part in _actions)
                    _PartCard(
                      key: ValueKey('part-${part.id}'),
                      title: ruleActionText(l10n, part.value),
                      onRemove: () => _setActions(_without(_actions, part.id)),
                      child: _ActionFields(
                        action: part.value,
                        onChanged: (a) =>
                            _setActions(_with(_actions, part.id, a)),
                      ),
                    ),
                  _AddButton(
                    key: const ValueKey('automation-add-action'),
                    label: l10n.ruleAddAction,
                    onPressed: _actions.length < maxRuleParts
                        ? _addAction
                        : null,
                  ),
                  GlassCard(
                    margin: _cardMargin,
                    child: SwitchListTile(
                      title: Text(l10n.ruleTripOnly),
                      subtitle: Text(l10n.ruleTripHint),
                      value: _rule.tripOnly,
                      onChanged: (on) =>
                          setState(() => _rule = _rule.copyWith(tripOnly: on)),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(Gap.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Gap.sm,
                      children: [
                        if (problem != null)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              problem,
                              key: const ValueKey('automation-problem'),
                              style: TextStyle(color: p.inkSoft),
                            ),
                          ),
                        FilledButton(
                          key: const ValueKey('automation-save'),
                          onPressed: problem == null ? _save : null,
                          child: Text(l10n.save),
                        ),
                        OutlinedButton(
                          key: const ValueKey('automation-try'),
                          onPressed: problem == null
                              ? () => showRuleTry(context, _rule)
                              : null,
                          child: Text(l10n.ruleTry),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const _cardMargin = EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm);
const _fieldPadding = EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.md);

class _AddButton extends StatelessWidget {
  const _AddButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: _cardMargin,
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.add),
        label: Text(label),
      ),
    ),
  );
}

/// One condition or action: what it says, a way to remove it, and its
/// choices.
class _PartCard extends StatelessWidget {
  const _PartCard({
    super.key,
    required this.title,
    required this.onRemove,
    required this.child,
  });

  final String title;
  final VoidCallback onRemove;
  final Widget child;

  @override
  Widget build(BuildContext context) => GlassCard(
    margin: _cardMargin,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: Gap.lg, end: Gap.xs),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: context.l10n.ruleRemove(title),
                icon: const Icon(Icons.close),
                onPressed: onRemove,
              ),
            ],
          ),
        ),
        child,
      ],
    ),
  );
}

/// A text box that keeps its own text while the rule around it changes.
class _TextBox extends StatefulWidget {
  const _TextBox({
    super.key,
    required this.label,
    required this.text,
    required this.onChanged,
    this.help,
    this.error,
    this.maxLength,
    this.keyboard,
  });

  final String label;
  final String text;
  final ValueChanged<String> onChanged;
  final String? help;
  final String? error;
  final int? maxLength;
  final TextInputType? keyboard;

  @override
  State<_TextBox> createState() => _TextBoxState();
}

class _TextBoxState extends State<_TextBox> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: _fieldPadding,
    child: TextField(
      controller: _text,
      maxLength: widget.maxLength,
      keyboardType: widget.keyboard,
      autocorrect: widget.keyboard == null,
      minLines: 1,
      maxLines: widget.keyboard == null ? 3 : 1,
      decoration: InputDecoration(
        labelText: widget.label,
        helperText: widget.help,
        helperMaxLines: 6,
        errorText: widget.error,
        errorMaxLines: 4,
      ),
      onChanged: widget.onChanged,
    ),
  );
}

/// Shows who or what is chosen, and opens the list to choose from.
class _TargetTile extends StatelessWidget {
  const _TargetTile({
    super.key,
    required this.title,
    required this.none,
    required this.value,
    required this.onChanged,
    this.channels = false,
    this.contacts = false,
    this.peopleOnly = false,
    this.canClear = false,
  });

  final String title;

  /// What to show when nothing is chosen.
  final String none;
  final RuleTarget? value;
  final ValueChanged<RuleTarget?> onChanged;
  final bool channels;
  final bool contacts;
  final bool peopleOnly;

  /// Whether choosing nothing is a choice too.
  final bool canClear;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(title),
    subtitle: Text(value?.name ?? none),
    trailing: value != null && canClear
        ? IconButton(
            tooltip: context.l10n.clear,
            icon: const Icon(Icons.close),
            onPressed: () => onChanged(null),
          )
        : const Icon(Icons.expand_more),
    onTap: () async {
      final picked = await Navigator.of(context).push(
        MaterialPageRoute<RuleTarget>(
          builder: (_) => _TargetPicker(
            title: title,
            channels: channels,
            contacts: contacts,
            peopleOnly: peopleOnly,
          ),
        ),
      );
      if (picked != null) onChanged(picked);
    },
  );
}

/// Every channel and contact of the radio now showing, with a search box.
class _TargetPicker extends ConsumerStatefulWidget {
  const _TargetPicker({
    required this.title,
    required this.channels,
    required this.contacts,
    required this.peopleOnly,
  });

  final String title;
  final bool channels;
  final bool contacts;
  final bool peopleOnly;

  @override
  ConsumerState<_TargetPicker> createState() => _TargetPickerState();
}

class _TargetPickerState extends ConsumerState<_TargetPicker> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider) ?? '';
    final channels = widget.channels
        ? ref.watch(channelsProvider(radioKey)).value ?? const <Channel>[]
        : const <Channel>[];
    final contacts = widget.contacts
        ? ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[]
        : const <Contact>[];
    final shown = [
      for (final c in channels)
        if (c.name.isNotEmpty) RuleTarget.channel(c),
      for (final c in contacts)
        if (!widget.peopleOnly || NodeType.fromByte(c.type) == NodeType.chat)
          RuleTarget.contact(c),
    ].where((t) => t.name.toLowerCase().contains(_query)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(Gap.lg),
            child: TextField(
              controller: _search,
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                labelText: l10n.search,
              ),
            ),
          ),
          if (shown.isEmpty) Text(l10n.ruleNoChats),
          Expanded(
            child: ListView.builder(
              itemCount: shown.length,
              itemBuilder: (_, i) => ListTile(
                key: ValueKey('target-${shown[i].key}'),
                leading: Icon(shown[i].isChannel ? Icons.tag : Icons.person),
                title: Text(shown[i].name),
                onTap: () => Navigator.pop(context, shown[i]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The choices of one condition.
class _ConditionFields extends StatelessWidget {
  const _ConditionFields({required this.condition, required this.onChanged});

  final RuleCondition condition;
  final ValueChanged<RuleCondition> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return switch (condition) {
      BatteryCondition(:final percent, :final below) => ChoiceTile<int>(
        title: l10n.ruleLevel,
        value: percent,
        choices: {for (final p in ruleBatteryChoices) p: '$p%'},
        onChanged: (p) => onChanged(BatteryCondition(percent: p, below: below)),
      ),
      DailyCondition(:final minute) => ListTile(
        title: Text(l10n.ruleTime),
        subtitle: Text(ruleClock(minute)),
        trailing: const Icon(Icons.schedule),
        onTap: () async {
          final picked = await showTimePicker(
            context: context,
            initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
          );
          if (picked == null) return;
          onChanged(DailyCondition(minute: picked.hour * 60 + picked.minute));
        },
      ),
      EveryCondition(:final minutes) => ChoiceTile<int>(
        title: l10n.ruleInterval,
        value: minutes,
        choices: {
          for (final m in ruleIntervalChoices)
            m: alertTime(l10n, Duration(minutes: m)),
        },
        onChanged: (m) => onChanged(EveryCondition(minutes: m)),
      ),
      final AreaCondition area => _AreaFields(area: area, onChanged: onChanged),
      NodeCondition(:final node, :final minutes, :final quiet) => Column(
        children: [
          _TargetTile(
            key: const ValueKey('automation-node'),
            title: l10n.contact,
            none: l10n.notSet,
            value: node,
            contacts: true,
            onChanged: (t) => onChanged(
              NodeCondition(node: t, minutes: minutes, quiet: quiet),
            ),
          ),
          _StepSlider(
            label: l10n.ruleSilence(
              alertTime(l10n, Duration(minutes: minutes)),
            ),
            value: minutes,
            min: 10,
            max: 240,
            step: 10,
            onChanged: (m) =>
                onChanged(NodeCondition(node: node, minutes: m, quiet: quiet)),
          ),
        ],
      ),
      final MessageCondition m => _MessageFields(
        condition: m,
        onChanged: onChanged,
      ),
      RadioCondition() || NewNodeCondition() => const SizedBox.shrink(),
    };
  }
}

/// A slider that goes in whole steps, with what it's on above it.
class _StepSlider extends StatelessWidget {
  const _StepSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.onChanged,
  });

  final String label;
  final int value, min, max, step;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: _fieldPadding,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label),
        Semantics(
          label: label,
          child: Slider(
            value: value.toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: (max - min) ~/ step,
            onChanged: (v) => onChanged(v.round()),
          ),
        ),
      ],
    ),
  );
}

class _AreaFields extends ConsumerStatefulWidget {
  const _AreaFields({required this.area, required this.onChanged});

  final AreaCondition area;
  final ValueChanged<RuleCondition> onChanged;

  @override
  ConsumerState<_AreaFields> createState() => _AreaFieldsState();
}

class _AreaFieldsState extends ConsumerState<_AreaFields> {
  late final _lat = TextEditingController(
    text: widget.area.latitude?.toString() ?? '',
  );
  late final _lon = TextEditingController(
    text: widget.area.longitude?.toString() ?? '',
  );

  @override
  void dispose() {
    _lat.dispose();
    _lon.dispose();
    super.dispose();
  }

  double? _read(TextEditingController c, double limit) {
    final v = double.tryParse(c.text.trim().replaceAll(',', '.'));
    return v == null || !v.isFinite || v.abs() > limit ? null : v;
  }

  void _changed({int? radius}) => widget.onChanged(
    AreaCondition(
      latitude: _read(_lat, 90),
      longitude: _read(_lon, 180),
      radius: radius ?? widget.area.radius,
      enter: widget.area.enter,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final here = ref.watch(ownPositionProvider);
    const number = TextInputType.numberWithOptions(signed: true, decimal: true);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(padding: _fieldPadding, child: Text(l10n.ruleAreaHint)),
        Padding(
          padding: _fieldPadding,
          child: Row(
            spacing: Gap.md,
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('automation-lat'),
                  controller: _lat,
                  keyboardType: number,
                  decoration: InputDecoration(labelText: l10n.latitude),
                  onChanged: (_) => _changed(),
                ),
              ),
              Expanded(
                child: TextField(
                  key: const ValueKey('automation-lon'),
                  controller: _lon,
                  keyboardType: number,
                  decoration: InputDecoration(labelText: l10n.longitude),
                  onChanged: (_) => _changed(),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: _fieldPadding,
          child: OutlinedButton.icon(
            onPressed: here == null
                ? null
                : () {
                    _lat.text = here.lat.toStringAsFixed(6);
                    _lon.text = here.lon.toStringAsFixed(6);
                    _changed();
                  },
            icon: const Icon(Icons.my_location),
            label: Text(l10n.ruleUseRadioPosition),
          ),
        ),
        _StepSlider(
          label: l10n.zoneRadius(
            shownLimit(
              widget.area.radius.toDouble(),
              ref.watch(distanceUnitProvider),
            ),
          ),
          value: widget.area.radius,
          min: 100,
          max: 5000,
          step: 100,
          onChanged: (m) => _changed(radius: m),
        ),
      ],
    );
  }
}

/// Where a message has to come in.
enum _Where { anywhere, direct, channel }

class _MessageFields extends StatefulWidget {
  const _MessageFields({required this.condition, required this.onChanged});

  final MessageCondition condition;
  final ValueChanged<RuleCondition> onChanged;

  @override
  State<_MessageFields> createState() => _MessageFieldsState();
}

class _MessageFieldsState extends State<_MessageFields> {
  void _change({
    String? contains,
    RuleTarget? Function()? from,
    bool? byName,
    bool? direct,
    RuleTarget? Function()? channel,
  }) {
    final c = widget.condition;
    widget.onChanged(
      MessageCondition(
        contains: contains ?? c.contains,
        from: from == null ? c.from : from(),
        nameOnChannels: byName ?? c.nameOnChannels,
        directOnly: direct ?? c.directOnly,
        channel: channel == null ? c.channel : channel(),
      ),
    );
  }

  Future<void> _pickWhere(_Where where) async {
    if (where != _Where.channel) {
      _change(direct: where == _Where.direct, channel: () => null);
      return;
    }
    final picked = await Navigator.of(context).push(
      MaterialPageRoute<RuleTarget>(
        builder: (context) => _TargetPicker(
          title: context.l10n.ruleOneChannel,
          channels: true,
          contacts: false,
          peopleOnly: false,
        ),
      ),
    );
    if (picked != null && mounted) {
      _change(direct: false, channel: () => picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = widget.condition;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TextBox(
          key: const ValueKey('automation-contains'),
          label: l10n.ruleContains,
          help: l10n.ruleContainsHelp,
          text: c.contains,
          maxLength: maxRuleText,
          onChanged: (t) => _change(contains: t),
        ),
        ChoiceTile<_Where>(
          title: l10n.ruleWhere,
          value: c.channel != null
              ? _Where.channel
              : c.directOnly
              ? _Where.direct
              : _Where.anywhere,
          detail: c.channel?.name,
          choices: {
            _Where.anywhere: l10n.ruleAnywhere,
            _Where.direct: l10n.directOnly,
            _Where.channel: l10n.ruleOneChannel,
          },
          onChanged: (w) => unawaited(_pickWhere(w)),
        ),
        _TargetTile(
          title: l10n.ruleFrom,
          none: l10n.ruleAnyone,
          value: c.from,
          contacts: true,
          canClear: true,
          onChanged: (t) => _change(from: () => t),
        ),
        if (c.from != null && !c.directOnly)
          SwitchListTile(
            title: Text(l10n.ruleByName),
            subtitle: Text(l10n.ruleByNameHint),
            value: c.nameOnChannels,
            onChanged: (on) => _change(byName: on),
          ),
      ],
    );
  }
}

/// The choices of one action.
class _ActionFields extends ConsumerWidget {
  const _ActionFields({required this.action, required this.onChanged});

  final RuleAction action;
  final ValueChanged<RuleAction> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final fills = l10n.ruleTextHelp(rulePlaceholders);
    return switch (action) {
      NotifyAction(:final text) => _TextBox(
        key: const ValueKey('automation-notify-text'),
        label: l10n.ruleText,
        help: fills,
        text: text,
        maxLength: maxRuleText,
        onChanged: (t) => onChanged(NotifyAction(text: t)),
      ),
      SendAction(:final to, :final text) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TargetTile(
            key: const ValueKey('automation-send-to'),
            title: l10n.ruleSendWhere,
            none: l10n.notSet,
            value: to,
            channels: true,
            contacts: true,
            peopleOnly: true,
            onChanged: (t) => onChanged(SendAction(to: t, text: text)),
          ),
          _TextBox(
            key: const ValueKey('automation-send-text'),
            label: l10n.ruleText,
            help: '$fills\n${l10n.ruleTagged(automatedTag)}',
            error:
                text.trim().isNotEmpty &&
                    !SendAction(to: _any, text: text).isComplete
                ? l10n.ruleNoSafety
                : null,
            text: text,
            maxLength: maxRuleText,
            onChanged: (t) => onChanged(SendAction(to: to, text: t)),
          ),
        ],
      ),
      JoinAction(:final name) => _TextBox(
        key: const ValueKey('automation-join'),
        label: l10n.channelName,
        text: name,
        maxLength: 31,
        onChanged: (t) => onChanged(JoinAction(name: t)),
      ),
      SoundAction() => Padding(
        padding: _fieldPadding,
        child: Text(l10n.ruleSoundHint),
      ),
      WebAction(:final address, :final text) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: _fieldPadding, child: Text(l10n.ruleWebSent)),
          if (ref.watch(ruleOptionsProvider).value?.web == false)
            Padding(padding: _fieldPadding, child: Text(l10n.ruleWebOffNow)),
          _TextBox(
            key: const ValueKey('automation-address'),
            label: l10n.ruleAddress,
            help: l10n.ruleAddressHelp,
            error: address.trim().isNotEmpty && !action.isComplete
                ? l10n.ruleAddressBad
                : null,
            text: address,
            maxLength: maxRuleAddress,
            keyboard: TextInputType.url,
            onChanged: (t) => onChanged(WebAction(address: t, text: text)),
          ),
          _TextBox(
            label: l10n.ruleText,
            help: fills,
            text: text,
            maxLength: maxRuleText,
            onChanged: (t) => onChanged(WebAction(address: address, text: t)),
          ),
        ],
      ),
    };
  }
}

/// Stands in for a chat when only the text is looked at.
const _any = RuleTarget(isChannel: true, key: '', name: '');
