// New messages read aloud: which ones, in what order, and when not.
import 'package:flutter/widgets.dart' show AppLifecycleState, Locale;
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderContainer;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/alert_choices.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/demo_mode.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/read_aloud.dart';
import 'package:notoryx_core/app/read_new.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';

import '../support/fake_voice.dart';
import '../support/heard_rig.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

void main() {
  group('what is said', () {
    test('things are named, not spelled out', () {
      String said(String body) => spokenBody(body, _l10n);
      expect(said('See https://example.org/a?b=1.'), 'See link.');
      expect(said('Add meshcore://contact/add?name=x now'), 'Add link now');
      expect(
        said('SOS at 📍 46.50000,-121.25000 please'),
        'S O S at position please',
      );
      expect(said('@[Sam] sos  again'), 'Sam S O S again');
      expect(said('Net at 7'), 'Net at 7');
    });

    Message message(String body, {String? sender}) => Message(
      id: 1,
      radioKey: 'r',
      kind: sender == null ? MessageKind.direct : MessageKind.channel,
      thread: 'c:1',
      senderName: sender,
      body: body,
      textType: 0,
      sentAt: 0,
      storedAt: 0,
      attempts: 0,
      status: MessageStatus.received,
      outgoing: false,
    );
    String? said(String body, {String? sender, String chat = '#trail'}) =>
        spokenMessage(message(body, sender: sender), chat, _l10n);

    test('who said it and where', () {
      expect(said('Hello', chat: 'Sam'), 'Sam says: Hello');
      expect(said('Hello', sender: 'Sam'), 'Sam in trail says: Hello');
    });

    test('at most 300 characters, and no reactions, GIFs or photos', () {
      expect(said('👍🏽' * 400, chat: 'Sam'), 'Sam says: ${'👍🏽' * 300}');
      expect(said('👍 re "Net at 7"'), isNull);
      expect(said('g:abcdef123456'), isNull);
    });
  });

  group('new messages', () {
    late HeardRig rig;
    late FakeVoice voice;
    ProviderContainer container() => rig.container;
    ReadingAloud reading() => container().read(readingAloudProvider.notifier);

    Future<void> open({bool demo = false}) async {
      voice = FakeVoice();
      rig = await HeardRig.open(
        overrides: [
          voiceProvider.overrideWithValue(voice),
          callPauseProvider.overrideWithValue(Duration.zero),
          if (demo) demoModeProvider.overrideWithValue(true),
        ],
      );
      rig.inFront = true;
      container()
        ..listen(messageAlertsProvider, (_, _) {})
        ..listen(readingAloudProvider, (_, _) {})
        ..listen(appLockProvider, (_, _) {})
        ..listen(safetyProvider, (_, _) {});
      await pumpEventQueue(times: 50);
      await setReadNew(rig.store, ReadNew.all);
    }

    test('are read only when asked for, and channels apart', () async {
      await open();
      await setReadNew(rig.store, ReadNew.never);
      await rig.direct('One');
      expect(voice.said, isEmpty);
      await setReadNew(rig.store, ReadNew.direct);
      await rig.post('Bob: Two');
      await rig.direct('Three');
      expect(voice.said, ['Alice says: Three']);
      await setReadNew(rig.store, ReadNew.all);
      await rig.post('Bob: Four');
      expect(voice.said.last, 'Bob in trail says: Four');
    });

    test(
      'follow mute, block and mentions, but not the alert switches',
      () async {
        await open();
        await setMessageAlerts(rig.store, MessageKind.channel, on: false);
        await rig.post('Bob: One');
        expect(voice.said, hasLength(1));
        await rig.store.setAlerts(rig.key, rig.trail, ChatAlerts.mentions);
        await rig.post('Bob: Two');
        expect(voice.said, hasLength(1));
        await rig.post('Bob: @[Base] Three');
        expect(voice.said, hasLength(2));
        await rig.store.setAlerts(rig.key, rig.trail, ChatAlerts.none);
        await rig.post('Bob: @[Base] Four');
        expect(voice.said, hasLength(2));
        await rig.store.setAlerts(rig.key, rig.trail, ChatAlerts.all);
        await rig.store.saveSetting(MeshStore.blockedNamesSetting, '["Bob"]');
        await rig.post('Bob: Five');
        expect(voice.said, hasLength(2));
      },
    );

    test('wait their turn, three at most', () async {
      await open();
      voice.holds = true;
      for (final n in ['1', '2', '3', '4', '5']) {
        await rig.post('Bob: $n');
      }
      expect(voice.said, hasLength(1));
      for (var i = 0; i < 6; i++) {
        voice.finish();
        await pumpEventQueue();
      }
      expect(
        [for (final s in voice.said) s.split(' ').last],
        ['1', '2', '3', '4'],
      );
      expect(container().read(readingAloudProvider), isFalse);
    });

    test('a call for help ends the rest and is read at once', () async {
      await open();
      voice.holds = true;
      await rig.post('Bob: long story');
      await rig.post('Bob: waits');
      await rig.post('Cat: SOS at the mill');
      expect(voice.said, [
        'Bob in trail says: long story',
        'Cat in trail says: S O S at the mill',
      ]);
      expect(voice.stops, greaterThan(0));
      await rig.post('Dan: after');
      expect(voice.said, hasLength(2), reason: 'a call is not cut off');
      voice.finish();
      await pumpEventQueue();
      expect(voice.said.last, 'Dan in trail says: after');
    });

    test('stopping also drops what waits', () async {
      await open();
      voice.holds = true;
      await rig.post('Bob: 1');
      await rig.post('Bob: 2');
      await reading().stop();
      await pumpEventQueue();
      expect(voice.said, hasLength(1));
      expect(voice.speaking, isFalse);
    });

    test(
      'a stop reaches the voice even when nothing seems to be read',
      () async {
        await open();
        await reading().stop();
        expect(voice.stops, 0, reason: 'never asked to speak');
        await reading().now('One');
        expect(rig.container.read(readingAloudProvider), isFalse);
        final before = voice.stops;
        await reading().stop();
        expect(voice.stops, before + 1);
      },
    );

    test('reading by hand goes first and ends the queue', () async {
      await open();
      voice.holds = true;
      await rig.post('Bob: 1');
      await rig.post('Bob: 2');
      final done = reading().now('By hand');
      await pumpEventQueue();
      expect(voice.said.last, 'By hand');
      voice.finish();
      await done;
      await pumpEventQueue();
      expect(voice.said, hasLength(2));
      expect(container().read(readingAloudProvider), isFalse);
    });

    test('nothing is said under the cover, not even what waited', () async {
      await open();
      voice.holds = true;
      await rig.post('Bob: 1');
      await rig.post('Bob: 2');
      container().read(coverModeProvider.notifier).raise();
      await pumpEventQueue();
      expect(voice.speaking, isFalse);
      await rig.post('Bob: SOS');
      expect(voice.said, hasLength(1));
    });

    test('nothing with the app away, and leaving it stops', () async {
      await open();
      rig.inFront = false;
      await rig.post('Bob: 1');
      expect(voice.said, isEmpty);
      rig.inFront = true;
      voice.holds = true;
      await rig.post('Bob: 2');
      expect(voice.speaking, isTrue);
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
        binding.handleAppLifecycleStateChanged(s);
      }
      await pumpEventQueue();
      expect(voice.speaking, isFalse);
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        binding.handleAppLifecycleStateChanged(s);
      }
    });

    test('only calls while this person needs help', () async {
      await open();
      final help = container().read(callingForHelpProvider);
      await expectLater(
        help.during(
          SafetyCall.values.first,
          () => rig.now,
          () async => throw StateError('no radio'),
        ),
        throwsStateError,
      );
      await rig.post('Bob: chatter');
      expect(voice.said, isEmpty);
      await rig.post('Cat: SOS');
      expect(voice.said, hasLength(1));
    });

    test('nothing in the demo', () async {
      await open(demo: true);
      await rig.post('Bob: 1');
      expect(voice.said, isEmpty);
    });

    test(
      'a voice that fails says so in the log and holds nothing up',
      () async {
        await open();
        voice.fails = true;
        await rig.post('Bob: 1');
        expect(container().read(readingAloudProvider), isFalse);
        expect(rig.notifier.shown, hasLength(1));
        voice.fails = false;
        await rig.post('Bob: 2');
        expect(voice.said, hasLength(1));
      },
    );
  });
}
