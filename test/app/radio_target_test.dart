import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/radios.dart';
import 'package:notoryx_core/radio/radio.dart';

class _Plain implements RadioConnector {
  @override
  dynamic noSuchMethod(Invocation call) => throw UnimplementedError();
}

/// Says [now], or fails without it.
class _Keeps extends _Plain implements TargetKeeper {
  _Keeps(this.now);

  final RadioTarget? now;

  @override
  Future<RadioTarget> toKeep(RadioTarget target) async =>
      now ?? (throw StateError('unplugged'));
}

void main() {
  test('targets round-trip through JSON', () {
    final ble = RadioTarget.fromJson(
      const BleTarget(deviceId: 'aa', label: 'MeshCore-Base').toJson(),
    ) as BleTarget;
    expect((ble.deviceId, ble.label), ('aa', 'MeshCore-Base'));

    final tcp = RadioTarget.fromJson(
      const TcpTarget(host: '10.0.0.5', port: 5001).toJson(),
    ) as TcpTarget;
    expect((tcp.host, tcp.port), ('10.0.0.5', 5001));

    final usb = RadioTarget.fromJson(
      const UsbTarget.saved(id: '/dev/bus/usb/001/002', label: 'RAK').toJson(),
    ) as UsbTarget;
    expect(
      (usb.id, usb.label, usb.port),
      ('/dev/bus/usb/001/002', 'RAK', null),
    );
  });

  test('a USB radio is remembered by what it is', () {
    const identity = UsbIdentity(maker: 9114, product: 32809, serial: 'AB');
    const saved = UsbTarget.saved(id: 'a', label: 'RAK', identity: identity);
    final usb = RadioTarget.fromJson(saved.toJson()) as UsbTarget;
    expect(usb.identity, identity);
    expect(
      sameTarget(
        usb,
        const UsbTarget.saved(id: 'b', label: 'RAK', identity: identity),
      ),
      isTrue,
    );
    expect(
      sameTarget(
        usb,
        const UsbTarget.saved(
          id: 'a',
          label: 'RAK',
          identity: UsbIdentity(maker: 9114, product: 32809, serial: 'CD'),
        ),
      ),
      isFalse,
    );
  });

  test('what was saved before learns what it is once connected', () async {
    const old = UsbTarget.saved(id: 'a', label: 'RAK');
    expect(await targetToKeep(_Plain(), old), same(old));
    expect(await targetToKeep(_Keeps(null), old), same(old));
    const known = UsbTarget.saved(
      id: 'a',
      label: 'RAK',
      identity: UsbIdentity(maker: 1, product: 2, serial: 'AB'),
    );
    expect(await targetToKeep(_Keeps(known), old), same(known));
  });

  test('unreadable saved targets are ignored', () {
    expect(RadioTarget.fromJson(const {'kind': 'ble'}), isNull);
    expect(RadioTarget.fromJson(const {'kind': 'lora', 'id': 'x'}), isNull);
    expect(RadioTarget.fromJson(const {}), isNull);
  });
}
