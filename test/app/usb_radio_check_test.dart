import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/radios.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/several_radios.dart';

final class _Channel implements SerialByteChannel {
  final _input = StreamController<Uint8List>();
  bool closed = false;

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  Future<void> write(Uint8List bytes) async {}

  @override
  Future<void> close() async {
    closed = true;
    await _input.close();
  }
}

UsbIdentity _device(String? serial) =>
    UsbIdentity(maker: 1, product: 2, serial: serial);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('a USB radio that tells its serial number once opened', () {
    /// A phone where the device at 'b' has [serial], told once it is open.
    Future<(Object?, _Channel)> open(String serial) async {
      final channel = _Channel();
      var opened = false;
      final connector = DeviceRadioConnector(
        usbPorts: () async => [
          UsbRadioPort('b', 'RAK', () async {
            opened = true;
            return channel;
          }, _device(opened ? serial : null)),
        ],
      );
      try {
        final link = await connector.open(
          UsbTarget.saved(id: 'a', label: 'RAK', identity: _device('A-123456')),
        );
        addTearDown(link.close);
        return (null, channel);
      } on Object catch (e) {
        return (e, channel);
      }
    }

    test('is used when it is the remembered one', () async {
      final (error, channel) = await open('A-123456');
      expect(error, isNull);
      expect(channel.closed, isFalse);
    });

    test('is let go of when it is another of the same make', () async {
      final (error, channel) = await open('B-123456');
      expect(
        error,
        isA<UsbUnavailable>().having((e) => e.problem, '', UsbProblem.gone),
      );
      expect(channel.closed, isTrue);
    });
  });

  test('only what can’t be told apart is told apart by its key', () {
    bool other(String? serial) => isOtherUsbRadio(
      UsbTarget.saved(id: 'a', label: 'RAK', identity: _device(serial)),
      {'aa'},
      'bb',
    );
    expect(other(null), isTrue);
    // What one maker of USB chips writes on all of them.
    expect(other('0001'), isTrue);
    expect(other('A-123456'), isFalse);
    expect(isOtherUsbRadio(const TcpTarget(host: 'x'), {'aa'}, 'bb'), isFalse);
  });

  group('with no serial number', () {
    const usb = UsbTarget.saved(id: 'usb', label: 'RAK');
    late MeshDatabase db;
    late MeshStore store;
    late RadioOnTheShelf camp, ridge, lake;
    late ShelfConnector connector;
    late ProviderContainer app;

    void launch() {
      app = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          radioConnectorProvider.overrideWithValue(connector),
          reconnectDelaysProvider.overrideWithValue(const [
            Duration(milliseconds: 20),
          ]),
          otherRadioDelaysProvider.overrideWithValue(const [
            Duration(milliseconds: 20),
          ]),
          radioStaggerProvider.overrideWithValue(Duration.zero),
        ],
      );
      app
        ..listen(connectionProvider, (_, _) {})
        ..listen(radiosProvider, (_, _) {});
    }

    setUp(() {
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      camp = RadioOnTheShelf('Camp', 0xa1);
      ridge = RadioOnTheShelf('Ridge Relay', 0xb2);
      lake = RadioOnTheShelf('Lake', 0xc3);
      connector = ShelfConnector({'usb': camp, 'ble': lake});
      launch();
    });

    tearDown(() async {
      app.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await db.close();
    });

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 400 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(done(), isTrue);
    }

    RadioConnectionState state() => app.read(connectionProvider);
    Future<String> saved() async =>
        (jsonDecode(
              (await store.setting(ConnectionController.lastRadioSetting))!,
            ) as Map<String, Object?>)['radioKey']!
            as String;

    test('another radio in its place is not taken for it', () async {
      await app.read(connectionProvider.notifier).connect(usb);
      await until(() => state() is Connected);
      connector.shelf['usb'] = ridge;
      camp.drop();
      await until(
        () => switch (state()) {
          Reconnecting(:final error?) => error == UsbProblem.other.text,
          _ => false,
        },
      );
      expect(await saved(), camp.hexKey);
      expect(await store.radio(ridge.hexKey), isNull);

      // The right one is taken again.
      connector.shelf['usb'] = camp;
      await until(() => state() is Connected);

      // And choosing the other one works.
      connector.shelf['usb'] = ridge;
      await app.read(connectionProvider.notifier).disconnect();
      await app.read(connectionProvider.notifier).connect(usb);
      await until(() => state() is Connected);
      expect(await saved(), ridge.hexKey);
    });

    test('a radio given another identity is still the same one', () async {
      await app.read(connectionProvider.notifier).connect(usb);
      await until(() => state() is Connected);
      // It says who it is now as soon as it has the new identity.
      camp.radio.key = ridge.key;
      await app
          .read(connectionProvider.notifier)
          .importIdentityKey(List.filled(64, 1));
      // Also after the app was closed.
      app.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      connector.shelf['usb'] = ridge;
      launch();
      await until(() => state() is Connected);
      expect(await saved(), ridge.hexKey);
    });

    test('also once another radio was put in use', () async {
      bool usbConnected() => app
          .read(otherRadiosProvider)
          .any((r) => r.target is UsbTarget && r.connected);
      await app.read(connectionProvider.notifier).connect(usb);
      await until(() => state() is Connected);
      expect(
        app
            .read(radiosProvider)
            .add(const BleTarget(deviceId: 'ble', label: 'Lake')),
        isNull,
      );
      await until(() => app.read(otherRadiosProvider).any((r) => r.connected));
      camp.radio.key = ridge.key;
      await app
          .read(connectionProvider.notifier)
          .importIdentityKey(List.filled(64, 1));
      final [other] = app.read(otherRadiosProvider);
      expect(await app.read(radiosProvider).use(other.id), isNull);

      // It starts again with its new identity.
      connector.shelf['usb'] = ridge;
      // Also after the app was closed.
      app.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      launch();
      await until(() => state() is Connected && usbConnected());
      expect(app.read(otherRadiosProvider).map((r) => r.radioKey), [
        ridge.hexKey,
      ]);
    });

    test('also when it is put in use again before it is back', () async {
      const ble = BleTarget(deviceId: 'ble', label: 'Lake');
      await app.read(connectionProvider.notifier).connect(usb);
      await until(() => state() is Connected);
      expect(app.read(radiosProvider).add(ble), isNull);
      await until(() => app.read(otherRadiosProvider).any((r) => r.connected));
      camp.radio.key = ridge.key;
      await app
          .read(connectionProvider.notifier)
          .importIdentityKey(List.filled(64, 1));
      final radios = app.read(radiosProvider);
      expect(await radios.use(app.read(otherRadiosProvider).single.id), isNull);
      connector.shelf.remove('usb');
      camp.drop();
      await until(
        () => app.read(otherRadiosProvider).every((r) => !r.connected),
      );
      expect(await radios.use(app.read(otherRadiosProvider).single.id), isNull);
      connector.shelf['usb'] = ridge;
      await until(
        () => switch (state()) {
          Connected(:final target) => target is UsbTarget,
          _ => false,
        },
      );
      expect(await saved(), ridge.hexKey);
    });

    test('nor beside the radio in use', () async {
      await app
          .read(connectionProvider.notifier)
          .connect(const BleTarget(deviceId: 'ble', label: 'Lake'));
      await until(() => state() is Connected);
      expect(app.read(radiosProvider).add(usb), isNull);
      await until(() => app.read(otherRadiosProvider).any((r) => r.connected));
      connector.shelf['usb'] = ridge;
      camp.drop();
      await until(() => ridge.tries > 1);
      final [other] = app.read(otherRadiosProvider);
      expect(other.radioKey, camp.hexKey);
      expect(other.connected, isFalse);
      expect(await store.radio(ridge.hexKey), isNull);
    });
  });
}
