import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/saved_radio.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  test('reads what the connection saved', () {
    final saved = SavedRadio.decode(
      jsonEncode({
        'target': const TcpTarget(host: '10.0.0.2').toJson(),
        'radioKey': 'aa',
        'radioName': 'Ridge Relay',
        'autoConnect': true,
      }),
    )!;
    expect(saved.radioName, 'Ridge Relay');
    expect(saved.autoConnect, isTrue);
    expect(saved.target, isA<TcpTarget>());
  });

  test('takes damaged text and the demo radio as none', () {
    expect(SavedRadio.decode(null), isNull);
    expect(SavedRadio.decode('{'), isNull);
    expect(SavedRadio.decode('{"target": 3}'), isNull);
    expect(RadioTarget.fromJson(const DemoTarget().toJson()), isNull);
  });

  test('is none while the cover is up', () async {
    final db = MeshDatabase.inMemory();
    await MeshStore(db).saveSetting(
      ConnectionController.lastRadioSetting,
      jsonEncode({
        'target': const TcpTarget(host: '10.0.0.2').toJson(),
        'radioKey': 'aa',
        'radioName': 'Ridge Relay',
        'autoConnect': true,
      }),
    );
    final app = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    final seen = <String?>[];
    app.listen(savedRadioProvider, (_, next) {
      if (next.hasValue && !next.isLoading) seen.add(next.value?.radioName);
    });
    expect((await app.read(savedRadioProvider.future))?.radioName, isNotNull);
    app.read(coverModeProvider.notifier).raise();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(app.read(savedRadioProvider).value, isNull);
    expect(seen.last, isNull);
    app.dispose();
    await db.close();
  });
}
