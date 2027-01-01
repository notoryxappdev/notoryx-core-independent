/// Handing files and text to other apps through the phone's share sheet.
///
/// A shared file is written to the app's cache folder first, because the
/// other app reads it from there. It is deleted when the sheet is closed
/// without choosing, and everything else when the app next starts.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'cover_mode.dart';
import 'demo_mode.dart';

/// Saves [bytes] as a file called [name]. False when nothing was saved.
typedef FileSaver = Future<bool> Function(String name, Uint8List bytes);

/// How a share ended.
enum ShareOutcome {
  /// Handed to another app.
  shared,

  /// Closed without choosing one. Not a failure.
  cancelled,

  /// This device has no share sheet, or not for this.
  unavailable,

  /// The cover is up or this is the demo, so nothing leaves the app.
  refused,
}

/// The phone's own share sheet. Tests replace this.
abstract interface class ShareSheet {
  /// Whether this device has one. Without it there is nothing to offer.
  bool get exists;

  /// [anchor] is where the button is: on an iPad and a Mac the sheet hangs
  /// on it.
  Future<ShareOutcome> file(String path, {required Rect anchor});

  Future<ShareOutcome> text(String text, {required Rect anchor});
}

final shareSheetProvider = Provider<ShareSheet>((ref) => const _SystemSheet());

class _SystemSheet implements ShareSheet {
  const _SystemSheet();

  /// Linux has no share sheet. What stands in for it is a new email, which
  /// isn't what the button says.
  @override
  bool get exists =>
      !kIsWeb &&
      (Platform.isAndroid ||
          Platform.isIOS ||
          Platform.isMacOS ||
          Platform.isWindows);

  @override
  Future<ShareOutcome> file(String path, {required Rect anchor}) =>
      _open(ShareParams(files: [XFile(path)], sharePositionOrigin: anchor));

  @override
  Future<ShareOutcome> text(String text, {required Rect anchor}) =>
      _open(ShareParams(text: text, sharePositionOrigin: anchor));

  Future<ShareOutcome> _open(ShareParams params) async {
    try {
      final result = await SharePlus.instance.share(params);
      return result.status == ShareResultStatus.dismissed
          ? ShareOutcome.cancelled
          : ShareOutcome.shared;
    } on UnimplementedError {
      // An older Windows.
      return ShareOutcome.unavailable;
    }
  }
}

/// The app's cache folder. Tests replace this.
final shareCacheProvider = Provider<Future<Directory> Function()>(
  (ref) => getTemporaryDirectory,
);

/// What shared files are kept in, inside the cache folder. Named after the
/// app, because on Windows that folder is the one all programs use.
const shareFolder = 'com.bastionmesh.notoryx_core.shared';

/// Where the share plugin keeps its own copies on Android. There the cache
/// folder is the app's alone, so nobody else can have one of this name.
const _pluginFolder = 'share_plus';

bool get _pluginCopies => defaultTargetPlatform == TargetPlatform.android;

/// Deletes what was shared before. Done once, when the app starts. Without
/// a share sheet there is nothing to delete.
final shareCleanupProvider = FutureProvider<void>((ref) async {
  if (ref.read(demoModeProvider) || !ref.read(shareSheetProvider).exists) {
    return;
  }
  try {
    final cache = await ref.read(shareCacheProvider)();
    for (final name in [shareFolder, if (_pluginCopies) _pluginFolder]) {
      final folder = Directory(p.join(cache.path, name));
      if (await folder.exists()) await folder.delete(recursive: true);
    }
  } on Object {
    // No cache folder here, or the system is clearing it: tried again at
    // the next start.
  }
});

final sharingProvider = Provider<Sharing>(Sharing.new);

class Sharing {
  Sharing(this._ref);

  final Ref _ref;
  int _count = 0;

  bool get _refused => _ref.read(coverModeProvider) || demoRefuses(_ref);

  /// Shares [bytes] as a file called [name].
  Future<ShareOutcome> file(
    String name,
    Uint8List bytes, {
    required Rect anchor,
  }) async {
    if (_refused) return ShareOutcome.refused;
    final sheet = _ref.read(shareSheetProvider);
    if (!sheet.exists) return ShareOutcome.unavailable;
    // The clean up at the start comes first, or it could take this file.
    await _ref.read(shareCleanupProvider.future);
    final cache = await _ref.read(shareCacheProvider)();
    // A folder for each one, so the file keeps its name and one that is
    // still being read isn't overwritten.
    final folder = Directory(
      p.join(
        cache.path,
        shareFolder,
        '${DateTime.now().microsecondsSinceEpoch}-${_count++}',
      ),
    );
    await folder.create(recursive: true);
    var outcome = ShareOutcome.unavailable;
    var opened = false;
    try {
      final file = File(p.join(folder.path, shareableName(name)));
      await file.writeAsBytes(bytes, flush: true);
      // The cover can have come up while the file was being written.
      if (_ref.read(coverModeProvider)) return outcome = ShareOutcome.refused;
      opened = true;
      return outcome = await sheet.file(file.path, anchor: anchor);
    } finally {
      if (outcome != ShareOutcome.shared) {
        await _drop(folder);
        // Only this file: the plugin empties its folder at each new share.
        if (opened && _pluginCopies) {
          await _drop(Directory(p.join(cache.path, _pluginFolder)));
        }
      }
    }
  }

  /// Shares [text].
  Future<ShareOutcome> text(String text, {required Rect anchor}) async {
    if (_refused) return ShareOutcome.refused;
    final sheet = _ref.read(shareSheetProvider);
    if (!sheet.exists) return ShareOutcome.unavailable;
    return sheet.text(text, anchor: anchor);
  }

  Future<void> _drop(Directory folder) async {
    try {
      await folder.delete(recursive: true);
    } on FileSystemException {
      // The next start deletes it.
    }
  }
}

/// [name] without anything a folder or another system would trip over.
String shareableName(String name) {
  final clean = name
      .replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]+'), '_')
      .replaceFirst(RegExp(r'^\.+'), '')
      .trim();
  return clean.isEmpty ? 'file' : clean;
}
