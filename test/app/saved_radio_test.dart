import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/saved_radio.dart';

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
}
