/// Turning the phone's Bluetooth on from inside the app.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:universal_ble/universal_ble.dart';

/// Asks the phone to turn Bluetooth on, and gives whether it is on then. The
/// phone asks the person itself. Null where only the person can do it, in
/// the system's settings. Tests replace this.
final bluetoothSwitchProvider = Provider<Future<bool> Function()?>(
  (ref) => defaultTargetPlatform == TargetPlatform.android
      ? () async {
          // Since Android 12 an app may only ask once it may use Bluetooth.
          await UniversalBle.requestPermissions();
          return UniversalBle.enableBluetooth();
        }
      : null,
);
