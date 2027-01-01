import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../widgets/share_button.dart';
import '../app/connection.dart';
import '../app/team_bundle.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../widgets/notice.dart';
import 'qr_widgets.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

/// Saving and picking team setup files. The app uses the system file
/// dialogs; tests swap in their own.
typedef TeamFiles = ({
  /// Asks where to save [bytes] as [name]. False if the person backs out.
  Future<bool> Function(String name, Uint8List bytes) save,

  /// Asks for a file and reads it, or null if the person backs out.
  /// Throws a [TeamBundleException] for a file that is too big.
  Future<Uint8List?> Function() pick,
});

final teamFilesProvider = Provider<TeamFiles>(
  (ref) => (
    save: (name, bytes) async =>
        !demoRefuses(ref) &&
        await FilePicker.saveFile(fileName: name, bytes: bytes) != null,
    pick: () async {
      if (demoRefuses(ref)) return null;
      final file = await FilePicker.pickFile();
      if (file == null) return null;
      final length = await file.length();
      if (length != null && length > teamBundleMaxBytes) {
        throw const TeamBundleException(TeamBundleProblem.tooBig);
      }
      return file.readAsBytes();
    },
  ),
);

/// Scans a QR code for a team setup code, or null if the person backs out
/// or this device has no camera to scan with. Tests replace it.
final teamScannerProvider =
    Provider<Future<String?> Function(BuildContext context)?>(
      (ref) => canScanQr
          ? (context) => scanQrText(
              context,
              accepts: looksLikeTeamBundle,
              refusedHint: context.l10n.teamNotACode,
            )
          : null,
    );

/// The places there are to share.
final _placesToShareProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(teamPlacesProvider).read(),
);

/// Team setup: make one encrypted code from this radio's settings,
/// channels and saved places, or open one and apply what it holds.
class TeamSetupScreen extends StatelessWidget {
  const TeamSetupScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      inDemo(context) ? const DemoGate() : _page(context);

  Widget _page(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.teamSetupTitle),
        bottom: TabBar(
          tabs: [
            Tab(
              key: const Key('team-tab-share'),
              text: context.l10n.teamTabShare,
            ),
            Tab(
              key: const Key('team-tab-receive'),
              text: context.l10n.teamTabReceive,
            ),
          ],
        ),
      ),
      body: const TabBarView(children: [_ShareTab(), _ReceiveTab()]),
    ),
  );
}

String _problemText(AppLocalizations l10n, TeamBundleProblem problem) =>
    switch (problem) {
      TeamBundleProblem.notACode => l10n.teamNotACode,
      TeamBundleProblem.tooBig => l10n.teamTooBig,
      TeamBundleProblem.cannotOpen => l10n.teamCannotOpen,
      TeamBundleProblem.shortPassphrase => l10n.teamStrengthTooShort(
        teamPassphraseMin,
      ),
    };

