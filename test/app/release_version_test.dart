// Which of two versions is newer.
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/release_version.dart';

ReleaseVersion v(String text, {int? build}) =>
    ReleaseVersion.parse(text, build: build)!;

void main() {
  test('reads names, and refuses what isn’t one', () {
    expect(v('v0.1.0-test.59').stageNumber, 59);
    expect(v('1.2').patch, 0);
    expect(v('1.2.3+80').build, 80);
    for (final bad in ['', 'latest', 'v1', '1.2.3.4', '1.2.3 beta', 'x1.2.3']) {
      expect(ReleaseVersion.parse(bad), isNull, reason: bad);
    }
  });

  test('numbers count as numbers, not as text', () {
    expect(v('0.1.0-test.100') > v('0.1.0-test.59'), isTrue);
    expect(v('0.10.0') > v('0.9.9'), isTrue);
    expect(v('1.0.0') > v('1.0.0'), isFalse);
  });

  test('a full release is newer than its test versions', () {
    final rising = [
      '1.0.0-dev.9',
      '1.0.0-test.9',
      '1.0.0-alpha.1',
      '1.0.0-beta.1',
      '1.0.0-rc.1',
      '1.0.0',
      '1.0.1-test.1',
    ];
    for (var i = 1; i < rising.length; i++) {
      expect(v(rising[i]) > v(rising[i - 1]), isTrue, reason: rising[i]);
      expect(v(rising[i - 1]) > v(rising[i]), isFalse, reason: rising[i]);
    }
  });

  test('a build made by hand goes by its build number', () {
    final mine = v('0.1.0', build: 58);
    expect(v('v0.1.0-test.59') > mine, isTrue);
    expect(v('v0.1.0-test.58') > mine, isFalse);
    expect(v('v0.1.0-test.57') > mine, isFalse);
    expect(mine > v('v0.1.0-test.57'), isTrue);
    expect(v('0.2.0') > mine, isTrue);
  });

  test('build numbers settle two builds of one version', () {
    expect(v('1.0.0+81') > v('1.0.0+80'), isTrue);
  });

  test('firmware names can have anything after the numbers', () {
    expect(ReleaseVersion.parseFirmware('v1.18.0-8f2a1c3'), v('1.18.0'));
    expect(ReleaseVersion.parseFirmware('1.9 (custom)'), v('1.9.0'));
    expect(ReleaseVersion.parseFirmware('custom'), isNull);
    expect(ReleaseVersion.parseFirmware(null), isNull);
  });
}
