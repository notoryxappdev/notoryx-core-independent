// Sharing: what is handed over, and that nothing is left lying around.
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/demo_mode.dart';
import 'package:notoryx_core/app/sharing.dart';

import '../support/fake_share_sheet.dart';

const _anchor = Rect.fromLTWH(10, 20, 44, 44);

class _Covered extends CoverMode {
  @override
  bool build() => true;
}

void main() {
  late Directory cache;
  late FakeShareSheet sheet;
  final bytes = utf8.encode('a track');

  setUp(() {
    cache = Directory.systemTemp.createTempSync('share_test');
    sheet = FakeShareSheet();
    addTearDown(() => cache.deleteSync(recursive: true));
  });

  ProviderContainer open({bool covered = false, bool demo = false}) {
    final c = ProviderContainer(
      overrides: [
        ...sheet.overrides(cache),
        if (covered) coverModeProvider.overrideWith(_Covered.new),
        if (demo) demoModeProvider.overrideWithValue(true),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  List<File> left() =>
      cache.listSync(recursive: true).whereType<File>().toList();

  test('a shared file keeps its name and stays for the other app', () async {
    final outcome = await open()
        .read(sharingProvider)
        .file('walk.gpx', bytes, anchor: _anchor);
    expect(outcome, ShareOutcome.shared);
    expect(sheet.files.single.name, 'walk.gpx');
    expect(sheet.files.single.bytes, bytes);
    expect(sheet.files.single.anchor, _anchor);
    expect(left(), hasLength(1));
  });

  test('the next start clears what was shared, and only that', () async {
    await open().read(sharingProvider).file('a.gpx', bytes, anchor: _anchor);
    final plugin = File('${cache.path}/share_plus/a.gpx')
      ..createSync(recursive: true);
    final other = File('${cache.path}/map/tile.png')
      ..createSync(recursive: true);
    await open().read(shareCleanupProvider.future);
    expect(left().map((f) => f.path), [other.path]);
    expect(plugin.existsSync(), isFalse);
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.macOS]) {
    test(
      'folders of other programs are left alone on ${platform.name}',
      () async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        for (final name in ['share_plus', 'shared_files']) {
          File('${cache.path}/$name/theirs').createSync(recursive: true);
        }
        await open().read(shareCleanupProvider.future);
        sheet.answer = ShareOutcome.cancelled;
        await open()
            .read(sharingProvider)
            .file('a.gpx', bytes, anchor: _anchor);
        expect(left(), hasLength(2));
      },
    );
  }

  test('without a sheet nothing is deleted', () async {
    sheet.exists = false;
    File('${cache.path}/$shareFolder/a').createSync(recursive: true);
    await open().read(shareCleanupProvider.future);
    expect(left(), hasLength(1));
  });

  test('a closed sheet leaves the copy of the plugin to the next '
      'start', () async {
    // Some choices in the sheet are reported as closing it, and the other
    // app is still reading.
    sheet
      ..answer = ShareOutcome.cancelled
      ..copyTo = Directory('${cache.path}/share_plus');
    await open().read(sharingProvider).file('a.gpx', bytes, anchor: _anchor);
    expect(left().single.path, '${cache.path}/share_plus/a.gpx');
    await open().read(shareCleanupProvider.future);
    expect(left(), isEmpty);
  });

  test('the clean up never takes the file being shared', () async {
    final c = open();
    File('${cache.path}/$shareFolder/old/b.gpx').createSync(recursive: true);
    await c.read(sharingProvider).file('a.gpx', bytes, anchor: _anchor);
    await c.read(shareCleanupProvider.future);
    expect(left().single.path, endsWith('a.gpx'));
  });

  test('two files with one name do not overwrite each other', () async {
    final sharing = open().read(sharingProvider);
    await sharing.file('a.gpx', bytes, anchor: _anchor);
    await sharing.file('a.gpx', utf8.encode('other'), anchor: _anchor);
    expect(left(), hasLength(2));
  });

  test('a closed sheet deletes the file and is no failure', () async {
    sheet.answer = ShareOutcome.cancelled;
    final outcome = await open()
        .read(sharingProvider)
        .file('a.gpx', bytes, anchor: _anchor);
    expect(outcome, ShareOutcome.cancelled);
    expect(left(), isEmpty);
  });

  test('without a sheet nothing is written', () async {
    sheet.exists = false;
    final sharing = open().read(sharingProvider);
    expect(
      await sharing.file('a.gpx', bytes, anchor: _anchor),
      ShareOutcome.unavailable,
    );
    expect(await sharing.text('x', anchor: _anchor), ShareOutcome.unavailable);
    expect(left(), isEmpty);
  });

  for (final (name, covered) in [('cover', true), ('demo', false)]) {
    test('nothing leaves the app under the $name', () async {
      final sharing = open(
        covered: covered,
        demo: !covered,
      ).read(sharingProvider);
      expect(
        await sharing.file('a.gpx', bytes, anchor: _anchor),
        ShareOutcome.refused,
      );
      expect(await sharing.text('x', anchor: _anchor), ShareOutcome.refused);
      expect(sheet.files, isEmpty);
      expect(sheet.texts, isEmpty);
      expect(left(), isEmpty);
    });
  }

  test('a name can not leave its folder', () {
    expect(shareableName('../../etc/x.gpx'), '_.._etc_x.gpx');
    expect(shareableName('Hut 12:30?.gpx'), 'Hut 12_30_.gpx');
    expect(shareableName('..'), 'file');
  });
}
