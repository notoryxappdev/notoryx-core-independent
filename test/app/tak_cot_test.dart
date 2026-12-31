import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/tak_cot.dart';
import 'package:notoryx_core/radio/radio.dart';

void main() {
  final now = DateTime.utc(2026, 12, 30, 9, 15, 30);
  final key = 'a1b2c3d4e5f60718${'00' * 24}';

  String event({
    String name = 'Ridge Relay',
    NodeType type = NodeType.repeater,
    double latitude = 46.5,
    double longitude = -7.25,
    String remarks = 'Repeater, heard 5 min ago',
  }) => cotEvent(
    nodeKey: key,
    name: name,
    type: type,
    latitude: latitude,
    longitude: longitude,
    now: now,
    remarks: remarks,
  );

  TakContact? read(String xml, {DateTime? at}) =>
      parseCotEvent(utf8.encode(xml), now: at ?? now);

  group('writing an event', () {
    test('has everything a TAK app needs, in the agreed form', () {
      expect(
        event(),
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<event version="2.0" uid="MESHCORE-a1b2c3d4e5f60718" '
        'type="a-f-G-I-U-T" time="2026-12-30T09:15:30.000Z" '
        'start="2026-12-30T09:15:30.000Z" stale="2026-12-30T09:18:30.000Z" '
        'how="m-g">'
        '<point lat="46.500000" lon="-7.250000" '
        'hae="9999999" ce="9999999" le="9999999"/>'
        '<detail><contact callsign="Ridge Relay"/>'
        '<remarks>Repeater, heard 5 min ago</remarks></detail>'
        '</event>',
      );
    });

    test('each kind of node has its type', () {
      expect(takType(NodeType.chat), 'a-f-G-U-C');
      expect(takType(NodeType.none), 'a-f-G-U-C');
      expect(takType(NodeType.unknown), 'a-f-G-U-C');
      expect(takType(NodeType.repeater), 'a-f-G-I-U-T');
      expect(takType(NodeType.room), 'a-f-G-I-B');
      expect(takType(NodeType.sensor), 'a-f-G-E-S');
    });

    test('the uid is the first 16 hex characters of the key', () {
      expect(takUid(key), 'MESHCORE-a1b2c3d4e5f60718');
      expect(takUid('abcd'), 'MESHCORE-abcd');
      expect(isOwnTakUid('MESHCORE-a1b2c3d4e5f60718'), isTrue);
      expect(isOwnTakUid('meshcore-ff'), isTrue);
      expect(isOwnTakUid('UNIT-ff'), isFalse);
    });

    test('times are UTC whatever the clock’s zone', () {
      final local = DateTime(2026, 12, 30, 9, 15, 30);
      final xml = cotEvent(
        nodeKey: key,
        name: 'x',
        type: NodeType.chat,
        latitude: 0,
        longitude: 0,
        now: local,
        remarks: '',
      );
      final time = local.toUtc().toIso8601String();
      expect(time, endsWith('Z'));
      expect(xml, contains('time="$time"'));
      expect(
        xml,
        contains(
          'stale="${local.toUtc().add(takStaleAfter).toIso8601String()}"',
        ),
      );
    });

    test('times carry no more than milliseconds', () {
      final xml = cotEvent(
        nodeKey: key,
        name: 'x',
        type: NodeType.chat,
        latitude: 0,
        longitude: 0,
        now: DateTime.utc(2026, 12, 30, 9, 15, 30, 123, 456),
        remarks: '',
      );
      expect(xml, contains('time="2026-12-30T09:15:30.123Z"'));
      expect(xml, contains('start="2026-12-30T09:15:30.123Z"'));
      expect(xml, contains('stale="2026-12-30T09:18:30.123Z"'));
    });

    test('names can’t break the XML', () {
      const name = 'Sam & "Kim" <base> it’s \'x\'\u0001';
      final xml = event(name: name, remarks: '</remarks><evil a="1"/>');
      expect(
        xml,
        contains(
          'callsign="Sam &amp; &quot;Kim&quot; &lt;base&gt; it’s '
          '&apos;x&apos;"',
        ),
      );
      expect(xml, isNot(contains('<evil')));
      // And it reads back as it was, minus what XML can't carry.
      expect(read(xml)!.callsign, name.replaceAll('\u0001', ''));
    });

    test('what is written reads back', () {
      final got = read(event())!;
      expect(got.uid, 'MESHCORE-a1b2c3d4e5f60718');
      expect(got.type, 'a-f-G-I-U-T');
      expect(got.latitude, 46.5);
      expect(got.longitude, -7.25);
      expect(got.callsign, 'Ridge Relay');
      expect(got.stale, now.add(takStaleAfter));
    });
  });

  group('the small XML reader', () {
    test('finds opening tags and their attributes', () {
      final tags = readXmlTags(
        '<?xml version="1.0"?><!-- <no a="1"> --><a x="1" y=\'two\'>'
        'text <![CDATA[<no/>]]><ns:b  z = "3"/></a><c/>',
      );
      expect([for (final t in tags) t.name], ['a', 'b', 'c']);
      expect(tags[0].attributes, {'x': '1', 'y': 'two'});
      expect(tags[1].attributes, {'z': '3'});
      expect(tags[2].attributes, isEmpty);
    });

    test('turns entities back, and leaves unknown ones alone', () {
      expect(
        xmlUnescape('&lt;a&gt; &amp;amp; &quot;q&quot; &apos; &#65;&#x42;'),
        '<a> &amp; "q" \' AB',
      );
      expect(
        xmlUnescape('&nbsp; &#0; &#xD800; &#99999999; &'),
        '&nbsp; &#0; &#xD800; &#99999999; &',
      );
    });

    test('gives up on broken tags without throwing', () {
      for (final xml in [
        '',
        '<',
        '<a',
        '<a b',
        '<a b=',
        '<a b="',
        '<a b="1',
        '<a b=1>',
        '<a =>',
        '<<<<a>>>>',
        '<a b="1"<c d="2">',
        '<!--',
        '<![CDATA[',
        '<?',
        '</',
      ]) {
        expect(() => readXmlTags(xml), returnsNormally, reason: xml);
      }
      expect(readXmlTags('<a b="1"<c d="2">').single.name, 'c');
      expect(readXmlTags('<a b c="1">').single.attributes, {'c': '1'});
    });

    test('stops after the tags it was told to read', () {
      expect(readXmlTags('<a/>' * 1000, maxTags: 10), hasLength(10));
    });
  });

  group('reading an event', () {
    const good =
        '<event version="2.0" uid="UNIT-12ab" type="a-f-G-U-C" '
        'time="2026-12-30T09:15:00Z" start="2026-12-30T09:15:00Z" '
        'stale="2026-12-30T09:20:00Z" how="h-e">'
        '<point lat="46.5" lon="7.25" hae="812.3" ce="9.9" le="9999999"/>'
        '<detail><contact endpoint="*:-1:stcp" callsign="Kim"/>'
        '<remarks>hello</remarks></detail></event>';

    test('takes the uid, type, place, callsign and stale time', () {
      final got = read(good)!;
      expect(got.uid, 'UNIT-12ab');
      expect(got.type, 'a-f-G-U-C');
      expect(got.latitude, 46.5);
      expect(got.longitude, 7.25);
      expect(got.callsign, 'Kim');
      expect(got.stale, DateTime.utc(2026, 12, 30, 9, 20));
    });

    test('does without a declaration, a callsign, a type or a stale time', () {
      final got = read(
        '<event uid="x1"><point lon="7.25" lat="46.5"/></event>',
      )!;
      expect(got.callsign, 'x1');
      expect(got.type, isEmpty);
      expect(got.stale, now.add(takStaleAfter));
    });

    test('drops what it can’t place or trust', () {
      for (final xml in [
        '',
        'not xml at all',
        '<point lat="1" lon="2"/>',
        '<event uid="x"></event>',
        '<event><point lat="1" lon="2"/></event>',
        '<event uid=""><point lat="1" lon="2"/></event>',
        '<event uid="x"><point lat="91" lon="2"/></event>',
        '<event uid="x"><point lat="1" lon="181"/></event>',
        '<event uid="x"><point lat="NaN" lon="2"/></event>',
        '<event uid="x"><point lat="Infinity" lon="2"/></event>',
        '<event uid="x"><point lat="north" lon="2"/></event>',
        '<event uid="x"><point lon="2"/></event>',
        // The point belongs to a second event.
        '<event uid="x"/><event uid="y"><point lat="1" lon="2"/></event>',
      ]) {
        expect(read(xml), isNull, reason: xml);
      }
    });

    test('drops one that is already stale', () {
      expect(read(good, at: DateTime.utc(2026, 12, 30, 9, 20)), isNull);
      expect(read(good, at: DateTime.utc(2026, 12, 30, 9, 19, 59)), isNotNull);
    });

    test('nothing stays valid for longer than an hour', () {
      expect(takLongestStale, const Duration(hours: 1));
      for (final stale in ['2999-01-01T00:00:00Z', '2026-12-31T09:00:00Z']) {
        final got = read(
          '<event uid="x" stale="$stale">'
          '<point lat="1" lon="2"/></event>',
        )!;
        expect(got.stale, now.add(const Duration(hours: 1)), reason: stale);
      }
    });

    test('a datagram over the size limit is not read', () {
      final padding = '<!--${'x' * takMaxDatagram}-->';
      expect(read('$padding$good'), isNull);
      expect(read('<!--${'x' * 100}-->$good'), isNotNull);
    });

    test('long and unprintable text is cut down', () {
      final got = read(
        '<event uid="${'u' * 500}" type="${'t' * 500}">'
        '<point lat="1" lon="2"/>'
        '<contact callsign="Kim&#10;&#7;${'c' * 500}"/></event>',
      )!;
      expect(got.uid, hasLength(128));
      expect(got.type, hasLength(32));
      expect(got.callsign, hasLength(64));
      expect(got.callsign, startsWith('Kim  c'));
    });

    test('bytes that aren’t text don’t throw', () {
      expect(parseCotEvent([0xFF, 0xFE, 0x00, 0x3C], now: now), isNull);
      expect(
        parseCotEvent([
          ...utf8.encode('<event uid="x'),
          0xFF,
          ...utf8.encode('"><point lat="1" lon="2"/></event>'),
        ], now: now),
        isNotNull,
      );
    });

    test('fuzz: random and damaged input never throws', () {
      final random = Random(4242);
      final seed = utf8.encode(good);
      const pieces = [
        '<',
        '>',
        '"',
        "'",
        '=',
        '/',
        '&',
        ';',
        '<!--',
        '-->',
        '<![CDATA[',
        ']]>',
        '<?',
        '?>',
        '<event ',
        'uid=',
        '<point ',
        'lat=',
        'lon=',
        'stale=',
        '&#x',
        '&#',
        ' ',
      ];
      for (var i = 0; i < 4000; i++) {
        final List<int> bytes;
        switch (i % 4) {
          case 0:
            // Pure noise.
            bytes = [
              for (var n = random.nextInt(300); n > 0; n--) random.nextInt(256),
            ];
          case 1:
            // A good event with a few bytes changed.
            bytes = [...seed];
            for (var n = 1 + random.nextInt(6); n > 0; n--) {
              bytes[random.nextInt(bytes.length)] = random.nextInt(256);
            }
          case 2:
            // A good event cut short, or with a piece taken out.
            final from = random.nextInt(seed.length);
            final to = from + random.nextInt(seed.length - from);
            bytes = random.nextBool()
                ? seed.sublist(0, from)
                : [...seed.sublist(0, from), ...seed.sublist(to)];
          default:
            // Markup thrown together.
            bytes = utf8.encode(
              [
                for (var n = random.nextInt(60); n > 0; n--)
                  random.nextInt(3) == 0
                      ? String.fromCharCode(32 + random.nextInt(95))
                      : pieces[random.nextInt(pieces.length)],
              ].join(),
            );
        }
        final got = parseCotEvent(bytes, now: now);
        if (got == null) continue;
        expect(got.uid, isNotEmpty);
        expect(got.uid.length, lessThanOrEqualTo(128));
        expect(got.latitude.abs(), lessThanOrEqualTo(90));
        expect(got.longitude.abs(), lessThanOrEqualTo(180));
        expect(got.stale.isAfter(now), isTrue);
        expect(got.stale.isAfter(now.add(takLongestStale)), isFalse);
      }
    });
  });
}
