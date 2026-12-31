/// A small, forgiving XML reader: enough for GPX and KML files, and safe to
/// run on broken or hostile text. It never throws.
library;

/// One element. Names are lower case with any prefix removed, so `gpx:wpt`
/// and `Wpt` are both `wpt`.
final class XmlNode {
  XmlNode(this.name, [Map<String, String>? attributes])
    : attributes = attributes ?? {};

  final String name;

  /// Attribute values by lower case name, without prefixes.
  final Map<String, String> attributes;
  final List<XmlNode> children = [];
  final StringBuffer _text = StringBuffer();

  /// The text directly inside this element, trimmed.
  String get text => _text.toString().trim();

  /// The first child called [name], or null.
  XmlNode? child(String name) {
    for (final c in children) {
      if (c.name == name) return c;
    }
    return null;
  }

  /// The children called [name].
  Iterable<XmlNode> childrenNamed(String name) =>
      children.where((c) => c.name == name);

  /// The text of the first child called [name], or null when there is none
  /// or it's empty.
  String? childText(String name) {
    final text = child(name)?.text;
    return text == null || text.isEmpty ? null : text;
  }

  /// Every element below this one, parents before their children. Walks
  /// without recursion, so very deep files are fine.
  Iterable<XmlNode> get descendants sync* {
    final waiting = [...children.reversed];
    while (waiting.isNotEmpty) {
      final node = waiting.removeLast();
      yield node;
      for (var i = node.children.length - 1; i >= 0; i--) {
        waiting.add(node.children[i]);
      }
    }
  }
}

/// Reads [source] and returns a nameless node holding the top elements.
/// Anything that can't be understood is skipped.
XmlNode parseXml(String source) {
  final document = XmlNode('');
  final open = <XmlNode>[document];
  final length = source.length;
  var i = 0;
  while (i < length) {
    final tag = source.indexOf('<', i);
    if (tag < 0) {
      open.last._text.write(decodeXmlText(source.substring(i)));
      break;
    }
    if (tag > i) open.last._text.write(decodeXmlText(source.substring(i, tag)));
    if (source.startsWith('<!--', tag)) {
      final end = source.indexOf('-->', tag + 4);
      i = end < 0 ? length : end + 3;
    } else if (source.startsWith('<![CDATA[', tag)) {
      final end = source.indexOf(']]>', tag + 9);
      open.last._text.write(source.substring(tag + 9, end < 0 ? length : end));
      i = end < 0 ? length : end + 3;
    } else if (source.startsWith('<?', tag)) {
      final end = source.indexOf('?>', tag + 2);
      i = end < 0 ? length : end + 2;
    } else if (source.startsWith('<!', tag)) {
      // A DOCTYPE, which may hold its own bracketed part.
      var end = source.indexOf('>', tag + 2);
      final bracket = source.indexOf('[', tag + 2);
      if (end >= 0 && bracket >= 0 && bracket < end) {
        final close = source.indexOf(']', bracket);
        end = close < 0 ? -1 : source.indexOf('>', close);
      }
      i = end < 0 ? length : end + 1;
    } else if (source.startsWith('</', tag)) {
      final end = source.indexOf('>', tag + 2);
      if (end < 0) break;
      final name = _localName(source.substring(tag + 2, end).trim());
      // Close back to the element of that name; a stray end tag is ignored.
      for (var depth = open.length - 1; depth > 0; depth--) {
        if (open[depth].name == name) {
          open.length = depth;
          break;
        }
      }
      i = end + 1;
    } else {
      final end = _tagEnd(source, tag + 1);
      if (end < 0) break;
      var inside = source.substring(tag + 1, end);
      final selfClosing = inside.endsWith('/');
      if (selfClosing) inside = inside.substring(0, inside.length - 1);
      final node = _element(inside);
      if (node != null) {
        open.last.children.add(node);
        if (!selfClosing) open.add(node);
      }
      i = end + 1;
    }
  }
  return document;
}

