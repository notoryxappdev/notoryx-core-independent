/// Telling USB devices apart by what they are instead of by where they are
/// plugged in, which changes each time.
library;

import 'package:flutter/foundation.dart';

/// A USB device's maker and product numbers, and its serial number when it
/// has one the system lets this app read.
@immutable
final class UsbIdentity {
  const UsbIdentity({required this.maker, required this.product, this.serial});

  final int maker;
  final int product;
  final String? serial;

  /// Null when [json] holds none, as in what was saved before.
  static UsbIdentity? fromJson(Map<String, Object?> json) => switch ((
    json['maker'],
    json['product'],
    json['serial'],
  )) {
    (final int maker, final int product, final Object? serial) => UsbIdentity(
      maker: maker,
      product: product,
      serial: serial is String ? serial : null,
    ),
    _ => null,
  };

  Map<String, Object?> toJson() => {
    'maker': maker,
    'product': product,
    'serial': ?serial,
  };

  bool sameKind(UsbIdentity other) =>
      maker == other.maker && product == other.product;

  @override
  bool operator ==(Object other) =>
      other is UsbIdentity && sameKind(other) && serial == other.serial;

  @override
  int get hashCode => Object.hash(maker, product, serial);

  @override
  String toString() => '$maker:$product:${serial ?? '?'}';
}

/// Whether [now], read once a device was opened, says for sure that it isn't
/// the one remembered as [wanted].
bool isAnotherUsb(UsbIdentity? wanted, UsbIdentity? now) =>
    wanted?.serial != null && now?.serial != null && wanted != now;

/// Where a device is, and what it is when that is known.
typedef UsbPlace = ({String id, UsbIdentity? identity});

/// Which of [there] is the device that was remembered as [wanted], or null
/// when it isn't there or can't be told for sure.
///
/// A device without a known identity is found by its place alone, as it was
/// saved before. Two of the same make are only told apart by serial number,
/// or by still being in the same place: a wrong guess would open another
/// radio.
int? findUsb(List<UsbPlace> there, UsbPlace wanted) {
  int? only(Iterable<int> found) {
    if (found.length == 1) return found.single;
    return found.where((i) => there[i].id == wanted.id).firstOrNull;
  }

  final all = [for (var i = 0; i < there.length; i++) i];
  final identity = wanted.identity;
  if (identity == null) {
    return all.where((i) => there[i].id == wanted.id).firstOrNull;
  }
  final same = all.where((i) => there[i].identity?.sameKind(identity) ?? false);
  if (same.isEmpty) {
    // The system may not say now what it is.
    return all
        .where((i) => there[i].id == wanted.id && there[i].identity == null)
        .firstOrNull;
  }
  if (identity.serial == null) return only(same);
  final exact = same.where((i) => there[i].identity!.serial == identity.serial);
  if (exact.isNotEmpty) return only(exact);
  // Android tells the serial number only once the person allowed the device.
  return only(same.where((i) => there[i].identity!.serial == null));
}

/// What macOS' `ioreg -r -c IOUSBHostDevice -l -w 0` says about serial
/// ports: the USB device behind each, by the port's path.
Map<String, UsbIdentity> usbIdentitiesFromIoreg(String text) {
  final found = <String, UsbIdentity>{};
  int? maker, product;
  String? serial;
  var inDevice = false;
  for (final line in text.split('\n')) {
    if (line.contains('+-o ')) {
      // A device comes before everything that belongs to it.
      inDevice = line.contains('<class IOUSBHostDevice,');
      if (inDevice) maker = product = serial = null;
      continue;
    }
    final value = RegExp(r'^[ |]*"([^"]+)" = (?:"(.*)"|(\d+))$')
        .firstMatch(line.trimRight());
    if (value == null) continue;
    final text = value[2], number = int.tryParse(value[3] ?? '');
    switch (value[1]) {
      case 'idVendor' when inDevice:
        maker = number;
      case 'idProduct' when inDevice:
        product = number;
      case 'USB Serial Number' when inDevice:
        serial = text;
      case 'IOCalloutDevice' when text != null:
        if (maker != null && product != null) {
          found[text] = UsbIdentity(
            maker: maker,
            product: product,
            serial: serial,
          );
        }
    }
  }
  return found;
}
