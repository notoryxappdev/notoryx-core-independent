import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/bluetooth_switch.dart';
import 'package:universal_ble/universal_ble.dart';

/// A phone whose owner takes [thinking] to answer.
class _Phone extends UniversalBlePlatform {
  Duration thinking = Duration.zero;
  int asked = 0;

  @override
  Future<void> requestPermissions({
    bool withAndroidFineLocation = false,
  }) async => asked++;

  @override
  Future<bool> enableBluetooth() => Future.delayed(thinking, () => true);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('notoryx/bluetooth');
  late _Phone phone;
  late bool mustAsk;

  setUp(() {
    mustAsk = true;
    UniversalBle.setInstance(phone = _Phone());
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(channel, (_) async => mustAsk);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  Future<bool> turnOn() {
    expect(defaultTargetPlatform, TargetPlatform.android);
    final app = ProviderContainer();
    addTearDown(app.dispose);
    return app.read(bluetoothSwitchProvider)!();
  }

  test('there is time to answer the phone’s question', () {
    fakeAsync((time) {
      phone.thinking = const Duration(minutes: 2);
      bool? on;
      Object? error;
      turnOn().then<void>(
        (v) => on = v,
        onError: (Object e) {
          error = e;
        },
      );
      time.elapse(const Duration(minutes: 3));
      expect(error, isNull);
      expect(on, isTrue);
    });
  });

  test('only phones that need it are asked for a permission', () async {
    expect(await turnOn(), isTrue);
    expect(phone.asked, 1);
    mustAsk = false;
    expect(await turnOn(), isTrue);
    expect(phone.asked, 1);
  });
}