String _trim(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

/// The radio settings as one technical line, the same in every language.
String _radioLine(TeamRadio r) =>
    '${r.frequencyMhz.toStringAsFixed(3)} MHz · ${_trim(r.bandwidthKhz)} kHz · '
    'SF${r.spreadingFactor} · CR${r.codingRate} · ${r.powerDbm} dBm';

class _ShareTab extends ConsumerStatefulWidget {
  const _ShareTab();

  @override
  ConsumerState<_ShareTab> createState() => _ShareTabState();
}

class _ShareTabState extends ConsumerState<_ShareTab>
    with AutomaticKeepAliveClientMixin {
  final _passphrase = TextEditingController();
  bool _radio = true;
  bool _channels = true;
  bool _places = true;
  double? _progress;
  String? _code;
  String? _error;

  /// What the code just made had to leave out, in words; null for nothing.
  String? _leftOut;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final l10n = context.l10n;
    final connection = ref.read(connectionProvider);
    final radioKey = ref.read(radioKeyProvider);
    final self = connection is Connected ? connection.radio.self : null;
    final withRadio = _radio && self != null;
    final withChannels = _channels && radioKey != null;
    if (!withRadio && !withChannels && !_places) {
      setState(() => _error = l10n.teamNothingPicked);
      return;
    }
    setState(() {
      _progress = 0;
      _error = null;
      _code = null;
      _leftOut = null;
    });
    String? code, error, leftOut;
    try {
      final bundle = await collectTeamBundle(
        radio: withRadio,
        channels: withChannels,
        places: _places,
        self: self,
        saved: radioKey == null
            ? const <Channel>[]
            : await ref.read(storeProvider).channels(radioKey),
        teamPlaces: ref.read(teamPlacesProvider),
      );
      final missing = teamBundleLeftOut(bundle);
      leftOut = [
        if (missing.radio) l10n.teamLeftOutRadio,
        if (missing.channels.isNotEmpty)
          l10n.teamLeftOutChannels(missing.channels.join(', ')),
      ].join('\n');
      code = await ref.read(teamCryptoProvider).seal(bundle, _passphrase.text, (
        done,
      ) {
        if (mounted) setState(() => _progress = done);
      });
    } on TeamBundleException catch (e) {
      error = _problemText(l10n, e.problem);
    } on Object {
      error = l10n.teamCreateFailed;
    }
    if (!mounted) return;
    setState(() {
      _progress = null;
      _code = code;
      _error = error;
      _leftOut = code == null || leftOut == null || leftOut.isEmpty
          ? null
          : leftOut;
    });
  }

  Future<void> _saveFile(String code, [ShareFrom? share]) async {
    final l10n = context.l10n;
    final bool? saved;
    try {
      saved = await handOver(
        share,
        ref.read(teamFilesProvider).save,
        teamBundleFileName,
        utf8.encode(code),
      );
    } on Object {
      if (mounted) showNotice(context, l10n.teamCreateFailed);
      return;
    }
    if ((saved ?? false) && mounted) showNotice(context, l10n.teamSaved);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.l10n;
    final connection = ref.watch(connectionProvider);
    final radioKey = ref.watch(radioKeyProvider);
    final self = connection is Connected ? connection.radio.self : null;
    final channels = radioKey == null
        ? const <Channel>[]
        : ref.watch(channelsProvider(radioKey)).value ?? const <Channel>[];
    final shared = [
      for (final c in channels)
        if (c.slot != 0 && c.name.trim().isNotEmpty) c,
    ];
    final places = ref.watch(_placesToShareProvider).value;
    final strength = passphraseStrength(_passphrase.text);
    final busy = _progress != null;
    final code = _code;
    return ListView(
      key: const Key('team-share'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Text(l10n.teamShareIntro),
        const SizedBox(height: 8),
        CheckboxListTile(
          key: const Key('team-share-radio'),
          contentPadding: EdgeInsets.zero,
          value: _radio && self != null,
          onChanged: self == null || busy
              ? null
              : (v) => setState(() => _radio = v ?? false),
          title: Text(l10n.teamPartRadio),
          subtitle: Text(
            self == null
                ? l10n.teamPartRadioNeedsRadio
                : _radioLine((
                    frequencyMhz: self.frequencyMhz,
                    bandwidthKhz: self.bandwidthKhz,
                    spreadingFactor: self.spreadingFactor,
                    codingRate: self.codingRate,
                    powerDbm: self.txPowerDbm,
                  )),
          ),
        ),
        CheckboxListTile(
          key: const Key('team-share-channels'),
          contentPadding: EdgeInsets.zero,
          value: _channels && radioKey != null,
          onChanged: radioKey == null || busy
              ? null
              : (v) => setState(() => _channels = v ?? false),
          title: Text(l10n.teamPartChannels),
          subtitle: Text(l10n.teamPartChannelsCount(shared.length)),
        ),
        CheckboxListTile(
          key: const Key('team-share-places'),
          contentPadding: EdgeInsets.zero,
          value: _places,
          onChanged: busy ? null : (v) => setState(() => _places = v ?? false),
          title: Text(l10n.teamPartPlaces),
          subtitle: Text(
            l10n.teamPartPlacesCount(
              places?.waypoints.length ?? 0,
              places?.routes.length ?? 0,
            ),
          ),
        ),
        const SizedBox(height: 8),
        _PassphraseField(
          fieldKey: const Key('team-share-passphrase'),
          controller: _passphrase,
          enabled: !busy,
          onChanged: () => setState(() {}),
          helper: l10n.teamPassphraseHelp,
        ),
        const SizedBox(height: 4),
        _StrengthLine(strength: strength, length: _passphrase.text.length),
        const SizedBox(height: 12),
        _Warning(l10n.teamShareWarning),
        const SizedBox(height: 12),
        if (_error case final error?) ...[
          Text(
            error,
            key: const Key('team-share-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 8),
        ],
        if (_progress case final done?)
          _Working(done: done)
        else
          FilledButton(
            key: const Key('team-create'),
            onPressed: strength == PassphraseStrength.tooShort ? null : _create,
            child: Text(l10n.teamCreate),
          ),
        if (code != null) ...[
          if (_leftOut case final leftOut?) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: _Warning(leftOut, key: const Key('team-left-out')),
            ),
          ],
          const SizedBox(height: 20),
          if (code.length <= teamBundleQrLimit)
            Center(
              child: Container(
                key: const Key('team-qr'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: QrImageView(
                  data: code,
                  size: 280,
                  backgroundColor: Colors.white,
                  errorCorrectionLevel: QrErrorCorrectLevel.L,
                  semanticsLabel: l10n.teamQrLabel,
                ),
              ),
            )
          else
            Text(l10n.teamTooBigForQr, key: const Key('team-no-qr')),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              FilledButton.tonalIcon(
                key: const Key('team-save-file'),
                icon: const Icon(Icons.save_alt),
                label: Text(l10n.teamSaveFile),
                onPressed: () => _saveFile(code),
              ),
              ShareButton(
                key: const Key('team-share'),
                onShare: (from) => _saveFile(code, from),
              ),
              OutlinedButton.icon(
                key: const Key('team-copy'),
                icon: const Icon(Icons.copy),
                label: Text(l10n.teamCopyCode),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: code));
                  if (context.mounted) showNotice(context, l10n.teamCodeCopied);
                },
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// A passphrase box with a button that shows or hides what was typed.
class _PassphraseField extends StatefulWidget {
  const _PassphraseField({
    required this.fieldKey,
    required this.controller,
    required this.onChanged,
    this.enabled = true,
    this.helper,
    this.onSubmitted,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final VoidCallback onChanged;
  final bool enabled;
  final String? helper;
  final VoidCallback? onSubmitted;

  @override
  State<_PassphraseField> createState() => _PassphraseFieldState();
}

class _PassphraseFieldState extends State<_PassphraseField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) => TextField(
    key: widget.fieldKey,
    controller: widget.controller,
    enabled: widget.enabled,
    obscureText: _hidden,
    autocorrect: false,
    enableSuggestions: false,
    onChanged: (_) => widget.onChanged(),
    onSubmitted: (_) => widget.onSubmitted?.call(),
    decoration: InputDecoration(
      labelText: context.l10n.teamPassphrase,
      helperText: widget.helper,
      helperMaxLines: 3,
      suffixIcon: IconButton(
        tooltip: _hidden
            ? context.l10n.teamPassphraseShow
            : context.l10n.teamPassphraseHide,
        icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
        onPressed: () => setState(() => _hidden = !_hidden),
      ),
    ),
  );
}

/// Says in words, with an icon, how good the passphrase is.
class _StrengthLine extends StatelessWidget {
  const _StrengthLine({required this.strength, required this.length});

  final PassphraseStrength strength;
  final int length;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final (icon, text, colour) = switch (strength) {
      PassphraseStrength.tooShort => (
        Icons.more_horiz,
        l10n.teamStrengthTooShort(teamPassphraseMin - length),
        scheme.onSurfaceVariant,
      ),
      PassphraseStrength.weak => (
        Icons.warning_amber,
        l10n.teamStrengthWeak,
        scheme.error,
      ),
      PassphraseStrength.fair => (
        Icons.check,
        l10n.teamStrengthFair,
        scheme.onSurfaceVariant,
      ),
      PassphraseStrength.strong => (
        Icons.verified_outlined,
        l10n.teamStrengthStrong,
        scheme.primary,
      ),
    };
    return Row(
      key: const Key('team-strength'),
      children: [
        Icon(icon, size: 18, color: colour),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text, style: TextStyle(color: colour)),
        ),
      ],
    );
  }
}

/// A warning that stands out from the text around it.
class _Warning extends StatelessWidget {
  const _Warning(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.warning_amber, color: scheme.onErrorContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How far the key work has got.
class _Working extends StatelessWidget {
  const _Working({required this.done});

  final double done;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(context.l10n.teamWorking((done * 100).round())),
      const SizedBox(height: 8),
      LinearProgressIndicator(
        key: const Key('team-progress'),
        value: done,
        semanticsLabel: context.l10n.teamWorking((done * 100).round()),
      ),
    ],
  );
}

class _ReceiveTab extends ConsumerStatefulWidget {
  const _ReceiveTab();

  @override
  ConsumerState<_ReceiveTab> createState() => _ReceiveTabState();
}

class _ReceiveTabState extends ConsumerState<_ReceiveTab>
    with AutomaticKeepAliveClientMixin {
  final _passphrase = TextEditingController();
  String? _code;
  String? _error;
  double? _progress;
  TeamBundle? _bundle;
  bool _places = true;
  bool _channels = true;
  bool _radio = false;
  bool _applying = false;
  TeamApplyResult? _result;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  /// Takes [text] as the code if it is one.
  void _take(String? text) {
    if (text == null) return;
    try {
      teamBundleBytes(text);
    } on TeamBundleException catch (e) {
      setState(() {
        _code = null;
        _error = _problemText(context.l10n, e.problem);
      });
      return;
    }
    setState(() {
      _code = text.trim();
      _error = null;
      _bundle = null;
      _result = null;
    });
  }

  Future<void> _openFile() async {
    final l10n = context.l10n;
    final Uint8List? bytes;
    try {
      bytes = await ref.read(teamFilesProvider).pick();
    } on TeamBundleException catch (e) {
      if (mounted) setState(() => _error = _problemText(l10n, e.problem));
      return;
    } on Object {
      if (mounted) setState(() => _error = l10n.teamNotACode);
      return;
    }
    if (bytes == null || !mounted) return;
    if (bytes.length > teamBundleMaxBytes) {
      setState(() => _error = l10n.teamTooBig);
      return;
    }
    _take(utf8.decode(bytes, allowMalformed: true));
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    _take(data?.text ?? '');
  }

  Future<void> _scan() async {
    final text = await ref.read(teamScannerProvider)?.call(context);
    if (mounted) _take(text);
  }

  Future<void> _open() async {
    final code = _code;
    if (code == null) return;
    final l10n = context.l10n;
    setState(() {
      _progress = 0;
      _error = null;
    });
    TeamBundle? bundle;
    String? error;
    try {
      bundle = await ref.read(teamCryptoProvider).open(code, _passphrase.text, (
        done,
      ) {
        if (mounted) setState(() => _progress = done);
      });
    } on TeamBundleException catch (e) {
      error = _problemText(l10n, e.problem);
    } on Object {
      error = l10n.teamCannotOpen;
    }
    if (!mounted) return;
    setState(() {
      _progress = null;
      _bundle = bundle;
      _error = error;
      _places = true;
      _channels = true;
      // Never ticked for you: changing these can take you off the mesh.
      _radio = false;
    });
  }

  Future<void> _apply(TeamBundle bundle, MeshSync? sync) async {
    setState(() => _applying = true);
    final result = await applyTeamBundle(
      bundle,
      places: _places,
      channels: _channels && sync != null,
      radio: _radio && sync != null,
      teamPlaces: ref.read(teamPlacesProvider),
      store: ref.read(storeProvider),
      sync: sync,
    );
    if (!mounted) return;
    setState(() {
      _applying = false;
      _result = result;
    });
  }

  void _startOver() => setState(() {
    _passphrase.clear();
    _code = null;
    _bundle = null;
    _result = null;
    _error = null;
  });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = context.l10n;
    final connection = ref.watch(connectionProvider);
    final sync = connection is Connected ? connection.sync : null;
    final scanner = ref.watch(teamScannerProvider);
    final code = _code;
    final bundle = _bundle;
    final result = _result;
    return ListView(
      key: const Key('team-receive'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        if (result != null && bundle != null) ...[
          _Summary(result: result),
          const SizedBox(height: 16),
          OutlinedButton(
            key: const Key('team-start-over'),
            onPressed: _startOver,
            child: Text(l10n.teamStartOver),
          ),
        ] else if (bundle != null) ...[
          Text(
            l10n.teamReviewTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (!bundle.hasPlaces &&
              bundle.channels == null &&
              bundle.radio == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(l10n.teamCodeEmpty),
            ),
          if (bundle.hasPlaces)
            CheckboxListTile(
              key: const Key('team-apply-places'),
              contentPadding: EdgeInsets.zero,
              value: _places,
              onChanged: _applying
                  ? null
                  : (v) => setState(() => _places = v ?? false),
              title: Text(l10n.teamPartPlaces),
              subtitle: Text(
                l10n.teamPartPlacesCount(
                  bundle.waypoints?.length ?? 0,
                  bundle.routes?.length ?? 0,
                ),
              ),
            ),
          if (bundle.channels case final channels?)
            CheckboxListTile(
              key: const Key('team-apply-channels'),
              contentPadding: EdgeInsets.zero,
              value: _channels && sync != null,
              onChanged: _applying || sync == null
                  ? null
                  : (v) => setState(() => _channels = v ?? false),
              title: Text(l10n.teamPartChannels),
              subtitle: Text(
                sync == null
                    ? l10n.teamNeedsRadio
                    : [
                        l10n.teamPartChannelsCount(channels.length),
                        for (final c in channels.take(12)) c.name,
                      ].join('\n'),
              ),
            ),
          if (bundle.radio case final radio?) ...[
            CheckboxListTile(
              key: const Key('team-apply-radio'),
              contentPadding: EdgeInsets.zero,
              value: _radio && sync != null,
              onChanged: _applying || sync == null
                  ? null
                  : (v) => setState(() => _radio = v ?? false),
              title: Text(l10n.teamPartRadio),
              subtitle: Text(
                sync == null ? l10n.teamNeedsRadio : _radioLine(radio),
              ),
            ),
            _Warning(l10n.teamReviewRadioWarning),
          ],
          const SizedBox(height: 16),
          if (_applying)
            const Center(child: CircularProgressIndicator())
          else
            FilledButton(
              key: const Key('team-apply'),
              onPressed: () => _apply(bundle, sync),
              child: Text(l10n.apply),
            ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _applying ? null : _startOver,
            child: Text(l10n.cancel),
          ),
        ] else ...[
          Text(l10n.teamReceiveIntro),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                key: const Key('team-open-file'),
                icon: const Icon(Icons.folder_open),
                label: Text(l10n.teamOpenFile),
                onPressed: _progress != null ? null : _openFile,
              ),
              FilledButton.tonalIcon(
                key: const Key('team-paste'),
                icon: const Icon(Icons.paste),
                label: Text(l10n.paste),
                onPressed: _progress != null ? null : _paste,
              ),
              if (scanner != null)
                FilledButton.tonalIcon(
                  key: const Key('team-scan'),
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(l10n.scanAQRCode),
                  onPressed: _progress != null ? null : _scan,
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (code != null) ...[
            Text(
              l10n.teamCodeLoaded(code.length),
              key: const Key('team-code-loaded'),
            ),
            const SizedBox(height: 12),
            _PassphraseField(
              fieldKey: const Key('team-receive-passphrase'),
              controller: _passphrase,
              enabled: _progress == null,
              onChanged: () => setState(() {}),
              onSubmitted: _open,
            ),
            const SizedBox(height: 12),
          ],
          if (_error case final error?) ...[
            Text(
              error,
              key: const Key('team-receive-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            const SizedBox(height: 12),
          ],
          if (_progress case final done?)
            _Working(done: done)
          else if (code != null)
            FilledButton(
              key: const Key('team-open'),
              onPressed: _passphrase.text.isEmpty ? null : _open,
              child: Text(l10n.open),
            ),
        ],
      ],
    );
  }
}

/// What applying a code did, or where it stopped, in plain words.
class _Summary extends StatelessWidget {
  const _Summary({required this.result});

  final TeamApplyResult result;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final r = result;
    final channels = r.channelsAdded + r.channelsAlready + r.channelsLeftOut;
    final lines = [
      if (r.placesAdded case final added?) l10n.teamSumPlaces(added),
      if (channels > 0)
        l10n.teamSumChannels(r.channelsAdded, r.channelsAlready),
      if (r.channelsLeftOut > 0) l10n.teamSumLeftOut(r.channelsLeftOut),
      if (r.radioChanged) l10n.teamSumRadioChanged,
      switch (r.stoppedAt) {
        TeamApplyStep.places => l10n.teamSumStoppedPlaces,
        TeamApplyStep.channels => l10n.teamSumStoppedChannels,
        TeamApplyStep.radio => l10n.teamSumStoppedRadio,
        null => null,
      },
    ].nonNulls.toList();
    final failed = r.stoppedAt != null || r.channelsLeftOut > 0;
    return Semantics(
      liveRegion: true,
      child: Column(
        key: const Key('team-summary'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                failed ? Icons.error_outline : Icons.check_circle_outline,
                color: failed
                    ? Theme.of(context).colorScheme.error
                    : Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  failed ? l10n.teamSumPartly : l10n.teamSumDone,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (lines.isEmpty) Text(l10n.teamSumNothing),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(line),
            ),
        ],
      ),
    );
  }
}
