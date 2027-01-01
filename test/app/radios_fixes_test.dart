import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/bots.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/heard_twice.dart';
import 'package:notoryx_core/app/keep_alive.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/outbox.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/radios.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/safety_radios.dart';
import 'package:notoryx_core/app/slot_settings.dart';
import 'package:notoryx_core/app/trip.dart';
import 'package:notoryx_core/app/trip_ruok.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/several_radios.dart';

class _Keeper implements BackgroundKeeper {
  final calls = <String>[];

  @override
  Future<void> start(String text) async => calls.add(text);

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<bool> batteryUnrestricted() async => true;

  @override
  Future<void> requestBatteryUnrestricted() async {}
}

/// Holds the reading of which chat each radio calls for help, as a slow phone
/// would.
class _HeldStore extends MeshStore {
  _HeldStore(super.db);

  Completer<void>? held;
  Completer<void>? reading;

  @override
  Future<String?> setting(String key) async {
    if (key == safetyTargetsSetting && held != null) {
      if (!(reading?.isCompleted ?? true)) reading!.complete();
      await held!.future;
    }
    return super.setting(key);
  }
}

/// What several radios at once must keep to: calls for help, what a radio
/// had kept, the cover, and settings that belong to one radio.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late _HeldStore store;
  late RadioOnTheShelf camp, ridge, lake;
  late ShelfConnector connector;
  late FakeNotifier notifier;
  late _Keeper keeper;
  late ProviderContainer app;

  /// Finding the position waits for this, when set.
  Completer<void>? position;

  /// How far the phone's clock is ahead of the real one.
  var ahead = Duration.zero;
  DateTime now() => DateTime.now().add(ahead);
  int seconds([Duration ago = Duration.zero]) =>
      now().subtract(ago).millisecondsSinceEpoch ~/ 1000;

  void launch() {
    app = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        radioConnectorProvider.overrideWithValue(connector),
        messageNotifierProvider.overrideWithValue(notifier),
        foregroundCheckProvider.overrideWithValue(() => false),
        keepAliveProvider.overrideWithValue(keeper),
        safetyClockProvider.overrideWithValue(now),
        phonePositionProvider.overrideWithValue(() async {
          await position?.future;
          return const LatLng(35, -83);
        }),
        reconnectDelaysProvider.overrideWithValue(const [
          Duration(milliseconds: 20),
        ]),
        otherRadioDelaysProvider.overrideWithValue(const [
          Duration(milliseconds: 20),
        ]),
        radioStaggerProvider.overrideWithValue(
          const Duration(milliseconds: 10),
        ),
        takeOverDelaysProvider.overrideWithValue((
          usual: const Duration(milliseconds: 30),
          failed: const Duration(milliseconds: 60),
          choosing: const Duration(milliseconds: 400),
        )),
        outboxGapProvider.overrideWithValue(Duration.zero),
      ],
    );
    for (final runner in [
      messageAlertsProvider,
      keepAliveWatcherProvider,
      radiosProvider,
      sosWatchdogProvider,
      safetyAgainProvider,
      outboxSenderProvider,
      tripQuietWatchdogProvider,
      botRunnerProvider,
    ]) {
      app.listen(runner, (_, _) {});
    }
  }

  RadiosController radios() => app.read(radiosProvider);
  List<OtherRadio> others() => app.read(otherRadiosProvider);
  RadioConnectionState inUse() => app.read(connectionProvider);
  String? keyInUse() => app.read(radioKeyProvider);
  SafetyState safety() => app.read(safetyProvider).value!;
  Safety calls() => app.read(safetyProvider.notifier);

  Future<void> until(bool Function() done, [String? what]) async {
    for (var i = 0; i < 1000; i++) {
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    fail('never happened: ${what ?? 'what was waited for'}');
  }

  Future<void> rest([int ms = 80]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  Future<void> connectCamp() async {
    await app.read(connectionProvider.notifier).connect(ble('camp'));
    await until(() => inUse() is Connected, 'camp in use');
    await app.read(safetyProvider.future);
    await rest(10);
  }

  Future<OtherRadio> add(String address, RadioOnTheShelf radio) async {
    expect(radios().add(ble(address)), isNull);
    await until(
      () => others().any((r) => r.connected && r.radioKey == radio.hexKey),
      '$address beside it',
    );
    return others().firstWhere((r) => r.radioKey == radio.hexKey);
  }

  Future<void> campAndRidge() async {
    await connectCamp();
    await add('ridge', ridge);
    await calls().setTarget('c:1');
    await app.read(sosOnAllProvider.future);
  }

  /// Takes [radio] out of reach, and says when this phone last saw it.
  Future<void> away(RadioOnTheShelf radio, {Duration? since}) async {
    radio.outOfReach = true;
    radio.drop();
    await until(
      () =>
          radio.hexKey == keyInUse() && inUse() is Reconnecting ||
          others().any(
            (r) => r.radioKey == radio.hexKey && r.state is Reconnecting,
          ),
      '${radio.name} away',
    );
    await rest(20);
    if (since == null) return;
    await (db.update(
      db.radios,
    )..where((r) => r.publicKey.equals(radio.hexKey))).write(
      RadiosCompanion(
        lastConnectedAt: Value(now().subtract(since).millisecondsSinceEpoch),
      ),
    );
  }

  /// Has [radio] hold what [hears] adds, and brings it back.
  Future<void> comesBack(
    RadioOnTheShelf radio, [
    void Function()? hears,
  ]) async {
    final before = [...radio.radios];
    radio.radios.clear(); // so what it hears now is kept
    hears?.call();
    radio.outOfReach = false;
    await until(
      () =>
          radio.radios.isNotEmpty &&
          (radio.hexKey == keyInUse() && inUse() is Connected ||
              others().any((r) => r.radioKey == radio.hexKey && r.connected)),
      '${radio.name} back',
    );
    radio.radios.insertAll(0, before);
    await rest();
  }

  setUp(() {
    ahead = Duration.zero;
    position = null;
    db = MeshDatabase.inMemory();
    store = _HeldStore(db);
    camp = RadioOnTheShelf('Camp', 0x21);
    ridge = RadioOnTheShelf(
      'Ridge Relay',
      0x22,
      channels: const {0: ('Public', 0x8b), 2: ('Trail', 0x11)},
    );
    lake = RadioOnTheShelf(
      'Lake',
      0x23,
      channels: const {0: ('Fishing', 0x77)},
    );
    connector = ShelfConnector({'camp': camp, 'ridge': ridge, 'lake': lake});
    notifier = FakeNotifier();
    keeper = _Keeper();
    launch();
  });

  tearDown(() async {
    app.dispose();
    await rest(20);
    await db.close();
  });

  group('One’s own SOS on another radio', () {
    test('is no answer after the radio got a new name', () async {
      await campAndRidge();
      await app.read(connectionProvider.notifier).changeRadio([
        const SetAdvertName('Tent: north'),
      ]);
      expect((await store.radio(camp.hexKey))!.name, 'Tent: north');
      await calls().sendSos();
      final sent = (await store.watchThread(camp.hexKey, 'c:1').first).single;
      for (final name in ['Tent: north', 'Camp']) {
        ridge.hearsPost('$name: ${sent.body}', slot: 2, at: sent.sentAt);
        await until(() => ridge.radio.queue.isEmpty);
      }
      await rest();
      expect(safety().sosAnsweredBy, isNull);
      expect(notifier.shown, isEmpty);
    });
  });

  group('What a radio had kept', () {
    test('answers an SOS only when it was written after it began', () async {
      await campAndRidge();
      await away(ridge);
      await calls().sendSos();
      await comesBack(ridge, () {
        ridge
          ..hearsPost(
            'Sam: SOS seen',
            slot: 2,
            at: seconds(const Duration(hours: 1)),
          )
          ..hearsPost(
            'Sam: SOS drill',
            slot: 2,
            at: seconds(const Duration(days: -2)),
          );
      });
      expect(safety().sosRepeating, isTrue);
      await away(ridge);
      await rest(1100);
      await comesBack(ridge, () {
        ridge.hearsPost('Sam: SOS seen, coming', slot: 2, at: seconds());
      });
      expect(safety().sosAnsweredBy, 'Sam');
    });

    test('alerts for a fresh SOS, with the time it was sent', () async {
      await campAndRidge();
      for (final radio in [ridge, camp]) {
        notifier.shown.clear();
        await away(radio, since: const Duration(days: 5));
        final slot = radio == camp ? 1 : 2;
        final sent = seconds(Duration(hours: radio == camp ? 3 : 2));
        await comesBack(radio, () {
          radio
            ..hearsPost(
              'Sam: SOS - I need help.',
              slot: slot,
              at: seconds(const Duration(hours: 4)),
            )
            ..hearsPost('Sam: SOS (2) - I need help.', slot: slot, at: sent);
        });
        final alert = notifier.shown
            .where((n) => n.kind == AlertKind.safety)
            .single;
        expect(alert.body, contains('SOS (2)'));
        final t = DateTime.fromMillisecondsSinceEpoch(sent * 1000);
        expect(
          alert.body,
          endsWith(
            'Sent ${'${t.hour}'.padLeft(2, '0')}:'
            '${'${t.minute}'.padLeft(2, '0')}',
          ),
        );
      }
    });

    test(
      'says nothing about an SOS from days ago, or one that is over',
      () async {
        await campAndRidge();
        await away(ridge, since: const Duration(days: 5));
        await comesBack(ridge, () {
          ridge
            ..hearsPost(
              'Sam: SOS - I need help.',
              slot: 2,
              at: seconds(const Duration(days: 2)),
            )
            ..hearsPost(
              'Alex: Missed check-in. No reply from me.',
              slot: 2,
              at: seconds(const Duration(hours: 3)),
            )
            ..hearsPost(
              'Alex: I’m safe now - SOS over.',
              slot: 2,
              at: seconds(const Duration(hours: 2)),
            );
        });
        expect(
          notifier.shown.where((n) => n.kind == AlertKind.safety),
          isEmpty,
        );
      },
    );

    test('alerts for an SOS whose time can’t be right', () async {
      await campAndRidge();
      await away(ridge, since: const Duration(hours: 3));
      await comesBack(ridge, () {
        ridge
          ..hearsPost(
            'Sam: SOS - I need help.',
            slot: 2,
            at: seconds(const Duration(days: -3)),
          )
          // From long before the radio was last emptied.
          ..hearsPost(
            'Alex: SOS - I need help.',
            slot: 2,
            at: seconds(const Duration(days: 900)),
          );
      });
      final alerts = notifier.shown.where((n) => n.kind == AlertKind.safety);
      expect(alerts, hasLength(2));
      for (final n in alerts) {
        expect(n.body, endsWith('When it was sent isn’t known'));
      }
    });

    test(
      'is one line however much it is, and nothing when it is old',
      () async {
        await campAndRidge();
        for (final (age, shown) in [(2, 1), (48, 0)]) {
          notifier.shown.clear();
          await away(ridge, since: const Duration(days: 5));
          await comesBack(ridge, () {
            for (var i = 0; i < 50; i++) {
              ridge.hearsPost(
                'Sam: post $i $age',
                slot: 2,
                at: seconds(Duration(hours: age)) + i,
              );
            }
          });
          expect(notifier.shown, hasLength(shown), reason: '$age hours');
          if (shown == 1) {
            expect(notifier.shown.single.title, 'Ridge Relay');
            expect(notifier.shown.single.body, startsWith('50 messages'));
          }
        }
        expect((await store.watchUnreadCounts(ridge.hexKey).first)['c:2'], 100);
      },
    );

    test('is only unread the first time, also for the first radio', () async {
      camp.hearsPost('Sam: SOS - I need help.', at: seconds());
      ridge.hearsPost('Sam: SOS - help me.', slot: 2, at: seconds());
      await campAndRidge();
      await rest();
      expect(notifier.shown, isEmpty);
      expect(await store.watchUnreadCounts(camp.hexKey).first, {'c:1': 1});
      expect(await store.watchUnreadCounts(ridge.hexKey).first, {'c:2': 1});
    });

    test('is never answered by itself, but what follows is', () async {
      await app.read(botsProvider.future);
      await app.read(botsProvider.notifier).setEnabled(true);
      await app.read(botsProvider.notifier).setCommands(true);
      await connectCamp();
      await away(camp);
      await comesBack(camp, () {
        camp.hearsDirect('!ping', at: seconds());
      });
      expect(camp.sentTexts, isEmpty);
      camp.hearsDirect('!moon', at: seconds());
      await until(() => camp.sentTexts.isNotEmpty);
    });

    test('says when someone was there, for who has gone quiet', () async {
      final sam = '01' * 32, other = '02' * 32;
      Future<void> body() async {
        launch();
        await connectCamp();
        ahead = const Duration(hours: -5);
        await calls().addTripContact(sam);
        await calls().addTripContact(other);
        await calls().setQuietLimit(const Duration(hours: 4));
        await away(camp);
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        await comesBack(camp, () {
          camp
            ..hearsDirect('all fine', at: now - 3600)
            ..hearsDirect('all fine', from: 2, at: now - 4 * 3600 - 1800);
        });
        notifier.shown.clear();
        ahead = Duration.zero;
        await until(() => notifier.shown.isNotEmpty);
        await rest(100);
      }

      app.dispose();
      camp.people[2] = 'Alex';
      await runZoned(
        body,
        zoneSpecification: ZoneSpecification(
          // The minutes go by quickly.
          createPeriodicTimer: (self, parent, zone, period, f) =>
              parent.createPeriodicTimer(
                zone,
                period == const Duration(minutes: 1)
                    ? const Duration(milliseconds: 20)
                    : period,
                f,
              ),
        ),
      );
      expect(notifier.shown.map((n) => n.id), [quietWarningBaseId + 1]);
    });
  });

  test('what a radio had kept is logged for the trip, and counts as an '
      'answer when it is one', () async {
    camp.people[2] = 'Alex';
    app
      ..listen(tripRecorderProvider, (_, _) {})
      ..listen(ruokWatcherProvider, (_, _) {});
    await connectCamp();
    await add('ridge', ridge);
    await calls().addTripContact('01' * 32);
    await calls().addTripContact('02' * 32);
    final trips = app.read(tripStoreProvider(camp.hexKey));
    await trips.changePlan((p) => p.copyWith(startedAt: now()));
    await app.read(ruokControllerProvider(camp.hexKey)).ask();
    await rest(1100);
    await away(camp);
    await comesBack(camp, () {
      camp
        ..hearsDirect('I am fine', at: seconds())
        ..hearsDirect(
          'yes all good',
          from: 2,
          at: seconds(const Duration(hours: 2)),
        );
    });
    final log = await trips.log();
    expect(
      log.where((e) => e.kind == TripLogKind.received).map((e) => e.text),
      unorderedEquals(['I am fine', 'yes all good']),
    );
    app.listen(ruokRoundProvider(camp.hexKey), (_, _) {});
    final round = (await app.read(ruokRoundProvider(camp.hexKey).future))!;
    // Only what was written after the question answers it.
    expect(round.people.map((p) => p.text), ['I am fine', null]);
  });

  group('A call for help', () {
    test('is never followed by an old “I’m safe”', () async {
      await campAndRidge();
      await app.read(sosOnAllProvider.notifier).set(true);
      await calls().sendSos();
      await away(camp);
      await calls().endSos(); // Ridge says it, Camp can't
      expect(ridge.sentTexts.last, contains('safe'));
      await calls().sendSos();
      final before = camp.sentTexts.length;
      await comesBack(camp);
      await until(() => camp.sentTexts.length > before);
      await calls().sendAgain();
      await rest();
      expect(camp.sentTexts.skip(before), isNot(contains(contains('safe'))));
      expect(camp.sentTexts.last, contains('SOS'));
    });

    test('stays on the radio it began on', () async {
      await campAndRidge();
      final looking = position = Completer();
      final sending = calls().sendSos();
      await rest(20);
      expect(await radios().use(others().single.id), RadioRefusal.notReady);
      looking.complete();
      await sending;
      expect(camp.sentTexts.single, startsWith('SOS'));
      expect(ridge.sentTexts, isEmpty);
    });

    test('has its chat moved in the same moment as the radio', () async {
      await campAndRidge();
      final targets = <String?>[];
      app.listen(connectionProvider, (_, next) {
        if (next is Connected) targets.add(safety().target);
      });
      expect(await radios().use(others().single.id), isNull);
      expect(targets.first, 'c:2');
      expect(await store.setting(safetyTargetSetting), 'c:2');
    });

    test(
      'goes on through another radio when this one is out of reach',
      () async {
        await campAndRidge();
        await add('lake', lake);
        await calls().sendSos();
        final id = others().firstWhere((r) => r.radioKey == ridge.hexKey).id;
        expect(await radios().use(id), RadioRefusal.sos); // still connected
        await away(camp);
        expect(await radios().use(id), isNull);
        await until(() => ridge.sentTexts.isNotEmpty);
        expect(ridge.sentTexts.single, startsWith('SOS (2)'));
        expect(await store.watchThread(ridge.hexKey, 'c:2').first, isNotEmpty);
        expect(app.read(safetyMovedProvider), isNull);
        // Lake has neither that channel nor anyone else to call.
        await away(ridge);
        expect(await radios().useKey(lake.hexKey), isNull);
        expect(app.read(safetyMovedProvider), lake.hexKey);
        app.listen(callsReachSomeoneProvider, (_, _) {});
        await until(() => !app.read(callsReachSomeoneProvider));
        expect(lake.sentTexts, isEmpty);
        expect(safety().sosRepeating, isTrue);
      },
    );

    test(
      'is taken back on every radio that made it, sooner or later',
      () async {
        await campAndRidge();
        final all = app.read(sosOnAllProvider.notifier);
        await all.set(true);
        await calls().sendSos();
        await until(() => ridge.sentTexts.length == 1);
        await all.set(false);
        await away(ridge);
        await calls().endSos();
        expect(camp.sentTexts.last, contains('safe'));
        expect(ridge.sentTexts, hasLength(1));
        await comesBack(ridge);
        await until(() => ridge.sentTexts.length == 2, 'Ridge says it too');
        expect(ridge.sentTexts.last, contains('safe'));
        await rest();
        expect(await store.setting(safetyAgainSetting(ridge.hexKey)), isNull);
        expect(await store.setting(sosCarriersSetting), isNull);
      },
    );

    test('is not taken back where it was never made', () async {
      await campAndRidge();
      await calls().sendSos();
      await app.read(sosOnAllProvider.notifier).set(true);
      await calls().endSos();
      await rest();
      expect(ridge.sentTexts, isEmpty);
    });
  });

  group('Under the cover', () {
    test('no other radio takes the place of the one in use', () async {
      await campAndRidge();
      app.read(coverModeProvider.notifier).raise();
      await app.read(connectionProvider.notifier).disconnect();
      await rest(150);
      expect(inUse(), isA<Disconnected>());
      app.read(coverModeProvider.notifier).drop();
      await until(() => inUse() is Connected);
      expect(keyInUse(), ridge.hexKey);
    });

    test('what a bot put in line on another radio is taken back', () async {
      await campAndRidge();
      final sync = app
          .read(otherRadiosProvider)
          .map((r) => r.state)
          .whereType<Connected>()
          .single
          .sync;
      final to = PublicKey(List.filled(32, 1));
      await sync.sendDirect(to, 'mine');
      final bot = await sync.sendDirect(to, 'from a bot', automatic: true);
      expect(sync.queued, {bot});
      app.read(coverModeProvider.notifier).raise();
      await rest();
      expect(sync.queued, isEmpty);
      expect((await store.message(bot))!.status, MessageStatus.failed);
      app.read(coverModeProvider.notifier).drop();
    });

    test(
      'the background notice counts no radios, and nothing goes out',
      () async {
        await campAndRidge();
        expect(keeper.calls.last, '2 of 2 radios connected');
        app.read(coverModeProvider.notifier).raise();
        expect(keeper.calls.last, 'Connected to Camp');
        await store.saveWaiting(camp.hexKey, thread: 'c:1', body: 'later');
        await rest();
        expect(camp.sentTexts, isEmpty);
        app.read(coverModeProvider.notifier).drop();
        await until(() => camp.sentTexts.length == 1);
        expect(keeper.calls.last, '2 of 2 radios connected');
      },
    );
  });

  group('Settings of a channel', () {
    test('stay with the radio they were made for', () async {
      await connectCamp();
      app.dispose();
      await rest(20);
      // As they were kept before.
      await store.saveSetting('smaz.c:1', 'on');
      await store.saveSetting('smaz.d:${'01' * 32}', 'on');
      await store.saveSetting(
        botSetting,
        jsonEncode({
          'enabled': true,
          'rules': <Object>[],
          'commands': true,
          'commandChannels': [1],
        }),
      );
      launch();
      await until(() => inUse() is Connected);
      final bots = await app.read(botsProvider.future);
      expect(bots.commandChannels, {
        camp.hexKey: {1},
      });
      expect(await store.setting('smaz.c:1'), isNull);
      expect(await store.setting(smazSetting(camp.hexKey, 'c:1')), 'on');
      expect(await store.setting(smazSetting(ridge.hexKey, 'c:1')), isNull);
      // A person is the same one on every radio.
      expect(
        await store.setting(smazSetting(ridge.hexKey, 'd:${'01' * 32}')),
        'on',
      );
      // Doing it again changes nothing.
      await moveSlotSettings(store);
      expect(await store.setting(smazSetting(camp.hexKey, 'c:1')), 'on');
    });

    test('are left alone while no radio was ever connected', () async {
      await store.saveSetting('smaz.c:1', 'on');
      await moveSlotSettings(store);
      expect(await store.setting('smaz.c:1'), 'on');
    });
  });

  test('a ping of one radio is no message on another', () async {
    await campAndRidge();
    final at = seconds();
    app
        .read(heardTwiceProvider)
        .notePing(List.filled(16, 0x11), at, 'wardrive ping');
    ridge
      ..hearsPost('Camp: wardrive ping', slot: 2, at: at)
      ..hearsPost('Sam: wardrive ping', slot: 2, at: at + 60);
    await until(() => notifier.shown.isNotEmpty);
    await rest();
    expect(await store.watchThread(ridge.hexKey, 'c:2').first, hasLength(1));
    expect(notifier.shown, hasLength(1));
  });

  group('Opening', () {
    test('takes one Bluetooth radio at a time, whichever it is for', () async {
      await campAndRidge();
      camp.outOfReach = true;
      final slow = ridge.hold = Completer();
      ridge.drop();
      await until(() => ridge.tries == 2, 'Ridge being opened');
      camp
        ..outOfReach = false
        ..drop();
      await rest(100);
      expect(camp.tries, 1); // it waits its turn
      slow.complete();
      await until(() => inUse() is Connected && others().single.connected);
      expect(connector.most, 1);
    });

    test('waits until the last link to the same radio is gone', () async {
      final attempts = RadioAttempts();
      final first = attempts.begin(ble('camp'));
      final link = FakeRadioLink();
      first.link = await attempts.open(
        first,
        () async => link,
        first: false,
        wanted: () => true,
      );
      final second = attempts.begin(ble('camp'));
      var opened = false;
      final opening = attempts.open(
        second,
        () async {
          opened = true;
          return FakeRadioLink();
        },
        first: true,
        wanted: () => true,
      );
      await rest(30);
      expect(opened, isFalse);
      await first.giveUp();
      expect(await opening, isNotNull);
      expect(opened, isTrue);
    });

    test('is left to the person while they choose a radio', () async {
      await campAndRidge();
      app.read(choosingRadioProvider.notifier).show(true);
      final connection = app.read(connectionProvider.notifier);
      await connection.disconnect();
      await rest(150);
      expect(inUse(), isA<Disconnected>());
      await connection.connect(ble('lake'));
      expect(keyInUse(), lake.hexKey);
      // Closing the page without choosing hands over as always.
      await connection.disconnect();
      app.read(choosingRadioProvider.notifier).show(false);
      await until(() => inUse() is Connected);
      expect(keyInUse(), ridge.hexKey);
    });

    test('a radio asked for isn’t cut short by a take-over', () async {
      await campAndRidge();
      final connection = app.read(connectionProvider.notifier);
      lake.hold = Completer();
      // Asked for just as Ridge begins to take over.
      final asked = Completer<void>();
      final reading = store.reading = Completer();
      store.held = asked;
      await connection.disconnect();
      await reading.future;
      unawaited(connection.connect(ble('lake')));
      await until(() => inUse() is Connecting);
      asked.complete();
      await rest();
      expect(inUse(), isA<Connecting>());
      lake.hold!.complete();
      await until(() => inUse() is Connected);
      expect(keyInUse(), lake.hexKey);
    });
  });
}
