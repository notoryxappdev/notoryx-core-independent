import 'dart:typed_data';
import 'dart:ui' show Locale;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/battery_watch.dart';
import 'package:notoryx_core/app/server_history.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/radio_frames.dart';

final _t0 = DateTime(2026, 11, 1, 12);

BatteryReading _r(Duration after, double volts) =>
    (at: _t0.add(after), volts: volts);

TelemetrySample _sample(int id, DateTime at, List<int> data) => TelemetrySample(
  id: id,
  radioKey: 'r',
  nodeKey: 'n',
  at: at.millisecondsSinceEpoch,
  data: Uint8List.fromList(data),
);

/// Cayenne LPP: [volts] on channel 1.
List<int> _lppVolts(double volts, {int channel = 1}) {
  final raw = (volts * 100).round();
  return [channel, 116, raw >> 8, raw & 0xFF];
}

ServerCheck _check(DateTime at, int mv) => (
  at: at,
  batteryMv: mv,
  rssi: -80,
  snr: 5,
  noiseFloor: -110,
  errors: 0,
  upSeconds: 10,
);

void main() {
  group('percent', () {
    test('is a straight line between empty and full for each chemistry', () {
      expect(batteryPercent(3.0), 0);
      expect(batteryPercent(4.2), 100);
      expect(batteryPercent(3.6), closeTo(50, 1e-9));
      expect(batteryPercent(4.35, chemistry: BatteryChemistry.lipoHv), 100);
      expect(
        batteryPercent(3.675, chemistry: BatteryChemistry.lipoHv),
        closeTo(50, 1e-9),
      );
      expect(
        batteryPercent(3.125, chemistry: BatteryChemistry.lifepo4),
        closeTo(50, 1e-9),
      );
      expect(
        batteryPercent(3.6, chemistry: BatteryChemistry.lipo),
        closeTo(50, 1e-9),
      );
    });

    test('stays within 0 and 100', () {
      expect(batteryPercent(2.0), 0);
      expect(batteryPercent(5.0), 100);
    });

    test('counts cells in series', () {
      expect(batteryPercent(7.2, cells: 2), closeTo(50, 1e-9));
      expect(batteryPercent(12.6, cells: 3), closeTo(100, 1e-9));
      expect(
        batteryPercent(10.4, chemistry: BatteryChemistry.lifepo4, cells: 4),
        closeTo(0, 1e-9),
      );
    });

    test('cells are suggested only above 5 V', () {
      expect(suggestBatteryCells(4.2), isNull);
      expect(suggestBatteryCells(5.0), isNull);
      expect(suggestBatteryCells(7.4), 2);
      expect(suggestBatteryCells(8.45), 2);
      expect(suggestBatteryCells(11.1), 3);
      expect(suggestBatteryCells(12.6), 3);
      expect(suggestBatteryCells(16.0), 4);
      expect(suggestBatteryCells(19.9), 4);
      expect(suggestBatteryCells(13.2, BatteryChemistry.lifepo4), 4);
    });
  });

  group('readings', () {
    final now = _t0.add(const Duration(days: 40));

    test('come from telemetry channel 1 and from status replies, in order', () {
      final readings = batteryReadings(
        samples: [
          _sample(1, now.subtract(const Duration(hours: 5)), _lppVolts(3.9)),
          // Another sensor's voltage is not the battery.
          _sample(
            2,
            now.subtract(const Duration(hours: 4)),
            _lppVolts(12, channel: 2),
          ),
          _sample(3, now.subtract(const Duration(hours: 1)), [
            1, 103, 0, 200, // temperature first
            ..._lppVolts(3.8),
          ]),
        ],
        checks: [_check(now.subtract(const Duration(hours: 3)), 3850)],
        now: now,
      );
      expect([for (final r in readings) r.volts], [3.9, 3.85, 3.8]);
    });

    test('values over 20 V or not above zero are left out', () {
      final readings = batteryReadings(
        samples: [
          _sample(1, now.subtract(const Duration(hours: 9)), _lppVolts(20.5)),
          _sample(2, now.subtract(const Duration(hours: 8)), _lppVolts(0)),
          _sample(3, now.subtract(const Duration(hours: 7)), _lppVolts(20)),
        ],
        checks: [
          _check(now.subtract(const Duration(hours: 6)), 0),
          _check(now.subtract(const Duration(hours: 5)), 25000),
        ],
        now: now,
      );
      expect([for (final r in readings) r.volts], [20.0]);
    });

    test('older than 30 days or cleared are left out', () {
      final readings = batteryReadings(
        samples: [
          _sample(1, now.subtract(const Duration(days: 31)), _lppVolts(4.1)),
          _sample(2, now.subtract(const Duration(days: 29)), _lppVolts(4.0)),
          _sample(3, now.subtract(const Duration(days: 2)), _lppVolts(3.9)),
          _sample(4, now.subtract(const Duration(days: 1)), _lppVolts(3.8)),
        ],
        checks: const [],
        now: now,
        clearedAt: now.subtract(const Duration(days: 2)),
      );
      expect([for (final r in readings) r.volts], [3.8]);
      expect(
        batteryReadings(
          samples: [
            _sample(1, now.subtract(const Duration(days: 31)), _lppVolts(4.1)),
            _sample(2, now.subtract(const Duration(days: 29)), _lppVolts(4.0)),
          ],
          checks: const [],
          now: now,
        ).single.volts,
        4.0,
      );
    });

    test('a reading within 10 minutes of the last replaces it', () {
      final kept = thinBatteryReadings([
        _r(Duration.zero, 4.0),
        _r(const Duration(minutes: 9), 3.99),
        _r(const Duration(minutes: 30), 3.98),
        _r(const Duration(minutes: 40), 3.97),
      ]);
      expect([for (final r in kept) r.volts], [3.99, 3.98, 3.97]);
    });

    test('at most 400 are kept, the newest', () {
      final kept = thinBatteryReadings([
        for (var i = 0; i < 450; i++) _r(Duration(hours: i), 3.0 + i / 1000),
      ]);
      expect(kept, hasLength(batteryMaxReadings));
      expect(kept.first.volts, closeTo(3.05, 1e-9));
      expect(kept.last.volts, closeTo(3.449, 1e-9));
    });
  });

  group('trend', () {
    test('needs 3 readings spanning 12 hours', () {
      expect(batteryTrend(const []), isNull);
      expect(
        batteryTrend([_r(Duration.zero, 4), _r(const Duration(days: 1), 3.9)]),
        isNull,
      );
      expect(
        batteryTrend([
          _r(Duration.zero, 4),
          _r(const Duration(hours: 5), 3.95),
          _r(const Duration(hours: 11), 3.9),
        ]),
        isNull,
      );
      expect(
        batteryTrend([
          _r(Duration.zero, 4),
          _r(const Duration(hours: 6), 3.95),
          _r(const Duration(hours: 12), 3.9),
        ]),
        isNotNull,
      );
    });

    test('is the least squares line, in volts per day', () {
      final trend = batteryTrend([
        for (var d = 0; d <= 4; d++) _r(Duration(days: d), 4.0 - 0.05 * d),
      ])!;
      expect(trend.voltsPerDay, closeTo(-0.05, 1e-9));
      expect(trend.fit, closeTo(1, 1e-9));
      expect(trend.count, 5);
      expect(trend.span, const Duration(days: 4));
      expect(trend.trusted, isTrue);
      expect(trend.falling, isTrue);
    });

    test('only looks at the 7 days before the newest reading', () {
      final trend = batteryTrend([
        // An old climb that must not count.
        _r(const Duration(days: -20), 3.0),
        _r(const Duration(days: -10), 3.5),
        for (var d = 0; d <= 7; d++) _r(Duration(days: d), 4.0 - 0.02 * d),
      ])!;
      expect(trend.count, 8);
      expect(trend.voltsPerDay, closeTo(-0.02, 1e-9));
    });

    test('is not trusted with few readings, a short span or a poor fit', () {
      final few = batteryTrend([
        _r(Duration.zero, 4.0),
        _r(const Duration(days: 1), 3.9),
        _r(const Duration(days: 2), 3.8),
        _r(const Duration(days: 3), 3.7),
      ])!;
      expect(few.trusted, isFalse);

      final short = batteryTrend([
        for (var h = 0; h <= 20; h += 4) _r(Duration(hours: h), 4.0 - h / 100),
      ])!;
      expect(short.count, 6);
      expect(short.trusted, isFalse);

      final scattered = batteryTrend([
        _r(Duration.zero, 3.9),
        _r(const Duration(days: 1), 4.1),
        _r(const Duration(days: 2), 3.8),
        _r(const Duration(days: 3), 4.1),
        _r(const Duration(days: 4), 3.85),
        _r(const Duration(days: 5), 4.05),
      ])!;
      expect(scattered.fit, lessThan(0.5));
      expect(scattered.trusted, isFalse);
    });

    test('flat readings are a flat line, not falling', () {
      final trend = batteryTrend([
        for (var d = 0; d <= 5; d++) _r(Duration(days: d), 4.0),
      ])!;
      expect(trend.voltsPerDay, 0);
      expect(trend.falling, isFalse);
    });
  });

  group('status', () {
    List<BatteryReading> line(double from, double perDay, {int days = 5}) => [
      for (var d = 0; d <= days; d++) _r(Duration(days: d), from + perDay * d),
    ];
    final now = _t0.add(const Duration(days: 5, hours: 1));

    test('without readings is not enough readings', () {
      final s = summarizeBattery(const [], now: now);
      expect(s.status, BatteryStatus.unknown);
      expect(s.percent, isNull);
      expect(s.latest, isNull);
    });

    test('no reading for 3 days comes before everything else', () {
      final s = summarizeBattery(
        line(3.3, -0.05),
        now: _t0.add(const Duration(days: 8)),
      );
      expect(s.percent, lessThan(20));
      expect(s.status, BatteryStatus.noRecent);
    });

    test('low at 20 percent or less, before falling fast', () {
      // 3.23 V on NMC is just under 20 percent.
      final s = summarizeBattery(line(3.48, -0.05), now: now);
      expect(s.percent, closeTo(19.1667, 1e-3));
      expect(s.status, BatteryStatus.low);
      expect(s.showDaysToEmpty, isTrue);
      expect(s.daysToEmpty, closeTo(0.23 / 0.05, 1e-6));
      expect(
        summarizeBattery(line(3.5, -0.05), now: now).status,
        isNot(BatteryStatus.low),
      );
    });

    test('a picked type reads the percent off its own curve', () {
      final readings = line(3.26, 0);
      final plain = summarizeBattery(
        readings,
        now: now,
        chemistry: BatteryChemistry.lifepo4,
      );
      final typed = summarizeBattery(
        readings,
        now: now,
        chemistry: BatteryChemistry.lifepo4,
        typed: true,
      );
      expect(typed.percent, closeTo(50, 1e-6));
      expect(plain.percent, isNot(closeTo(50, 1)));
    });

    test('whether a type was picked is kept, and guessed for old entries', () {
      expect(BatteryEntry.decode(null).typed, isFalse);
      expect(BatteryEntry.decode('{"watched":true}').typed, isFalse);
      const picked = BatteryEntry(typed: true);
      expect(BatteryEntry.decode(picked.encode()).typed, isTrue);
      const lipo = BatteryEntry(chemistry: BatteryChemistry.lipo, typed: true);
      expect(
        BatteryEntry.decode(lipo.encode()).chemistry,
        BatteryChemistry.lipo,
      );
    });

    test('falling fast when a trusted trend empties it within 7 days', () {
      final s = summarizeBattery(line(4.1, -0.1), now: now);
      // 3.6 V now, 0.6 V left at 0.1 V a day.
      expect(s.status, BatteryStatus.fallingFast);
      expect(s.daysToEmpty, closeTo(6, 1e-6));
      expect(s.showDaysToEmpty, isTrue);
    });

    test('a slow fall looks fine and names no day', () {
      final s = summarizeBattery(line(4.1, -0.01), now: now);
      expect(s.status, BatteryStatus.fine);
      expect(s.daysToEmpty, greaterThan(7));
      expect(s.showDaysToEmpty, isFalse);
    });

    test('an untrusted fast fall is not falling fast', () {
      final s = summarizeBattery(
        line(4.1, -0.2, days: 2),
        now: _t0.add(const Duration(days: 2, hours: 1)),
      );
      expect(s.trend!.trusted, isFalse);
      expect(s.status, BatteryStatus.fine);
    });

    test('too few readings for a trend is not enough readings', () {
      final s = summarizeBattery([_r(const Duration(days: 5), 4.0)], now: now);
      expect(s.status, BatteryStatus.unknown);
      expect(s.percent, closeTo(83.33, 0.01));
    });

    test('uses the chemistry and cells for percent and days to empty', () {
      final s = summarizeBattery(
        line(13.3, -0.1),
        now: now,
        chemistry: BatteryChemistry.lifepo4,
        cells: 4,
      );
      // 12.8 V now; empty is 10.4 V.
      expect(s.percent, closeTo((12.8 - 10.4) / (14.6 - 10.4) * 100, 1e-6));
      expect(s.daysToEmpty, closeTo(24, 1e-6));
      expect(s.status, BatteryStatus.fine);
    });

    test('reports the longest gap of a day or more in the last week', () {
      final s = summarizeBattery([
        _r(Duration.zero, 4.0),
        _r(const Duration(hours: 6), 4.0),
        _r(const Duration(days: 2), 3.99),
        _r(const Duration(days: 2, hours: 30), 3.98),
        _r(const Duration(days: 3, hours: 12), 3.98),
      ], now: _t0.add(const Duration(days: 4)));
      expect(s.longestGap, const Duration(hours: 42));
      expect(
        summarizeBattery([
          _r(Duration.zero, 4.0),
          _r(const Duration(hours: 23), 4.0),
        ], now: _t0.add(const Duration(days: 1))).longestGap,
        isNull,
      );
    });

    test('cards are ordered low, falling, no recent, fine, unknown, name', () {
      BatteryRow row(String name, BatteryStatus status) => (
        nodeKey: name,
        name: name,
        entry: const BatteryEntry(),
        summary: BatterySummary(readings: const [], status: status),
      );
      final rows = [
        row('b', BatteryStatus.fine),
        row('Unknown', BatteryStatus.unknown),
        row('Stale', BatteryStatus.noRecent),
        row('A', BatteryStatus.fine),
        row('Falling', BatteryStatus.fallingFast),
        row('Low', BatteryStatus.low),
      ]..sort(compareBatteryRows);
      expect(
        [for (final r in rows) r.name],
        ['Low', 'Falling', 'Stale', 'A', 'b', 'Unknown'],
      );
    });
  });

  group('who is due', () {
    const interval = Duration(hours: 6);
    final now = _t0;

    test('nobody watched means nothing to do', () {
      expect(
        pickBatteryCheck(
          now: now,
          lastChecks: const {},
          interval: interval,
          recent: const [],
        ),
        isNull,
      );
    });

    test('never checked goes first, then the most overdue', () {
      expect(
        pickBatteryCheck(
          now: now,
          lastChecks: {
            'a': now.subtract(const Duration(hours: 9)),
            'b': null,
            'c': now.subtract(const Duration(hours: 20)),
          },
          interval: interval,
          recent: const [],
        ),
        'b',
      );
      expect(
        pickBatteryCheck(
          now: now,
          lastChecks: {
            'a': now.subtract(const Duration(hours: 9)),
            'c': now.subtract(const Duration(hours: 20)),
            'd': now.subtract(const Duration(hours: 5)),
          },
          interval: interval,
          recent: const [],
        ),
        'c',
      );
    });

    test('nobody is asked before the interval is over', () {
      expect(
        pickBatteryCheck(
          now: now,
          lastChecks: {
            'a': now.subtract(const Duration(hours: 5, minutes: 59)),
          },
          interval: interval,
          recent: const [],
        ),
        isNull,
      );
      expect(
        pickBatteryCheck(
          now: now,
          lastChecks: {'a': now.subtract(const Duration(hours: 6))},
          interval: interval,
          recent: const [],
        ),
        'a',
      );
    });

    test('a check from the future does not hold up the next one', () {
      expect(
        pickBatteryCheck(
          now: now,
          lastChecks: {'a': now.add(const Duration(days: 30))},
          interval: interval,
          recent: const [],
        ),
        'a',
      );
    });

    test('readings from the future are left out', () {
      final kept = batteryReadings(
        samples: const [],
        checks: [
          _check(now.subtract(const Duration(days: 4)), 3900),
          _check(now.add(const Duration(days: 30)), 4100),
        ],
        now: now,
      );
      expect([for (final r in kept) r.volts], [3.9]);
      expect(summarizeBattery(kept, now: now).status, BatteryStatus.noRecent);
    });

    test('checks are at least 2 minutes apart', () {
      final due = {'a': null, 'b': null};
      expect(
        pickBatteryCheck(
          now: now,
          lastChecks: due,
          interval: interval,
          recent: [now.subtract(const Duration(seconds: 119))],
        ),
        isNull,
      );
      expect(
        pickBatteryCheck(
          now: now,
          lastChecks: due,
          interval: interval,
          recent: [now.subtract(const Duration(minutes: 2))],
        ),
        'a',
      );
    });

    test('at most 6 checks in any hour, for everyone together', () {
      final six = [
        for (var i = 0; i < 6; i++) now.subtract(Duration(minutes: 5 + i * 9)),
      ];
      expect(
        pickBatteryCheck(
          now: now,
          lastChecks: const {'a': null},
          interval: interval,
          recent: six,
        ),
        isNull,
      );
      // The oldest of the six is 50 minutes back; 11 minutes on it has
      // dropped out of the hour.
      expect(
        pickBatteryCheck(
          now: now.add(const Duration(minutes: 11)),
          lastChecks: const {'a': null},
          interval: interval,
          recent: six,
        ),
        'a',
      );
    });

    test('a day of ticks every minute never goes over the budget', () {
      final recent = <DateTime>[];
      final last = <String, DateTime?>{
        for (var i = 0; i < 20; i++) 'n$i': null,
      };
      var clock = now;
      for (var minute = 0; minute < 24 * 60; minute++) {
        clock = now.add(Duration(minutes: minute));
        final pick = pickBatteryCheck(
          now: clock,
          lastChecks: last,
          interval: const Duration(hours: 1),
          recent: recent,
        );
        if (pick == null) continue;
        last[pick] = clock;
        recent.add(clock);
      }
      expect(recent.length, 24 * 6);
      for (var i = 0; i < recent.length; i++) {
        if (i > 0) {
          expect(
            recent[i].difference(recent[i - 1]),
            greaterThanOrEqualTo(batteryCheckSpacing),
          );
        }
        final inHour = recent
            .where(
              (t) =>
                  !t.isAfter(recent[i]) &&
                  recent[i].difference(t) < const Duration(hours: 1),
            )
            .length;
        expect(inHour, lessThanOrEqualTo(batteryChecksPerHour));
      }
      // Everyone got a turn.
      expect(last.values.every((t) => t != null), isTrue);
    });
  });

  group('alerts', () {
    BatterySummary status(BatteryStatus s) =>
        BatterySummary(readings: const [], status: s);

    test('low is raised once until it recovers', () {
      var step = batteryAlertStep(
        active: const {},
        summary: status(BatteryStatus.low),
        misses: 0,
      );
      expect(step.raise, [BatteryAlert.low]);
      step = batteryAlertStep(
        active: step.active,
        summary: status(BatteryStatus.low),
        misses: 0,
      );
      expect(step.raise, isEmpty);
      step = batteryAlertStep(
        active: step.active,
        summary: status(BatteryStatus.fine),
        misses: 0,
      );
      expect(step.active, isEmpty);
      step = batteryAlertStep(
        active: step.active,
        summary: status(BatteryStatus.low),
        misses: 0,
      );
      expect(step.raise, [BatteryAlert.low]);
    });

    test('falling is raised once, and never after low', () {
      var step = batteryAlertStep(
        active: const {},
        summary: status(BatteryStatus.fallingFast),
        misses: 0,
      );
      expect(step.raise, [BatteryAlert.falling]);
      step = batteryAlertStep(
        active: step.active,
        summary: status(BatteryStatus.fallingFast),
        misses: 0,
      );
      expect(step.raise, isEmpty);

      // Low first, then back up a little but still falling: stays quiet.
      step = batteryAlertStep(
        active: const {},
        summary: status(BatteryStatus.low),
        misses: 0,
      );
      step = batteryAlertStep(
        active: step.active,
        summary: status(BatteryStatus.fallingFast),
        misses: 0,
      );
      expect(step.raise, isEmpty);
      // Falling to low still announces low.
      step = batteryAlertStep(
        active: {BatteryAlert.falling},
        summary: status(BatteryStatus.low),
        misses: 0,
      );
      expect(step.raise, [BatteryAlert.low]);
    });

    test('silent after 3 unanswered checks in a row, once until an answer', () {
      var active = <BatteryAlert>{};
      final raised = <List<BatteryAlert>>[];
      for (final misses in [1, 2, 3, 4, 5, 0, 1, 2, 3]) {
        final step = batteryAlertStep(
          active: active,
          summary: status(BatteryStatus.noRecent),
          misses: misses,
        );
        active = step.active;
        raised.add(step.raise);
      }
      expect(raised, [
        isEmpty,
        isEmpty,
        [BatteryAlert.silent],
        isEmpty,
        isEmpty,
        isEmpty,
        isEmpty,
        isEmpty,
        [BatteryAlert.silent],
      ]);
    });

    test('nothing recovers while nothing new is known', () {
      final step = batteryAlertStep(
        active: {BatteryAlert.low, BatteryAlert.falling},
        summary: status(BatteryStatus.noRecent),
        misses: 1,
      );
      expect(step.active, {BatteryAlert.low, BatteryAlert.falling});
      expect(step.raise, isEmpty);
    });

    test('texts name the repeater and the numbers, in the app language', () {
      final en = lookupAppLocalizations(const Locale('en'));
      final summary = BatterySummary(
        readings: const [],
        status: BatteryStatus.low,
        percent: 12.4,
        daysToEmpty: 3.4,
      );
      expect(
        batteryAlertText(en, BatteryAlert.low, 'Ridge Relay', summary).body,
        'Ridge Relay is low: 12%.',
      );
      expect(
        batteryAlertText(en, BatteryAlert.falling, 'Ridge Relay', summary).body,
        'Ridge Relay is falling fast. Days until empty: about 3.',
      );
      expect(
        batteryAlertText(en, BatteryAlert.silent, 'Ridge Relay', summary).body,
        'Ridge Relay is silent. Checks in a row without an answer: 3.',
      );
      final de = lookupAppLocalizations(const Locale('de'));
      expect(
        batteryAlertText(de, BatteryAlert.low, 'Ridge Relay', summary).body,
        'Ridge Relay ist fast leer: 12 %.',
      );
    });
  });

  group('what is saved', () {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    late MeshDatabase db;
    late MeshStore store;
    late BatteryWatchStore watch;
    setUp(() {
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      watch = BatteryWatchStore(store);
    });
    tearDown(() => db.close());

    test('an entry survives saving and reading', () {
      final entry = BatteryEntry(
        chemistry: BatteryChemistry.lifepo4,
        cells: 4,
        watched: true,
        lastCheck: _t0,
        misses: 2,
        alerted: {BatteryAlert.low, BatteryAlert.silent},
        clearedAt: _t0.subtract(const Duration(days: 1)),
      );
      final back = BatteryEntry.decode(entry.encode());
      expect(back.chemistry, BatteryChemistry.lifepo4);
      expect(back.cells, 4);
      expect(back.watched, isTrue);
      expect(back.lastCheck, _t0);
      expect(back.misses, 2);
      expect(back.alerted, {BatteryAlert.low, BatteryAlert.silent});
      expect(back.clearedAt, _t0.subtract(const Duration(days: 1)));
    });

    test('rubbish reads as the defaults', () {
      for (final raw in [null, '', 'x', '[]', '{"cells":9,"chem":"zz"}']) {
        final e = BatteryEntry.decode(raw);
        expect(e.chemistry, BatteryChemistry.nmc);
        expect(e.watched, isFalse);
        expect(e.cellCount, raw == '{"cells":9,"chem":"zz"}' ? 4 : 1);
      }
      expect(BatteryWatchSettings.decode('{"hours":5}').hours, 6);
      expect(BatteryWatchSettings.decode('{"hours":12}').hours, 12);
      expect(BatteryWatchSettings.decode('nope').alerts, isTrue);
      expect(BatteryWatchSettings.decode('{"alerts":false}').alerts, isFalse);
    });

    test('the checks of the last hour are kept', () async {
      expect(await watch.recentChecks(_t0), isEmpty);
      await watch.saveRecentChecks([
        _t0.subtract(const Duration(minutes: 61)),
        _t0.subtract(const Duration(minutes: 59)),
        _t0,
        _t0.add(const Duration(days: 1)),
      ]);
      expect(await BatteryWatchStore(store).recentChecks(_t0), [
        _t0.subtract(const Duration(minutes: 59)),
        _t0,
      ]);
      await store.saveSetting('battery_watch_recent_v1', '{x');
      expect(await watch.recentChecks(_t0), isEmpty);
    });

    test('automatic checks are off until a repeater is chosen', () async {
      expect((await watch.settings()).hours, 6);
      expect(await watch.entries('radio'), isEmpty);
      await watch.change('radio', 'aa', (e) => e.copyWith(watched: true));
      await watch.change('other', 'bb', (e) => e.copyWith(watched: true));
      final entries = await watch.entries('radio');
      expect(entries.keys, ['aa']);
      expect(entries['aa']!.watched, isTrue);
      await watch.saveSettings(
        const BatteryWatchSettings(hours: 24, alerts: false),
      );
      expect((await watch.settings()).hours, 24);
      expect((await watch.settings()).alerts, isFalse);
    });

    test('at most 128 repeaters per radio, unwatched ones make room', () async {
      for (var i = 0; i < batteryMaxRepeaters; i++) {
        await store.saveSetting(
          'battery_watch_v1:radio:n$i',
          const BatteryEntry(watched: true).encode(),
        );
      }
      expect(
        await watch.change('radio', 'new', (e) => e.copyWith(watched: true)),
        isFalse,
      );
      expect((await watch.entries('radio')).containsKey('new'), isFalse);
      // Changing one that is already there still works.
      expect(
        await watch.change('radio', 'n3', (e) => e.copyWith(cells: 2)),
        isTrue,
      );
      await store.saveSetting(
        'battery_watch_v1:radio:n7',
        const BatteryEntry().encode(),
      );
      expect(
        await watch.change('radio', 'new', (e) => e.copyWith(watched: true)),
        isTrue,
      );
      final entries = await watch.entries('radio');
      expect(entries, hasLength(batteryMaxRepeaters));
      expect(entries.containsKey('n7'), isFalse);
      expect(entries['new']!.watched, isTrue);
    });

    test('readings are read from kept status replies', () async {
      final now = DateTime(2026, 11, 22, 12);
      final status = ServerStatus.parse(repeaterStatusBlock(battery: 3950))!;
      await keepServerCheck(
        store,
        'radio',
        'aa',
        status,
        now.subtract(const Duration(hours: 2)),
      );
      await keepServerCheck(
        store,
        'radio',
        'aa',
        ServerStatus.parse(repeaterStatusBlock(battery: 3900))!,
        now.subtract(const Duration(hours: 1)),
      );
      final readings = await watch.readings('radio', 'aa', now: now);
      expect([for (final r in readings) r.volts], [3.95, 3.9]);
      expect(
        await watch.readings(
          'radio',
          'aa',
          now: now,
          clearedAt: now.subtract(const Duration(minutes: 90)),
        ),
        hasLength(1),
      );
      expect(await watch.readings('radio', 'bb', now: now), isEmpty);
    });
  });
}
