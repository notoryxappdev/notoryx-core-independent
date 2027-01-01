import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/demo_mode.dart';
import 'package:notoryx_core/presets/area_preset.dart';
import 'package:notoryx_core/presets/area_presets_provider.dart';
import 'package:notoryx_core/presets/community_presets.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/radio_check_banner.dart';

import '../support/connected_app.dart';
import '../support/scripted_radio.dart';

const _preset = AreaPreset(
  id: 'community-x',
  name: 'Ridge Valley',
  latitude: 0,
  longitude: 0,
  radiusKm: 0,
  frequencyMhz: 910.525,
  bandwidthKhz: 62.5,
  spreadingFactor: 7,
  codingRate: 5,
  updated: '2026-12-01',
);

Future<ConnectedApp> _open(
  WidgetTester tester, {
  void Function(ScriptedRadio radio)? prepare,
  List<Override> also = const [],
}) => ConnectedApp.open(
  tester,
  home: (_) => const Scaffold(body: RadioCheckBanner()),
  prepare: prepare,
  overrides: [
    communityPresetsProvider.overrideWith((ref) async => const [_preset]),
    bundledAreaPresetsProvider.overrideWithValue(
      () async => '{"version":2,"regions":[]}',
    ),
    areaPresetsFetchProvider.overrideWithValue(() async => null),
    ...also,
  ],
);

final _banner = find.byKey(const ValueKey('radio-check-banner'));

void _odd(ScriptedRadio radio) => radio.frequencyKhz = 915000;

/// Firmware with a command line that answers about hopping.
void _hops(ScriptedRadio radio, {required bool on}) {
  _odd(radio);
  radio.versionCode = 14;
  final usual = radio.link.onSend!;
  radio.link.onSend = (frame) => frame[0] != CommandCode.runCliCommand
      ? usual(frame)
      : [
          [
            ResponseCode.cliReply,
            ...utf8.encode(
              '> 50,1,902.000,928.000,125.000,7,5 '
              '${on ? 'auto locked slot=3 hz=912140000' : 'off'}',
            ),
          ],
        ];
}

void main() {
  testWidgets('says nothing when the settings are in a list', (tester) async {
    final app = await _open(tester);
    expect(_banner, findsNothing);
    await app.close();
  });

  testWidgets('no usable frequency stays on screen', (tester) async {
    final app = await _open(tester, prepare: (r) => r.frequencyKhz = 0);
    expect(find.textContaining('no usable frequency'), findsOneWidget);
    expect(find.text('This is right'), findsNothing);
    await app.tap(find.text('Pick settings'));
    expect(find.text('Ridge Valley'), findsOneWidget);
    await app.close();
  });

  testWidgets('unknown settings can be put away for good', (tester) async {
    final app = await _open(tester, prepare: _odd);
    expect(find.textContaining('915.000 MHz'), findsOneWidget);
    await app.tap(find.text('This is right'));
    expect(_banner, findsNothing);
    expect(
      await app.run(() => app.store.setting('radio_check.fine')),
      '["915000|62500|7"]',
    );
    await app.close();
  });

  testWidgets('says nothing while the radio repeats on its own frequency', (
    tester,
  ) async {
    final app = await _open(
      tester,
      prepare: (r) {
        _odd(r);
        r.clientRepeat = true;
      },
    );
    expect(_banner, findsNothing);
    await app.close();
  });

  testWidgets('says nothing while the radio hops', (tester) async {
    final app = await _open(tester, prepare: (r) => _hops(r, on: true));
    expect(_banner, findsNothing);
    await app.close();
  });

  testWidgets('speaks up with hopping off', (tester) async {
    final app = await _open(tester, prepare: (r) => _hops(r, on: false));
    expect(_banner, findsOneWidget);
    await app.close();
  });

  testWidgets('says nothing in the demo', (tester) async {
    final app = await _open(
      tester,
      prepare: _odd,
      also: [demoModeProvider.overrideWithValue(true)],
    );
    expect(_banner, findsNothing);
    await app.close();
  });

  testWidgets('says nothing about the mild one under the cover', (
    tester,
  ) async {
    final app = await _open(
      tester,
      prepare: _odd,
      also: [coverModeProvider.overrideWith(_Covered.new)],
    );
    expect(_banner, findsNothing);
    await app.close();
  });
}

class _Covered extends CoverMode {
  @override
  bool build() => true;
}
