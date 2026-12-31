import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/blocking.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/mesh_alerts.dart';
import 'package:notoryx_core/app/node_journal.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

const _minute = Duration(minutes: 1);
const _hour = Duration(hours: 1);
const _day = Duration(days: 1);
const _target = BleTarget(deviceId: 'aa', label: 'Base', rssi: -60);

/// Keys of the radios, and of Alice, by their repeated byte.
const _base = 0xE1, _spare = 0xE2, _alice = 0x01;

String _key(int byte) => toHex(List.filled(32, byte));

/// Alice as the radio stores her, a favourite unless told otherwise.
List<int> _contact({
  bool favourite = true,
  DateTime? noted,
  NodeType type = NodeType.chat,
}) => contactFrame(
  'Alice',
  keyByte: _alice,
  type: type,
  lastModified: (noted?.millisecondsSinceEpoch ?? 1000) ~/ 1000,
)..[34] = favourite ? 1 : 0;

/// A radio that can be told to stop answering.
class _Radio {
  _Radio({int key = _base, List<List<int>>? contacts}) {
    final script = ScriptedRadio(link);
    if (contacts != null) {
      script.contacts
        ..clear()
        ..addAll(contacts);
    }
    final answer = link.onSend!;
    link.onSend = (frame) {
      if (silent) return const [];
      final replies = answer(frame);
      if (frame[0] == CommandCode.appStart) {
        replies.single.fillRange(4, 36, key);
      }
      return replies;
    };
    queue = script.queue;
  }

  final link = FakeRadioLink();
  late final List<List<int>> queue;
  bool silent = false;

  int get checks =>
      link.sentCodes.where((c) => c == CommandCode.getDeviceTime).length;

  /// Hears someone's advert. A radio that has them as a contact says so.
  void advert(int byte, {String name = '', int type = 1, bool known = false}) {
    link.emit([
      PushCode.rxLog,
      40,
      0x9F,
      0x11, // flooded advert
      0, // straight from them
      ...List.filled(32, byte),
      ...u32(1700000000),
      ...List.filled(64, 7),
      name.isEmpty ? type : 0x80 | type,
      ...utf8.encode(name),
    ]);
    if (known) link.emit([PushCode.advert, ...List.filled(32, byte)]);
  }

  /// Takes in a direct message from Alice.
  void message(String text) {
    queue.add([
      ResponseCode.contactMessageV3,
      12,
      0,
      0,
      ...List.filled(6, _alice),
      0,
      TextType.plain.value,
      ...u32(1700000000 + text.length),
      ...utf8.encode(text),
    ]);
    link.emit([PushCode.messagesWaiting]);
  }

  /// Hears a packet that isn't an advert.
  void otherPacket() =>
      link.emit([PushCode.rxLog, 40, 0x9F, 0x15, 0, 1, 2, 3, 4]);

  /// Its own battery reading, which it doesn't hear over the air.
  void ownReading() => link.emit([
    PushCode.telemetryResponse,
    0,
    ...List.filled(6, _base),
    1,
    116,
    1,
    0x96,
  ]);
}

/// Opens one radio after the other.
class _Connector implements RadioConnector {
  _Connector(this.radios);

  final List<_Radio> radios;
  final opened = <RadioTarget>[];

  @override
  bool get supportsUsb => false;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) => const Stream.empty();

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) async {
    opened.add(target);
    return radios[opened.length - 1].link;
  }
}

class _Connection extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();

  void show(RadioConnectionState next) => state = next;
}

/// A phone running the alerts, with a clock the test moves.
class _Phone {
  _Phone(
    this._async, {
    MeshAlertSettings settings = const MeshAlertSettings(),
  }) {
    container
      ..listen(journalRecorderProvider, (_, _) {})
      ..listen(meshAlertWatcherProvider, (_, _) {})
      ..listen(silentLinkProvider, (_, stuck) => banner.add(stuck));
    later(container.read(meshAlertSettingsProvider.future));
    change(settings);
  }

  static final start = DateTime(2026, 12, 30, 9);

  final FakeAsync _async;
  final db = MeshDatabase.inMemory();
  late final store = MeshStore(db, clock: () => now);
  final notifier = FakeNotifier();
  final banner = <bool>[];
  MeshSync? _sync;
  bool inFront = false;

