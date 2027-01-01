import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../widgets/share_button.dart';
import '../app/mesh_links.dart';
import '../l10n/l10n.dart';

/// Shows a link as a QR code with a copy button, so another phone can scan
/// it or the text can be pasted into a message.
Future<void> showLinkSheet(
  BuildContext context, {
  required String title,
  required MeshLink link,
  String? warning,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          // QR codes need a light background and dark modules to scan
          // reliably, whatever the app theme.
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: QrImageView(
              data: link.url,
              size: 240,
              backgroundColor: Colors.white,
              semanticsLabel: context.l10n.qrCodeFor(title),
            ),
          ),
          if (warning != null) ...[
            const SizedBox(height: 16),
            Text(warning, textAlign: TextAlign.center),
          ],
          const SizedBox(height: 12),
          SelectableText(
            link.url,
            textAlign: TextAlign.center,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            icon: const Icon(Icons.copy),
            label: Text(context.l10n.copyLink),
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              final l10n = context.l10n;
              await Clipboard.setData(ClipboardData(text: link.url));
              messenger.showSnackBar(SnackBar(content: Text(l10n.linkCopied)));
            },
          ),
          const SizedBox(height: 8),
          Consumer(
            builder: (context, ref, _) => ShareButton(
              key: const ValueKey('link-share'),
              onShare: (_) => shareText(context, ref, link.url),
            ),
          ),
        ],
      ),
    ),
  ),
);

/// Whether this device can scan QR codes with a camera.
bool get canScanQr => Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

/// Opens the camera and returns the first MeshCore link it sees, or null if
/// the person backs out.
Future<MeshLink?> scanMeshLink(BuildContext context) => Navigator.of(context)
    .push<MeshLink>(MaterialPageRoute(builder: (_) => const QrScanScreen()));

/// Opens the camera and returns the first code whose text [accepts] says
/// yes to, or null if the person backs out. Other codes show [refusedHint].
Future<String?> scanQrText(
  BuildContext context, {
  required bool Function(String text) accepts,
  required String refusedHint,
}) => Navigator.of(context).push<String>(
  MaterialPageRoute(
    builder: (_) => QrScanScreen(accepts: accepts, refusedHint: refusedHint),
  ),
);

/// Full-screen camera that looks for a MeshCore link. Other QR codes are
/// ignored with a hint.
class QrScanScreen extends StatefulWidget {
  const QrScanScreen({
    super.key,
    this.scanner,
    this.photoReader,
    this.accepts,
    this.refusedHint,
  });

  /// When given, the screen looks for any text this says yes to instead of
  /// a MeshCore link, and closes with that text.
  final bool Function(String text)? accepts;

  /// What to say about a code [accepts] says no to.
  final String? refusedHint;

  /// Replaces picking a photo and reading its QR codes, for tests. Null
  /// means no photo was picked.
  final Future<List<String>?> Function()? photoReader;

  /// Replaces the camera view, for tests.
  final Widget Function(void Function(String text) onText)? scanner;

  @override
  State<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<QrScanScreen> {
  final _controller = MobileScannerController();
  bool _done = false;
  String? _hint;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pickFromGallery() async {
    List<String>? codes;
    try {
      codes = await (widget.photoReader ?? _readPhoto)();
    } on Exception {
      codes = const []; // Unreadable picture: same hint as one without a code.
    }
    if (codes == null || !mounted) return;
    if (codes.isEmpty) {
      setState(() => _hint = context.l10n.qrNoneInPhoto);
      return;
    }
    // A picture can hold several codes; a MeshCore one wins.
    _onText(
      codes.firstWhere(
        (c) => MeshLink.parse(c) != null,
        orElse: () => codes!.first,
      ),
    );
  }

  /// The QR codes in a photo the person picks, or null if they back out.
  Future<List<String>?> _readPhoto() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file == null) return null;
    final capture = await _controller.analyzeImage(file.path);
    return [for (final code in capture?.barcodes ?? const []) ?code.rawValue];
  }

  void _onText(String text) {
    if (_done || !mounted) return;
    if (widget.accepts case final accepts?) {
      if (!accepts(text)) {
        setState(
          () => _hint = widget.refusedHint ?? context.l10n.qrNotMeshcore,
        );
        return;
      }
      _done = true;
      Navigator.of(context).pop(text);
      return;
    }
    final link = MeshLink.parse(text);
    if (link == null) {
      setState(() => _hint = context.l10n.qrNotMeshcore);
      return;
    }
    _done = true;
    Navigator.of(context).pop(link);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(context.l10n.scanAQRCode),
      actions: [
        ValueListenableBuilder(
          valueListenable: _controller,
          builder: (context, state, child) => IconButton(
            tooltip: context.l10n.a11y_flash,
            icon: Icon(
              state.torchState == TorchState.on
                  ? Icons.flash_on
                  : Icons.flash_off,
            ),
            onPressed: _controller.toggleTorch,
          ),
        ),
        IconButton(
          tooltip: context.l10n.a11y_photoLibrary,
          icon: const Icon(Icons.photo_library_outlined),
          onPressed: _pickFromGallery,
        ),
      ],
    ),
    body: Stack(
      children: [
        Positioned.fill(
          child:
              widget.scanner?.call(_onText) ??
              MobileScanner(
                controller: _controller,
                onDetect: (capture) {
                  for (final code in capture.barcodes) {
                    if (code.rawValue case final text?) _onText(text);
                  }
                },
                errorBuilder: (context, error) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      error.errorCode == MobileScannerErrorCode.permissionDenied
                          ? context.l10n.allowCameraAccess
                          : context.l10n.cameraCouldntStart,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
        ),
        Positioned(
          left: 16,
          right: 16,
          // Clear of Android's navigation buttons.
          bottom: 32 + MediaQuery.viewPaddingOf(context).bottom,
          child: Material(
            color: Colors.black54,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _hint ?? context.l10n.qrPointCamera,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
