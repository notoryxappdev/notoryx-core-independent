import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/radios.dart';
import 'package:notoryx_core/app/repeater_clock.dart';
import 'package:notoryx_core/app/safety.dart' show safetyClockProvider;
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

class _Shown extends ConnectionController {
  _Shown(this._first);

  final RadioConnectionState _first;

  @override
  RadioConnectionState build() => _first;

  void show(RadioConnectionState next) => state = next;
}

/// A repeater without a clock battery: each start begins in May 2024.
class _Repeater {
  _Repeater(this._now) : _started = _now(), _from = bootTime;

  static final bootTime = DateTime.utc(2024, 5, 15, 20, 50);

  final DateTime Function() _now;
  DateTime _started;
  DateTime _from;
  late DateTime _setAt = _started;

  DateTime get clock => _from.add(_now().difference(_setAt));
  int get seconds => clock.millisecondsSinceEpoch ~/ 1000;
  int get upTime => _now().difference(_started).inSeconds;

  void restart() {
    _started = _setAt = _now();
    _from = bootTime;
  }

  String get _text {
    final t = clock;
    String two(int n) => '$n'.padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)} - ${t.day}/${t.month}/${t.year} '
        'UTC';
  }

  String answer(String tagged, int sentAt) {
    final bar = tagged.indexOf('|');
    final mark = bar == 2 ? tagged.substring(0, 3) : '';
    final command = tagged.substring(mark.length);
    final to = command == 'clock sync'
        ? sentAt
        : command.startsWith('time ')
        ? int.parse(command.substring(5))
        : null;
    if (command == 'clock') return '$mark$_text';
    if (to == null) return '${mark}OK';
    if (to <= seconds) return '${mark}ERR: clock cannot go backwards';
    _from = DateTime.fromMillisecondsSinceEpoch(to * 1000, isUtc: true);
    _setAt = _now();
    return '${mark}OK - clock set: $_text';
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('reading an answer', () {
    test('takes the time as repeaters write it, day before month', () {
      expect(readClockText('14:03 - 2/1/2027 UTC'), (
        time: DateTime.utc(2027, 1, 2, 14, 3),
        seconds: false,
      ));
      expect(readClockText(' 04:05:06 - 15/5/2024 utc\n'), (
        time: DateTime.utc(2024, 5, 15, 4, 5, 6),
        seconds: true,
      ));
    });

    test('never takes another text for a time', () {
      for (final text in [
        '',
        'OK',
        'v1.18.0 (Build: 1 Dec 2026)',
        '> 14:03',
        '14:03',
        '14:03 - 2/1/2027',
        '24:00 - 2/1/2027 UTC',
        '14:60 - 2/1/2027 UTC',
        '14:03 - 31/2/2027 UTC',
        '14:03 - 2/13/2027 UTC',
        'Hut 14:03 - 2/1/2027 UTC',
        '14:03 - 2/1/2027 UTC today',
        '1700000000',
      ]) {
        expect(readClockText(text), isNull, reason: text);
      }
    });

    test('knows the commands that touch the clock', () {
      expect(ClockCommand.of('4F|clock', 9), isA<AsksClock>());
      expect((ClockCommand.of('clock sync', 9)! as SetsClock).to.second, 9);
      expect((ClockCommand.of('ab|time 7', 9)! as SetsClock).to.second, 7);
      expect(ClockCommand.of('reboot', 9), isA<Restarts>());
      for (final other in [
        'time',
        'time abc',
        'time 0',
        'time 99999999999',
        'set name clock',
        'get clock',
      ]) {
        expect(ClockCommand.of(other, 9), isNull, reason: other);
      }
    });
  });

  group('a reading', () {
    final heard = DateTime.utc(2027, 1, 1, 12);
    ClockReading minutes(DateTime said) => ClockReading(
      heardAt: heard,
      earliest: said,
      latest: said.add(const Duration(seconds: 59)),
    );

    test('counts along', () {
      final reading = minutes(heard);
      final later = heard.add(const Duration(hours: 3));
      expect(
        reading.at(later).difference(later).inSeconds,
        inInclusiveRange(0, 59),
      );
    });

    test('in whole minutes says it is off only when that is certain', () {
      const limit = Duration(minutes: 1);
      // Said 11:58, so it may be 11:58:59: a minute and a second behind.
      final behind = minutes(heard.subtract(const Duration(minutes: 2)));
      expect(behind.offBy(heard, limit: limit)!.isNegative, isTrue);
      // Said 11:59, which may be a second behind or a whole minute.
      final near = minutes(heard.subtract(const Duration(minutes: 1)));
      expect(near.offBy(heard, limit: limit), isNull);
      // Said 12:01, which may be exactly one minute ahead.
      final ahead = minutes(heard.add(const Duration(minutes: 1)));
      expect(ahead.offBy(heard, limit: limit), isNull);
    });

    test('is not counted on once the phone clock was set back', () {
      final reading = minutes(heard);
      expect(reading.holdsAt(heard), isTrue);
      expect(
        reading.holdsAt(heard.subtract(const Duration(hours: 1))),
        isFalse,
      );
    });
  });

  group('over the radio', () {
    final ridge = PublicKey(List.filled(32, 0x42));
    late DateTime now;
    late MeshDatabase db;
    late FakeRadioLink link;
    late ScriptedRadio radio;
    late MeshSync sync;
    late _Repeater repeater;
    late _Shown connection;
    late ProviderContainer app;

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 60));

    void pass(Duration time) => now = now.add(time);

    ClockReading? reading([String? radioKey]) => app.read(
      clockReadingProvider((
        radioKey: radioKey ?? sync.radio!.key,
        publicKey: ridge.hex,
      )),
    );

    /// How far off the clock is said to be, or null when not known.
    int? offSeconds() => reading()?.at(now).difference(now).inSeconds.abs();

    Future<void> send(String command) async {
      await sync.sendCommand(ridge, command, now: now);
      await settle();
    }

    Future<void> status() async {
      radio.servers[0x42] = (
        password: 'secret',
        status: repeaterStatusBlock(upTime: repeater.upTime),
      );
      await sync.requestStatus(ridge);
      await settle();
    }

    Future<void> login() async {
      radio.serverTime = repeater.seconds;
      await sync.login(ridge, 'secret');
      await settle();
    }

    setUp(() async {
      now = DateTime.utc(2027, 1, 1, 12);
      repeater = _Repeater(() => now);
      link = FakeRadioLink();
      radio = ScriptedRadio(link)
        ..contacts.add(
          contactFrame('Ridge Relay', keyByte: 0x42, type: NodeType.repeater),
        )
        ..servers[0x42] = (password: 'secret', status: repeaterStatusBlock())
        ..consoleAnswer = ((command) =>
            repeater.answer(command, now.millisecondsSinceEpoch ~/ 1000));
      db = MeshDatabase.inMemory();
      sync = MeshSync(
        RadioSession(link),
        MeshStore(db),
        serverReplyFloor: const Duration(milliseconds: 60),
        serverReplyGrace: Duration.zero,
      );
      await sync.start(now: now);
      connection = _Shown(
        Connected(
          radio: sync.radio!,
          sync: sync,
          target: const BleTarget(deviceId: 'aa', label: 'Test', rssi: -60),
        ),
      );
      app = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(() => connection),
          safetyClockProvider.overrideWithValue(() => now),
        ],
      )..listen(repeaterClocksProvider, (_, _) {});
    });

    tearDown(() async {
      app.dispose();
      await sync.stop();
      await db.close();
    });

    test('no battery: login in May 2024, set, restart, asked again', () async {
      await login();
      expect(reading()!.at(now), _Repeater.bootTime);

      await send('4F|clock sync');
      pass(const Duration(hours: 5));
      expect(offSeconds(), lessThan(60));

      // Still running: the reading stays.
      await status();
      expect(offSeconds(), lessThan(60));

      repeater.restart();
      pass(const Duration(minutes: 3));
      await status();
      expect(reading(), isNull);

      await send('50|clock');
      final said = reading()!.at(now);
      expect((said.year, said.month, said.day), (2024, 5, 15));
      expect(
        reading()!.offBy(now, limit: const Duration(minutes: 1))!.inDays,
        lessThan(-900),
      );
    });

    test('clock and time <n> renew it, with and without a tag', () async {
      await send('clock');
      expect(reading()!.at(now).year, 2024);
      await send('time ${now.millisecondsSinceEpoch ~/ 1000}');
      expect(offSeconds(), 0);
      repeater.restart();
      await send('ab|clock');
      expect(reading()!.at(now).year, 2024);
    });

    test('a bare OK to something else is not a clock that was set', () async {
      await login();
      radio.consoleAnswer = (_) => null;
      await sync.sendCommand(ridge, 'set name Ridge', now: now);
      radio.consoleAnswer = (_) => 'OK';
      await send('time ${now.millisecondsSinceEpoch ~/ 1000}');
      expect(reading()!.at(now).year, 2024);
    });

    test('an answer under another tag changes nothing', () async {
      radio.consoleAnswer = (_) => '11|12:00 - 1/1/2027 UTC';
      await send('4F|clock');
      expect(reading(), isNull);
    });

    test('a name that reads like a time is not one', () async {
      radio.consoleAnswer = (_) => '4F|12:00 - 1/1/2027 UTC';
      await send('4F|get name');
      expect(reading(), isNull);
    });

    test('refusing to go back drops a reading that is behind', () async {
      await login();
      radio.consoleAnswer = (command) =>
          '${command.substring(0, 3)}ERR: clock cannot go backwards';
      await send('4F|time ${now.millisecondsSinceEpoch ~/ 1000}');
      expect(reading(), isNull);

      // One that is ahead already fits the refusal and stays.
      radio.serverTime = now.millisecondsSinceEpoch ~/ 1000 + 4000;
      await sync.login(ridge, 'secret');
      await settle();
      await send('50|time ${now.millisecondsSinceEpoch ~/ 1000}');
      expect(offSeconds(), 4000);
    });

    test('telling it to restart drops the reading', () async {
      await login();
      await send('4F|reboot');
      expect(reading(), isNull);
    });

    test('nothing is known under the cover', () async {
      await login();
      app.read(coverModeProvider.notifier).raise();
      expect(reading(), isNull);
      app.read(coverModeProvider.notifier).drop();
      expect(reading(), isNotNull);
    });

    test('a radio beside the one in use counts for itself', () async {
      final inUse = app.read(connectionProvider) as Connected;
      connection.show(const Disconnected());
      app.read(otherRadiosProvider.notifier).show([
        OtherRadio(id: 1, target: inUse.target, state: inUse),
      ]);
      await login();
      expect(reading(), isNotNull);
      expect(reading('77' * 32), isNull);
    });
  });
}
