// Places shared in a chat as `m:lat,lon|name|flags`, and every spot where
// such a message is shown as words.
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/chat_translation.dart';
import 'package:notoryx_core/app/gifs.dart' show previewText;
import 'package:notoryx_core/app/place_post.dart';
import 'package:notoryx_core/app/places.dart';
import 'package:notoryx_core/app/read_new.dart';
import 'package:notoryx_core/app/shared_items.dart';
import 'package:notoryx_core/l10n/l10n.dart';

void main() {
  const camp = LatLng(46.5, 8.25);

  test('a place is written with six decimals and read back', () {
    final text = placePostText(camp, 'Ridge camp');
    expect(text, 'm:46.500000,8.250000|Ridge camp|poi');
    final read = parsePlacePost(text)!;
    expect(read.at, camp);
    expect(read.label, 'Ridge camp');
    expect(read.tracked, isFalse);
  });

  test('a name can be empty, and can hold no separator', () {
    expect(placePostText(camp, ' '), 'm:46.500000,8.250000||poi');
    expect(parsePlacePost('m:46.5,8.25||')!.label, '');
    expect(placePostText(camp, 'a|b'), 'm:46.500000,8.250000|a/b|poi');
    expect(parsePlacePost('m:46.5,8.25|a|b|poi')!.label, 'a/b');
  });

  test('a tracked position is told from a place', () {
    expect(parsePlacePost('m:46.5,8.25|Sam|t')!.tracked, isTrue);
  });

  test('what is no real place is refused', () {
    for (final body in [
      'm:0,0|Nowhere|poi',
      'm:0.000000,0.000000|Nowhere|poi',
      'm:91,8|Too far|poi',
      'm:46,181|Too far|poi',
      'm:NaN,8|x|poi',
      'm:1e9,8|x|poi',
      'm:46.5|x|poi',
      'm:46.5,8.25',
      'hm:46.5,8.25|x|poi',
      'm:46.5,8.25|${'x' * 500}|poi',
    ]) {
      expect(parsePlacePost(body), isNull, reason: body);
    }
  });

  test('a name from a stranger is cut and tidied', () {
    final label = parsePlacePost('m:46.5,8.25|  a\u202e\n b${'c' * 90}|')!
        .label;
    expect(label.length, lessThanOrEqualTo(maxSharedPlaceName));
    expect(label, isNot(contains('\u202e')));
    expect(label, isNot(contains('\n')));
  });

  test('words for help are never left out', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    for (final body in [
      'm:46.5,8.25|Camp|SOS broken leg',
      'm:46.5,8.25|${'x' * 70} SOS|poi',
      'm:46.5,8.25|Sam|t SOS',
      'm:46.5,8.25|Sam|mayday at the lake',
    ]) {
      expect(helpInPlace(body), body);
      expect(previewText(body), body);
      expect(placeWrittenOut(body), body);
      expect(
        spokenBody(body, l10n).replaceAll(' ', ''),
        anyOf(contains('SOS'), contains('S.O.S'), contains('mayday')),
        reason: body,
      );
      expect(parsePlacePost(body), isNotNull);
    }
    expect(placeWords('m:46.5,8.25|a\u202e|SOS'), isNot(contains('\u202e')));
    expect(helpInPlace('m:46.5,8.25|Camp|poi'), isNull);
    expect(helpInPlace('SOS'), isNull);
  });

  test('it reads as words everywhere', () {
    const body = 'm:46.500000,8.250000|Ridge camp|poi';
    const bare = 'm:46.500000,8.250000||poi';
    expect(previewText(body), '📍 Ridge camp');
    expect(previewText(bare), '📍 46.50000,8.25000');
    expect(previewText('hello'), 'hello');
    expect(placeWrittenOut(body), '📍 46.50000,8.25000 Ridge camp');
    expect(placeWrittenOut('hello'), 'hello');
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(spokenBody(body, l10n), 'Shared a place: Ridge camp');
    expect(spokenBody(body, l10n), isNot(contains('46')));
    expect(sharedPosition(body), camp);
    expect(sharedPlaceName(body, 'Place'), 'Ridge camp');
    expect(
      worthTranslating('m:46.5,8.25|the old shelter above the lake|poi'),
      isNull,
    );
  });
}
