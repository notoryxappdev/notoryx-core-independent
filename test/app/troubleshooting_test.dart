// What Bluetooth's state is taken for on each system.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/troubleshooting.dart';
import 'package:universal_ble/universal_ble.dart';

void main() {
  late int asked;

  Future<BluetoothAccess> look(
    TargetPlatform platform, {
    required bool allowed,
    AvailabilityState state = AvailabilityState.poweredOn,
  }) {
    asked = 0;
    return lookAtBluetooth(
      platform: platform,
      allowed: () async => allowed,
      state: () async {
        asked++;
        return state;
      },
    );
  }

  test('on, but not allowed, is not fine on Android', () async {
    expect(
      await look(TargetPlatform.android, allowed: false),
      BluetoothAccess.denied,
    );
    expect(
      await look(TargetPlatform.android, allowed: true),
      BluetoothAccess.on,
    );
    expect(
      await look(
        TargetPlatform.android,
        allowed: true,
        state: AvailabilityState.poweredOff,
      ),
      BluetoothAccess.off,
    );
  });

  test('on a Mac, looking never brings up the question', () async {
    expect(
      await look(TargetPlatform.macOS, allowed: false),
      BluetoothAccess.unknown,
    );
    expect(asked, 0);
    expect(await look(TargetPlatform.macOS, allowed: true), BluetoothAccess.on);
  });

  test('an iPhone says itself whether it was refused', () async {
    expect(
      await look(
        TargetPlatform.iOS,
        allowed: false,
        state: AvailabilityState.unauthorized,
      ),
      BluetoothAccess.denied,
    );
    expect(
      await look(
        TargetPlatform.iOS,
        allowed: false,
        state: AvailabilityState.unknown,
      ),
      BluetoothAccess.unknown,
    );
  });
}
