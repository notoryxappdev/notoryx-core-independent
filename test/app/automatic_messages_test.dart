import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/area_messages.dart';
import 'package:notoryx_core/app/auto_send.dart';
import 'package:notoryx_core/app/bots.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/own_position.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/region_tag.dart';
import 'package:notoryx_core/app/rule_runner.dart';
import 'package:notoryx_core/app/rules.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/trip.dart';
import 'package:notoryx_core/app/trip_ruok.dart';
import 'package:notoryx_core/app/zone_alerts.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

class _Connection extends ConnectionController {
  _Connection(this._first);

  final RadioConnectionState _first;

  @override
  RadioConnectionState build() => _first;

  void show(RadioConnectionState next) => state = next;
}

/// A store in which something else happens just when a message is measured,
/// which is the last thing before it goes out.
class _Store extends MeshStore {
  _Store(super.db);

  Future<void> Function()? meanwhile;

  @override
  Future<String?> setting(String key) async {
    if (key.startsWith('smaz.')) {
      final run = meanwhile;
      meanwhile = null;
      await run?.call();
    }
    return super.setting(key);
  }
}

/// What the app sends by itself, next to SOS, check-ins and people.
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final alice = '01' * 32;
  final trail = RuleTarget(
    isChannel: true,
    key: channelMark(List.filled(16, 0x11)),
    name: '#trail',
  );
  final reply = SendAction(to: trail, text: 'Heard {node}');

  late MeshDatabase db;
  late _Store store;
  late FakeRadioLink link;
  late ScriptedRadio radio;
  late Connected connected;
  late ProviderContainer container;
  late FakeNotifier notifier;
  late DateTime now;
  late Future<LatLng?> Function() phonePosition;
  final syncs = <MeshSync>[];

  /// A radio connected [now], with what [prepare] gives it.
  Future<Connected> newRadio([void Function(ScriptedRadio)? prepare]) async {
    link = FakeRadioLink();
    radio = ScriptedRadio(link);
    prepare?.call(radio);
    final sync = MeshSync(RadioSession(link), store);
    syncs.add(sync);
    return Connected(
      radio: await sync.start(now: now),
      sync: sync,
      target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
    );
  }

  setUp(() async {
    now = DateTime(2026, 12, 1, 12);
    notifier = FakeNotifier();
    phonePosition = () async => null;
    db = MeshDatabase.inMemory();
    store = _Store(db);
    connected = await newRadio();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        messageNotifierProvider.overrideWithValue(notifier),
        safetyClockProvider.overrideWithValue(() => now),
        phonePositionProvider.overrideWithValue(() => phonePosition()),
        ruleCheckEveryProvider.overrideWithValue(const Duration(days: 1)),
        ownPositionEveryProvider.overrideWithValue(
          const Duration(milliseconds: 20),
        ),
        ruleMayNotifyProvider.overrideWithValue(() async => true),
        connectionProvider.overrideWith(() => _Connection(connected)),
      ],
    );
    addTearDown(() async {
      container.dispose();
      for (final sync in syncs) {
        await sync.stop();
      }
      syncs.clear();
      await db.close();
    });
  });

  Future<void> settle() => pumpEventQueue(times: 200);
  RuleStore rules() => container.read(ruleStoreProvider);
  RuleRunner runner() => container.read(ruleRunnerProvider);

  Future<void> begin(List<AutomationRule> all) async {
    for (final r in all) {
      await rules().save(r);
    }
    container.listen(ruleRunnerProvider, (_, _) {});
    await container.read(safetyProvider.future);
    await settle();
  }

  AutomationRule rule(
    List<RuleAction> does, {
    int id = 1,
    RuleCondition when = const MessageCondition(),
  }) => AutomationRule(
    id: id,
    name: 'Rule $id',
    on: true,
    conditions: [when],
    actions: does,
  );

  Future<void> direct(String text, {Duration age = Duration.zero}) async {
    radio.queue.add(_direct(text, now.subtract(age)));
    link.emit([PushCode.messagesWaiting]);
    await settle();
  }

  Future<List<RuleOutcome>> log() async => [
    for (final e in decodeRuleLog(await store.setting(ruleLogSetting)))
      for (final r in e.results) r.outcome,
  ];

  Future<void> startBot(String text) async {
    await store.saveSetting(
      botSetting,
      BotSettings(
        enabled: true,
        rules: [BotRule(id: 1, trigger: '', reply: text)],
      ).toJson(),
    );
    container.listen(botRunnerProvider, (_, _) {});
    await settle();
  }

  group('a call for help', () {
    Future<void> callable() =>
        container.read(safetyProvider.notifier).setTarget('c:1');

    test('counts from its first moment, before it has gone out', () async {
      await begin([
        rule([reply]),
      ]);
      await startBot('away');
      await callable();
      final fix = Completer<LatLng?>();
      phonePosition = () => fix.future;
      final sos = container.read(safetyProvider.notifier).sendSos();
      await direct('where');
      expect(radio.sentTexts, isEmpty);
      expect(await log(), [RuleOutcome.sos]);
      fix.complete(null);
      await sos;
      expect(radio.sentTexts.single, startsWith('SOS - I need help'));
    });

    test('holds for ten minutes after it failed, or until ended', () async {
      await begin([
        rule([reply]),
      ]);
      await callable();
      final safety = container.read(safetyProvider.notifier);
      radio.refusePosts = true;
      await expectLater(safety.sendSos(), throwsA(anything));
      radio.refusePosts = false;
      now = now.add(const Duration(minutes: 9));
      await direct('one');
      expect(await log(), [RuleOutcome.sos]);
      now = now.add(const Duration(minutes: 1));
      await direct('two');
      expect((await log()).first, RuleOutcome.done);

      now = now.add(const Duration(minutes: 20));
      radio.refusePosts = true;
      await expectLater(safety.sendSos(), throwsA(anything));
      radio.refusePosts = false;
      await safety.endSos(allClear: false);
      await direct('three');
      expect((await log()).first, RuleOutcome.done);
    });

    test('a missed check-in going out holds too', () async {
      await begin([
        rule([reply]),
      ]);
      await callable();
      final fix = Completer<LatLng?>();
      phonePosition = () => fix.future;
      final missed = container.read(safetyProvider.notifier).sendMissed();
      await direct('one');
      expect(await log(), [RuleOutcome.sos]);
      fix.complete(null);
      await missed;
      await direct('two');
      expect((await log()).first, RuleOutcome.done);
    });
  });

  group('what a phone sends by itself', () {
    final thread = Threads.direct(alice);

    test('is no sign of the person', () async {
      final key = connected.radio.key;
      await direct('At the lake');
      final wrote = now;
      now = now.add(const Duration(hours: 2));
      await direct('[auto] Battery 80%');
      expect(
        (await lastWrittenAt(
          store,
          key,
          thread,
        ))!.isBefore((await store.lastIncomingAt(key, thread))!),
        isTrue,
      );
      final last = tripLastMessageProvider((radioKey: key, key: alice));
      final open = container.listen(last, (_, _) {});
      await settle();
      expect(open.read().value!.body, 'At the lake');
      // One that came late counts from when it was written.
      await direct('Leaving now', age: const Duration(hours: 1));
      final late = await lastWrittenAt(store, key, thread, bySender: true);
      expect(late, wrote.add(const Duration(hours: 1)));
    });

    test('does not bring someone back', () async {
      await begin([
        rule(
          [const NotifyAction(text: 'back')],
          when: NodeCondition(
            node: RuleTarget.contact(await _contact(store, connected)),
          ),
        ),
      ]);
      now = now.add(const Duration(minutes: 31));
      await runner().check();
      await direct('[auto] still here');
      expect(notifier.shown, isEmpty);
      await direct('written long ago', age: const Duration(hours: 4));
      expect(notifier.shown, isEmpty);
      await direct('Hi');
      expect(notifier.shown.single.body, 'back');
    });

    test('nor does an old message the radio kept', () async {
      void favourite(ScriptedRadio r) => r.contacts.single[34] = 1;
      await begin([
        rule(
          [const NotifyAction(text: 'back')],
          when: NodeCondition(
            node: RuleTarget.contact(await _contact(store, connected)),
          ),
        ),
      ]);
      now = now.add(const Duration(minutes: 31));
      await runner().check();
      final connection =
          container.read(connectionProvider.notifier) as _Connection..show(
            ViewingSaved(radioKey: connected.radio.key, radioName: 'Base'),
          );
      await settle();
      // The store goes by the real clock, so this does too.
      now = DateTime.now();
      final again = await newRadio((r) {
        favourite(r);
        r.queue.add(_direct('Hi', now.subtract(const Duration(hours: 4))));
      });
      connection.show(again);
      await settle();
      expect(await store.lastIncomingAt(again.radio.key, thread), isNotNull);
      expect(notifier.shown, isEmpty);
    });

    test('nothing automatic answers “Are you OK?”', () async {
      await begin([
        rule([SendAction(to: trail, text: 'You wrote: {text}')]),
      ]);
      await startBot('away');
      await direct(ruokQuestion);
      expect(radio.sentTexts, isEmpty);
      expect(await log(), [RuleOutcome.safety]);
      await runner().runByHand(
        rule([
          SendAction(to: trail, text: '{text}'),
        ], when: const MessageCondition(contains: ruokQuestion)),
      );
      expect(radio.sentTexts, isEmpty);
    });
  });

  test('no automatic reply while the cover is up', () async {
    now = DateTime.now();
    await container.read(safetyProvider.future);
    await startBot('hi');
    container.read(coverModeProvider.notifier).raise();
    await direct('Hello');
    expect(radio.sentTexts, isEmpty);
    container.read(coverModeProvider.notifier).drop();
    await direct('Hello again');
    expect(radio.sentTexts, ['[auto] hi']);
  });

  test('a long automatic reply is shortened, never sent unmarked', () async {
    now = DateTime.now();
    await container.read(safetyProvider.future);
    await startBot('${'a' * 141}👩‍👩‍👧');
    await direct('Hello');
    final sent = radio.sentTexts.single;
    expect(sent, '[auto] ${'a' * 141}…');
    expect(utf8.encode(sent).length, lessThanOrEqualTo(maxDirectTextBytes));
  });

  group('a radio that moves', () {
    Future<void> moveInto() async {
      radio
        ..latitude = 45
        ..longitude = 7;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await settle();
    }

    setUp(() async {
      final started = await newRadio(
        (r) => r
          ..latitude = 46
          ..longitude = 7,
      );
      (container.read(connectionProvider.notifier) as _Connection).show(
        started,
      );
    });

    test('sets off a rule about an area while connected', () async {
      await begin([
        rule([
          const NotifyAction(text: 'in'),
        ], when: const AreaCondition(latitude: 45, longitude: 7)),
      ]);
      expect(notifier.shown, isEmpty);
      await moveInto();
      expect(notifier.shown.single.body, 'in');
    });

    test('is asked where it is now for an SOS', () async {
      await container.read(safetyProvider.future);
      await container.read(safetyProvider.notifier).setTarget('c:1');
      radio
        ..latitude = 45
        ..longitude = 7;
      await container.read(safetyProvider.notifier).sendSos();
      expect(radio.sentTexts.single, contains('45.00000,7.00000'));
    });

    test('sets off a zone alert too', () async {
      container.listen(zoneWatcherProvider, (_, _) {});
      final zones = container.read(zoneSettingsProvider.notifier);
      await container.read(zoneSettingsProvider.future);
      await zones.saveZone((
        id: 'z',
        name: 'Hut',
        lat: 45,
        lon: 7,
        radius: 500,
        on: ZoneAlertOn.both,
      ));
      await zones.setEnabled(true);
      await settle();
      expect(notifier.shown, isEmpty);
      await moveInto();
      expect(notifier.shown.single.kind, AlertKind.places);
    });

    test('is not asked while nothing needs to know', () async {
      await begin([
        rule([reply]),
      ]);
      final asked = link.sent.where((f) => f[0] == CommandCode.appStart).length;
      await moveInto();
      expect(
        link.sent.where((f) => f[0] == CommandCode.appStart).length,
        asked,
      );
    });
  });

  group('the shared limit', () {
    test('keeps what went out after the time it is asked about', () {
      final budget = AutoSendBudget();
      final before = now;
      budget.note(now.add(const Duration(seconds: 1)));
      expect(budget.sentIn(const Duration(minutes: 10), before), 1);
      expect(
        budget.sentIn(
          const Duration(minutes: 10),
          now.add(const Duration(seconds: 2)),
        ),
        1,
      );
    });

    test('is remembered when the app starts again', () async {
      container.read(autoSendBudgetProvider)
        ..note(now.subtract(const Duration(minutes: 70)))
        ..note(now)
        ..note(now);
      await settle();
      final again = AutoSendBudget(store);
      await again.loaded;
      expect(again.sentIn(const Duration(hours: 1), now), 2);
    });

    test('counts what was sent before the start for a rule', () async {
      final before = AutoSendBudget(store);
      for (var i = 0; i < ruleBurstLimit; i++) {
        before.note(now);
      }
      await settle();
      await begin([
        rule([reply]),
      ]);
      await direct('where');
      expect(await log(), [RuleOutcome.limit]);
    });
  });

  group('looks again right before sending', () {
    test('a rule turned off in between stops there', () async {
      await begin([
        rule([reply, SendAction(to: trail, text: 'second')]),
        rule([const NotifyAction()], id: 2),
      ]);
      final answer = link.onSend!;
      link.onSend = (frame) {
        if (frame[0] == CommandCode.sendChannelText) {
          unawaited(rules().setOn(1, on: false));
          unawaited(rules().remove(2));
        }
        return answer(frame);
      };
      await direct('where');
      expect(radio.sentTexts, ['[auto] Heard Alice']);
      expect(notifier.shown, isEmpty);
      expect(await log(), [RuleOutcome.done]);
    });

    test('a rule turned off while its message was made', () async {
      await begin([
        rule([reply]),
      ]);
      store.meanwhile = () => rules().setOn(1, on: false);
      await direct('where');
      expect(radio.sentTexts, isEmpty);
    });

    Future<List<RuleOutcome>> when(Future<void> Function() happens) async {
      await begin([
        rule([reply]),
      ]);
      store.meanwhile = happens;
      await direct('where');
      expect(radio.sentTexts, isEmpty);
      expect(store.meanwhile, isNull);
      return log();
    }

    test('an SOS', () async {
      final done = Completer<void>();
      final outcomes = await when(() async {
        unawaited(
          container
              .read(callingForHelpProvider)
              .during(SafetyCall.sos, () => now, () => done.future),
        );
      });
      done.complete();
      expect(outcomes, [RuleOutcome.sos]);
    });

    test('an area limit', () async {
      await container.read(areaMessagesProvider.notifier).setOn(true);
      expect(
        await when(() async {
          container
              .read(limitedChatsProvider.notifier)
              .setLimited(const Object(), Threads.channel(1));
        }),
        [RuleOutcome.areaLimit],
      );
    });

    test('the cover', () async {
      expect(
        await when(() async {
          container.read(coverModeProvider.notifier).raise();
        }),
        isEmpty,
      );
    });

    test('another radio', () async {
      final (firstLink, first) = (link, radio);
      final other = await newRadio();
      final second = radio;
      (link, radio) = (firstLink, first);
      expect(
        await when(() async {
          (container.read(connectionProvider.notifier) as _Connection).show(
            other,
          );
        }),
        [RuleOutcome.notConnected],
      );
      expect(second.sentTexts, isEmpty);
    });

    test('a channel that moved', () async {
      expect(
        await when(() async {
          await connected.sync.leaveChannel(1);
          await connected.sync.addChannel('#other', List.filled(16, 0x22));
        }),
        [RuleOutcome.missing],
      );
    });
  });
}

List<int> _direct(String text, DateTime sent) => [
  ResponseCode.contactMessageV3,
  0,
  0,
  0,
  ...List.filled(6, 1),
  0,
  TextType.plain.value,
  ...u32(sent.millisecondsSinceEpoch ~/ 1000),
  ...utf8.encode(text),
];

Future<Contact> _contact(MeshStore store, Connected c) async =>
    (await store.contact(c.radio.key, '01' * 32))!;
