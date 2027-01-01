import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:notoryx_core/app/sharing.dart';

/// Stands in for the phone's share sheet and remembers what it was given.
class FakeShareSheet implements ShareSheet {
  FakeShareSheet({this.exists = true, this.answer = ShareOutcome.shared});

  @override
  bool exists;
  ShareOutcome answer;

  /// Where a copy of each file goes, as the plugin makes on Android.
  Directory? copyTo;

  final files = <({String path, String name, List<int> bytes, Rect anchor})>[];
  final texts = <String>[];

  @override
  Future<ShareOutcome> file(String path, {required Rect anchor}) async {
    files.add((
      path: path,
      name: path.split(Platform.pathSeparator).last,
      bytes: File(path).readAsBytesSync(),
      anchor: anchor,
    ));
    if (copyTo case final folder?) {
      folder.createSync(recursive: true);
      File(path).copySync('${folder.path}/${files.last.name}');
    }
    return answer;
  }

  @override
  Future<ShareOutcome> text(String text, {required Rect anchor}) async {
    texts.add(text);
    return answer;
  }

  /// What puts this in place of the real one, with [cache] to write in.
  List<Override> overrides(Directory cache) => [
    shareSheetProvider.overrideWithValue(this),
    shareCacheProvider.overrideWithValue(() async => cache),
  ];
}