  /// How far the phone's clock was set ahead, or back.
  Duration setBy = Duration.zero;

  DateTime get now => start.add(_async.elapsed).add(setBy);

  late final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      storeProvider.overrideWithValue(store),
      safetyClockProvider.overrideWithValue(() => now),
      messageNotifierProvider.overrideWithValue(notifier),
      foregroundCheckProvider.overrideWithValue(() => inFront),
      connectionProvider.overrideWith(_Connection.new),
    ],
  );

  _Connection get _connection =>
      container.read(connectionProvider.notifier) as _Connection;

  bool get stuck => container.read(silentLinkProvider);

  /// What was notified since last asked, as "title: body".
  List<String> get told {
    final shown = [for (final n in notifier.shown) '${n.title}: ${n.body}'];
    notifier.shown.clear();
    return shown;
  }

  void wait(Duration time) => _async.elapse(time);

  T later<T>(Future<T> future) {
    late final T result;
    future.then((r) => result = r);
    wait(const Duration(milliseconds: 1));
    return result;
  }

  void change(MeshAlertSettings settings) =>
      later(container.read(meshAlertSettingsProvider.notifier).save(settings));

  /// Connects [radio] the way the app does: its contacts come in first.
  void connect(_Radio radio) {
    final sync = _sync = MeshSync(RadioSession(radio.link), store);
    final connected = later(sync.start(now: now));
    _connection.show(Connected(radio: connected, sync: sync, target: _target));
    wait(const Duration(milliseconds: 1));
  }

  void disconnect() {
    _connection.show(
      Reconnecting(
        target: _target,
        radioKey: _sync!.radio!.key,
        radioName: 'Base',
      ),
    );
    _sync!.session.close();
    _sync!.stop();
    _sync = null;
    wait(const Duration(milliseconds: 1));
  }

  /// Notes that a node was heard [ago], as an earlier connection would have.
  void heardBefore(int byte, Duration ago, {int radio = _base}) => later(
    recordSighting(
      db,
      _key(radio),
      nodeKey: _key(byte),
      at: now.subtract(ago),
      name: 'Alice',
      type: 1,
    ),
  );

  void close() {
    container.dispose();
    _sync?.stop();
    db.close();
    _async.flushMicrotasks();
  }
}

