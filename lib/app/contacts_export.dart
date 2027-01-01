/// Saving the radio's contacts to a file: GPX for maps, CSV for
/// spreadsheets.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'language.dart';
import '../data/data.dart';
import '../radio/radio.dart';
import 'csv.dart';
import 'mesh_links.dart';
import 'mini_xml.dart';
import 'path_walk.dart' show usablePosition;

/// Which contacts go in the file.
enum ExportWho {
  relays('repeaters'),
  people('companions'),
  all('contacts');

  const ExportWho(this.fileName);

  final String fileName;

  bool takes(Contact c) {
    final relay =
        c.type == NodeType.repeater.value || c.type == NodeType.room.value;
    return switch (this) {
      relays => relay,
      people => c.type == NodeType.chat.value,
      all => true,
    };
  }
}

/// The kinds of file.
enum ExportFormat { gpx, csv }

String _kind(int type) => switch (NodeType.fromByte(type)) {
  NodeType.chat => 'companion',
  NodeType.repeater => 'repeater',
  NodeType.room => 'room',
  NodeType.sensor => 'sensor',
  NodeType.none || NodeType.unknown => 'unknown',
};

/// When [c] last advertised, by its own clock, or null when it never did or
/// the clock is nonsense.
String? _time(Contact c) {
  if (c.lastAdvert <= 0) return null;
  return DateTime.fromMillisecondsSinceEpoch(
    c.lastAdvert * 1000,
    isUtc: true,
  ).toIso8601String();
}

/// The link that adds [c] elsewhere: its own signed card when [cards] has
/// it, by public key, or a plain contact link.
String _link(Contact c, Map<String, Uint8List> cards) =>
    switch (cards[c.publicKey]) {
      final card? => AdvertLink(card).url,
      null => ContactLink(
        name: c.name,
        publicKey: PublicKey.fromHex(c.publicKey),
        type: NodeType.fromByte(c.type),
      ).url,
    };

/// The contacts among [contacts] that a file of [format] can hold. GPX is
/// made of places, so those without one are left out.
List<Contact> exportable(
  List<Contact> contacts,
  ExportWho who,
  ExportFormat format,
) => [
  for (final c in contacts)
    if (who.takes(c) &&
        (format == ExportFormat.csv ||
            usablePosition(c.latitude, c.longitude) != null))
      c,
]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

/// [contacts] as GPX 1.1 waypoints.
String contactsGpx(
  List<Contact> contacts, {
  Map<String, Uint8List> cards = const {},
}) {
  final out = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln(
      '<gpx version="1.1" creator="NOTORYX Independent" '
      'xmlns="http://www.topografix.com/GPX/1/1" '
      'xmlns:nx="urn:notoryx:contacts:1">',
    );
  for (final c in contacts) {
    final at = usablePosition(c.latitude, c.longitude);
    if (at == null) continue;
    out.writeln(
      '  <wpt lat="${at.latitude.toStringAsFixed(6)}" '
      'lon="${at.longitude.toStringAsFixed(6)}">',
    );
    if (_time(c) case final time?) out.writeln('    <time>$time</time>');
    out
      ..writeln('    <name>${escapeXml(c.name)}</name>')
      ..writeln('    <desc>${escapeXml(c.publicKey)}</desc>')
      ..writeln('    <type>${_kind(c.type)}</type>')
      ..writeln('    <extensions>')
      ..writeln('      <nx:publicKey>${escapeXml(c.publicKey)}</nx:publicKey>')
      ..writeln('      <nx:card>${escapeXml(_link(c, cards))}</nx:card>')
      ..writeln('    </extensions>')
      ..writeln('  </wpt>');
  }
  out.writeln('</gpx>');
  return out.toString();
}

/// [contacts] as CSV with a header.
String contactsCsv(
  List<Contact> contacts, {
  Map<String, Uint8List> cards = const {},
}) {
  final out = StringBuffer(
    'name,type,public_key,latitude,longitude,last_advert_utc,link\r\n',
  );
  for (final c in contacts) {
    final at = usablePosition(c.latitude, c.longitude);
    out
      ..write(csvCell(c.name))
      // Numbers this app wrote itself may start with a minus.
      ..write(',${_kind(c.type)},${csvCell(c.publicKey)}')
      ..write(',${at?.latitude.toStringAsFixed(6) ?? ''}')
      ..write(',${at?.longitude.toStringAsFixed(6) ?? ''}')
      ..write(',${_time(c) ?? ''},${csvCell(_link(c, cards))}\r\n');
  }
  return out.toString();
}

/// The file for [contacts] as bytes.
Uint8List contactsFile(
  ExportFormat format,
  List<Contact> contacts, {
  Map<String, Uint8List> cards = const {},
}) => utf8.encode(switch (format) {
  ExportFormat.gpx => contactsGpx(contacts, cards: cards),
  ExportFormat.csv => contactsCsv(contacts, cards: cards),
});

/// Saves a contacts file. Gives whether it was saved. Tests replace this.
final contactsFileSaverProvider =
    Provider<Future<bool> Function(String name, Uint8List bytes)>(
      (ref) =>
          (name, bytes) async =>
              await FilePicker.saveFile(
                fileName: name,
                bytes: bytes,
                dialogTitle: ref.read(appL10nProvider).pdevSaveFile,
              ) !=
              null,
    );
