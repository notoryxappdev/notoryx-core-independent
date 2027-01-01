import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/share_button.dart';
import '../app/coverage_report.dart';
import '../app/coverage_sharing.dart';
import '../app/safety.dart' show safetyClockProvider;
import '../l10n/l10n.dart';
import 'coverage_map.dart';

/// Makes a signed report of the hexagons on this phone, and checks reports
/// from others.
class CoverageReportScreen extends ConsumerStatefulWidget {
  const CoverageReportScreen({super.key});

  @override
  ConsumerState<CoverageReportScreen> createState() =>
      _CoverageReportScreenState();
}

class _CoverageReportScreenState extends ConsumerState<CoverageReportScreen> {
  final _text = TextEditingController();
  String? _ownKey;
  CoverageReportResult? _result;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadKey());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _loadKey() async {
    final key = await ref.read(coverageSharingProvider.notifier).publicKey();
    if (mounted) setState(() => _ownKey = key);
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Makes the report and hands it to [use], which gives what to tell the
  /// person, or null when there is nothing to tell.
  Future<void> _make(Future<String?> Function(String report) use) async {
    if (_busy) return;
    final l10n = context.l10n;
    setState(() => _busy = true);
    try {
      final report = await ref
          .read(coverageSharingProvider.notifier)
          .signedReport();
      final said = report == null ? l10n.covReportEmpty : await use(report);
      if (said != null) _say(said);
      await _loadKey();
    } on Object catch (e) {
      _say(l10n.covFailed('$e'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _save(String report, [ShareFrom? share]) async {
    final l10n = context.l10n;
    final saved = await handOver(
      share,
      ref.read(coverageFileSaverProvider),
      coverageReportFileName,
      utf8.encode(report),
    );
    if (saved == null) return null;
    return saved ? l10n.placesFileSaved : l10n.notSaved;
  }

  Future<String> _copy(String report) async {
    final l10n = context.l10n;
    await Clipboard.setData(ClipboardData(text: report));
    return l10n.covReportCopied;
  }

  /// Checks [text], which can take a while for a long report.
  Future<void> _check(String text) async {
    if (_busy) return;
    final l10n = context.l10n;
    setState(() {
      _busy = true;
      _result = null;
    });
    try {
      final result = await checkCoverageReportAway(
        ref.read(coverageWorkProvider),
        text,
        ref.read(safetyClockProvider)(),
      );
      if (mounted) setState(() => _result = result);
    } on Object catch (e) {
      _say(l10n.covFailed('$e'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open() async {
    final l10n = context.l10n;
    try {
      final text = await ref.read(coverageReportPickerProvider)();
      if (text == null || !mounted) return;
      // Files can be long, so they are checked without going in the box.
      _text.clear();
      await _check(text);
    } on Object catch (e) {
      _say(l10n.covFailed('$e'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final empty = ref.watch(coverageHexagonsProvider).isEmpty;
    final own = _ownKey;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.covReportTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.covReportIntro),
          const SizedBox(height: 12),
          Text(l10n.covReportPrivacy),
          const SizedBox(height: 12),
          if (empty) Text(l10n.covReportEmpty),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const ValueKey('report-save'),
                icon: const Icon(Icons.save_alt),
                label: Text(l10n.covReportSave),
                onPressed: empty || _busy
                    ? null
                    : () => unawaited(_make(_save)),
              ),
              ShareButton(
                key: const ValueKey('report-share'),
                onShare: empty || _busy
                    ? null
                    : (from) => _make((report) => _save(report, from)),
              ),
              OutlinedButton.icon(
                key: const ValueKey('report-copy'),
                icon: const Icon(Icons.copy),
                label: Text(l10n.covReportCopy),
                onPressed: empty || _busy
                    ? null
                    : () => unawaited(_make(_copy)),
              ),
            ],
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.fingerprint),
            title: Text(l10n.covYourFingerprint),
            subtitle: Text(
              own == null ? l10n.covNoFingerprint : coverageFingerprint(own),
            ),
          ),
          const Divider(height: 32),
          Text(l10n.covCheckTitle, style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('report-text'),
            controller: _text,
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(
              hintText: l10n.covCheckHint,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton(
                key: const ValueKey('report-check'),
                onPressed: _busy ? null : () => unawaited(_check(_text.text)),
                child: Text(l10n.covCheckButton),
              ),
              OutlinedButton.icon(
                key: const ValueKey('report-open'),
                icon: const Icon(Icons.folder_open),
                label: Text(l10n.covCheckOpen),
                onPressed: _busy ? null : () => unawaited(_open()),
              ),
            ],
          ),
          if (_busy)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: LinearProgressIndicator(
                key: const ValueKey('report-busy'),
                semanticsLabel: l10n.covBusy,
              ),
            ),
          if (_result case final result?)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Semantics(
                liveRegion: true,
                child: _CheckResult(result: result, ownKey: own),
              ),
            ),
        ],
      ),
    );
  }
}

/// What checking a report found, in words.
class _CheckResult extends StatelessWidget {
  const _CheckResult({required this.result, required this.ownKey});

  final CoverageReportResult result;
  final String? ownKey;

  static String _why(AppLocalizations l10n, CoverageRejection why, int n) =>
      switch (why) {
        CoverageRejection.unreadable => l10n.covRejectUnreadable(n),
        CoverageRejection.signature => l10n.covRejectSignature(n),
        CoverageRejection.signal => l10n.covRejectSignal(n),
        CoverageRejection.count => l10n.covRejectCount(n),
        CoverageRejection.time => l10n.covRejectTime(n),
        CoverageRejection.repeated => l10n.covRejectRepeated(n),
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final check = result.check;
    if (check == null) {
      return Text(switch (result.problem!) {
        CoverageReportProblem.notReport => l10n.covCheckNotReport,
        CoverageReportProblem.tooBig => l10n.covCheckTooBig,
        CoverageReportProblem.noKey => l10n.covCheckNoKey,
      });
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.covCheckAccepted(check.accepted),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (check.rejectedCount > 0)
          Text(l10n.covCheckRejected(check.rejectedCount)),
        for (final MapEntry(:key, :value) in check.rejected.entries)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 16),
            child: Text(_why(l10n, key, value)),
          ),
        const SizedBox(height: 8),
        Text(l10n.covCheckSigner(coverageFingerprint(check.publicKey))),
        if (check.publicKey == ownKey) Text(l10n.covCheckOwn),
        Text(coverageTime(context, check.created)),
        const SizedBox(height: 8),
        Text(switch (check.whole) {
          true => l10n.covCheckWholeGood,
          false => l10n.covCheckWholeBad,
          null => l10n.covCheckWholeNone,
        }),
      ],
    );
  }
}
