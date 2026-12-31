import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/node_journal.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/repeater_changes.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/offscreen_app.dart';
import '../support/radio_frames.dart';

String _key(int byte) => toHex(List.filled(32, byte));

/// A repeater as the radio stores it.
List<int> _repeater(String name, int byte, {bool favourite = true}) =>
    contactFrame(name, keyByte: byte, type: NodeType.repeater, lastModified: 10)
      ..[34] = favourite ? 1 : 0;

void main() {
  final now = DateTime.utc(2026, 12, 31, 12);

  group('rules', () {
    test('the first list is only remembered, then each new one tells', () {
      var r = noteNear(
        const RepeaterWatchState(),
        keys: ['a'],
        baseline: ['b'],
      );
      expect(r.fresh, isEmpty);
      expect(r.state.near, unorderedEquals(['a', 'b']));
      r = noteNear(r.state, keys: ['a', 'c']);
      expect(r.fresh, ['c']);
      r = noteNear(r.state, keys: ['c']);
      expect(r.fresh, isEmpty);
    });

    test('silence is told once, and again after it was heard', () {
      const limit = Duration(hours: 24);
      var state = const RepeaterWatchState(checked: true);
      Map<String, Duration> check(DateTime heard, DateTime at) {
        final r = noteQuiet(
          state,
          lastHeard: {'a': heard},
          now: at,
          limit: limit,
        );
        state = r.state;
        return r.quiet;
      }

      final heard = now.subtract(const Duration(hours: 23));
      expect(check(heard, now), isEmpty);
      final later = now.add(const Duration(hours: 2));
      expect(check(heard, later), {'a': const Duration(hours: 25)});
      expect(check(heard, later.add(limit)), isEmpty);
      expect(check(later, later), isEmpty);
      expect(check(later, later.add(limit)), hasLength(1));
    });

    test('what was silent from the start isn’t told', () {
      final r = noteQuiet(
        const RepeaterWatchState(),
        lastHeard: {'a': DateTime.utc(2025)},
        now: now,
        limit: const Duration(hours: 12),
      );
      expect(r.quiet, isEmpty);
      expect(r.state.told.keys, ['a']);
      expect(r.state.checked, isTrue);
    });

    test('state survives saving, and its lists stay short', () {
      var state = const RepeaterWatchState(
        started: true,
        checked: true,
        told: {'a': 5},
      );
      for (var i = 0; i < maxRepeaterAlerts + 5; i++) {
        state = state.noting(
          RepeaterChange(
            kind: RepeaterChangeKind.quiet,
            key: 'k$i',
            name: 'n$i',
            at: now,
            silence: const Duration(hours: 30),
          ),
        );
      }
      state = noteNear(
        state,
        keys: [for (var i = 0; i < maxNearRepeaters + 9; i++) 'r$i'],
      ).state;
      final back = RepeaterWatchState.decode(state.encode());
      expect(back.encode(), state.encode());
      expect(back.changes, hasLength(maxRepeaterAlerts));
      expect(back.changes.first.name, 'n${maxRepeaterAlerts + 4}');
      expect(back.near, hasLength(maxNearRepeaters));
      expect(back.near.last, 'r${maxNearRepeaters + 8}');
      expect(RepeaterWatchState.decode('junk').started, isFalse);
      expect(RepeaterWatchState.decode('[1]').near, isEmpty);
    });

    test('settings: 24 hours and off unless told otherwise', () {
      final standard = RepeaterAlertSettings.decode(null);
      expect((standard.quietHours, standard.newNearby), (24, false));
      const s = RepeaterAlertSettings(quietHours: 0, newNearby: true);
      expect(RepeaterAlertSettings.decode(s.encode()).encode(), s.encode());
      expect(RepeaterAlertSettings.decode('{"quiet":3}').quietHours, 24);
      expect(RepeaterAlertSettings.decode('junk').quietHours, 24);
    });
  });

  group('with a radio', () {
    late OffscreenApp app;

    Future<RepeaterChangeWatcher> open({
      RepeaterAlertSettings settings = const RepeaterAlertSettings(
        newNearby: true,
      ),
    }) async {
      app = await OffscreenApp.open(
        prepare: (app) => app.radio.contacts
          ..clear()
          ..add(_repeater('Ridge Relay', 0xAB)),
      );
      await app.container
          .read(repeaterAlertSettingsProvider.notifier)
          .save(settings);
      app.container.listen(journalRecorderProvider, (_, _) {});
      final watcher = app.container.listen(
        repeaterChangeWatcherProvider,
        (_, _) {},
      );
      await settle();
      return watcher.read()!;
    }

    tearDown(() => app.close());

    /// A repeater's own advert, passed on by [path].
    void advert(int byte, {List<List<int>> path = const [], int type = 2}) {
      final frame = heardAdvertFrame(
        at: 1767000000,
        key: List.filled(32, byte),
        path: path,
      );
      frame[frame.length - 'Test Node'.length - 1] = 0x80 | type;
      app.link.emit(frame);
    }

    Future<List<RepeaterChange>> changes() async => RepeaterWatchState.decode(
      await app.store.setting(RepeaterWatchState.settingFor(app.radioKey)),
    ).changes;

    test('a repeater near for the first time tells once', () async {
      await open();
      advert(
        0xCD,
        path: [
          [1],
        ],
      );
      advert(0xCE, type: 1);
      await settle();
      expect(app.notifier.shown, isEmpty, reason: 'far away, and a person');
      advert(0xCD);
      advert(0xCD);
      await settle();
      final shown = app.notifier.shown.single;
      expect(shown.title, 'New repeater nearby: Test Node');
      expect((shown.kind, shown.radioKey), (AlertKind.mesh, app.radioKey));
      expect((await changes()).single.key, _key(0xCD));

      // Clearing the list doesn't bring it up again.
      await clearRepeaterChanges(app.store, app.radioKey);
      expect(await changes(), isEmpty);
      app.container.invalidate(repeaterChangeWatcherProvider);
      await settle();
      advert(0xCD);
      await settle();
      expect(app.notifier.shown, hasLength(1));
    });

    test('while the alert is off, repeaters are remembered', () async {
      await open(settings: const RepeaterAlertSettings());
      advert(0xCD);
      await settle();
      await app.container
          .read(repeaterAlertSettingsProvider.notifier)
          .save(const RepeaterAlertSettings(newNearby: true));
      app.container.invalidate(repeaterChangeWatcherProvider);
      await settle();
      advert(0xCD);
      await settle();
      expect(app.notifier.shown, isEmpty);
    });

    test('a favourite gone quiet tells once', () async {
      final watcher = await open(settings: const RepeaterAlertSettings());
      advert(0xAB);
      await settle();
      await watcher.check();
      expect(app.notifier.shown, isEmpty);
      app.now = app.now.add(const Duration(hours: 30));
      await watcher.check();
      await watcher.check();
      final shown = app.notifier.shown.single;
      expect(shown.title, 'Ridge Relay is quiet');
      expect(shown.body, startsWith('Not heard for '));
      expect((await changes()).single.kind, RepeaterChangeKind.quiet);
    });

    test('off is off', () async {
      final watcher = await open(
        settings: const RepeaterAlertSettings(quietHours: 0),
      );
      app.now = app.now.add(const Duration(days: 30));
      await watcher.check();
      expect(app.notifier.shown, isEmpty);
    });
  });
}
