// The small XML reader: what it understands, and that nothing breaks it.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/mini_xml.dart';

void main() {
  test('reads elements, attributes and text', () {
    final doc = parseXml(
      '<?xml version="1.0"?>\n'
      '<root a="1" b=\'two\'><item id="x">Hello</item><item/>tail</root>',
    );
    final root = doc.children.single;
    expect(root.name, 'root');
    expect(root.attributes, {'a': '1', 'b': 'two'});
    expect(root.text, 'tail');
    expect(root.children.length, 2);
    expect(root.child('item')!.text, 'Hello');
    expect(root.child('item')!.attributes['id'], 'x');
    expect(root.childrenNamed('item').last.children, isEmpty);
    expect(root.childText('missing'), isNull);
  });

  test('drops prefixes and case from names', () {
    final doc = parseXml(
      '<gpx:GPX xmlns:gpx="u"><gpx:wpt gpx:LAT="1"/></gpx:GPX>',
    );
    final root = doc.children.single;
    expect(root.name, 'gpx');
    expect(root.children.single.name, 'wpt');
    expect(root.children.single.attributes['lat'], '1');
  });

  test('decodes named and numbered entities, in text and attributes', () {
    final doc = parseXml(
      '<a t="&quot;x&quot; &amp; &apos;y&apos;">'
      '&lt;b&gt; &amp;amp; caf&#233; &#x1F600; &unknown; &#0; &#xD800;</a>',
    );
    final a = doc.children.single;
    expect(a.attributes['t'], '"x" & \'y\'');
    expect(a.text, '<b> &amp; café 😀 &unknown; \u{FFFD} \u{FFFD}');
  });

  test('keeps CDATA as it is and skips comments and the DOCTYPE', () {
    final doc = parseXml(
      '<!DOCTYPE a [ <!ENTITY x "y"> ]>'
      '<a><!-- <b>no</b> -->one<![CDATA[ <two> &amp; ]]>three</a>',
    );
    final a = doc.children.single;
    expect(a.children, isEmpty);
    expect(a.text, 'one <two> &amp; three');
  });

  test('a > inside a quoted attribute does not end the tag', () {
    final doc = parseXml('<a note="1 > 0" other=bare>x</a>');
    expect(doc.children.single.attributes, {'note': '1 > 0', 'other': 'bare'});
    expect(doc.children.single.text, 'x');
  });

  test('copes with tags that are never closed or closed twice', () {
    final doc = parseXml('<a><b><c>deep</a></zzz><d/>');
    expect(doc.children.map((n) => n.name), ['a', 'd']);
    expect(doc.children.first.descendants.map((n) => n.name), ['b', 'c']);
    expect(parseXml('<a><b').children.single.name, 'a');
    expect(parseXml('<a x="unfinished').children, isEmpty);
    expect(parseXml('<!-- never ends').children, isEmpty);
    expect(parseXml('<![CDATA[ never ends').text, 'never ends');
    expect(parseXml('').children, isEmpty);
    expect(parseXml('< >< / ><=>').children, isEmpty);
  });

  test('walks a very deep file without running out of stack', () {
    const depth = 200000;
    final doc = parseXml('${'<a>' * depth}x${'</a>' * depth}');
    expect(doc.descendants.length, depth);
  });

  test('escapes text so it reads back the same', () {
    const text = 'Tom & "Jerry" <b> it\'s > \u{1F600}\nline\ttab';
    final doc = parseXml('<a t="${escapeXml(text)}">${escapeXml(text)}</a>');
    expect(doc.children.single.text, text);
    expect(doc.children.single.attributes['t'], text);
    // Characters XML has no way to carry are dropped.
    expect(escapeXml('a\u0000b\u0008c\uFFFEd'), 'abcd');
  });

  test('random and mangled input never throws', () {
    final random = Random(7);
    const pieces = [
      '<', '>', '/', '</', '/>', '<!--', '-->', '<![CDATA[', ']]>', '<?', '?>',
      '<!DOCTYPE', '[', ']', '"', "'", '=', '&', '&#', '&#x', ';', '&amp;',
      'a', 'gpx:wpt', ' ', '\n', 'lat', '12.5', '\u0000', '😀', ':', //
    ];
    for (var round = 0; round < 3000; round++) {
      final text = [
        for (var i = random.nextInt(40); i > 0; i--)
          pieces[random.nextInt(pieces.length)],
      ].join();
      final doc = parseXml(text);
      // Reading everything back must work too.
      for (final node in doc.descendants) {
        node.text;
        node.attributes.length;
      }
    }
  });

  test('end tags that match nothing cost nothing, however many', () {
    // About 1 MB: elements left open, then end tags for none of them.
    final clock = Stopwatch()..start();
    final doc = parseXml('<r>${'<a>' * 150} ${'</b>' * 250000}');
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
    expect(doc.descendants.length, 151);

    // And with far more left open than the depth that is kept.
    clock.reset();
    final deep = parseXml('${'<a>' * 160000}${'</b>' * 130000}');
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
    expect(deep.descendants.length, 160000);
  });

  test('elements deeper than the limit are kept, side by side', () {
    final doc = parseXml('${'<a>' * (xmlMaxDepth + 50)}<leaf/>');
    var depth = 0;
    var node = doc;
    while (node.children.isNotEmpty) {
      node = node.children.first;
      depth++;
    }
    expect(depth, xmlMaxDepth + 1);
    expect(doc.descendants.length, xmlMaxDepth + 51);
    expect(doc.descendants.where((n) => n.name == 'leaf'), hasLength(1));
  });

  test('a file with too many elements is cut short and says so', () {
    final doc = parseXml('<r>${'<a/>' * 50}</r>', maxNodes: 20);
    expect(doc.cutShort, isTrue);
    expect(doc.descendants.length, 20);
    expect(parseXml('<r>${'<a/>' * 50}</r>').cutShort, isFalse);
    // The real limit, with a file of about 1.3 MB.
    final big = parseXml('<a/>' * (xmlMaxNodes + 10));
    expect(big.cutShort, isTrue);
    expect(big.children.length, xmlMaxNodes);
  });
}
