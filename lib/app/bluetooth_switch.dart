/// Turning the phone's Bluetooth on from inside the app.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:universal_ble/universal_ble.dart';

const _channel = MethodChannel('notoryx/bluetooth');

/// How long the person may take to answer the phone's question.
const bluetoothAnswerTime = Duration(minutes: 5);

/// Asks the phone to turn Bluetooth on, and gives whether it is on then. The
/// phone asks the person itself. Null where only the person can do it, in
/// the system's settings. Tests replace this.
final bluetoothSwitchProvider = Provider<Future<bool> Function()?>(
  (ref) => defaultTargetPlatform == TargetPlatform.android
      ? () async {
          // Since Android 12 an app may only ask once it may use Bluetooth.
          // Before that it always may, and the package would ask for the
          // location instead, which only a search needs.
          if (await _channel.invokeMethod<bool>('mustAsk') ?? true) {
            await UniversalBle.requestPermissions();
          }
          return UniversalBle.enableBluetooth(
            timeout: bluetoothAnswerTime,
            // Nothing else has to wait for the answer.
            queueId: 'turn-on',
          );
        }
      : null,
);
