// The second PIN that calls for help: that it does, in exactly the words and
// frames of an ordinary SOS, and that nothing on the phone shows it.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/app_pin.dart';
import 'package:notoryx_core/app/auto_send.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/demo.dart';
import 'package:notoryx_core/app/keep_alive.dart';
import 'package:notoryx_core/app/network_scan.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/quiet_call.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/radios.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/safety_radios.dart';
import 'package:notoryx_core/app/stay_awake.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/sos_ask.dart';

import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/pin_fakes.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

class _Connection extends ConnectionController {
  _Connection(this._first);

  final RadioConnectionState _first;

  @override
  RadioConnectionState build() => _first;

  void show(RadioConnectionState now) => state = now;
}

/// What the phone's own notification for the background service said.
class _Keeper implements BackgroundKeeper {
  final said = <String>[];

  @override
  Future<void> stop() async {}

  @override
  Future<bool> batteryUnrestricted() async => true;

  @override
  Future<void> requestBatteryUnrestricted() async {}

  @override
  Future<void> start(String text) async => said.add(text);
}

/// What the phone was asked about its sleep.
class _Awake implements StayAwake {
  Duration held = Duration.zero;
  DateTime? wakes;
  void Function()? due;

  @override
  Future<bool?> onTime() async => true;

  @override
  Future<void> askOnTime() async {}

  @override
  void hold(Duration limit) => held = limit;

  @override
  void wakeAt(DateTime? at) => wakes = at;

  @override
  void onDue(void Function()? due) => this.due = due;
}

final _holdProvider = Provider((ref) => autoSendHold(ref));

/// A direct message from the person whose key is all [keyByte].
List<int> contactMessageFrame(String text, {required int keyByte}) => [
  ResponseCode.contactMessageV3,
  12,
  0,
  0,
  ...List.filled(6, keyByte),
  0,
  TextType.plain.value,
  ...u32(1767100000 + keyByte),
  ...utf8.encode(text),
];

const _real = '2580';
const _second = '1379';

/// A phone with a radio, both PINs, and an app that can be closed and opened
/// again. The app runs in fake time. The database needs turns of the real
/// event loop, so time passes in steps with some of those between.
class _Phone {
  _Phone(this.vault);

  static Future<_Phone> start({MemoryPinVault? vault}) async {
    final p = _Phone(vault ?? MemoryPinVault())
      ..radio.queue.clear()
      ..radio.refuseText = false;
    p.radio0 = await p.wait(() => p.sync.start(now: p.now()));
    await p.wait(() => p.store.saveSetting(appLockSetting, lockOn));
    await p.wait(() async {
      final c = ProviderContainer(overrides: pinTestOverrides(p.vault));
      await c.read(appPinProvider.notifier).setPin(_real);
      await c.read(appPinProvider.notifier).setDuress(_second);
      c.dispose();
    });
    // #trail gets the SOS.
    await p.wait(() => p.store.saveSetting(safetyTargetSetting, 'c:1'));
    await p.open();
    return p;
  }

