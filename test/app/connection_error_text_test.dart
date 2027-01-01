import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';

void main() {
  const ours = [
    BluetoothUnavailable.off,
    BluetoothUnavailable.notAllowed,
    BluetoothUnavailable.none,
    BluetoothUnavailable.notReady,
  ];

  test('every reason is told in the app’s language', () {
    final german = lookupAppLocalizations(const Locale('de'));
    final texts = {
      for (final e in [...ours, for (final p in UsbProblem.values) p.text])
        connectionErrorText(german, e),
    };
    expect(texts, hasLength(ours.length + UsbProblem.values.length));
    expect(texts, isNot(contains(german.pdevCouldNotConnect)));
    expect(connectionErrorText(german, ours.first), german.trblBtOff);
  });

  test('what the system said only shows when asked for', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    const raw = 'Could not connect: SocketException: errno 61';
    expect(connectionErrorText(l10n, raw), 'Could not connect to the radio.');
    expect(connectionErrorDetails(raw), 'SocketException: errno 61');
    const usb = 'The USB radio could not be opened: busy';
    expect(connectionErrorText(l10n, usb), l10n.pdevUsbCantOpen);
    expect(connectionErrorDetails(usb), 'busy');
    for (final e in ours) {
      expect(connectionErrorDetails(e), isNull);
    }
  });
}