/// Runs [body] with a phone whose time the test decides about.
void _onPhone(
  void Function(_Phone phone) body, {
  MeshAlertSettings settings = const MeshAlertSettings(),
}) => fakeAsync((async) {
  final phone = _Phone(async, settings: settings);
  body(phone);
  phone.close();
});

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final l10n = lookupAppLocalizations(const Locale('en'));

  group('settings', () {
    test('everything that can be turned off starts off', () {
      final s = MeshAlertSettings.decode(null);
      expect([s.back, s.quiet, s.newNodes], everyElement(isFalse));
      expect(s.backAfter, _hour * 6);
      expect(s.quietAfter, _hour);
    });

    test('come back as they were saved', () {
      final s = MeshAlertSettings.decode(
        const MeshAlertSettings(
          back: true,
          backAfter: Duration(days: 3),
          quiet: true,
          quietAfter: Duration(minutes: 30),
          newNodes: true,
        ).encode(),
      );
      expect([s.back, s.quiet, s.newNodes], everyElement(isTrue));
      expect(s.backAfter, _day * 3);
      expect(s.quietAfter, _minute * 30);
    });

    test('what makes no sense counts as not set', () {
      for (final raw in ['', '[]', '{"back":"yes","backAfter":7}', '7']) {
        final s = MeshAlertSettings.decode(raw);
        expect(s.back, isFalse, reason: raw);
        expect(s.backAfter, _hour * 6, reason: raw);
      }
    });

    test('are kept on the phone', () {
      _onPhone((phone) {
        phone.change(const MeshAlertSettings(newNodes: true));
        final again = ProviderContainer(
          overrides: [storeProvider.overrideWithValue(phone.store)],
        );
        final s = phone.later(again.read(meshAlertSettingsProvider.future));
        expect(s.newNodes, isTrue);
        again.dispose();
      });
    });
  });

  test('times are rounded down to whole minutes, hours or days', () {
    String text(Duration d) => alertTime(l10n, d);
    expect(text(_minute * 30), '30 minutes');
    expect(text(_minute * 119), '1 hour');
    expect(text(_hour * 24), '24 hours');
    expect(text(_hour * 47.9), '47 hours');
    expect(text(_hour * 71), '2 days');
    expect(text(_day * 3), '3 days');
  });

  group('a favourite is back', () {
    final t = DateTime(2026, 12, 30);

    test('the rule: heard again after long enough, once', () {
      final watch = ReturnWatch({'a': t});
      Duration? heard(Duration at) =>
          watch.heard('a', t.add(at), after: _hour * 6);
      expect(heard(_hour * 5), isNull, reason: 'too short');
      expect(heard(_hour * 11), _hour * 6, reason: 'exactly long enough');
      expect(heard(_hour * 11 + _minute), isNull, reason: 'already back');
      expect(heard(_hour * 30), _hour * 19 - _minute);
    });

    test('the rule: never heard before is not back', () {
      final watch = ReturnWatch();
      expect(watch.heard('a', t, after: _hour), isNull);
      expect(watch.heard('a', t.add(_hour * 2), after: _hour), _hour * 2);
    });

    test('the rule: a clock set back starts over', () {
      final watch = ReturnWatch({'a': t});
      expect(watch.heard('a', t.subtract(_day), after: _hour), isNull);
      expect(
        watch.heard('a', t.subtract(_hour * 20), after: _hour),
        _hour * 4,
        reason: 'counts from the new time',
      );
    });

    const on = MeshAlertSettings(back: true);
    void withAlice(
      void Function(_Phone phone, _Radio radio) body, {
      MeshAlertSettings settings = on,
      Duration quiet = _day,
      bool favourite = true,
      NodeType type = NodeType.chat,
    }) => _onPhone(settings: settings, (phone) {
      phone.heardBefore(_alice, quiet);
      final radio = _Radio(
        contacts: [_contact(favourite: favourite, type: type)],
      );
      phone.connect(radio);
      body(phone, radio);
    });

    test('their advert tells it once, and leads to their chat', () {
      withAlice((phone, radio) {
        phone.wait(_minute * 5);
        expect(phone.told, isEmpty);
        radio.advert(_alice, known: true);
        phone.wait(_minute);
        expect(phone.notifier.shown.single.chat.thread, 'd:${_key(_alice)}');
        expect(phone.told, [
          'Alice is back: Heard again after more than 24 hours.',
        ]);
        radio.advert(_alice, known: true);
        phone.wait(_minute);
        expect(phone.told, isEmpty);
      });
    });

    test('a message tells it too', () {
      withAlice((phone, radio) {
        radio.message('On my way');
        phone.wait(_minute);
        expect(phone.told, [
          'Alice is back: Heard again after more than 24 hours.',
        ]);
      });
    });

    test('a message their phone sent by itself does not', () {
      withAlice((phone, radio) {
        radio.message('[auto] On my way');
        phone.wait(_minute);
        expect(phone.told, isEmpty);
      });
    });

    test('a message counts as hearing them before', () {
      _onPhone(settings: on, (phone) {
        phone.connect(_Radio(contacts: [_contact()])..message('Night'));
        phone.disconnect();
        phone.wait(_hour * 9);
        final radio = _Radio(contacts: [_contact()]);
        phone.connect(radio);
        radio.advert(_alice, known: true);
        phone.wait(_minute);
        expect(phone.told, [
          'Alice is back: Heard again after more than 9 hours.',
        ]);
      });
    });

    test('only for favourites, and only when on', () {
      void nothing({MeshAlertSettings settings = on, bool favourite = true}) =>
          withAlice(settings: settings, favourite: favourite, (phone, radio) {
            radio.advert(_alice, known: true);
            phone.wait(_minute);
            expect(phone.told, isEmpty);
          });
      nothing(favourite: false);
      nothing(settings: const MeshAlertSettings());
    });

    test('not for someone blocked', () {
      withAlice((phone, radio) {
        phone.later(
          phone.container.read(blockingProvider).blockKey(_key(_alice)),
        );
        radio.advert(_alice, known: true);
        phone.wait(_minute);
        expect(phone.told, isEmpty);
      });
    });

    test('not for someone this phone never heard', () {
      _onPhone(settings: on, (phone) {
        final radio = _Radio(contacts: [_contact(noted: DateTime(2026, 12))]);
        phone.connect(radio);
        radio.advert(_alice, known: true);
        phone.wait(_minute);
        expect(phone.told, isEmpty);
      });
    });

    test('a repeater is told as well, without a chat to open', () {
      withAlice(type: NodeType.repeater, (phone, radio) {
        radio.advert(_alice, known: true);
        phone.wait(_minute);
        expect(phone.notifier.shown.single.chat.thread, isEmpty);
      });
    });

    test('the silence goes on while the phone reconnects', () {
      withAlice(quiet: _minute, (phone, radio) {
        phone.wait(_hour * 2);
        phone.disconnect();
        phone.wait(_hour * 3);
        final again = _Radio(contacts: [_contact()]);
        phone.connect(again);
        phone.wait(_hour * 2);
        again.advert(_alice, known: true);
        phone.wait(_minute);
        expect(phone.told, [
          'Alice is back: Heard again after more than 7 hours.',
        ]);

        // Coming back isn't told again after another drop.
        phone.disconnect();
        final third = _Radio(contacts: [_contact()]);
        phone.connect(third);
        third.advert(_alice, known: true);
        phone.wait(_minute);
        expect(phone.told, isEmpty);
      });
    });

    test('someone the radio heard while the phone was away was not quiet', () {
      _onPhone(settings: on, (phone) {
        phone.heardBefore(_alice, _day);
        final noted = phone.now.subtract(_hour);
        final radio = _Radio(contacts: [_contact(noted: noted)]);
        phone.connect(radio);
        radio.advert(_alice, known: true);
        phone.wait(_minute);
        expect(phone.told, isEmpty);
      });
    });

    test('a radio clock that runs ahead only puts it off', () {
      _onPhone(settings: on, (phone) {
        phone.heardBefore(_alice, _day);
        final noted = phone.now.add(_day * 300);
        final radio = _Radio(contacts: [_contact(noted: noted)]);
        phone.connect(radio);
        radio.advert(_alice, known: true);
        phone.wait(_hour * 7);
        expect(phone.told, isEmpty);
        radio.advert(_alice, known: true);
        phone.wait(_minute);
        expect(phone.told, hasLength(1));
      });
    });

    test('a phone clock set back says nothing', () {
      withAlice((phone, radio) {
        phone.setBy = -_day * 2;
        radio.advert(_alice, known: true);
        phone.wait(_minute);
        expect(phone.told, isEmpty);
      });
    });

    test('each radio has its own memory of them', () {
      withAlice((phone, radio) {
        phone.disconnect();
        final spare = _Radio(key: _spare, contacts: [_contact()]);
        phone.connect(spare);
        spare.advert(_alice, known: true);
        phone.wait(_minute);
        expect(phone.told, isEmpty, reason: 'new to this radio');
      });
    });
  });

  group('your radio hears nothing', () {
    final t = DateTime(2026, 12, 30);

    test('the rule: once, and again only after hearing something', () {
      final radio = QuietRadio()..connected('r', t);
      Duration? due(Duration at) => radio.due(t.add(at), after: _hour);
      expect(due(_minute * 59), isNull);
      expect(due(_hour), _hour);
      radio.told();
      expect(due(_hour * 5), isNull);
      radio.heard(t.add(_hour * 5));
      expect(due(_hour * 5.5), isNull);
      expect(due(_hour * 6), _hour);
    });

    test('the rule: connecting again starts the count, not the alert', () {
      final radio = QuietRadio()..connected('r', t);
      radio.connected('r', t.add(_minute * 50));
      expect(radio.due(t.add(_hour * 1.5), after: _hour), isNull);
      expect(radio.due(t.add(_hour * 2), after: _hour), isNotNull);
      radio
        ..told()
        ..connected('r', t.add(_hour * 3));
      expect(radio.due(t.add(_hour * 9), after: _hour), isNull);
      radio.connected('other', t.add(_hour * 9));
      expect(radio.due(t.add(_hour * 10), after: _hour), _hour);
    });

    test('the rule: a clock set back starts the count again', () {
      final radio = QuietRadio()..connected('r', t);
      final back = t.subtract(_day);
      expect(radio.due(back, after: _hour), isNull);
      expect(radio.due(back.add(_minute * 59), after: _hour), isNull);
      expect(radio.due(back.add(_hour), after: _hour), _hour);
    });

    const on = MeshAlertSettings(quiet: true);
    const said =
        'Your radio hears nothing: Nothing received for 1 hour. It can be a '
        'quiet mesh, a loose antenna or wrong radio settings.';

    test('told once after the time chosen', () {
      _onPhone(settings: on, (phone) {
        final radio = _Radio();
        phone.connect(radio);
        phone.wait(_minute * 59);
        expect(phone.told, isEmpty);
        phone.wait(_minute * 5);
        expect(phone.told, [said]);
        phone.wait(_hour * 9);
        expect(phone.told, isEmpty);

        radio.otherPacket();
        phone.wait(_minute * 59);
        expect(phone.told, isEmpty);
        phone.wait(_minute * 5);
        expect(phone.told, [said]);
      });
    });

    test('stays quiet when off, or while anything is heard', () {
      _onPhone((phone) {
        phone.connect(_Radio());
        phone.wait(_hour * 10);
        expect(phone.told, isEmpty);
      });
      _onPhone(settings: on, (phone) {
        final radio = _Radio();
        phone.connect(radio);
        for (var i = 0; i < 12; i++) {
          phone.wait(_minute * 50);
          radio.otherPacket();
        }
        expect(phone.told, isEmpty);
      });
    });

    test('the radio reading its own battery is not hearing something', () {
      _onPhone(settings: on, (phone) {
        final radio = _Radio();
        phone.connect(radio);
        for (var i = 0; i < 13; i++) {
          phone.wait(_minute * 5);
          radio.ownReading();
        }
        expect(phone.told, [said]);
      });
    });

    test('time without a radio does not count', () {
      _onPhone(settings: on, (phone) {
        phone.connect(_Radio());
        phone.wait(_minute * 50);
        phone.disconnect();
        phone.wait(_hour * 5);
        expect(phone.told, isEmpty);
        phone.connect(_Radio());
        phone.wait(_minute * 50);
        expect(phone.told, isEmpty);
        phone.wait(_minute * 15);
        expect(phone.told, [said]);

        // Told is told, until something is heard.
        phone.disconnect();
        phone.connect(_Radio());
        phone.wait(_hour * 5);
        expect(phone.told, isEmpty);

        // Another radio is another matter.
        phone.disconnect();
        phone.connect(_Radio(key: _spare));
        phone.wait(_minute * 65);
        expect(phone.told, [said]);
      });
    });

    test('turned on later, it says how long it really was', () {
      _onPhone((phone) {
        phone.connect(_Radio());
        phone.wait(_hour * 3 + _minute * 10);
        phone.change(on);
        phone.wait(_minute * 3);
        expect(phone.told.single, contains('Nothing received for 3 hours.'));
      });
    });

    test('a phone clock set back starts the count again', () {
      _onPhone(settings: on, (phone) {
        phone.connect(_Radio());
        phone.wait(_minute * 30);
        phone.setBy = -_hour * 8;
        phone.wait(_minute * 50);
        expect(phone.told, isEmpty);
        phone.wait(_minute * 15);
        expect(phone.told, [said]);
      });
    });
  });

  group('the radio stopped answering', () {
    const said =
        'The radio stopped answering: Open the app to reconnect. If that '
        'doesn’t help, turn the radio off and on again.';

    test('asked about every 2 minutes, only while nothing comes in', () {
      _onPhone((phone) {
        final radio = _Radio();
        phone.connect(radio);
        phone.wait(_hour);
        expect(radio.checks, 30);
        for (var i = 0; i < 60; i++) {
          radio.otherPacket();
          phone.wait(_minute);
        }
        expect(radio.checks, 30);
        expect(phone.stuck, isFalse);
        expect(phone.told, isEmpty);
      });
    });

    test('two missed answers in a row show it, one does not', () {
      _onPhone((phone) {
        final radio = _Radio();
        phone.connect(radio);
        phone.wait(_minute * 3);
        radio.silent = true;
        phone.wait(_minute * 2);
        expect(radio.checks, 2);
        radio.silent = false;
        phone.wait(_minute * 2);
        radio.silent = true;
        phone.wait(_minute * 2);
        expect(phone.stuck, isFalse, reason: 'not in a row');
        phone.wait(_minute * 2);
        expect(phone.stuck, isTrue);
        expect(phone.told, [said]);
      });
    });

    test('told once, and over as soon as anything comes in', () {
      _onPhone((phone) {
        final radio = _Radio();
        phone.connect(radio);
        radio.silent = true;
        phone.wait(_hour);
        expect(phone.told, [said]);
        expect(phone.stuck, isTrue);
        radio.otherPacket();
        phone.wait(const Duration(seconds: 1));
        expect(phone.stuck, isFalse);
        expect(phone.banner, [true, false]);

        // The next time is told again.
        phone.wait(_hour);
        expect(phone.told, [said]);
      });
    });

    test('with the app in front, the banner is enough', () {
      _onPhone((phone) {
        phone.inFront = true;
        final radio = _Radio()..silent = false;
        phone.connect(radio);
        radio.silent = true;
        phone.wait(_minute * 30);
        expect(phone.stuck, isTrue);
        expect(phone.told, isEmpty);
        phone.inFront = false;
        phone.wait(_hour);
        expect(phone.told, [said]);
      });
    });

    test('an error is an answer', () {
      _onPhone((phone) {
        final radio = _Radio();
        phone.connect(radio);
        radio.link.onSend = (_) => [errorFrame(RadioErrorCode.badState)];
        phone.wait(_hour);
        expect(phone.stuck, isFalse);
      });
    });

    test('not mixed up with hearing nothing', () {
      _onPhone(settings: const MeshAlertSettings(quiet: true), (phone) {
        final radio = _Radio();
        phone.connect(radio);
        phone.wait(_minute * 30);
        radio.silent = true;
        phone.wait(_hour * 3);
        expect(phone.told, [said]);
        radio.silent = false;
        phone.wait(_minute * 5);
        expect(phone.told.single, contains('Nothing received for 3 hours.'));
      });
    });

    test('waits its turn behind other commands, and never piles up', () {
      _onPhone((phone) {
        final radio = _Radio();
        phone.connect(radio);
        radio.silent = true;
        final session = phone._sync!.session;
        for (var i = 0; i < 100; i++) {
          session.run(const SendSelfAdvert()).ignore();
        }
        phone.wait(_minute * 8);
        expect(radio.checks, 0, reason: 'the others still wait for answers');
        phone.wait(_minute * 1);
        expect(radio.checks, 1);
      });
    });

    test('keeps out of the way of a firmware update', () {
      _onPhone((phone) {
        final radio = _Radio();
        phone.connect(radio);
        final updating = phone.container.read(updatingFirmwareProvider.notifier)
          ..set(true);
        radio.silent = true;
        phone.wait(_hour);
        expect(radio.checks, 0);
        expect(phone.stuck, isFalse);
        updating.set(false);
        phone.wait(_minute * 5);
        expect(phone.stuck, isTrue);

        // Forgotten when the radio restarts with its new firmware.
        updating.set(true);
        phone.disconnect();
        final again = _Radio();
        phone.connect(again);
        phone.wait(_minute * 5);
        expect(again.checks, 2);
      });
    });

    test('nothing runs without a radio, or twice after reconnecting', () {
      fakeAsync((async) {
        final phone = _Phone(async);
        phone.wait(_minute);
        final idle = async.periodicTimerCount;
        phone.connect(_Radio());
        final running = async.periodicTimerCount;
        expect(running, greaterThan(idle));
        for (var i = 0; i < 5; i++) {
          phone.disconnect();
          phone.wait(_minute * 5);
          expect(async.pendingTimers, hasLength(idle));
          phone.connect(_Radio());
          expect(async.periodicTimerCount, running);
        }
        phone.close();
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('reconnecting closes the link and gets the same radio back', () async {
      final stuck = _Radio(), again = _Radio();
      final connector = _Connector([stuck, again]);
      final db = MeshDatabase.inMemory();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          radioConnectorProvider.overrideWithValue(connector),
          reconnectDelaysProvider.overrideWithValue(const [Duration.zero]),
        ],
      );
      final states = <RadioConnectionState>[];
      container.listen(connectionProvider, (_, next) => states.add(next));
      final controller = container.read(connectionProvider.notifier);
      await controller.reconnect(); // no radio yet, so nothing to do
      expect(connector.opened, isEmpty);

      await controller.connect(_target);
      expect(states.last, isA<Connected>());
      stuck.silent = true;
      states.clear();
      final closed = stuck.link.done;
      await controller.reconnect();
      await closed;
      expect(
        states.single,
        isA<Reconnecting>()
            .having((s) => s.radioKey, 'radio', _key(_base))
            .having((s) => s.error, 'error', isNull),
      );
      while (states.last is! Connected) {
        await pumpEventQueue();
      }
      expect(connector.opened, [_target, _target]);
      expect(states, hasLength(2), reason: 'the closed link counts once');

      await controller.disconnect();
      container.dispose();
      await db.close();
    });

    test('changed radio settings do not start it over', () {
      _onPhone((phone) {
        final radio = _Radio();
        phone.connect(radio);
        radio.silent = true;
        phone.wait(_minute * 3);
        phone._connection.show(
          Connected(
            radio: phone._sync!.radio!,
            sync: phone._sync!,
            target: _target,
          ),
        );
        phone.wait(_minute * 2);
        expect(phone.stuck, isTrue);
      });
    });
  });

  group('a new node', () {
    final t = DateTime(2026, 12, 30);
    NewNode node(String name, {int type = 1}) =>
        (key: name, name: name, type: type);

    test('the rule: together, and not more often than every 10 minutes', () {
      final nodes = NewNodes();
      List<String> take(Duration at) => [
        for (final n in nodes.take(t.add(at))) n.name,
      ];
      expect(take(Duration.zero), isEmpty);
      nodes
        ..add(node('A'))
        ..add(node('B'));
      expect(take(_minute), ['A', 'B']);
      nodes.add(node('C'));
      expect(take(_minute * 10), isEmpty);
      nodes.add(node('D'));
      expect(take(_minute * 11), ['C', 'D']);
      nodes
        ..add(node('E'))
        ..clear();
      expect(take(_hour), isEmpty);
    });

    test('the rule: a clock set back waits 10 minutes from there', () {
      final nodes = NewNodes()..add(node('A'));
      expect(nodes.take(t), hasLength(1));
      nodes.add(node('B'));
      final back = t.subtract(_day);
      expect(nodes.take(back), isEmpty);
      expect(nodes.take(back.add(_minute * 9)), isEmpty);
      expect(nodes.take(back.add(_minute * 10)), hasLength(1));
    });

    test('the words: one with its kind, more by name, long lists cut', () {
      String text(List<NewNode> nodes) {
        final (:title, :body) = newNodesText(l10n, nodes);
        return '$title: $body';
      }

      expect(
        text([node('Hilltop', type: 2)]),
        'New node: Hilltop: Repeater, heard for the first time',
      );
      expect(text([node('A')]), endsWith('Person, heard for the first time'));
      final all = [for (final n in 'ABCDE'.split('')) node(n)];
      expect(text(all.sublist(0, 2)), '2 new nodes: A and B');
      expect(text(all.sublist(0, 3)), '3 new nodes: A, B and C');
      expect(text(all.sublist(0, 4)), '4 new nodes: A, B, C and 1 more');
      expect(text(all), '5 new nodes: A, B, C and 2 more');
    });

    const on = MeshAlertSettings(newNodes: true);

    test('told once, by name and kind', () {
      _onPhone(settings: on, (phone) {
        final radio = _Radio();
        phone.connect(radio);
        phone.wait(_minute * 5);
        radio.advert(0x21, name: 'Hilltop', type: 2);
        phone.wait(_minute);
        expect(phone.notifier.shown.single.chat.thread, isEmpty);
        expect(phone.told, [
          'New node: Hilltop: Repeater, heard for the first time',
        ]);
        phone.wait(_hour);
        radio.advert(0x21, name: 'Hilltop', type: 2);
        phone.wait(_hour);
        expect(phone.told, isEmpty);
      });
    });

    test('stays quiet when off, and those heard by then are known', () {
      _onPhone((phone) {
        final radio = _Radio();
        phone.connect(radio);
        phone.wait(_minute * 5);
        radio.advert(0x21, name: 'Hilltop');
        phone.wait(_minute);
        phone.change(on);
        radio.advert(0x21, name: 'Hilltop');
        phone.wait(_minute * 20);
        expect(phone.told, isEmpty);
      });
    });

    test('nothing in the first minutes, also after connecting again', () {
      _onPhone(settings: on, (phone) {
        void early(int byte) {
          final radio = _Radio();
          phone.connect(radio);
          phone.wait(_minute * 2.9);
          radio.advert(byte, name: 'Early');
          phone.wait(_minute * 20);
          radio.advert(byte, name: 'Early');
          phone.wait(_minute * 20);
          expect(phone.told, isEmpty);
          phone.disconnect();
        }

        early(0x21);
        early(0x22);
      });
    });

    test('a contact, a node heard nearby or one in the journal is known', () {
      _onPhone(settings: on, (phone) {
        phone.heardBefore(0x21, _day * 200);
        final radio = _Radio(contacts: [_contact()]);
        phone.connect(radio);
        phone.later(
          phone.store.saveDiscovered(
            _key(_base),
            (decodeFrame(
              contactFrame('Nearby', keyByte: 0x22),
            ) as ContactEntry).contact,
          ),
        );
        phone.wait(_minute * 5);
        radio
          ..advert(_alice, name: 'Alice', known: true)
          ..advert(0x21, name: 'Logged')
          ..advert(0x22, name: 'Nearby')
          ..advert(_base, name: 'Base');
        phone.wait(_minute * 20);
        expect(phone.told, isEmpty);
      });
    });

    test('new though the radio adds it as a contact straight away', () {
      _onPhone(settings: on, (phone) {
        final radio = _Radio(contacts: []);
        phone.connect(radio);
        phone.wait(_minute * 5);
        radio.advert(_alice, name: 'Alice', known: true);
        phone.wait(_minute);
        expect(phone.told, [
          'New node: Alice: Person, heard for the first time',
        ]);
      });
    });

    test('several come together, at most once every 10 minutes', () {
      _onPhone(settings: on, (phone) {
        var radio = _Radio();
        phone.connect(radio);
        phone.wait(_minute * 5);
        radio
          ..advert(0x21, name: 'A')
          ..advert(0x22, name: 'B')
          ..advert(0x21, name: 'A')
          ..advert(0x23, name: 'C');
        phone.wait(_minute);
        expect(phone.told, ['3 new nodes: A, B and C']);

        radio.advert(0x24, name: 'D');
        phone.wait(_minute * 2);
        // A dropped link neither loses one nor makes for more of them.
        phone.disconnect();
        phone.connect(radio = _Radio());
        phone.wait(_minute * 4);
        radio.advert(0x25, name: 'E');
        phone.wait(_minute);
        expect(phone.told, isEmpty);
        phone.wait(_minute * 4);
        expect(phone.told, ['2 new nodes: D and E']);
      });
    });

    test('turned off, those waiting are dropped', () {
      _onPhone(settings: on, (phone) {
        final radio = _Radio();
        phone.connect(radio);
        phone.wait(_minute * 5);
        radio.advert(0x21, name: 'A');
        phone.wait(_minute);
        expect(phone.told, hasLength(1));
        radio.advert(0x22, name: 'B');
        phone.wait(_minute);
        phone.change(const MeshAlertSettings());
        phone.wait(_minute * 2);
        phone.change(on);
        phone.wait(_minute * 20);
        expect(phone.told, isEmpty);
      });
    });

    test('one without a name goes by the start of its key', () {
      _onPhone(settings: on, (phone) {
        final radio = _Radio();
        phone.connect(radio);
        phone.wait(_minute * 5);
        radio.advert(0x21);
        phone.wait(_minute);
        expect(phone.told.single, startsWith('New node: 21212121:'));
      });
    });

    test('known to one radio, new to another', () {
      _onPhone(settings: on, (phone) {
        phone.heardBefore(0x21, _day);
        final radio = _Radio(key: _spare);
        phone.connect(radio);
        phone.wait(_minute * 5);
        radio.advert(0x21, name: 'Hilltop');
        phone.wait(_minute);
        expect(phone.told, hasLength(1));
      });
    });

    test('changed radio settings do not start the first minutes again', () {
      _onPhone(settings: on, (phone) {
        final radio = _Radio();
        phone.connect(radio);
        phone.wait(_minute * 5);
        phone._connection.show(
          Connected(
            radio: phone._sync!.radio!,
            sync: phone._sync!,
            target: _target,
          ),
        );
        radio.advert(0x21, name: 'Hilltop');
        phone.wait(_minute);
        expect(phone.told, hasLength(1));
      });
    });
  });
}
