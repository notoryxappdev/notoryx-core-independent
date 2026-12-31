import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/home_widget.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/l10n/l10n.dart';

void main() {
  test('no radio', () {
    expect(widgetLines(const Disconnected()).status, 'No radio connected');
    expect(
      widgetLines(const ViewingSaved(radioKey: 'k', radioName: 'Base')).status,
      'No radio connected',
    );
  });

  test('last check-in shows, and SOS takes priority', () {
    final at = DateTime(2026, 11, 9, 7, 5);
    expect(
      widgetLines(const Disconnected(), lastCheckIn: at).detail,
      'Last check-in 07:05',
    );
    expect(
      widgetLines(
        const Disconnected(),
        lastCheckIn: at,
        sosActive: true,
      ).detail,
      'SOS is active',
    );
  });

  test('with the app lock on, details stay off the home screen', () {
    final at = DateTime(2026, 11, 9, 7, 5);
    expect(
      widgetLines(const Disconnected(), lastCheckIn: at, private: true).detail,
      '',
    );
  });

  group('what the widget and tile are told', () {
    final l10n = lookupAppLocalizations(const Locale('en'));

    test('battery and unread, honest about what isn’t known', () {
      final offline = widgetUpdate(
        const Disconnected(),
        l10n: l10n,
        battery: 80,
        unread: 3,
      );
      expect(offline['connected'], isFalse);
      expect(offline['name'], 'NOTORYX Independent');
      expect(offline['counts'], 'Unread: 3');
      expect(offline['closed'], 'Not running. Open the app.');
    });

    test('nothing personal with the app lock on', () {
      final private = widgetUpdate(
        const Reconnecting(
          target: BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
          radioKey: 'k',
          radioName: 'Ridge Relay',
        ),
        l10n: l10n,
        private: true,
        battery: 80,
        unread: 3,
        lastCheckIn: DateTime(2026),
      );
      expect(private['counts'], '');
      expect('$private', isNot(contains('Ridge')));
      expect(private['detail'], '');
    });
  });

  test('changes are spaced out, never put off for ever, and repeated', () {
    fakeAsync((time) {
      final sent = <(int, Object?)>[];
      final pace = WidgetPace((u) => sent.add((time.elapsed.inSeconds, u['n'])))
        ..change({'n': 0});
      // A change every second for twelve seconds.
      for (var i = 1; i <= 12; i++) {
        time.elapse(const Duration(seconds: 1));
        pace.change({'n': i});
      }
      time.elapse(const Duration(seconds: 10));
      expect(sent.first, (0, 0));
      expect(sent.last.$2, 12);
      expect(sent.length, 4);
      for (var i = 1; i < sent.length; i++) {
        expect(sent[i].$1 - sent[i - 1].$1, inInclusiveRange(5, 6));
      }
      pace.change({'n': 12});
      expect(sent.length, 4, reason: 'nothing new');
      time.elapse(const Duration(minutes: 16));
      expect(sent.length, 5, reason: 'said again, so the time stays true');
      pace.dispose();
      time.elapse(const Duration(hours: 1));
      expect(sent.length, 5);
    });
  });
}