  Future<void> close() async {
    _in(app.dispose);
    await settle();
    _in(() => unawaited(sync.stop()));
    await settle();
    await db.close().timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  static const lockOn = '{"enabled":true,"seconds":60,"method":"pin"}';

  final async = FakeAsync();
  final MemoryPinVault vault;
  final db = MeshDatabase.inMemory();
  late final store = MeshStore(db, clock: now);
  final link = FakeRadioLink();
  late final ScriptedRadio radio = ScriptedRadio(link);
  late final MeshSync sync = _in(() => MeshSync(RadioSession(link), store));
  late final ConnectedRadio radio0;
  final notifier = FakeNotifier();
  final keeper = _Keeper();
  final awake = _Awake();
  late ProviderContainer app;
  LatLng? here = const LatLng(35.3, -83.8);

  /// What the phone knows of its place without looking, and how often it was
  /// told to look.
  ({LatLng at, DateTime time})? known;
  int looks = 0;

  /// How long the phone looks for its place.
  Duration finding = Duration.zero;

  /// How long the phone slept: its clock went on, and no timer did.
  Duration slept = Duration.zero;

  /// How long a PIN takes to check.
  Duration checking = Duration.zero;

  /// How often the phone was asked for its place in a way that can open a
  /// question on the screen.
  int asked = 0;

  /// The question whether the app may look for the phone, while it isn't
  /// answered. Null when that was settled before.
  Completer<LatLng?>? question;

  DateTime now() => DateTime.utc(2026, 12, 30, 9).add(async.elapsed + slept);

  Connected get connected => Connected(
    radio: radio0,
    sync: sync,
    target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
  );

  T _in<T>(T Function() work) => async.run((_) => work());

  /// Opens the app, as after it was closed or killed.
  Future<void> open({bool withRadio = true}) {
    _in(() {
      app = ProviderContainer(
        overrides: [
          ...pinTestOverrides(
            vault,
            working: () => Future<void>.delayed(checking),
          ),
          databaseProvider.overrideWithValue(db),
          storeProvider.overrideWithValue(store),
          safetyClockProvider.overrideWithValue(now),
          appLockClockProvider.overrideWithValue(now),
          phoneNotifierProvider.overrideWithValue(notifier),
          keepAliveProvider.overrideWithValue(keeper),
          foregroundCheckProvider.overrideWithValue(() => false),
          phonePositionProvider.overrideWithValue(() async {
            asked++;
            if (question case final open?) return open.future;
            await Future<void>.delayed(finding);
            return here;
          }),
          asksForPositionProvider.overrideWithValue(
            () async => question != null,
          ),
          allowedPhonePositionProvider.overrideWithValue(() async {
            looks++;
            if (question != null) return null;
            await Future<void>.delayed(finding);
            return here;
          }),
          knownPhonePositionProvider.overrideWithValue(() async => known),
          stayAwakeProvider.overrideWithValue(awake),
          connectionProvider.overrideWith(
            () => _Connection(withRadio ? connected : const Disconnected()),
          ),
        ],
      );
      for (final p in <ProviderListenable<Object?>>[
        quietCallProvider,
        quietReportProvider,
        shownSafetyProvider,
        safetyProvider,
        messageAlertsProvider,
        sosWatchdogProvider,
        keepAliveWatcherProvider,
        appLockProvider,
      ]) {
        app.listen(p, (_, _) {});
      }
    });
    return settle();
  }

  Future<void> kill() {
    _in(app.dispose);
    return settle();
  }

  /// Lets the radio and the database catch up, in next to no time.
  Future<void> settle([int rounds = 15]) async {
    for (var i = 0; i < rounds; i++) {
      async.elapse(const Duration(milliseconds: 1));
      await pumpEventQueue(times: 2);
    }
  }

  Future<T> wait<T>(Future<T> Function() work) async {
    T? result;
    var done = false;
    Object? error;
    _in(() {
      work().then<void>(
        (v) {
          result = v;
          done = true;
        },
        onError: (Object e) {
          error = e;
        },
      );
    });
    for (var i = 0; i < 300 && !done && error == null; i++) {
      await settle(1);
    }
    if (error case final e?) throw StateError('$e');
    if (!done) throw StateError('not done');
    return result as T;
  }

  Future<void> connect(bool on) {
    _in(
      () => (app.read(connectionProvider.notifier) as _Connection).show(
        on ? connected : const Disconnected(),
      ),
    );
    return settle();
  }

  Future<PinMatch> enter(String pin) async {
    final m = await wait(
      () => app.read(appLockProvider.notifier).unlockWithPin(pin),
    );
    await settle();
    return m.match;
  }

  Future<void> lock() {
    _in(app.read(appLockProvider.notifier).lockNow);
    return settle();
  }

  /// The person leaves the app and comes straight back.
  void lookAway() => _in(() {
    app.read(appLockProvider.notifier)
      ..left()
      ..returned();
  });

  bool get locked => app.read(appLockProvider).locked;

  Future<void> choose(SecondPinUse use, {String? text}) => wait(
    () => app.read(quietCallProvider.notifier).setChoice(use, text: text),
  );

  Future<void> practise() =>
      wait(() => app.read(quietCallProvider.notifier).startPractice());

  Future<void> after(Duration time) async {
    var left = time;
    while (left > Duration.zero) {
      // Small steps at first, where the 15 seconds count.
      final step = time - left < const Duration(seconds: 20)
          ? const Duration(milliseconds: 500)
          : const Duration(seconds: 5);
      async.elapse(left < step ? left : step);
      left -= step;
      await pumpEventQueue(times: 3);
    }
    await settle();
  }

  /// The time is up, and a little more.
  Future<void> wayOut() => after(const Duration(seconds: 17));

  QuietCall? get call => app.read(quietCallProvider).call;
  QuietCall? get report => app.read(quietReportProvider);
  SafetyState get safety => app.read(safetyProvider).requireValue;
  SafetyState get shown => app.read(shownSafetyProvider);

  /// Everything the radio was asked to send over the air.
  List<List<int>> get onAir => [
    for (final f in link.sent)
      if (f[0] == CommandCode.sendTextMessage ||
          f[0] == CommandCode.sendChannelText ||
          f[0] == CommandCode.sendSelfAdvert ||
          f[0] == CommandCode.sendChannelTextInArea ||
          f[0] == CommandCode.setFloodScope)
        f,
  ];

  /// The first byte of every person a direct message went to, and the slot
  /// of every channel post, in order.
  List<String> get wentTo => [
    for (final f in link.sent)
      if (f[0] == CommandCode.sendTextMessage)
        'd:${f[7]}'
      else if (f[0] == CommandCode.sendChannelText)
        'c:${f[2]}',
  ];

  Safety get calls => app.read(safetyProvider.notifier);
  QuietCalls get quiet => app.read(quietCallProvider.notifier);

  /// The phone sleeps for [time], and then wakes up.
  Future<void> sleep(Duration time) async {
    slept += time;
    _in(quiet.catchUp);
    await after(const Duration(seconds: 1));
  }

  /// Another app puts #trail and #chat in each other's place, and nobody has
  /// said yet what to do about it.
  Future<void> swap() async {
    final (one, two) = (radio.channels[1]!, radio.channels[2]!);
    radio.channels
      ..[1] = two
      ..[2] = one;
    await wait(() => sync.start(now: now()));
  }

  Future<List<Message>> stored() => wait(() => db.select(db.messages).get());

  /// A second radio that calls for help too. It has #trail in slot 2.
  Future<(ScriptedRadio, MeshSync)> second() async {
    final link2 = FakeRadioLink();
    final radio2 = ScriptedRadio(link2)
      ..key = List.filled(32, 7)
      ..channels[1] = ('#chat', List.filled(16, 0x22))
      ..channels[2] = ('#trail', List.filled(16, 0x11));
    final sync2 = _in(() => MeshSync(RadioSession(link2), store));
    final self2 = await wait(() => sync2.start(now: now()));
    await wait(() => store.saveSetting(sosOnAllSetting, '1'));
    await kill();
    await open();
    _in(
      () => app.read(otherRadiosProvider.notifier).show([
        OtherRadio(
          id: 1,
          target: const BleTarget(deviceId: 'bb', label: 'y', rssi: -60),
          state: Connected(
            radio: self2,
            sync: sync2,
            target: const BleTarget(deviceId: 'bb', label: 'y', rssi: -60),
          ),
          radioKey: self2.key,
          radioName: 'Second',
        ),
      ]),
    );
    await settle();
    return (radio2, sync2);
  }

  Future<void> hear(List<int> frame) {
    _in(() {
      radio.queue.add(frame);
      link.emit([PushCode.messagesWaiting]);
    });
    return settle(40);
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Runs [body] with a phone in fake time.
  void phone(
    String what,
    Future<void> Function(_Phone p) body, {
    MemoryPinVault Function()? vault,
  }) => test(what, () async {
    final p = await _Phone.start(vault: vault?.call());
    try {
      await body(p);
    } finally {
      await p.close();
    }
  });

  group('PINs that one slip turns into each other', () {
    test('are too close', () {
      for (final (a, b) in [
        ('2580', '2580'), // the same
        ('2580', '2581'), // one wrong
        ('2580', '9580'),
        ('2580', '258'), // one left out
        ('2580', '25880'), // one too many
        ('2580', '02580'),
        ('2580', '5280'), // neighbours swapped
        ('2580', '2508'),
      ]) {
        expect(pinsTooClose(a, b), isTrue, reason: '$a $b');
        expect(pinsTooClose(b, a), isTrue, reason: '$b $a');
      }
    });

    test('two places apart are not', () {
      for (final (a, b) in [
        ('2580', '1379'),
        ('2580', '2591'),
        ('2580', '8520'),
        ('2580', '258000'),
        ('2580', '0258'),
      ]) {
        expect(pinsTooClose(a, b), isFalse, reason: '$a $b');
        expect(pinsTooClose(b, a), isFalse, reason: '$b $a');
      }
    });
  });

  phone('unless it was chosen, the second PIN sends nothing', (p) async {
    expect(p.app.read(quietCallProvider).choice.use, SecondPinUse.nothing);
    expect(await p.enter(_second), PinMatch.duress);
    await p.after(const Duration(minutes: 20));
    expect(p.onAir, isEmpty);
    expect(p.call, isNull);
    expect(p.safety.sosActive, isFalse);
  });

  group('an SOS while the phone would ask to be found', () {
    void allow(_Phone p) {
      final question = p.question!;
      p.question = null;
      question.complete(p.here);
    }

    phone('goes out first and asks then', (p) async {
      p.question = Completer();
      final before = p.now();
      await p.wait(p.calls.sendSos);
      expect(p.radio.sentTexts, ['SOS - I need help. Position unknown.']);
      expect(p.now().difference(before), lessThan(const Duration(seconds: 1)));
      await p.settle();
      expect(p.asked, 1);

      // Left open, it holds up no repeat and isn't asked again.
      await p.after(const Duration(minutes: 6));
      expect(p.radio.sentTexts, hasLength(2));
      expect(p.asked, 1);
    });

    phone('goes out again with the position once it is allowed', (p) async {
      p.question = Completer();
      await p.wait(p.calls.sendSos);
      await p.settle();
      allow(p);
      await p.after(const Duration(seconds: 2));
      expect(p.radio.sentTexts, [
        'SOS - I need help. Position unknown.',
        'SOS (2) - I need help. Position 35.30000,-83.80000',
      ]);
    });

    phone('sends nothing more when it had the radio’s position', (p) async {
      p.radio
        ..latitude = 35.5
        ..longitude = -83.5;
      p.question = Completer();
      await p.wait(p.calls.sendSos);
      await p.settle();
      allow(p);
      await p.after(const Duration(seconds: 2));
      expect(p.radio.sentTexts, [
        'SOS - I need help. Position 35.50000,-83.50000',
      ]);
    });

    phone('sends nothing more when it is refused or the SOS is over', (
      p,
    ) async {
      p.question = Completer();
      await p.wait(p.calls.sendSos);
      await p.settle();
      await p.wait(() => p.calls.endSos(allClear: false));
      allow(p);
      await p.after(const Duration(seconds: 2));
      expect(p.radio.sentTexts, hasLength(1));

      p
        ..question = Completer()
        ..here = null;
      await p.wait(p.calls.sendSos);
      await p.settle();
      allow(p);
      await p.after(const Duration(seconds: 2));
      expect(p.radio.sentTexts, hasLength(2));
    });

    phone('asks nothing when the second PIN began it', (p) async {
      await p.choose(SecondPinUse.sos);
      p.question = Completer();
      await p.enter(_second);
      await p.after(const Duration(minutes: 6));
      expect(p.radio.sentTexts, hasLength(2));
      expect(p.asked, 0);
    });
  });

  phone('it sends an SOS after 15 seconds and repeats it', (p) async {
    await p.choose(SecondPinUse.sos);
    expect(await p.enter(_second), PinMatch.duress);
    await p.after(const Duration(seconds: 14));
    expect(p.onAir, isEmpty);
    await p.after(const Duration(seconds: 2));
    expect(p.radio.sentTexts, [
      'SOS - I need help. Position 35.30000,-83.80000',
    ]);
    await p.after(const Duration(minutes: 6));
    expect(p.radio.sentTexts, hasLength(2));
    expect(p.radio.sentTexts.last, startsWith('SOS (2) - I need help.'));
    // Nothing that could open a question on the covered screen.
    expect(p.asked, 0);
  });

  test('what goes out is frame for frame an ordinary SOS', () async {
    Future<List<List<int>>> frames({required bool quiet}) async {
      final p = await _Phone.start();
      // A person too, so that it goes out both ways.
      await p.wait(
        () => p.store.saveSetting(tripContactsSetting, jsonEncode(['01' * 32])),
      );
      await p.kill();
      await p.open();
      await p.choose(quiet ? SecondPinUse.sos : SecondPinUse.nothing);
      await p.enter(quiet ? _second : _real);
      await p.after(const Duration(seconds: 15));
      if (!quiet) {
        await p.wait(() => p.app.read(safetyProvider.notifier).sendSos());
      }
      await p.after(const Duration(minutes: 11));
      await p.close();
      return p.onAir;
    }

    final quiet = await frames(quiet: true), open = await frames(quiet: false);
    expect(
      open.where((f) => f[0] == CommandCode.sendChannelText),
      hasLength(3),
    );
    expect(open.map((f) => f[0]), contains(CommandCode.sendTextMessage));
    // All but the time each one carries, which can be a second apart.
    String bare(List<int> f) {
      final text = f.indexOf(0x53); // the S of SOS
      return '${f.sublist(0, 2)} ${f.length} '
          '${utf8.decode(f.sublist(text < 0 ? 0 : text), allowMalformed: true)}';
    }

    expect(quiet.map(bare), open.map(bare));
  });

  phone('the real PIN within the time cancels, and nothing is left', (p) async {
    await p.choose(SecondPinUse.sos);
    await p.enter(_second);
    await p.after(const Duration(seconds: 12));
    // Looking away locks at once, so that there is a pad to type it on.
    p.lookAway();
    expect(p.locked, isTrue);
    expect(await p.enter(_real), PinMatch.real);
    await p.after(const Duration(minutes: 20));
    expect(p.onAir, isEmpty);
    expect(p.call, isNull);
    expect(p.report, isNull);
    expect(p.vault.values.keys, isNot(contains(quietCallName)));
  });

  phone('looking away just after the second PIN locks without the choice '
      'too, so it tells nothing', (p) async {
    await p.enter(_second);
    await p.after(const Duration(seconds: 5));
    p.lookAway();
    expect(p.locked, isTrue);
    await p.enter(_second);
    await p.after(const Duration(seconds: 16));
    p.lookAway();
    expect(p.locked, isFalse);
  });

  phone('a real PIN still being checked when the time is up was in time', (
    p,
  ) async {
    await p.choose(SecondPinUse.sos);
    await p.enter(_second);
    await p.after(const Duration(seconds: 14));
    p.checking = const Duration(seconds: 2);
    unawaited(
      p._in(() => p.app.read(appLockProvider.notifier).unlockWithPin(_real)),
    );
    await p.after(const Duration(minutes: 1));
    expect(p.onAir, isEmpty);
    expect(p.call, isNull);
  });

  phone('after the time the real PIN shows what was sent, and can end it', (
    p,
  ) async {
    await p.choose(SecondPinUse.sos);
    await p.enter(_second);
    await p.wayOut();
    expect(p.report, isNull);
    await p.lock();
    await p.enter(_real);
    final report = p.report!;
    expect(report.phase, QuietPhase.sent);
    expect(report.rounds.single.to.single.name, '#trail');
    expect(report.rounds.single.to.single.id, isNotNull);
    expect(report.rounds.single.text, p.radio.sentTexts.single);
    expect(p.shown.sosActive, isTrue);
    await p.wait(
      () => p.app.read(safetyProvider.notifier).endSos(allClear: true),
    );
    await p.after(const Duration(minutes: 10));
    expect(p.radio.sentTexts, hasLength(2));
    expect(p.radio.sentTexts.last, startsWith("I'm safe now"));
    expect(p.report!.over, isTrue);
    p._in(p.app.read(quietCallProvider.notifier).dismiss);
    await p.settle();
    expect(p.vault.values.keys, isNot(contains(quietCallName)));
  });

  group('stopped while the phone looks for its place', () {
    Future<void> prepare(_Phone p, SecondPinUse use) async {
      await p.choose(use);
      await p.connect(false);
      await p.enter(_second);
      await p.wayOut();
      await p.lock();
      await p.enter(_real);
      expect(p.report!.phase, QuietPhase.waiting);
      p.finding = const Duration(seconds: 8);
      // What was found at the second PIN isn't new any more.
      p.slept = const Duration(minutes: 2);
      await p.connect(true);
      await p.after(const Duration(seconds: 2));
      expect(p.app.read(quietCallProvider).sending, QuietSending.preparing);
    }

    for (final use in [SecondPinUse.message, SecondPinUse.sos]) {
      phone('${use.name}: nothing goes out', (p) async {
        await prepare(p, use);
        p._in(p.quiet.dismiss);
        await p.after(const Duration(minutes: 10));
        expect(p.onAir, isEmpty);
        expect(p.report, isNull);
        expect(p.safety.sosActive, isFalse);
        expect(p.app.read(quietCallProvider).sending, QuietSending.no);
      });
    }

    phone('left alone, it goes out', (p) async {
      await prepare(p, SecondPinUse.message);
      await p.after(const Duration(seconds: 10));
      expect(p.radio.sentTexts, hasLength(1));
    });

    phone('an SOS ended while its next round is prepared stays ended', (
      p,
    ) async {
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.wayOut();
      await p.lock();
      await p.enter(_real);
      p.finding = const Duration(seconds: 12);
      p.slept = const Duration(minutes: 5);
      p._in(p.quiet.catchUp);
      await p.after(const Duration(seconds: 2));
      await p.wait(() => p.calls.endSos(allClear: false));
      await p.after(const Duration(minutes: 12));
      expect(p.radio.sentTexts, hasLength(1));
      expect(p.safety.sosActive, isFalse);
      expect(p.awake.wakes, isNull);
    });
  });

  group('a phone that sleeps', () {
    for (final (what, wake) in <(String, Future<void> Function(_Phone))>[
      (
        'a word from the radio',
        (p) => p.hear(channelMessageFrame('Sam: hello', channel: 0)),
      ),
      ('a look at the app', (p) async => p._in(p.quiet.catchUp)),
      ('the alarm', (p) async => p._in(p.awake.due!)),
    ]) {
      phone('sends at $what what its timers slept through', (p) async {
        await p.choose(SecondPinUse.sos);
        await p.enter(_second);
        await p.after(const Duration(seconds: 3));
        expect(p.onAir, isEmpty);
        p.slept = const Duration(seconds: 13);
        await wake(p);
        await p.after(const Duration(milliseconds: 500));
        expect(p.radio.sentTexts, hasLength(1));
        // And the next round.
        p.slept += const Duration(minutes: 5);
        await wake(p);
        await p.after(const Duration(milliseconds: 500));
        expect(p.radio.sentTexts, hasLength(2));
        expect(p.radio.sentTexts.last, startsWith('SOS (2)'));
      });
    }

    phone('is kept awake until the call is out, and woken for the next '
        'round', (p) async {
      await p.choose(SecondPinUse.sos);
      final at = p.now();
      await p.enter(_second);
      expect(p.awake.held, greaterThan(quietWait * 2));
      expect(p.awake.wakes!.difference(at).inSeconds, quietWait.inSeconds);
      await p.wayOut();
      expect(
        p.awake.wakes,
        p.safety.sosLastSent!.add(const Duration(minutes: 5)),
      );
      await p.lock();
      await p.enter(_real);
      await p.wait(() => p.calls.endSos(allClear: true));
      await p.settle();
      expect(p.awake.wakes, isNull);
    });

    phone('may sleep again when the real PIN was in time', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.lock();
      await p.enter(_real);
      expect(p.awake.held, Duration.zero);
      expect(p.awake.wakes, isNull);
    });

    phone('is woken for another try', (p) async {
      await p.choose(SecondPinUse.message);
      p.radio.refuseText = true;
      await p.enter(_second);
      await p.wayOut();
      p.radio.refuseText = false;
      final wakes = p.awake.wakes!;
      expect(wakes.isAfter(p.now()), isTrue);
      p.slept = wakes.difference(p.now());
      p._in(p.awake.due!);
      await p.after(const Duration(milliseconds: 500));
      expect(p.radio.sentTexts, hasLength(1));
      expect(p.awake.wakes, isNull);
    });

    phone('is left alone without the choice', (p) async {
      await p.enter(_second);
      await p.wayOut();
      expect(p.awake.held, Duration.zero);
      expect(p.awake.wakes, isNull);
    });
  });

  group('who gets it is fixed when it begins', () {
    Future<void> people(_Phone p, List<int> trip) async {
      for (final n in [1, 2, 3]) {
        p.radio.contacts.add(
          contactFrame('Person $n', keyByte: n, lastModified: 20 + n),
        );
      }
      await p.wait(() => p.sync.start(now: p.now()));
      await p.wait(
        () => p.store.saveSetting(
          tripContactsSetting,
          jsonEncode([for (final n in trip) '0$n' * 32]),
        ),
      );
      await p.kill();
      await p.open();
    }

    phone('a new list under the cover neither changes nor stops it', (p) async {
      await people(p, [1]);
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.after(const Duration(seconds: 5));
      await p.wait(() => p.calls.setTarget(null));
      await p.wait(() => p.calls.removeTripContact('01' * 32));
      await p.wait(() => p.calls.addTripContact('02' * 32));
      await p.wayOut();
      expect(p.wentTo.toSet(), {'c:1', 'd:1'});
      // Also after the app was killed, and by the next round.
      await p.kill();
      await p.open();
      await p.after(const Duration(minutes: 7));
      expect(p.wentTo.toSet(), {'c:1', 'd:1'});
      expect(p.wentTo.where((t) => t == 'c:1').length, greaterThan(1));
      // An answer of someone added since doesn't stop it.
      await p.hear(contactMessageFrame('ok', keyByte: 2));
      expect(p.safety.sosRepeating, isTrue);
      await p.hear(contactMessageFrame('coming', keyByte: 1));
      expect(p.safety.sosRepeating, isFalse);
      // Those who got it hear that it is over.
      await p.lock();
      await p.enter(_real);
      p.link.sent.clear();
      await p.wait(() => p.calls.endSos(allClear: true));
      expect(p.wentTo.toSet(), containsAll(['c:1', 'd:1']));
    });

    phone('a channel put in the place of theirs doesn’t get it, and '
        'theirs does wherever it is', (p) async {
      await people(p, [1]);
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.after(const Duration(seconds: 2));
      p.radio.channels[2] = p.radio.channels[1]!;
      p.radio.channels[1] = ('#other', List.filled(16, 0x22));
      await p.wait(() => p.sync.start(now: p.now()));
      await p.wayOut();
      expect(p.wentTo.toSet(), {'c:2', 'd:1'});
    });

    phone('a deleted channel or contact doesn’t keep it from the others', (
      p,
    ) async {
      await people(p, [1, 3]);
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.after(const Duration(seconds: 2));
      p.radio.channels.remove(1);
      await p.wait(() => p.sync.start(now: p.now()));
      await p.wait(() => p.sync.removeContact(PublicKey.fromHex('03' * 32)));
      await p.wayOut();
      expect(p.wentTo, contains('d:1'));
      expect(p.wentTo, isNot(contains('c:1')));
      expect(p.call!.phase, QuietPhase.sent);
      await p.lock();
      await p.enter(_real);
      // By the name it had, as one that wasn't sent.
      final trail = p.report!.rounds.first.to.firstWhere(
        (t) => t.name == '#trail',
      );
      expect(trail.id, isNull);
    });

    phone('the SOS button goes to those on the page too, while it shows', (
      p,
    ) async {
      await people(p, [1]);
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.wayOut();
      await p.wait(() => p.calls.removeTripContact('01' * 32));
      await p.wait(() => p.calls.addTripContact('02' * 32));
      p.link.sent.clear();
      final buttons = p.app.read(openedSosProvider.notifier);
      await p.wait(buttons.send);
      expect(p.wentTo.toSet(), {'c:1', 'd:1', 'd:2'});
      await p.wait(() => buttons.end(allClear: true));
      await p.after(const Duration(minutes: 1));
      p.link.sent.clear();
      await p.after(const Duration(minutes: 6));
      expect(p.wentTo.toSet(), {'c:1', 'd:1'});
    });

    phone('read and closed, the SOS still goes to them', (p) async {
      await people(p, [1]);
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.wayOut();
      await p.wait(() => p.calls.setTarget(null));
      await p.lock();
      await p.enter(_real);
      p._in(p.quiet.dismiss);
      await p.settle();
      expect(p.report, isNull);
      await p.after(const Duration(minutes: 6));
      expect(p.wentTo.where((t) => t == 'c:1'), hasLength(2));
      await p.wait(() => p.calls.endSos(allClear: false));
      await p.settle();
      expect(p.vault.values.keys, isNot(contains(quietCallName)));
    });
  });

  phone('with nobody chosen, the first SOS under the cover shows', (p) async {
    await p.wait(() => p.calls.setTarget(null));
    await p.enter(_second);
    await p.wait(
      () => sendFirstSos(
        p.calls,
        (thread: 'c:1', name: '#trail', channel: null),
        send: p.app.read(openedSosProvider.notifier).send,
        onError: (_) {},
      ),
    );
    expect(p.radio.sentTexts, hasLength(1));
    expect(p.shown.sosActive, isTrue);
  });

  phone('with a slower radio beside it, the report is there at once and is '
      'filled in later', (p) async {
    final link2 = FakeRadioLink();
    final radio2 = ScriptedRadio(link2)..key = List.filled(32, 7);
    final sync2 = p._in(() => MeshSync(RadioSession(link2), p.store));
    final self2 = await p.wait(() => sync2.start(now: p.now()));
    await p.wait(() => p.store.saveSetting(sosOnAllSetting, '1'));
    await p.kill();
    await p.open();
    p._in(
      () => p.app.read(otherRadiosProvider.notifier).show([
        OtherRadio(
          id: 1,
          target: const BleTarget(deviceId: 'bb', label: 'y', rssi: -60),
          state: Connected(
            radio: self2,
            sync: sync2,
            target: const BleTarget(deviceId: 'bb', label: 'y', rssi: -60),
          ),
          radioKey: self2.key,
          radioName: 'Second',
        ),
      ]),
    );
    final answers = link2.onSend!;
    List<int>? held;
    link2.onSend = (f) {
      if (f[0] != CommandCode.sendChannelText) return answers(f);
      held = f;
      return const [];
    };
    await p.choose(SecondPinUse.message);
    await p.enter(_second);
    await p.after(const Duration(seconds: 16));
    expect(held, isNotNull);
    await p.lock();
    await p.enter(_real);
    expect(p.report!.rounds.single.to.single.name, '#trail');
    expect(p.report!.rounds.single.elsewhere, 0);
    answers(Uint8List.fromList(held!)).forEach(link2.emit);
    await p.settle();
    expect(radio2.sentTexts, hasLength(1));
    expect(p.report!.rounds.single.elsewhere, 1);
    p._in(() => unawaited(sync2.stop()));
    await p.settle();
  });

  group('channels that another app put in each other’s place', () {
    /// A phone whose radio has #chat in slot 2.
    Future<void> withChat(_Phone p) async {
      p.radio.channels[2] = ('#chat', List.filled(16, 0x22));
      await p.wait(() => p.sync.start(now: p.now()));
      await p.kill();
      await p.open();
    }

    for (final (moment, before) in [('before', true), ('after', false)]) {
      phone('$moment the second PIN: the call goes to the one that was chosen, '
          'and only an answer there ends it', (p) async {
        await withChat(p);
        await p.choose(SecondPinUse.sos);
        if (before) await p.swap();
        await p.enter(_second);
        await p.after(const Duration(seconds: 2));
        if (!before) await p.swap();
        await p.wayOut();
        expect(p.wentTo, ['c:2']);
        expect(p.call!.people.single.name, '#trail');
        expect(p.call!.rounds.single.to.single.name, '#trail');
        expect(p.call!.rounds.single.to.single.id, isNotNull);
        await p.hear(channelMessageFrame('Kim: SOS what?', channel: 1));
        expect(p.safety.sosRepeating, isTrue);
        await p.hear(channelMessageFrame('Sam: SOS seen', channel: 2));
        expect(p.safety.sosRepeating, isFalse);
        await p.lock();
        await p.enter(_real);
        await p.wait(() => p.calls.endSos(allClear: true));
        expect(p.wentTo.toSet(), {'c:2'});
      });
    }

    phone('an ordinary SOS, a check-in and “I’m safe” go there too', (p) async {
      await withChat(p);
      await p.swap();
      await p.enter(_real);
      await p.wait(p.calls.sendSos);
      await p.wait(p.calls.checkIn);
      await p.hear(channelMessageFrame('Kim: SOS what?', channel: 1));
      expect(p.safety.sosRepeating, isTrue);
      await p.hear(channelMessageFrame('Sam: SOS seen', channel: 2));
      expect(p.safety.sosRepeating, isFalse);
      await p.wait(p.calls.endSos);
      expect(p.wentTo, ['c:2', 'c:2', 'c:2']);
    });

    phone('a check-in that was missed goes there too', (p) async {
      await withChat(p);
      await p.wait(() => p.calls.startTimer(const Duration(minutes: 30)));
      await p.swap();
      await p.wait(p.calls.sendMissed);
      expect(p.wentTo, ['c:2']);
    });

    phone('a main chat chosen since is the one that the page shows', (p) async {
      await withChat(p);
      await p.swap();
      await p.enter(_real);
      await p.wait(() => p.calls.setTarget('c:1'));
      expect(p.safety.targetName, '#chat');
      await p.wait(p.calls.sendSos);
      expect(p.wentTo, ['c:1']);
      await p.kill();
      await p.open();
      await p.wait(p.calls.sendSos);
      expect(p.wentTo, ['c:1', 'c:1']);
    });

    phone('a main chat kept without its key gets it once, from before the '
        'change', (p) async {
      p.radio.channels[2] = ('#chat', List.filled(16, 0x22));
      await p.wait(() => p.sync.start(now: p.now()));
      await p.kill();
      await p.swap();
      await p.wait(() => p.store.removeSetting(safetyTargetChannelSetting));
      await p.open();
      expect(p.safety.targetName, '#trail');
      await p.wait(p.calls.sendSos);
      expect(p.wentTo, ['c:2']);
    });

    phone('the radio’s version kept, it still goes to the one chosen', (
      p,
    ) async {
      await withChat(p);
      await p.swap();
      await p.wait(() => p.sync.keepRadioChannel(1));
      await p.wait(() => p.sync.keepRadioChannel(2));
      await p.wait(p.calls.sendSos);
      expect(p.wentTo, ['c:2']);
    });

    phone('on no radio any more: nothing goes to who is in its place', (
      p,
    ) async {
      await p.enter(_real);
      p.radio.channels[1] = ('#other', List.filled(16, 0x33));
      await p.wait(() => p.sync.start(now: p.now()));
      await expectLater(p.wait(p.calls.sendSos), throwsStateError);
      expect(p.onAir, isEmpty);
    });

    phone('a second radio, changed as well, sends to the one chosen', (
      p,
    ) async {
      await withChat(p);
      final (radio2, sync2) = await p.second();
      // Both radios have the two swapped, and neither was looked at.
      await p.swap();
      radio2.channels
        ..[1] = ('#trail', List.filled(16, 0x11))
        ..[2] = ('#chat', List.filled(16, 0x22));
      await p.wait(() => sync2.start(now: p.now()));
      List<int> slots() => [
        for (final f in (radio2.link).sent)
          if (f[0] == CommandCode.sendChannelText) f[2],
      ];
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.wayOut();
      expect(p.wentTo, ['c:2']);
      expect(slots(), [1]);
      await p.lock();
      await p.enter(_real);
      await p.wait(p.calls.endSos);
      await p.after(const Duration(seconds: 2));
      expect(p.wentTo, ['c:2', 'c:2']);
      expect(slots(), [1, 1]);
      p._in(() => unawaited(sync2.stop()));
      await p.settle();
    });
  });

  phone('one channel in two places gets it once', (p) async {
    p.radio.channels[2] = p.radio.channels[1]!;
    await p.wait(() => p.sync.start(now: p.now()));
    await p.choose(SecondPinUse.sos);
    await p.enter(_second);
    await p.wayOut();
    await p.lock();
    await p.enter(_real);
    await p.wait(() => p.calls.setTarget('c:2'));
    p.link.sent.clear();
    await p.wait(p.calls.sendSos);
    expect(p.wentTo, hasLength(1));
  });

  group('a list changed under the cover', () {
    Future<void> change(_Phone p) async {
      await p.wait(() => p.calls.setTarget(null));
      await p.wait(() => p.calls.addTripContact('02' * 32));
      // The page shows it, as it would without a cover.
      expect(p.safety.target, isNull);
      expect(p.safety.tripContacts, ['02' * 32]);
    }

    phone('doesn’t count after the real PIN until it is confirmed', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.after(const Duration(seconds: 2));
      await change(p);
      await p.wayOut();
      expect(p.app.read(changedListProvider), isNull);
      await p.lock();
      await p.enter(_real);
      expect(p.safety.target, 'c:1');
      expect(p.safety.tripContacts, isEmpty);
      expect(p.app.read(changedListProvider)!.trip, ['02' * 32]);
      await p.after(const Duration(minutes: 6));
      expect(p.wentTo, ['c:1', 'c:1']);
      // It still asks after a restart.
      await p.kill();
      await p.open();
      await p.enter(_real);
      expect(p.safety.target, 'c:1');
      await p.wait(() => p.quiet.decideList(use: true));
      expect(p.app.read(changedListProvider), isNull);
      expect(p.safety.target, isNull);
      await p.after(const Duration(minutes: 6));
      expect(p.wentTo, contains('d:2'));
    });

    phone('without a call it doesn’t count either, nor behind the lock after '
        'the app was closed', (p) async {
      await p.enter(_second);
      await change(p);
      await p.kill();
      await p.open();
      expect(p.app.read(coverModeProvider), isFalse);
      await p.wait(p.calls.checkIn);
      expect(p.wentTo, ['c:1']);
      await p.enter(_real);
      expect(p.app.read(changedListProvider), isNotNull);
      await p.wait(() => p.quiet.decideList(use: false));
      await p.wait(p.calls.checkIn);
      expect(p.wentTo, ['c:1', 'c:1']);
      expect(p.vault.values.keys, isNot(contains(quietListName)));
    });

    phone('the next use of the second PIN goes by the person’s own', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.lock();
      await p.enter(_real);
      await p.lock();
      await p.choose(SecondPinUse.nothing);
      await p.enter(_second);
      await change(p);
      await p.choose(SecondPinUse.sos);
      await p.kill();
      await p.open();
      await p.enter(_second);
      await p.wayOut();
      expect(p.wentTo, ['c:1']);
    });

    phone('put back as it was, it asks nothing', (p) async {
      await p.enter(_second);
      await change(p);
      await p.wait(() => p.calls.setTarget('c:1'));
      await p.wait(() => p.calls.removeTripContact('02' * 32));
      await p.lock();
      await p.enter(_real);
      expect(p.app.read(changedListProvider), isNull);
    });
  });

  phone('the people of one message get no later SOS', (p) async {
    await p.choose(SecondPinUse.message);
    await p.enter(_second);
    await p.wayOut();
    await p.lock();
    await p.enter(_real);
    expect(p.report, isNotNull);
    await p.wait(() => p.calls.setTarget('c:0'));
    p.link.sent.clear();
    await p.wait(p.calls.sendSos);
    expect(p.wentTo, ['c:0']);
  });

  group('tries without an end', () {
    phone('nobody has it: every 15 minutes, on and on, and the chat shows '
        'one failed message', (p) async {
      await p.choose(SecondPinUse.message);
      p.radio.refuseText = true;
      await p.enter(_second);
      await p.after(const Duration(minutes: 62));
      final tried = p.radio.sentTexts.length + p.wentTo.length;
      expect(tried, greaterThan(10));
      p.link.sent.clear();
      await p.after(const Duration(minutes: 60));
      expect(p.wentTo.length, inInclusiveRange(3, 5));
      await p.sleep(const Duration(hours: 30));
      p.link.sent.clear();
      await p.sleep(const Duration(minutes: 16));
      expect(p.wentTo, hasLength(1));
      expect(await p.stored(), hasLength(1));
      // And at once with a radio that comes.
      p.radio.refuseText = false;
      await p.connect(false);
      await p.connect(true);
      await p.after(const Duration(seconds: 1));
      expect(p.call!.phase, QuietPhase.sent);
    });

    phone('a refused SOS leaves one failed message too', (p) async {
      await p.choose(SecondPinUse.sos);
      p.radio.refuseText = true;
      await p.enter(_second);
      await p.after(const Duration(minutes: 10));
      expect(p.wentTo.length, greaterThan(5));
      expect(await p.stored(), hasLength(1));
    });

    Future<void> someHaveIt(_Phone p) async {
      await p.wait(
        () => p.store.saveSetting(tripContactsSetting, jsonEncode(['01' * 32])),
      );
      await p.kill();
      await p.open();
      await p.choose(SecondPinUse.message);
      p.radio.refusePosts = true;
      await p.enter(_second);
      await p.wayOut();
      expect(p.call!.open, ['11' * 16]);
    }

    phone('some have it: every half hour, until a day is over', (p) async {
      await someHaveIt(p);
      await p.sleep(const Duration(hours: 2));
      p.link.sent.clear();
      await p.sleep(const Duration(minutes: 20));
      expect(p.wentTo.where((t) => t == 'c:1'), isEmpty);
      await p.sleep(const Duration(minutes: 11));
      expect(p.wentTo.where((t) => t == 'c:1'), hasLength(1));
      await p.sleep(const Duration(hours: 22));
      expect(p.call!.wanted, isFalse);
      expect(p.call!.givenUp, ['11' * 16]);
      p.link.sent.clear();
      p.radio.refusePosts = false;
      await p.connect(false);
      await p.connect(true);
      await p.sleep(const Duration(hours: 1));
      expect(p.wentTo.where((t) => t == 'c:1'), isEmpty);
    });

    phone('a channel that is gone isn’t tried for', (p) async {
      await someHaveIt(p);
      p.radio.channels.remove(1);
      await p.wait(() => p.sync.start(now: p.now()));
      await p.after(const Duration(minutes: 3));
      expect(p.call!.givenUp, ['11' * 16]);
      expect(p.awake.wakes, isNull);
    });
  });

  group('the position', () {
    phone('is looked for at the second PIN, and sent with its age when the '
        'phone says nothing later', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.after(const Duration(seconds: 2));
      expect(p.looks, 1);
      // The screen goes off.
      p.here = null;
      await p.wayOut();
      await p.after(const Duration(minutes: 5));
      expect(p.radio.sentTexts, [
        'SOS - I need help. Position 35.30000,-83.80000',
        'SOS (2) - I need help. Position 35.30000,-83.80000 (5 min old)',
      ]);
    });

    phone('isn’t looked for at the second PIN when the phone knows it', (
      p,
    ) async {
      p.known = (
        at: const LatLng(35.1, -83.1),
        time: p.now().subtract(const Duration(seconds: 20)),
      );
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.wayOut();
      expect(p.looks, 0);
      expect(p.radio.sentTexts.single, endsWith('35.10000,-83.10000'));
    });

    phone('of a radio that finds itself goes before an old one', (p) async {
      p.radio
        ..customSettings['gps'] = '1'
        ..latitude = 35.5
        ..longitude = -83.5;
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.after(const Duration(seconds: 2));
      p.here = null;
      await p.wayOut();
      await p.after(const Duration(minutes: 5));
      expect(p.radio.sentTexts.last, endsWith('35.50000,-83.50000'));
    });

    phone('is looked for seldom while nothing gets out', (p) async {
      await p.choose(SecondPinUse.message);
      p.radio.refuseText = true;
      p.here = null;
      await p.enter(_second);
      await p.after(const Duration(minutes: 29));
      expect(p.wentTo.length, greaterThan(10));
      expect(p.looks, 4); // at the second PIN, and with three tries
      await p.after(const Duration(minutes: 10));
      expect(p.looks, 5);
    });
  });

  phone('goes out at once when a radio beside the one in use comes', (p) async {
    await p.choose(SecondPinUse.message);
    final (radio2, sync2) = await p.second();
    final others = p.app.read(otherRadiosProvider);
    p._in(() => p.app.read(otherRadiosProvider.notifier).show([]));
    await p.connect(false);
    await p.enter(_second);
    await p.after(const Duration(hours: 1, minutes: 10));
    expect(radio2.sentTexts, isEmpty);
    p._in(() => p.app.read(otherRadiosProvider.notifier).show(others));
    await p.after(const Duration(seconds: 2));
    expect(radio2.sentTexts, hasLength(1));
    p._in(() => unawaited(sync2.stop()));
    await p.settle();
  });

  group('an SOS of the covered app, after the real PIN', () {
    /// Sends one from the covered app to #chat, added there, and uses the
    /// real PIN. The person's own list is #trail, or with [empty] nobody.
    Future<void> sent(_Phone p, {bool empty = false, bool kill = false}) async {
      p.radio.channels[2] = ('#chat', List.filled(16, 0x22));
      await p.wait(() => p.sync.start(now: p.now()));
      if (empty) await p.wait(() => p.calls.setTarget(null));
      await p.kill();
      await p.open();
      await p.enter(_second);
      await p.wait(() => p.calls.setTarget('c:2'));
      await p.wait(() => p.app.read(openedSosProvider.notifier).send());
      expect(p.wentTo, ['c:2']);
      if (kill) {
        await p.kill();
        await p.open();
      } else {
        await p.lock();
      }
      await p.enter(_real);
      expect(p.safety.target, empty ? isNull : 'c:1');
      // Put on the list under the cover, but not there when it went out.
      p.link.sent.clear();
    }

    for (final kill in [false, true]) {
      final how = kill ? ', also after a restart' : '';
      phone('keeps the one it went to, with nobody else on the list$how', (
        p,
      ) async {
        await sent(p, empty: true, kill: kill);
        p._in(() => p.app.listen(sosChatsProvider, (_, _) {}));
        await p.settle();
        expect(p.app.read(sosChatsProvider), hasLength(1));
        await p.after(const Duration(minutes: 6));
        expect(p.wentTo, ['c:2']);
        await p.hear(channelMessageFrame('Sam: SOS seen', channel: 2));
        expect(p.safety.sosRepeating, isFalse);
        await p.wait(p.calls.endSos);
        expect(p.wentTo, ['c:2', 'c:2']);
        expect(p.radio.sentTexts.last, startsWith("I'm safe"));
        expect(p.safety.sosActive, isFalse);
      });

      phone('goes to the person’s own list as well$how', (p) async {
        await sent(p, kill: kill);
        await p.after(const Duration(minutes: 6));
        expect(p.wentTo, unorderedEquals(['c:1', 'c:2']));
        await p.hear(channelMessageFrame('Sam: SOS seen', channel: 2));
        expect(p.safety.sosRepeating, isFalse);
        p.link.sent.clear();
        await p.wait(p.calls.endSos);
        expect(p.wentTo, unorderedEquals(['c:1', 'c:2']));
        // The next one is for the list alone.
        p.link.sent.clear();
        await p.wait(p.calls.sendSos);
        await p.after(const Duration(minutes: 6));
        expect(p.wentTo, ['c:1', 'c:1']);
      });
    }

    phone('and with the second PIN used again', (p) async {
      await sent(p);
      await p.choose(SecondPinUse.sos);
      await p.lock();
      await p.enter(_second);
      await p.after(const Duration(minutes: 6));
      expect(p.wentTo, unorderedEquals(['c:1', 'c:2']));
    });

    phone('who was added after it went out gets none of it', (p) async {
      await p.enter(_second);
      await p.wait(() => p.app.read(openedSosProvider.notifier).send());
      await p.wait(() => p.calls.addTripContact('02' * 32));
      await p.lock();
      await p.enter(_real);
      await p.after(const Duration(minutes: 6));
      await p.wait(p.calls.endSos);
      expect(p.wentTo, ['c:1', 'c:1', 'c:1']);
    });

    phone('the end of it under the cover isn’t undone while another hides', (
      p,
    ) async {
      p.radio.channels[2] = ('#chat', List.filled(16, 0x22));
      await p.wait(() => p.sync.start(now: p.now()));
      await p.kill();
      await p.open();
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.wayOut();
      await p.wait(() => p.calls.setTarget('c:2'));
      final button = p.app.read(openedSosProvider.notifier);
      await p.wait(button.send);
      await p.wait(() => button.end(allClear: true));
      p.link.sent.clear();
      await p.after(const Duration(minutes: 6));
      expect(p.wentTo, ['c:1']);
      // Nor does an answer from there end the one that hides.
      await p.hear(channelMessageFrame('Kim: SOS what?', channel: 2));
      expect(p.safety.sosRepeating, isTrue);
      await p.lock();
      await p.enter(_real);
      p.link.sent.clear();
      await p.wait(p.calls.endSos);
      expect(p.wentTo, unorderedEquals(['c:1', 'c:2']));
    });
  });

  group('the second PIN used again after one message', () {
    /// #trail refuses it, and the contact has it.
    Future<void> halfOut(_Phone p) async {
      await p.wait(
        () => p.store.saveSetting(tripContactsSetting, jsonEncode(['01' * 32])),
      );
      await p.kill();
      await p.open();
      await p.choose(SecondPinUse.message, text: 'Call Sam');
      p.radio.refusePosts = true;
      await p.enter(_second);
      await p.wayOut();
      expect(p.call!.open, ['11' * 16]);
      await p.lock();
      await p.enter(_real);
    }

    // A direct message goes out several times until it is confirmed.
    Future<int> got(_Phone p) async => (await p.stored())
        .where((m) => m.outgoing && m.thread == 'd:${'01' * 32}')
        .length;

    phone('hours later reaches all, also those who had the first', (p) async {
      await halfOut(p);
      await p.sleep(const Duration(hours: 3));
      p.radio.refusePosts = false;
      p.link.sent.clear();
      await p.lock();
      await p.enter(_second);
      await p.wayOut();
      expect(await got(p), 2);
      expect(p.wentTo, contains('c:1'));
      expect(p.call!.open, isEmpty);
    });

    phone('says what was chosen since, at once', (p) async {
      await halfOut(p);
      await p.choose(SecondPinUse.message, text: 'Call the police');
      p.radio.sentTexts.clear();
      await p.lock();
      await p.enter(_second);
      await p.wayOut();
      expect(p.radio.sentTexts, contains(startsWith('Call the police')));
      await p.lock();
      await p.enter(_real);
      await p.choose(SecondPinUse.sos);
      p.radio.refusePosts = false;
      await p.lock();
      await p.enter(_second);
      await p.wayOut();
      expect(p.safety.sosActive, isTrue);
      expect(p.radio.sentTexts, contains(startsWith('SOS')));
    });

    phone('within moments sends nothing twice', (p) async {
      await halfOut(p);
      await p.lock();
      await p.enter(_second);
      await p.wayOut();
      await p.after(const Duration(minutes: 1));
      expect(await got(p), 1);
    });

    phone('goes on with one that nobody has yet', (p) async {
      await p.choose(SecondPinUse.message, text: 'Call Sam');
      p.radio.refuseText = true;
      await p.enter(_second);
      await p.wayOut();
      final at = p.call!.at;
      await p.lock();
      await p.enter(_real);
      await p.sleep(const Duration(hours: 3));
      await p.lock();
      await p.enter(_second);
      expect(p.call!.at, at);
      expect(p.call!.hidden, isTrue);
      expect(p.call!.phase, QuietPhase.waiting);
    });
  });

  group('what waits for the radio’s own network', () {
    Map<String, Object?> entry(_Phone p, String text, {List<String>? to}) => {
      'text': text,
      'at': p.now().millisecondsSinceEpoch,
      'to': ?to,
    };

    Future<void> waits(_Phone p, Map<String, Object?> calls) => p.wait(
      () => p.store.saveSetting(
        safetyAgainSetting(p.radio0.key),
        jsonEncode(calls),
      ),
    );

    phone('closing the report takes the message back', (p) async {
      await p.choose(SecondPinUse.message, text: 'Call Sam');
      await p.enter(_second);
      await p.wayOut();
      await p.lock();
      await p.enter(_real);
      await waits(p, {
        'once': entry(p, 'Call Sam', to: ['c:1']),
      });
      p._in(p.quiet.dismiss);
      await p.settle();
      await p.kill();
      await p.open();
      p.link.sent.clear();
      await p.wait(p.calls.sendAgain);
      expect(p.onAir, isEmpty);
    });

    phone('an SOS stopped without an all clear takes it back too', (p) async {
      await p.wait(p.calls.sendSos);
      await waits(p, {
        'sos': entry(p, 'SOS'),
        'once': entry(p, 'Call Sam', to: ['c:1']),
      });
      await p.wait(() => p.calls.endSos(allClear: false));
      p.link.sent.clear();
      await p.wait(p.calls.sendAgain);
      expect(p.onAir, isEmpty);
    });

    phone('a check-in of an earlier version goes out', (p) async {
      await waits(p, {
        'checkIn': entry(p, 'OK', to: ['c:1']),
      });
      await p.wait(p.calls.sendAgain);
      expect(p.wentTo, ['c:1']);
    });

    phone('one that fails holds back neither an SOS nor an all clear', (
      p,
    ) async {
      // For someone who isn't on the list any more.
      final lost = entry(p, 'OK', to: ['d:${'05' * 32}']);
      await waits(p, {
        'checkIn': lost,
        'allClear': entry(p, "I'm safe", to: ['c:1']),
      });
      await p.wait(p.calls.sendAgain);
      expect(p.radio.sentTexts, ["I'm safe"]);
      await p.wait(p.calls.sendSos);
      await waits(p, {'checkIn': lost, 'sos': entry(p, 'SOS')});
      await p.wait(p.calls.sendAgain);
      expect(p.radio.sentTexts.last, startsWith('SOS (2)'));
    });
  });

  phone('“send again” for a check-in of an earlier version', (p) async {
    await p.wait(
      () => p.store.saveSetting(
        checkInRecordSetting,
        CheckInRecord(
          kind: CheckInKind.ok,
          at: p.now(),
          text: 'OK',
          sends: const [(thread: 'c:1', messageId: null)],
        ).toJson(),
      ),
    );
    await p.kill();
    await p.open();
    await p.wait(() => p.calls.resendCheckIn({'c:1'}));
    expect(p.wentTo, ['c:1']);
    expect(p.safety.lastRecord!.sends.single.messageId, isNotNull);
  });

  group('one message', () {
    phone('is sent again only to those the radio didn’t take it for', (
      p,
    ) async {
      await p.wait(
        () => p.store.saveSetting(tripContactsSetting, jsonEncode(['01' * 32])),
      );
      await p.kill();
      await p.open();
      await p.choose(SecondPinUse.message);
      p.radio.refusePosts = true;
      await p.enter(_second);
      await p.wayOut();
      expect(p.call!.phase, QuietPhase.sent);
      expect(p.call!.left, ['11' * 16]);
      await p.lock();
      await p.enter(_real);
      // Kept through a restart.
      await p.kill();
      await p.open();
      await p.enter(_real);
      await p.hear([PushCode.sendConfirmed, ...u32(0x1234), ...u32(900)]);
      p.link.sent.clear();
      p.radio.refusePosts = false;
      await p.after(const Duration(minutes: 30));
      expect(p.wentTo.where((t) => t == 'c:1'), hasLength(1));
      expect(p.call!.left, isEmpty);
      final direct = await p.wait(() => p.db.select(p.db.messages).get());
      expect(direct.where((m) => m.thread.startsWith('d:')), hasLength(1));
      expect(p.report!.rounds, hasLength(2));
    });

    phone('an “I’m safe” ends the tries for the others', (p) async {
      await p.wait(
        () => p.store.saveSetting(tripContactsSetting, jsonEncode(['01' * 32])),
      );
      await p.kill();
      await p.open();
      await p.choose(SecondPinUse.message);
      p.radio.refusePosts = true;
      await p.enter(_second);
      await p.wayOut();
      await p.lock();
      await p.enter(_real);
      p.radio.refusePosts = false;
      await p.wait(() => p.calls.endSos(allClear: true));
      // Nor does a radio that comes back start it again.
      await p.connect(false);
      await p.connect(true);
      await p.after(const Duration(minutes: 10));
      final posts = p.radio.sentTexts.where((t) => t.startsWith('SOS'));
      final stored = await p.wait(() => p.db.select(p.db.messages).get());
      expect(
        stored.where((m) => m.thread == 'c:1' && m.body.startsWith('SOS')),
        hasLength(1), // the one that was refused
        reason: '$posts',
      );
    });

    phone('says what an SOS says, once, without words of its own', (p) async {
      await p.choose(SecondPinUse.message);
      await p.enter(_second);
      await p.after(const Duration(minutes: 30));
      expect(p.radio.sentTexts, [
        'SOS - I need help. Position 35.30000,-83.80000',
      ]);
      expect(p.safety.sosActive, isFalse);
    });

    phone('carries the person’s own words and the position', (p) async {
      await p.choose(SecondPinUse.message, text: '  Call Sam  ');
      await p.enter(_second);
      await p.after(const Duration(minutes: 30));
      expect(p.radio.sentTexts, ['Call Sam. Position 35.30000,-83.80000']);
    });

    phone('an “I’m safe” reaches them after the real PIN', (p) async {
      await p.choose(SecondPinUse.message);
      await p.enter(_second);
      await p.wayOut();
      await p.lock();
      await p.enter(_real);
      await p.wait(
        () => p.app.read(safetyProvider.notifier).endSos(allClear: true),
      );
      expect(p.radio.sentTexts.last, startsWith("I'm safe now"));
      expect(p.report!.over, isTrue);
    });
  });

  phone('without a radio it waits, and goes out when one connects', (p) async {
    await p.choose(SecondPinUse.sos);
    await p.connect(false);
    await p.enter(_second);
    await p.after(const Duration(minutes: 3));
    expect(p.onAir, isEmpty);
    expect(p.call!.phase, QuietPhase.waiting);
    await p.connect(true);
    await p.after(const Duration(seconds: 1));
    expect(p.radio.sentTexts, hasLength(1));
    expect(p.call!.phase, QuietPhase.sent);
  });

  phone('what the radio refuses is tried again', (p) async {
    await p.choose(SecondPinUse.message);
    p.radio.refuseText = true;
    await p.enter(_second);
    await p.after(const Duration(seconds: 30));
    expect(p.call!.phase, QuietPhase.waiting);
    p.radio.refuseText = false;
    final tried = p.radio.sentTexts.length;
    await p.after(const Duration(minutes: 30));
    expect(p.call!.phase, QuietPhase.sent);
    expect(p.radio.sentTexts.length, tried + 1);
  });

  phone('a channel that is gone doesn’t keep it from the others', (p) async {
    await p.wait(
      () => p.store.saveSetting(tripContactsSetting, jsonEncode(['01' * 32])),
    );
    await p.wait(() => p.store.saveSetting(safetyTargetSetting, 'c:2'));
    await p.kill();
    await p.open();
    await p.choose(SecondPinUse.message);
    await p.enter(_second);
    await p.after(const Duration(minutes: 30));
    expect(
      p.onAir.where((f) => f[0] == CommandCode.sendTextMessage),
      isNotEmpty,
    );
    expect(p.call!.phase, QuietPhase.sent);
  });

  group('after the app was killed', () {
    phone('it goes on counting, covered, and sends', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.after(const Duration(seconds: 5));
      await p.kill();
      await p.open();
      expect(p.app.read(coverModeProvider), isTrue);
      await p.wayOut();
      expect(p.radio.sentTexts, hasLength(1));
      expect(p.shown.sosActive, isFalse);
    });

    phone('a call that waits goes out once a radio is there', (p) async {
      await p.choose(SecondPinUse.message);
      await p.connect(false);
      await p.enter(_second);
      await p.wayOut();
      await p.kill();
      await p.after(const Duration(hours: 1));
      await p.open(withRadio: false);
      expect(p.onAir, isEmpty);
      await p.connect(true);
      await p.after(const Duration(seconds: 1));
      expect(p.radio.sentTexts, hasLength(1));
    });

    phone('a running SOS goes on, stays hidden, and isn’t sent anew', (
      p,
    ) async {
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.wayOut();
      await p.kill();
      await p.open();
      expect(p.app.read(coverModeProvider), isTrue);
      expect(p.safety.sosActive, isTrue);
      expect(p.shown.sosActive, isFalse);
      expect(p.radio.sentTexts, hasLength(1));
      await p.after(const Duration(minutes: 7));
      expect(p.radio.sentTexts.last, startsWith('SOS (2)'));
      await p.enter(_real);
      expect(p.report!.rounds, hasLength(2));
      expect(p.shown.sosActive, isTrue);
    });

    phone('the real PIN in time still cancels', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.kill();
      await p.open();
      await p.enter(_real);
      await p.after(const Duration(minutes: 20));
      expect(p.onAir, isEmpty);
    });
  });

  phone('entering it again starts nothing new and keeps the count', (p) async {
    await p.choose(SecondPinUse.sos);
    await p.enter(_second);
    await p.wayOut();
    final at = p.call!.at;
    await p.lock();
    await p.enter(_second);
    await p.after(const Duration(minutes: 2));
    expect(p.radio.sentTexts, hasLength(1));
    expect(p.call!.at, at);
    await p.after(const Duration(minutes: 4));
    expect(p.radio.sentTexts, hasLength(2));
    expect(p.radio.sentTexts.last, startsWith('SOS (2)'));
    // Also after the real PIN was used in between.
    await p.lock();
    await p.enter(_real);
    expect(p.report, isNotNull);
    await p.lock();
    await p.enter(_second);
    await p.after(const Duration(seconds: 30));
    expect(p.radio.sentTexts, hasLength(2));
    expect(p.report, isNull);
    expect(p.shown.sosActive, isFalse);
  });

  group('while covered', () {
    phone('no answer is announced, and all are there afterwards', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      // From the first moment on, not only once it is sent.
      await p.hear(channelMessageFrame('Sam: hello', channel: 1));
      await p.wayOut();
      await p.hear(channelMessageFrame('Sam: @[Base] on my way', channel: 1));
      await p.hear(channelMessageFrame('Sam: SOS', channel: 1));
      await p.after(const Duration(minutes: 12));
      expect(p.notifier.shown, isEmpty);
      final stored = await p.wait(() => p.db.select(p.db.messages).get());
      expect(stored.where((m) => !m.outgoing), hasLength(3));
      // Nothing of it, sent or received, is in the covered lists.
      final key = p.radio0.key;
      p._in(() => p.app.listen(conversationsProvider(key), (_, _) {}));
      p._in(() => p.app.listen(unreadCountsProvider(key), (_, _) {}));
      await p.settle();
      expect(p.app.read(conversationsProvider(key)).value, isEmpty);
      expect(p.app.read(unreadCountsProvider(key)).value, isEmpty);
      await p.lock();
      await p.enter(_real);
      expect(p.app.read(conversationsProvider(key)).value, isNotEmpty);
      expect(p.app.read(unreadCountsProvider(key)).value, isNotEmpty);
      await p.hear(channelMessageFrame('Sam: still there?', channel: 1));
      expect(p.notifier.shown, isNotEmpty);
    });

    phone('without the choice a message is announced as before', (p) async {
      await p.enter(_second);
      await p.wayOut();
      await p.hear(channelMessageFrame('Sam: SOS', channel: 1));
      expect(p.notifier.shown.single.body, 'New message');
    });

    phone('the widget, the service and the reasons for a refusal are the '
        'same with and without it', (p) async {
      Object look() => (
        p.shown.sosActive,
        p.shown.sosSends,
        p.app.read(scanBlockedProvider),
        p.keeper.said.toSet().join(','),
      );
      p._in(() => p.app.listen(scanBlockedProvider, (_, _) {}));
      await p.enter(_second);
      await p.wayOut();
      final without = look();
      await p.lock();
      await p.enter(_real);
      await p.choose(SecondPinUse.sos);
      await p.lock();
      await p.enter(_second);
      await p.wayOut();
      expect(p.safety.sosActive, isTrue);
      expect(look(), without);
      await p.lock();
      await p.enter(_real);
      expect(p.shown.sosActive, isTrue);
    });

    phone('it is in no log', (p) async {
      await p.choose(SecondPinUse.sos);
      p.radio.refuseText = true;
      final before = p.app.read(connectionLogProvider).entries.length;
      await p.enter(_second);
      await p.after(const Duration(minutes: 3));
      expect(p.app.read(connectionLogProvider).entries.length, before);
    });

    phone('everything else that sends by itself stays quiet', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.wayOut();
      expect(await p.wait(() => p.app.read(_holdProvider)), AutoSendHold.sos);
    });
  });

  group('the SOS button under the cover', () {
    phone('shows a fresh SOS, and its end tells nobody', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.enter(_second);
      await p.wayOut();
      await p.after(const Duration(minutes: 1));
      final buttons = p.app.read(openedSosProvider.notifier);
      await p.wait(buttons.send);
      expect(p.shown.sosActive, isTrue);
      expect(p.shown.sosSends, 1);
      expect(p.shown.sosSince!.isAfter(p.safety.sosSince!), isTrue);
      await p.wait(() => buttons.end(allClear: true));
      expect(p.shown.sosActive, isFalse);
      expect(p.safety.sosActive, isTrue);
      expect(p.radio.sentTexts.where((t) => t.contains('safe')), isEmpty);
      await p.after(const Duration(minutes: 6));
      expect(p.radio.sentTexts.last, startsWith('SOS (3)'));
    });

    phone('without one hiding it ends as ever', (p) async {
      await p.enter(_second);
      final buttons = p.app.read(openedSosProvider.notifier);
      await p.wait(buttons.send);
      expect(p.shown.sosActive, isTrue);
      await p.wait(() => buttons.end(allClear: true));
      expect(p.safety.sosActive, isFalse);
      expect(p.radio.sentTexts.last, startsWith("I'm safe now"));
    });

    phone('an SOS from before the cover doesn’t show either', (p) async {
      await p.enter(_real);
      await p.wait(() => p.app.read(openedSosProvider.notifier).send());
      expect(p.shown.sosActive, isTrue);
      await p.lock();
      await p.enter(_second);
      expect(p.shown.sosActive, isFalse);
      expect(p.safety.sosRepeating, isTrue);
    });
  });

  group('a practice', () {
    phone('sends nothing at all and says what would have gone out', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.practise();
      final before = p.link.sent.length;
      await p.enter(_second);
      await p.after(const Duration(minutes: 5));
      // At the radio itself: not one frame of any kind.
      expect(p.link.sent.length, before);
      expect(p.safety.sosActive, isFalse);
      expect(p.report, isNull);
      await p.lock();
      await p.enter(_real);
      final report = p.report!;
      expect(report.practice, isTrue);
      expect(report.phase, QuietPhase.sent);
      expect(report.hadRadio, isTrue);
      expect(
        report.rounds.single.text,
        'SOS - I need help. Position 35.30000,-83.80000',
      );
      expect(report.rounds.single.to.single.name, '#trail');
      expect(
        report.rounds.single.at.difference(report.at).inSeconds,
        quietWait.inSeconds,
      );
      expect(await p.wait(() => p.db.select(p.db.messages).get()), isEmpty);
    });

    phone('is over after one use', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.practise();
      await p.enter(_second);
      await p.wayOut();
      await p.lock();
      await p.enter(_real);
      expect(p.onAir, isEmpty);
      await p.lock();
      await p.enter(_second);
      await p.wayOut();
      expect(p.radio.sentTexts, hasLength(1));
    });

    phone('is over after ten minutes', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.practise();
      await p.after(practiceTime + const Duration(seconds: 1));
      expect(p.app.read(quietCallProvider).practiceUntil, isNull);
      expect(p.vault.values.keys, isNot(contains(quietPracticeName)));
      await p.enter(_second);
      await p.wayOut();
      expect(p.radio.sentTexts, hasLength(1));
    });

    phone('left covered for longer, the next use is real', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.practise();
      await p.enter(_second);
      await p.after(const Duration(minutes: 11));
      expect(p.onAir, isEmpty);
      await p.lock();
      await p.enter(_second);
      await p.wayOut();
      expect(p.radio.sentTexts, hasLength(1));
    });

    phone('isn’t on after the app was closed past its time', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.practise();
      await p.kill();
      await p.after(const Duration(minutes: 11));
      await p.open();
      await p.enter(_second);
      await p.wayOut();
      expect(p.radio.sentTexts, hasLength(1));
    });

    phone('ended in time says that nothing would have gone out', (p) async {
      await p.choose(SecondPinUse.sos);
      await p.practise();
      await p.enter(_second);
      await p.lock();
      await p.enter(_real);
      expect(p.report!.phase, QuietPhase.cancelled);
    });
  });

  phone('the choice goes with the second PIN, and isn’t in the database', (
    p,
  ) async {
    await p.choose(SecondPinUse.message, text: 'Call Sam');
    await p.enter(_real);
    final rows = await p.wait(() => p.db.select(p.db.settings).get());
    expect('$rows', isNot(contains('Call Sam')));
    expect('$rows', isNot(contains('second_pin')));
    await p.wait(() => p.app.read(appPinProvider.notifier).removeDuress());
    await p.settle();
    expect(p.app.read(quietCallProvider).on, isFalse);
    expect(p.vault.values.keys, isNot(contains(quietChoiceName)));
    // A new second PIN doesn't bring it back.
    await p.wait(() => p.app.read(appPinProvider.notifier).setDuress(_second));
    await p.lock();
    await p.enter(_second);
    await p.after(const Duration(minutes: 5));
    expect(p.onAir, isEmpty);
  });

  phone('storage that can’t be read at first hides the SOS at the lock, and '
      'the second PIN still counts', (p) async {
    final vault = p.vault as FlakyPinVault;
    await p.choose(SecondPinUse.sos);
    await p.enter(_second);
    await p.wayOut();
    await p.kill();
    vault.broken = true;
    await p.open();
    expect(p.safety.sosActive, isTrue);
    expect(p.shown.sosActive, isFalse);
    vault.broken = false;
    await p.after(const Duration(seconds: 4));
    expect(p.app.read(coverModeProvider), isTrue);
    expect(p.shown.sosActive, isFalse);
  }, vault: FlakyPinVault.new);

  test('the record keeps everything through a restart', () {
    final call = QuietCall(
      use: SecondPinUse.message,
      text: 'Call Sam',
      at: DateTime(2026, 12, 30, 9),
      phase: QuietPhase.sent,
      openedAt: DateTime(2026, 12, 30, 10),
      over: true,
      read: true,
      left: ['11' * 16, 'd:01'],
      givenUp: ['d:01'],
      people: [
        (name: '#trail', chat: 'c:1@${'11' * 16}'),
        (name: 'Sam', chat: 'd:01'),
      ],
      hadRadio: false,
      practiceUntil: DateTime(2026, 12, 30, 9, 10),
      rounds: [
        (
          at: DateTime(2026, 12, 30, 9, 1),
          text: 'x',
          to: [(name: '#trail', thread: 'c:1', id: 4)],
          elsewhere: 2,
        ),
      ],
    );
    final back = QuietCall.decode(call.encode())!;
    expect(back.encode(), call.encode());
    expect(back.rounds.single.to.single.id, 4);
    expect(QuietCall.decode('{broken'), isNull);
  });

  test('the demo never sends it', () async {
    final db = MeshDatabase.inMemory();
    final demo = ProviderContainer(overrides: demoOverrides(db, leave: () {}));
    addTearDown(() async {
      demo.dispose();
      await db.close();
    });
    final safety = demo.read(safetyProvider.notifier);
    await demo.read(safetyProvider.future);
    await expectLater(
      safety.sendHelpOnce(null),
      throwsA(isA<SafetyException>()),
    );
    expect(demo.read(safetyProvider).value!.sosActive, isFalse);
  });
}
