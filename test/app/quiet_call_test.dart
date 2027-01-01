// The second PIN that calls for help: that it does, in exactly the words and
// frames of an ordinary SOS, and that nothing on the phone shows it.
import 'dart:async';
import 'dart:convert';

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
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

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

final _holdProvider = Provider((ref) => autoSendHold(ref));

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
  late ProviderContainer app;
  LatLng? here = const LatLng(35.3, -83.8);

  /// How long a PIN takes to check.
  Duration checking = Duration.zero;

  /// How often the phone was asked for its place in a way that can open a
  /// question on the screen.
  int asked = 0;

  DateTime now() => DateTime.utc(2026, 12, 30, 9).add(async.elapsed);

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
            return here;
          }),
          allowedPhonePositionProvider.overrideWithValue(() async => here),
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

  group('one message', () {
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
