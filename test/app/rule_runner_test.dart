import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notoryx_core/app/auto_send.dart';
import 'package:notoryx_core/app/battery_level.dart';
import 'package:notoryx_core/app/blocking.dart';
import 'package:notoryx_core/app/bots.dart';
import 'package:notoryx_core/app/chat_send.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/outbox.dart';
import 'package:notoryx_core/app/mesh_alerts.dart';
import 'package:notoryx_core/app/area_messages.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/region_tag.dart';
import 'package:notoryx_core/app/rule_runner.dart';
import 'package:notoryx_core/app/rule_web.dart';
import 'package:notoryx_core/app/rules.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/trip.dart';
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

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final alice = '01' * 32;
  final trail = RuleTarget(
    isChannel: true,
    key: channelMark(List.filled(16, 0x11)),
    name: '#trail',
  );
  final toAlice = RuleTarget(isChannel: false, key: alice, name: 'Alice');
  const anyMessage = MessageCondition(contains: 'where');

  late MeshDatabase db;
  late MeshStore store;
  late FakeRadioLink link;
  late ScriptedRadio radio;
  late MeshSync sync;
  late Connected connected;
  late ProviderContainer container;
  late FakeNotifier notifier;
  late DateTime now;
  late List<http.Request> requests;
  late bool mayNotify;
  late int sounds;
  late bool desktopSound;

  setUp(() async {
    now = DateTime(2026, 12, 1, 12);
    requests = [];
    mayNotify = true;
    sounds = 0;
    desktopSound = true;
    notifier = FakeNotifier();
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
    link = FakeRadioLink();
    radio = ScriptedRadio(link);
    sync = MeshSync(RadioSession(link), store);
    connected = Connected(
      radio: await sync.start(now: now),
      sync: sync,
      target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
    );
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        messageNotifierProvider.overrideWithValue(notifier),
        safetyClockProvider.overrideWithValue(() => now),
        ruleCheckEveryProvider.overrideWithValue(const Duration(days: 1)),
        ruleMayNotifyProvider.overrideWithValue(() async => mayNotify),
        ruleSoundProvider.overrideWithValue(() async {
          sounds++;
          return desktopSound;
        }),
        ruleWebClientProvider.overrideWithValue(
          () => MockClient((r) async {
            requests.add(r);
            return http.Response('', 200);
          }),
        ),
        connectionProvider.overrideWith(() => _Connection(connected)),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await sync.stop();
      await db.close();
    });
  });

  RuleRunner runner() => container.read(ruleRunnerProvider);
  RuleStore rules() => container.read(ruleStoreProvider);

  Future<void> settle() => pumpEventQueue(times: 200);

  Future<void> begin(List<AutomationRule> all) async {
    for (final r in all) {
      await rules().save(r);
    }
    container.listen(ruleRunnerProvider, (_, _) {});
    await settle();
  }

  AutomationRule rule(
    List<RuleAction> does, {
    int id = 1,
    RuleCondition when = anyMessage,
    bool tripOnly = false,
    bool on = true,
  }) => AutomationRule(
    id: id,
    name: 'Rule $id',
    on: on,
    tripOnly: tripOnly,
    conditions: [when],
    actions: does,
  );

  int seconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

  /// A direct message from Alice.
  Future<void> direct(String text, {Duration age = Duration.zero}) async {
    radio.queue.add([
      ResponseCode.contactMessageV3,
      0,
      0,
      0,
      ...List.filled(6, 1),
      0,
      TextType.plain.value,
      ...u32(seconds(now.subtract(age))),
      ...utf8.encode(text),
    ]);
    link.emit([PushCode.messagesWaiting]);
    await settle();
  }

  Future<void> post(String text, {int slot = 1}) async {
    radio.queue.add(
      channelMessageFrame(text, channel: slot)
        ..replaceRange(7, 11, u32(seconds(now))),
    );
    link.emit([PushCode.messagesWaiting]);
    await settle();
  }

  Future<List<(String, RuleOutcome)>> log() async => [
    for (final e in decodeRuleLog(await store.setting(ruleLogSetting)))
      for (final r in e.results) (r.action, r.outcome),
  ];

  final reply = SendAction(to: trail, text: 'Heard {node}: {text}');

  test('answers a message on the right channel, marked automatic', () async {
    await begin([
      rule([reply]),
    ]);
    await direct('Where are you?');
    expect(radio.sentTexts, ['[auto] Heard Alice: Where are you?']);
    expect(await log(), [('send', RuleOutcome.done)]);
    expect(link.sent.last[0], CommandCode.sendChannelText);
  });

  test('a rule that is off does nothing', () async {
    await begin([
      rule([reply], on: false),
    ]);
    await direct('where');
    expect(radio.sentTexts, isEmpty);
  });

  test('never acts on machines, old messages, SOS or its own', () async {
    await begin([
      rule([reply, const NotifyAction()], when: const MessageCondition()),
    ]);
    await direct('[bot] where');
    await direct('[auto] where');
    await direct('where', age: const Duration(minutes: 11));
    expect(notifier.shown, isEmpty);
    expect(radio.sentTexts, isEmpty);
    await direct('SOS - I need help. where');
    expect(radio.sentTexts, isEmpty);
    expect(await log(), [
      ('send', RuleOutcome.safety),
      ('notify', RuleOutcome.done),
    ]);
  });

  test('muted and blocked chats set nothing off', () async {
    await begin([
      rule([const NotifyAction()]),
    ]);
    final key = connected.radio.key;
    await store.setAlerts(key, Threads.direct(alice), ChatAlerts.none);
    await direct('where one');
    expect(notifier.shown, isEmpty);
    await store.setAlerts(key, Threads.direct(alice), ChatAlerts.all);
    await direct('where two');
    expect(notifier.shown, hasLength(1));
    await container.read(blockingProvider).blockKey(alice);
    await direct('where three');
    expect(notifier.shown, hasLength(1));
  });

  test('rests between messages, but still notifies', () async {
    await begin([
      rule([reply, const NotifyAction(text: '{node}')]),
    ]);
    await direct('where');
    now = now.add(const Duration(minutes: 14));
    await direct('where now');
    expect(radio.sentTexts, hasLength(1));
    expect(notifier.shown, hasLength(2));
    expect(notifier.shown.last.body, 'Alice');
    expect((await log()).take(2), [
      ('send', RuleOutcome.resting),
      ('notify', RuleOutcome.done),
    ]);
    now = now.add(const Duration(minutes: 1));
    await direct('where then');
    expect(radio.sentTexts, hasLength(2));
  });

  test('the rest is remembered when the app starts again', () async {
    await begin([
      rule([reply]),
    ]);
    await direct('where');
    container.invalidate(ruleRunnerProvider);
    await settle();
    now = now.add(const Duration(minutes: 5));
    await direct('where again');
    expect(radio.sentTexts, hasLength(1));
  });

  test('counts messages, together with automatic replies', () async {
    await begin([
      rule([for (var i = 0; i < 4; i++) SendAction(to: trail, text: 'n$i')]),
    ]);
    container.read(autoSendBudgetProvider).note(now); // an automatic reply
    await direct('where');
    expect(radio.sentTexts, ['[auto] n0', '[auto] n1']);
    expect((await log()).map((r) => r.$2), [
      RuleOutcome.done,
      RuleOutcome.done,
      RuleOutcome.limit,
      RuleOutcome.limit,
    ]);
  });

  test('stops at the hourly limit', () async {
    await begin([
      rule([reply]),
    ]);
    for (var i = 0; i < autoSendHourlyLimit; i++) {
      container
          .read(autoSendBudgetProvider)
          .note(now.subtract(const Duration(minutes: 30)));
    }
    await direct('where');
    expect(await log(), [('send', RuleOutcome.limit)]);
  });

  test('a channel is found by its key, wherever it is', () async {
    radio.channels[2] = ('#trail', List.filled(16, 0x11));
    radio.channels.remove(1);
    await sync.stop();
    final link2 = link = FakeRadioLink();
    final other = ScriptedRadio(link2)..channels.addAll(radio.channels);
    other.channels.remove(1);
    radio = other;
    sync = MeshSync(RadioSession(link2), store);
    connected = Connected(
      radio: await sync.start(now: now),
      sync: sync,
      target: connected.target,
    );
    await begin([
      rule([reply]),
    ]);
    await direct('where');
    expect(link.sent.last.take(3), [CommandCode.sendChannelText, 0, 2]);
  });

  test('a chat this radio lacks is said, and nothing is sent', () async {
    await begin([
      rule([
        const SendAction(
          to: RuleTarget(isChannel: true, key: 'gone', name: '#gone'),
          text: 'x',
        ),
        SendAction(
          to: RuleTarget(isChannel: false, key: '09' * 32, name: 'Sam'),
          text: 'x',
        ),
      ]),
    ]);
    await direct('where');
    expect(radio.sentTexts, isEmpty);
    expect((await log()).map((r) => r.$2), [
      RuleOutcome.missing,
      RuleOutcome.missing,
    ]);
  });

  test('never writes to someone who is blocked', () async {
    await begin([
      rule([SendAction(to: toAlice, text: 'x')]),
    ]);
    await container.read(blockingProvider).blockKey(alice);
    await post('Sam: where');
    expect(radio.sentTexts, isEmpty);
    expect(await log(), [('send', RuleOutcome.blocked)]);
  });

  test('shortens what was quoted, and refuses what stays too long', () async {
    await begin([
      rule([
        SendAction(to: trail, text: '{text} {text} end'),
        SendAction(to: trail, text: 'é' * maxRuleText),
      ]),
    ]);
    await direct('where ${'abc ' * 32}');
    final sent = radio.sentTexts.single;
    expect(sent, startsWith('[auto] where abc'));
    expect(sent, endsWith('… end'));
    expect(
      await fitsOneMessage(
        store,
        Threads.channel(1),
        sent,
        radioKey: connected.radio.key,
        radioName: connected.radio.self.name,
      ),
      isTrue,
    );
    expect((await log()).last, ('send', RuleOutcome.tooLong));
  });

  test('nothing is sent during an SOS, but the phone still acts', () async {
    await begin([
      rule([reply, const SoundAction()]),
    ]);
    await container.read(safetyProvider.future);
    await container.read(safetyProvider.notifier).setTarget('c:1');
    await container.read(safetyProvider.notifier).sendSos();
    radio.sentTexts.clear();
    await direct('where');
    expect(radio.sentTexts, isEmpty);
    expect(sounds, 1);
    expect(await log(), [
      ('send', RuleOutcome.sos),
      ('sound', RuleOutcome.done),
    ]);
  });

  test('nothing is sent while the radio is being updated', () async {
    await begin([
      rule([reply, const JoinAction(name: 'ridge')]),
    ]);
    container.read(updatingFirmwareProvider.notifier).set(true);
    await direct('where');
    expect(radio.channels, hasLength(2));
    expect((await log()).map((r) => r.$2), [
      RuleOutcome.busy,
      RuleOutcome.busy,
    ]);
  });

  test('nothing is sent until an interrupted scan is put right', () async {
    await begin([
      rule([reply]),
    ]);
    final session = connected.sync.session;
    session.away = AwayReason.values.last;
    await pumpEventQueue();
    await direct('where');
    expect(await log(), [('send', RuleOutcome.busy)]);
    session.away = null;
    await pumpEventQueue();
    await direct('where to');
    expect(radio.sentTexts, hasLength(1));
  });

  test('nothing goes into a chat that is limited to an area', () async {
    await begin([
      rule([reply]),
    ]);
    final open = container.listen(limitedChatsProvider, (_, _) {});
    addTearDown(open.close);
    await container.read(areaMessagesProvider.notifier).setOn(true);
    final chats = container.read(limitedChatsProvider.notifier);
    const screen = Object();
    chats.setLimited(screen, Threads.channel(1));
    await direct('where');
    expect(radio.sentTexts, isEmpty);
    expect(await log(), [('send', RuleOutcome.areaLimit)]);
    chats.setLimited(screen, null);
    await direct('where to');
    expect(radio.sentTexts, hasLength(1));
  });

  test('automatic replies are marked, counted and held in an SOS', () async {
    now = DateTime.now();
    await store.saveSetting(
      botSetting,
      const BotSettings(
        enabled: true,
        rules: [
          BotRule(id: 1, trigger: 'ping', reply: 'pong'),
          BotRule(id: 2, trigger: 'hello', reply: 'hi'),
        ],
      ).toJson(),
    );
    container.listen(botRunnerProvider, (_, _) {});
    await direct('[auto] ping');
    expect(radio.sentTexts, isEmpty);
    await direct('ping');
    expect(radio.sentTexts, ['[auto] pong']);
    final budget = container.read(autoSendBudgetProvider);
    expect(budget.sentIn(const Duration(hours: 1), DateTime.now()), 1);
    await container.read(safetyProvider.future);
    await container.read(safetyProvider.notifier).setTarget('c:1');
    await container.read(safetyProvider.notifier).sendSos();
    radio.sentTexts.clear();
    await direct('hello');
    expect(radio.sentTexts, isEmpty);
  });

  test('joins a hashtag channel once, and says when none is free', () async {
    await begin([
      rule([
        const JoinAction(name: 'ridge'),
        const JoinAction(name: '#ridge'),
        const JoinAction(name: 'valley'),
      ]),
    ]);
    await direct('where');
    expect(radio.channels[2]!.$1, '#ridge');
    expect((await log()).map((r) => r.$2), [
      RuleOutcome.done,
      RuleOutcome.already,
      RuleOutcome.channelsFull,
    ]);
  });

  test('a web request needs the switch, and says only five things', () async {
    await begin([
      rule([
        const WebAction(address: 'https://example.org/secret', text: '{text}'),
      ]),
    ]);
    await direct('where');
    expect(requests, isEmpty);
    expect(await log(), [('web', RuleOutcome.webOff)]);
    await rules().changeOptions((o) => o.copyWith(web: true));
    await direct('where to');
    expect(jsonDecode(requests.single.body), {
      'rule': 'Rule 1',
      'time': now.toUtc().toIso8601String(),
      'battery': null,
      'node': 'Alice',
      'text': 'where to',
    });
    expect((await log()).first, ('web', RuleOutcome.done));
    expect(await store.setting(ruleLogSetting), isNot(contains('example')));
  });

  test('quiet hours and the phone switch hold notifications back', () async {
    await begin([
      rule([const NotifyAction(), const SoundAction()]),
    ]);
    await rules().changeOptions(
      (o) => o.copyWith(quiet: true, quietFrom: 11 * 60, quietTo: 13 * 60),
    );
    await direct('where');
    expect((notifier.shown.length, sounds), (0, 0));
    expect((await log()).map((r) => r.$2).toSet(), {RuleOutcome.quietHours});
    await rules().changeOptions((o) => o.copyWith(quiet: false));
    mayNotify = false;
    await direct('where to');
    expect(notifier.shown, isEmpty);
    expect((await log()).first, ('notify', RuleOutcome.notificationsOff));
  });

  test('on a phone the sound comes with one notification', () async {
    desktopSound = false;
    await begin([
      rule([const SoundAction()]),
      rule([const NotifyAction(), const SoundAction()], id: 2),
    ]);
    await direct('where');
    expect(notifier.shown.map((n) => n.title), ['Rule 1', 'Rule 2']);
    expect(notifier.shown.first.kind, AlertKind.automation);
  });

  test('a locked app keeps texts off the lock screen', () async {
    await store.saveSetting('app_lock', '{"enabled":true,"seconds":60}');
    await begin([
      rule([const NotifyAction()]),
    ]);
    await direct('where is the secret hut');
    expect(notifier.shown.single.title, 'NOTORYX Independent');
    expect(notifier.shown.single.body, isNot(contains('hut')));
  });

  test('a very busy rule stops ringing', () async {
    await begin([
      rule([const SoundAction()]),
    ]);
    for (var i = 0; i < rulePhoneLimit + 2; i++) {
      await direct('where $i');
    }
    expect(sounds, rulePhoneLimit);
    expect((await log()).first, ('sound', RuleOutcome.tooOften));
  });

  test('under the cover nothing runs, and nothing is written down', () async {
    await begin([
      rule([reply, const NotifyAction()]),
    ]);
    container.listen(rulesProvider, (_, _) {});
    container.listen(ruleLogProvider, (_, _) {});
    container.read(coverModeProvider.notifier).raise();
    await direct('where');
    expect(radio.sentTexts, isEmpty);
    expect(notifier.shown, isEmpty);
    expect(await log(), isEmpty);
    expect(await container.read(rulesProvider.future), isEmpty);
    expect(await runner().preview(rule([reply])), isEmpty);
    await runner().runByHand(rule([reply]));
    expect(radio.sentTexts, isEmpty);
    container.read(coverModeProvider.notifier).drop();
    await direct('where to');
    expect(radio.sentTexts, hasLength(1));
  });

  test('what a rule put in line does not go out under the cover', () async {
    await begin([
      rule([SendAction(to: toAlice, text: 'Heard: {text}')]),
    ]);
    container.listen(outboxSenderProvider, (_, _) {});
    final mine = await sync.sendDirect(PublicKey.fromHex(alice), 'mine');
    await direct('where');
    final queued = sync.queued.single;
    container.read(coverModeProvider.notifier).raise();
    await settle();
    expect((await store.message(queued))!.status, MessageStatus.failed);
    await sync.stopTrying(mine);
    await settle();
    expect(radio.sentTexts, ['mine']);
  });

  test('what a rule sends waits for its turn only so long', () async {
    final timers = <Duration>[];
    await runZoned(
      () async {
        await begin([
          rule([SendAction(to: toAlice, text: 'Heard: {text}')]),
        ]);
        await sync.sendDirect(PublicKey.fromHex(alice), 'mine');
        await direct('where');
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, f) {
          timers.add(duration);
          return parent.createTimer(zone, duration, f);
        },
      ),
    );
    expect(sync.queued, hasLength(1));
    expect(timers, contains(ruleSendWait));
  });

  test('a rule for trips waits for one', () async {
    await begin([
      rule([const SoundAction()], tripOnly: true),
    ]);
    await direct('where');
    expect(sounds, 0);
    await container
        .read(tripStoreProvider(connected.radio.key))
        .changePlan((_) => TripPlan(startedAt: now));
    await direct('where to');
    expect(sounds, 1);
  });

  test('losing and finding the radio', () async {
    await begin([
      rule([
        const NotifyAction(),
        reply,
      ], when: const RadioCondition(connected: false)),
      rule([const SoundAction()], id: 2, when: const RadioCondition()),
    ]);
    final connection =
        container.read(connectionProvider.notifier) as _Connection;
    connection.show(
      ViewingSaved(radioKey: connected.radio.key, radioName: 'Base'),
    );
    await settle();
    expect(notifier.shown.single.body, 'The radio connection is lost');
    expect(await log(), [
      ('notify', RuleOutcome.done),
      ('send', RuleOutcome.notConnected),
    ]);
    expect(sounds, 0);
    connection.show(connected);
    await settle();
    expect(sounds, 1);
  });

  test('a new node counts once, and not while the radio settles', () async {
    await begin([
      rule([
        const NotifyAction(text: '{node}'),
      ], when: const NewNodeCondition()),
    ]);
    Future<void> hear(int byte) async {
      link.emit(heardAdvertFrame(at: seconds(now), key: List.filled(32, byte)));
      await settle();
    }

    await hear(8);
    expect(notifier.shown, isEmpty);
    now = now.add(const Duration(minutes: 4));
    await hear(8);
    await hear(1); // already a contact
    expect(notifier.shown, isEmpty);
    await hear(9);
    await hear(9);
    expect(notifier.shown.single.body, 'Test Node');
  });

  test('the battery comes from the newest reading, unless it is old', () async {
    final key = connected.radio.key;
    await begin([
      rule([
        const NotifyAction(text: '{battery}'),
      ], when: const BatteryCondition()),
    ]);
    now = DateTime.now();
    Future<void> reads(int centivolts) async {
      await store.saveTelemetry(key, key, [
        1,
        116,
        centivolts >> 8,
        centivolts & 0xFF,
      ]);
      await runner().check();
      await settle();
    }

    await reads(400);
    expect(notifier.shown, isEmpty);
    await reads(355);
    expect(notifier.shown.single.body, '10%');
  });

  test(
    'the battery percent follows the battery type that was chosen',
    () async {
      final key = connected.radio.key;
      await store.saveSetting(
        ownBatteryTypeSetting(key),
        BatteryChemistry.lifepo4.id,
      );
      await begin([
        rule([
          const NotifyAction(text: '{battery}'),
        ], when: const BatteryCondition(percent: 50)),
      ]);
      now = DateTime.now();
      Future<void> reads(int centivolts) async {
        await store.saveTelemetry(key, key, [
          1,
          116,
          centivolts >> 8,
          centivolts & 0xFF,
        ]);
        await runner().check();
        await settle();
      }

      await reads(345);
      expect(notifier.shown, isEmpty);
      // 3.25 V: nearly empty for the usual kind, not for this one.
      await reads(325);
      final percent = batteryPercent(3.25, BatteryChemistry.lifepo4);
      expect(percent, inInclusiveRange(30, 49));
      expect(notifier.shown.single.body, '$percent%');
    },
  );

  test('a missed time is logged and not run', () async {
    await begin([
      rule([const SoundAction()], when: const DailyCondition(minute: 780)),
    ]);
    now = now.add(const Duration(minutes: 95));
    await runner().check();
    await settle();
    expect(sounds, 0);
    expect(await log(), [('time', RuleOutcome.missed)]);
    now = DateTime(2026, 12, 2, 13, 10);
    await runner().check();
    await settle();
    expect(sounds, 1);
  });

  test('trying it out sends nothing, then exactly what it showed', () async {
    final r = rule([
      SendAction(to: trail, text: '{rule} at {time}'),
      for (var i = 0; i < 3; i++) SendAction(to: trail, text: 'n$i'),
      const NotifyAction(),
    ], on: false);
    await begin([r]);
    final plans = await runner().preview(r);
    expect(radio.sentTexts, isEmpty);
    expect(notifier.shown, isEmpty);
    expect(await log(), isEmpty);
    expect(plans.map((p) => p.held), [
      null,
      null,
      null,
      RuleOutcome.limit,
      null,
    ]);
    await runner().runByHand(r);
    await settle();
    expect(radio.sentTexts, [for (final p in plans.take(3)) p.text]);
    expect(radio.sentTexts.first, '[auto] Rule 1 at 12:00');
    final entry = decodeRuleLog(await store.setting(ruleLogSetting)).single;
    expect(entry.byHand, isTrue);
    expect(entry.results.map((x) => x.outcome), [
      for (final p in plans) p.held ?? RuleOutcome.done,
    ]);
  });
}
