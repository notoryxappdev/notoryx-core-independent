import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/coverage_report.dart';
import 'package:notoryx_core/app/coverage_share.dart';

void main() {
  final key = CoverageKey.fromSeed(
    Uint8List.fromList(List.generate(32, (i) => i + 1)),
  );
  final now = DateTime.utc(2026, 12, 30, 12);

  CoverageLog log({bool hideEnds = false, List<String>? cells}) {
    final log = CoverageLog();
    var at = now.subtract(const Duration(hours: 5));
    for (final cell in cells ?? const ['8844d98061fffff', '8844d98139fffff']) {
      log.hear(
        cell: cell,
        at: at,
        session: 1,
        hideEnds: hideEnds,
        snr: 4.25,
        rssi: -88,
        repeater: 'a1b2',
      );
      at = at.add(const Duration(minutes: 20));
    }
    return log;
  }

  String report([CoverageLog? from]) =>
      makeCoverageReport((from ?? log()).reportable, key: key, created: now);

  /// The report with [change] made to it, whole signature left as it was.
  CoverageReportCheck changed(void Function(Map<String, Object?> r) change) {
    final r = jsonDecode(report()) as Map<String, Object?>;
    change(r);
    return checkCoverageReport(jsonEncode(r), now).check!;
  }

  Map<String, Object?> cell(Map<String, Object?> r, int i) =>
      (r['cells']! as List)[i] as Map<String, Object?>;

  /// Signs a cell again, as someone inventing readings with their own key.
  void resign(Map<String, Object?> c) =>
      c['sig'] = key.sign(cellSigningBytes(c));

  test('a report checks out, on any phone', () {
    final check = checkCoverageReport(report(), now).check!;
    expect(check.accepted, 2);
    expect(check.rejected, isEmpty);
    expect(check.whole, isTrue);
    expect(check.publicKey, key.publicBase64);
    expect(check.created, now);
  });

  test('a changed reading is turned down', () {
    final check = changed((r) => cell(r, 0)['count'] = 99);
    expect(check.accepted, 1);
    expect(check.rejected, {CoverageRejection.signature: 1});
    expect(check.whole, isFalse);
  });

  test('a reading left out or a new date breaks the whole signature', () {
    var check = changed((r) => (r['cells']! as List).removeLast());
    expect(check.accepted, 1);
    expect(check.whole, isFalse);
    check = changed((r) => r['created'] = '2026-12-30T13:00:00.000Z');
    expect(check.accepted, 2);
    expect(check.whole, isFalse);
  });

  test('without a whole signature only the readings are vouched for', () {
    final check = changed((r) => r.remove('sig'));
    expect(check.accepted, 2);
    expect(check.whole, isNull);
  });

  test('each impossible reading is counted by its reason', () {
    CoverageRejection only(void Function(Map<String, Object?> c) change) {
      final check = changed((r) {
        final c = cell(r, 0);
        change(c);
        resign(c);
      });
      expect(check.accepted, 1);
      return check.rejected.keys.single;
    }

    expect(only((c) => c['best_snr'] = 80), CoverageRejection.signal);
    expect(only((c) => c['best_rssi'] = 5), CoverageRejection.signal);
    expect(only((c) => c['count'] = 0), CoverageRejection.count);
    expect(
      only((c) => c['time'] = '2027-01-30T13:00:00.000Z'),
      CoverageRejection.time,
    );
    expect(only((c) => c['cell'] = 'nowhere'), CoverageRejection.unreadable);
    expect(only((c) => c['repeaters'] = 'x'), CoverageRejection.unreadable);
  });

  test('a repeated reading counts once', () {
    final check = changed((r) {
      final cells = r['cells']! as List;
      cells.add(cells.first);
    });
    expect(check.accepted, 2);
    expect(check.rejected, {CoverageRejection.repeated: 1});
  });

  test('a report from the future is not believed', () {
    final check = checkCoverageReport(
      report(),
      now.subtract(const Duration(days: 1)),
    ).check!;
    expect(check.accepted, 0);
    expect(check.rejected, {CoverageRejection.time: 2});
  });

  test('other text is not a report', () {
    CoverageReportProblem? problem(String text) =>
        checkCoverageReport(text, now).problem;
    for (final text in ['', 'hello', '[]', '{}', '{"cells":[]}']) {
      expect(problem(text), CoverageReportProblem.notReport, reason: text);
    }
    expect(
      problem(' ' * (coverageReportMaxLength + 1)),
      CoverageReportProblem.tooBig,
    );
    final r = jsonDecode(report()) as Map<String, Object?>..remove('key');
    expect(problem(jsonEncode(r)), CoverageReportProblem.noKey);
  });

  test('hidden starts and ends stay out', () {
    final cells = [for (var i = 0; i < 6; i++) '8844d9806${i}fffff'];
    final l = log(hideEnds: true, cells: cells);
    List<Object?> inReport() => [
      for (final c in (jsonDecode(report(l)) as Map)['cells'] as List)
        (c as Map)['cell'],
    ];
    expect(inReport(), cells.sublist(2, 4));
    l.closeSession(1);
    expect(inReport(), cells.sublist(2, 4));
  });

  test('a fingerprint is short and in groups', () {
    expect(
      coverageFingerprint(base64.encode(List.generate(32, (i) => i))),
      '0001 0203 0405 0607',
    );
  });
}