/// Where the tag that starts at [from] ends: the first `>` outside quotes.
int _tagEnd(String source, int from) {
  int? quote;
  for (var i = from; i < source.length; i++) {
    final c = source.codeUnitAt(i);
    if (quote != null) {
      if (c == quote) quote = null;
    } else if (c == 0x22 || c == 0x27) {
      quote = c;
    } else if (c == 0x3E) {
      return i;
    }
  }
  return -1;
}

bool _isSpace(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;

/// Whether a name can begin with [c]: a letter, an underscore, or anything
/// outside ASCII.
bool _startsName(int c) =>
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0x41 && c <= 0x5A) ||
    c == 0x5F ||
    c > 0x7F;

String _localName(String name) =>
    name.substring(name.lastIndexOf(':') + 1).toLowerCase();

/// The element described by the [inside] of a start tag, or null when it
/// has no name.
XmlNode? _element(String inside) {
  final length = inside.length;
  var i = 0;
  while (i < length && !_isSpace(inside.codeUnitAt(i))) {
    i++;
  }
  final name = _localName(inside.substring(0, i));
  if (name.isEmpty || !_startsName(name.codeUnitAt(0))) return null;
  final node = XmlNode(name);
  while (i < length) {
    while (i < length && _isSpace(inside.codeUnitAt(i))) {
      i++;
    }
    final start = i;
    while (i < length &&
        !_isSpace(inside.codeUnitAt(i)) &&
        inside.codeUnitAt(i) != 0x3D) {
      i++;
    }
    final key = _localName(inside.substring(start, i));
    while (i < length && _isSpace(inside.codeUnitAt(i))) {
      i++;
    }
    if (i >= length || inside.codeUnitAt(i) != 0x3D) {
      // An attribute with no value; skip it.
      if (i == start) i++;
      continue;
    }
    i++;
    while (i < length && _isSpace(inside.codeUnitAt(i))) {
      i++;
    }
    if (i >= length) break;
    final quote = inside.codeUnitAt(i);
    String value;
    if (quote == 0x22 || quote == 0x27) {
      final close = inside.indexOf(String.fromCharCode(quote), i + 1);
      value = inside.substring(i + 1, close < 0 ? length : close);
      i = close < 0 ? length : close + 1;
    } else {
      final from = i;
      while (i < length && !_isSpace(inside.codeUnitAt(i))) {
        i++;
      }
      value = inside.substring(from, i);
    }
    if (key.isNotEmpty) node.attributes[key] = decodeXmlText(value);
  }
  return node;
}

final _entity = RegExp(r'&(#[xX]?[0-9a-fA-F]{1,8}|[a-zA-Z]{2,8});');

const _named = {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'"};

/// [text] with `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;` and numbered
/// entities such as `&#233;` or `&#xE9;` turned into their characters.
/// Unknown ones are left as they are.
String decodeXmlText(String text) {
  if (!text.contains('&')) return text;
  return text.replaceAllMapped(_entity, (m) {
    final body = m[1]!;
    if (!body.startsWith('#')) return _named[body] ?? m[0]!;
    final hex = body.length > 1 && (body[1] == 'x' || body[1] == 'X');
    final code = int.tryParse(
      body.substring(hex ? 2 : 1),
      radix: hex ? 16 : 10,
    );
    if (code == null ||
        code == 0 ||
        code > 0x10FFFF ||
        (code >= 0xD800 && code <= 0xDFFF)) {
      return '\u{FFFD}';
    }
    return String.fromCharCode(code);
  });
}

/// [text] made safe to put inside an XML element or attribute. Characters
/// XML doesn't allow at all are dropped.
String escapeXml(String text) {
  final out = StringBuffer();
  for (final rune in text.runes) {
    switch (rune) {
      case 0x26:
        out.write('&amp;');
      case 0x3C:
        out.write('&lt;');
      case 0x3E:
        out.write('&gt;');
      case 0x22:
        out.write('&quot;');
      case 0x27:
        out.write('&apos;');
      case 0x09 || 0x0A || 0x0D:
        out.writeCharCode(rune);
      case < 0x20 || 0xFFFE || 0xFFFF || (>= 0xD800 && <= 0xDFFF):
        break;
      default:
        out.writeCharCode(rune);
    }
  }
  return out.toString();
}
