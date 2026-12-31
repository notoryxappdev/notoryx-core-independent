import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/cover_mode.dart';
import '../app/coverage_sharing.dart';
import '../app/coverage_targets.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../l10n/l10n.dart';
import 'coverage_map.dart';
import 'coverage_share_screen.dart'
    show coveragePrivacyDetail, coveragePrivacyName;

/// The other maps readings are sent to: on or off, add, change and remove.
class CoverageTargetsCard extends ConsumerWidget {
  const CoverageTargetsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Which maps someone sends to is theirs to tell.
    if (ref.watch(coverModeProvider)) return const SizedBox.shrink();
    final l10n = context.l10n;
    final state = ref.watch(coverageSharingProvider);
    final targets = state.settings.targets;
    void edit(CoverageTarget? target) => unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => _TargetDialog(target: target),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(
            l10n.covMapsTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          subtitle: Text(l10n.covMapsIntro),
        ),
        for (final t in targets)
          _TargetTile(
            target: t,
            status: state.targetStatus[t.id],
            onEdit: () => edit(t),
          ),
        if (targets.length < coverageTargetsMax)
          ListTile(
            key: const ValueKey('coverage-map-add'),
            leading: const Icon(Icons.add),
            title: Text(l10n.covMapsAdd),
            enabled: state.loaded,
            onTap: () => edit(null),
          ),
      ],
    );
  }
}

class _TargetTile extends ConsumerWidget {
  const _TargetTile({
    required this.target,
    required this.status,
    required this.onEdit,
  });

  final CoverageTarget target;
  final CoverageTargetStatus? status;
  final VoidCallback onEdit;

  Future<void> _toggle(BuildContext context, WidgetRef ref, bool on) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(coverageSharingProvider.notifier)
          .saveTarget(target.withEnabled(on));
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.covFailed('$e'))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return ListTile(
      key: ValueKey('coverage-map-${target.id}'),
      title: Text(target.name),
      subtitle: Text(
        [
          Uri.parse(target.url).host,
          l10n.covMapStatus(
            coveragePrivacyName(context, target.privacy),
            status?.waiting ?? 0,
          ),
          if (status?.lastError case final error?)
            l10n.coverageLastError(error),
        ].join('\n'),
      ),
      onTap: onEdit,
      trailing: Semantics(
        label: target.name,
        child: Switch(
          value: target.enabled,
          onChanged: (on) => unawaited(_toggle(context, ref, on)),
        ),
      ),
    );
  }
}

/// Adds a map, or changes or removes one.
class _TargetDialog extends ConsumerStatefulWidget {
  const _TargetDialog({this.target});

  final CoverageTarget? target;

  @override
  ConsumerState<_TargetDialog> createState() => _TargetDialogState();
}

class _TargetDialogState extends ConsumerState<_TargetDialog> {
  late final _name = TextEditingController(text: widget.target?.name);
  late final _url = TextEditingController(
    text: widget.target?.url ?? 'https://',
  );
  final _apiKey = TextEditingController();
  late var _format = widget.target?.format ?? CoverageTargetFormat.hexagons;
  late var _privacy = widget.target?.privacy ?? CoveragePrivacy.delayed;
  String? _nameError;
  String? _urlError;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    final name = _name.text.trim();
    final url = coverageTargetUrl(_url.text);
    setState(() {
      _nameError = name.isEmpty ? l10n.covMapNameBad : null;
      _urlError = url == null ? l10n.covMapUrlBad : null;
      _error = null;
    });
    if (name.isEmpty || url == null) return;
    final old = widget.target;
    final key = _apiKey.text.trim();
    setState(() => _busy = true);
    try {
      await ref
          .read(coverageSharingProvider.notifier)
          .saveTarget(
            CoverageTarget(
              id:
                  old?.id ??
                  '${ref.read(safetyClockProvider)().microsecondsSinceEpoch}',
              name: name,
              url: '$url',
              format: _format,
              privacy: _privacy,
              enabled: old?.enabled ?? true,
            ),
            apiKey: key.isEmpty ? null : key,
          );
      if (mounted) navigator.pop();
    } on Object catch (e) {
      if (mounted) setState(() => _error = l10n.covFailed('$e'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Whether the address typed is on another server than the saved one, so
  /// that the saved API key isn't for it.
  bool _otherServer(CoverageTarget old) {
    final url = coverageTargetUrl(_url.text);
    return url != null && !sameCoverageServer(old.url, '$url');
  }

  Future<void> _remove(CoverageTarget target) async {
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    final sure = await askCoverage(
      context,
      title: l10n.remove,
      body: l10n.covMapDeleteConfirm(target.name),
      yes: l10n.remove,
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(coverageSharingProvider.notifier).removeTarget(target.id);
      if (mounted) navigator.pop();
    } on Object catch (e) {
      if (mounted) setState(() => _error = l10n.covFailed('$e'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final old = widget.target;
    return AlertDialog(
      scrollable: true,
      title: Text(old == null ? l10n.covMapsAdd : l10n.placesEdit),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          TextField(
            key: const ValueKey('coverage-map-name'),
            controller: _name,
            maxLength: 40,
            decoration: InputDecoration(
              labelText: l10n.name,
              errorText: _nameError,
            ),
          ),
          TextField(
            key: const ValueKey('coverage-map-url'),
            controller: _url,
            keyboardType: TextInputType.url,
            autocorrect: false,
            // The hint under the API key depends on it.
            onChanged: old == null ? null : (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: l10n.covMapUrl,
              errorText: _urlError,
              errorMaxLines: 3,
            ),
          ),
          TextField(
            key: const ValueKey('coverage-map-key'),
            controller: _apiKey,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: l10n.covMapKey,
              helperText: old == null
                  ? null
                  : _otherServer(old)
                  ? l10n.covMapKeyAgain
                  : l10n.covMapKeyKept,
              helperMaxLines: 3,
            ),
          ),
          Text(l10n.covMapFormat),
          RadioGroup<CoverageTargetFormat>(
            groupValue: _format,
            onChanged: (f) => setState(() => _format = f ?? _format),
            child: Column(
              children: [
                for (final f in CoverageTargetFormat.values)
                  RadioListTile<CoverageTargetFormat>(
                    contentPadding: EdgeInsets.zero,
                    value: f,
                    title: Text(switch (f) {
                      CoverageTargetFormat.hexagons => l10n.covMapFormatHex,
                      CoverageTargetFormat.points => l10n.covMapFormatPoints,
                    }),
                  ),
              ],
            ),
          ),
          Text(l10n.coveragePrivacyTitle),
          RadioGroup<CoveragePrivacy>(
            groupValue: _privacy,
            onChanged: (p) => setState(() => _privacy = p ?? _privacy),
            child: Column(
              children: [
                for (final p in CoveragePrivacy.values)
                  RadioListTile<CoveragePrivacy>(
                    contentPadding: EdgeInsets.zero,
                    value: p,
                    title: Text(coveragePrivacyName(context, p)),
                    subtitle: Text(coveragePrivacyDetail(context, p)),
                  ),
              ],
            ),
          ),
          // Saving waits for an upload that is on its way.
          if (_busy) LinearProgressIndicator(semanticsLabel: l10n.covBusy),
          if (_error case final error?)
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        if (old != null)
          TextButton(
            key: const ValueKey('coverage-map-remove'),
            onPressed: _busy ? null : () => unawaited(_remove(old)),
            child: Text(l10n.remove),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('coverage-map-save'),
          onPressed: _busy ? null : () => unawaited(_save()),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
