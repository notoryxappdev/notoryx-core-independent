import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/app_pin.dart';
import 'package:notoryx_core/app/bookmarks.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/contact_groups.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/coverage.dart';
import 'package:notoryx_core/app/message_filters.dart';
import 'package:notoryx_core/app/node_journal.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/outbox.dart';
import 'package:notoryx_core/app/path_graph.dart';
import 'package:notoryx_core/app/quick_messages.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/wardrive.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/track_log_screen.dart';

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
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  TestWidgetsFlutterBinding.ensureInitialized();

  const lockOn = '{"enabled":true,"seconds":60,"method":"pin"}';
  final alice = Threads.direct('01' * 32);

  late MeshDatabase db;
  late MeshStore store;
  late FakeRadioLink link;
  late ScriptedRadio radio;
  late ProviderContainer container;
  late FakeNotifier notifier;
  late MemoryPinVault vault;
  late DateTime now;
  late String key;

  /// How many things each gated provider shows now, by name.
  late Map<String, int Function()> showing;

  Future<void> receive(List<List<int>> frames) async {
    radio.queue.addAll(frames);
    link.emit([PushCode.messagesWaiting]);
    await pumpEventQueue(times: 200);
  }

  Future<void> direct(String text) => receive([
    [
      ResponseCode.contactMessageV3,
      ...[0, 0, 0],
      ...List.filled(6, 1),
      ...[0, 0],
      ...u32(1700000100),
      ...utf8.encode(text),
    ],
  ]);

  Map<String, int> counts() => {
    for (final e in showing.entries) e.key: e.value(),
  };

  setUp(() async {
    now = DateTime.utc(2026, 12, 30, 9);
    notifier = FakeNotifier();
    vault = MemoryPinVault();
    db = MeshDatabase.inMemory();
    store = MeshStore(db, clock: () => now);
    link = FakeRadioLink();
    radio = ScriptedRadio(link);
    final sync = MeshSync(
      RadioSession(link),
      store,
      judge: (m) async => m.body.contains('cheap') ? 'rule:cheap' : null,
    );
    final connected = await sync.start(now: now);
    key = connected.key;
    await store.saveSetting(appLockSetting, lockOn);
    container = ProviderContainer(
      overrides: [
        ...pinTestOverrides(vault),
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        safetyClockProvider.overrideWithValue(() => now),
        appLockClockProvider.overrideWithValue(() => now),
        phoneNotifierProvider.overrideWithValue(notifier),
        foregroundCheckProvider.overrideWithValue(() => false),
        connectionProvider.overrideWith(
          () => _Connection(
            Connected(
              radio: connected,
              sync: sync,
              target: const BleTarget(deviceId: 'aa', label: 'x', rssi: -60),
            ),
          ),
        ),
      ],
    );
    container.listen(messageAlertsProvider, (_, _) {});
    addTearDown(() async {
      container.dispose();
      await sync.stop();
      await db.close();
    });

    // Something of every kind the cover is meant to hide.
    await direct('Meet at the ford');
    await receive([
      channelMessageFrame('Ridge: hello', channel: 1),
      channelMessageFrame('Ridge: cheap boots', channel: 1),
    ]);
    final messages = await db.select(db.messages).get();
    final fromAlice = messages.firstWhere((m) => m.thread == alice);
    await store.saveBookmark(fromAlice, title: 'Alice');
    await store.saveDraft(key, alice, 'On my way');
    await container.read(groupEditorProvider(key)).add('Hill team');
    await db
        .into(db.discovered)
        .insert(
          DiscoveredCompanion.insert(
            radioKey: key,
            publicKey: '07' * 32,
            name: 'Ridge Relay',
            type: 2,
            lastAdvert: 1,
            heardAt: 1,
          ),
        );
    await store.saveOutgoing(
      key,
      thread: alice,
      body: 'Later',
      sentAt: 1700000200,
      status: MessageStatus.waiting,
    );
    final track = await store.startTrack('Morning walk');
    await store.addTrackPoint(track, latitude: 35.3, longitude: -83.8);
    final drive = await db
        .into(db.wardrives)
        .insert(WardrivesCompanion.insert(name: 'Loop', startedAt: 1));
    await db
        .into(db.wardrivePings)
        .insert(
          WardrivePingsCompanion.insert(
            drive: drive,
            at: 2,
            latitude: 35.3,
            longitude: -83.8,
          ),
        );
    await db
        .into(db.journalNodes)
        .insert(
          JournalNodesCompanion.insert(
            radioKey: key,
            nodeKey: '07' * 32,
            name: 'Ridge Relay',
            type: 2,
            firstHeard: 1,
            lastHeard: 2,
            heardCount: 1,
          ),
        );
    await db
        .into(db.heardPaths)
        .insert(
          HeardPathsCompanion.insert(
            radioKey: key,
            hops: 'a1>b2',
            hashBytes: 1,
            count: 3,
            lastAt: 2,
          ),
        );

    final thread = threadProvider((
      radioKey: key,
      thread: alice,
      newest: threadPage,
    ));
    final checkIn = checkInMessagesProvider('${fromAlice.id}');
    showing = {
      'contacts': () => container.read(contactsProvider(key)).value!.length,
      'chats': () => container.read(conversationsProvider(key)).value!.length,
      'one chat': () => container.read(thread).value!.length,
      'unread': () => container.read(unreadCountsProvider(key)).value!.length,
      'heard nodes': () =>
          container.read(discoveredProvider(key)).value!.length,
      'bookmarks': () => container.read(bookmarksProvider(key)).value!.length,
      'groups': () => container.read(contactGroupsProvider(key)).value!.length,
      'drafts': () => container.read(draftsProvider(key)).value!.length,
      'waiting': () =>
          container.read(waitingMessagesProvider(key)).value!.length,
      'hidden posts': () =>
          container.read(hiddenPostsProvider(key)).value!.length,
      'check-in messages': () => container.read(checkIn).value!.length,
      'tracks': () => container.read(tracksProvider).value!.length,
      'track points': () =>
          container.read(trackPointsProvider(track)).value!.length,
      'drives': () => container.read(wardrivesProvider).value!.length,
      'drive points': () =>
          container.read(wardrivePointsProvider(drive)).value!.length,
      'coverage': () => container.read(coveragePingsProvider).value!.length,
      'journal': () => container.read(journalNodesProvider(key)).value!.length,
      'journal list': () =>
          container.read(journalSummariesProvider(key)).value!.length,
      'heard paths': () =>
          container.read(heardPathsProvider(key)).value!.length,
    };
    for (final provider in <ProviderListenable<Object?>>[
      contactsProvider(key),
      conversationsProvider(key),
      thread,
      unreadCountsProvider(key),
      discoveredProvider(key),
      bookmarksProvider(key),
      contactGroupsProvider(key),
      draftsProvider(key),
      waitingMessagesProvider(key),
      hiddenPostsProvider(key),
      checkIn,
      tracksProvider,
      trackPointsProvider(track),
      wardrivesProvider,
      wardrivePointsProvider(drive),
      coveragePingsProvider,
      journalNodesProvider(key),
      journalSummariesProvider(key),
      heardPathsProvider(key),
    ]) {
      container.listen(provider, (_, _) {});
    }
    await pumpEventQueue(times: 200);
  });

  test('without the cover every list has what was stored', () {
    expect(container.read(coverModeProvider), isFalse);
    expect(counts().values, everyElement(greaterThan(0)), reason: '$counts()');
  });

  test(
    'the cover empties every list, and dropping it brings all back',
    () async {
      final before = counts();
      container.read(coverModeProvider.notifier).raise();
      await pumpEventQueue(times: 200);
      expect(counts(), {for (final name in showing.keys) name: 0});

      // Nothing was deleted to do that.
      expect(await db.select(db.messages).get(), isNotEmpty);
      expect(await db.select(db.contacts).get(), isNotEmpty);
      expect(await db.select(db.bookmarks).get(), isNotEmpty);
      expect(await db.select(db.tracks).get(), isNotEmpty);

      container.read(coverModeProvider.notifier).drop();
      await pumpEventQueue(times: 200);
      expect(counts(), before);
    },
  );

  test('under the cover a new message is announced without saying anything '
      'about it', () async {
    await direct('First');
    final before = notifier.shown.length;
    expect(before, greaterThan(0));
    expect(notifier.shown.last.chat.thread, alice);
    container.read(coverModeProvider.notifier).raise();
    await pumpEventQueue(times: 20);
    await direct('Second');
    await receive([channelMessageFrame('Ridge: @[Base] SOS', channel: 1)]);
    // Nothing is dropped: both came, and the call for help still sounds
    // like one.
    final under = notifier.shown.sublist(before);
    expect(under, hasLength(2));
    expect(under.last.kind, AlertKind.safety);
    for (final n in under) {
      expect(n.title, 'NOTORYX Independent');
      expect(n.body, 'New message');
      expect(n.chat, (thread: '', title: '', isChannel: false));
      expect(n.radioKey, isNull);
      expect(n.canReply, isFalse);
      expect(n.sender, isNull);
      expect(n.draft, isNull);
    }
    expect(
      (await db.select(db.messages).get()).map((m) => m.body),
      containsAll(['Second', '@[Base] SOS']),
    );

    container.read(coverModeProvider.notifier).drop();
    await direct('Third');
    expect(notifier.shown, hasLength(before + 3));
    expect(notifier.shown.last.chat.thread, alice);
  });

  test('under the cover no other alert names anyone either', () async {
    final alerts = container.read(messageNotifierProvider);
    container.read(coverModeProvider.notifier).raise();
    await alerts.show(
      id: 41,
      title: 'Sam needs help',
      body: 'Sam says: twisted my ankle at the ford',
      chat: (thread: alice, title: 'Sam', isChannel: false),
      kind: AlertKind.safety,
      radioKey: key,
      canReply: true,
      sender: 'Sam',
      draft: 'On my way',
      spoken: (from: 'Sam', text: 'twisted my ankle', at: DateTime.utc(2026)),
    );
    expect(notifier.shown.last, (
      id: 41,
      title: 'NOTORYX Independent',
      body: 'New message',
      chat: (thread: '', title: '', isChannel: false),
      kind: AlertKind.safety,
      radioKey: null,
      canReply: false,
      sender: null,
      draft: null,
      offLockScreen: false,
      spoken: null,
    ));

    container.read(coverModeProvider.notifier).drop();
    await alerts.show(
      id: 42,
      title: 'Sam needs help',
      body: 'twisted my ankle',
      chat: (thread: alice, title: 'Sam', isChannel: false),
      kind: AlertKind.safety,
      radioKey: key,
    );
    expect(notifier.shown.last.title, 'Sam needs help');
    expect(notifier.shown.last.chat.thread, alice);
  });

  test('when the cover goes up, notifications already showing are taken '
      'away', () async {
    await direct('First');
    final showing = await notifier.showing();
    expect(showing, isNotEmpty);
    container.read(coverModeProvider.notifier).raise();
    await pumpEventQueue(times: 20);
    expect(notifier.gone, showing);
    expect(await notifier.showing(), isEmpty);
  });

  group('at the lock', () {
    late AppLock lock;
    late int sentBefore;

    setUp(() async {
      final pin = container.read(appPinProvider.notifier);
      await pin.setPin('2580');
      await pin.setDuress('1379');
      container.listen(appLockProvider, (_, _) {});
      lock = container.read(appLockProvider.notifier);
      await pumpEventQueue(times: 50);
      sentBefore = link.sent.length;
    });

    test('the duress PIN opens the app with the cover up', () async {
      expect(container.read(appLockProvider).locked, isTrue);
      expect((await lock.unlockWithPin('1379')).match, PinMatch.duress);
      expect(container.read(appLockProvider).locked, isFalse);
      expect(container.read(coverModeProvider), isTrue);
      await pumpEventQueue(times: 200);
      expect(counts(), {for (final name in showing.keys) name: 0});
      // Nothing went to the radio because of it, and nothing was deleted.
      expect(link.sent.length, sentBefore);
      expect(await db.select(db.messages).get(), isNotEmpty);
    });

    test('the real PIN opens it as it is', () async {
      expect((await lock.unlockWithPin('2580')).match, PinMatch.real);
      expect(container.read(appLockProvider).locked, isFalse);
      expect(container.read(coverModeProvider), isFalse);
    });

    test(
      'locking again and entering the real PIN takes the cover down',
      () async {
        await lock.unlockWithPin('1379');
        lock.left();
        now = now.add(const Duration(minutes: 5));
        lock.returned();
        expect(container.read(appLockProvider).locked, isTrue);
        // Still up behind the lock.
        expect(container.read(coverModeProvider), isTrue);
        expect((await lock.unlockWithPin('2580')).match, PinMatch.real);
        expect(container.read(coverModeProvider), isFalse);
        await pumpEventQueue(times: 200);
        expect(counts().values, everyElement(greaterThan(0)));
      },
    );

    test('a wrong try and then the duress PIN look like any other', () async {
      final wrong = await lock.unlockWithPin('0000');
      expect(wrong, (match: PinMatch.wrong, wait: Duration.zero));
      expect(container.read(appLockProvider).locked, isTrue);
      expect(container.read(coverModeProvider), isFalse);
      final tries = vault.values[pinTriesName];

      await lock.unlockWithPin('1379');
      final afterDuress = vault.values[pinTriesName];
      lock.lockNow();
      await lock.unlockWithPin('0000');
      expect(vault.values[pinTriesName], tries);
      await lock.unlockWithPin('2580');
      // What is kept afterwards is the same whichever PIN opened it.
      expect(vault.values[pinTriesName], afterDuress);
    });

    test('only the PIN opens a PIN lock, not the phone', () async {
      final asked = <int>[];
      final other = ProviderContainer(
        overrides: [
          ...pinTestOverrides(vault),
          databaseProvider.overrideWithValue(db),
          storeProvider.overrideWithValue(store),
          appAuthenticatorProvider.overrideWithValue(() async {
            asked.add(1);
            return AuthResult.success;
          }),
        ],
      );
      addTearDown(other.dispose);
      other.listen(appLockProvider, (_, _) {});
      await pumpEventQueue(times: 50);
      expect(other.read(appLockProvider).method, LockMethod.pin);
      expect(await other.read(appLockProvider.notifier).unlock(), isFalse);
      expect(asked, isEmpty);
      expect(other.read(appLockProvider).locked, isTrue);
    });
  });

  test('a PIN lock with its PIN gone falls back to the phone', () async {
    // As after a backup is restored on another phone.
    final other = ProviderContainer(
      overrides: [
        ...pinTestOverrides(MemoryPinVault()),
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        appAuthenticatorProvider.overrideWithValue(
          () async => AuthResult.success,
        ),
      ],
    );
    addTearDown(other.dispose);
    other.listen(appLockProvider, (_, _) {});
    await pumpEventQueue(times: 50);
    final lock = other.read(appLockProvider.notifier);
    expect(await lock.pinInUse(), isFalse);
    expect(await lock.unlock(), isTrue);
  });

  test('a PIN lock whose PINs can not be read keeps its PIN pad', () async {
    final flaky = FlakyPinVault();
    final asked = <int>[];
    final other = ProviderContainer(
      overrides: [
        ...pinTestOverrides(flaky),
        databaseProvider.overrideWithValue(db),
        storeProvider.overrideWithValue(store),
        // A phone with no screen lock: the fallback would open with no
        // check at all.
        appAuthenticatorProvider.overrideWithValue(() async {
          asked.add(1);
          return AuthResult.unavailable;
        }),
      ],
      retry: (_, _) => null,
    );
    addTearDown(other.dispose);
    await other.read(appPinProvider.notifier).setPin('2580');
    other.invalidate(appPinProvider);
    flaky.broken = true;
    other.listen(appLockProvider, (_, _) {});
    await pumpEventQueue(times: 50);
    final lock = other.read(appLockProvider.notifier);
    expect(await lock.pinInUse(), isTrue);
    expect(await lock.unlock(), isFalse);
    expect(asked, isEmpty);
    expect(other.read(appLockProvider).locked, isTrue);
    expect((await lock.unlockWithPin('2580')).match, PinMatch.wrong);
    expect(other.read(appLockProvider).locked, isTrue);

    flaky.broken = false;
    expect((await lock.unlockWithPin('2580')).match, PinMatch.real);
    expect(other.read(appLockProvider).locked, isFalse);
  });

  test('the method is kept with the lock setting', () {
    expect(parseAppLock(lockOn).method, LockMethod.pin);
    expect(
      parseAppLock('{"enabled":true,"seconds":60}').method,
      LockMethod.phone,
    );
    expect(
      parseAppLock('{"enabled":true,"seconds":60,"method":"x"}').method,
      LockMethod.phone,
    );
  });
}
