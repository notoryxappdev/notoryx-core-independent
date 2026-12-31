import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/repeater_logins.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/memory_login_vault.dart';

Message _line(int id, String body, {bool outgoing = false}) => Message(
  id: id,
  radioKey: 'r',
  kind: MessageKind.direct,
  thread: 'd:x',
  outgoing: outgoing,
  body: body,
  sentAt: 0,
  storedAt: 0,
  status: MessageStatus.sent,
  attempts: 0,
  textType: 1,
);

void main() {
  final ridge = 'AB' * 32;
  final lake = 'cd' * 32;

  group('saved logins', () {
    late MemoryLoginVault vault;
    late ProviderContainer container;
    SavedLogins logins() => container.read(savedLoginsProvider.notifier);

    setUp(() {
      vault = MemoryLoginVault();
      container = ProviderContainer(
        overrides: [loginVaultProvider.overrideWithValue(vault)],
      );
      addTearDown(container.dispose);
    });

    test('a password is kept by full key, whatever the letter case', () async {
      expect(await container.read(savedLoginsProvider.future), isEmpty);
      expect(await logins().passwordFor(ridge), isNull);
      expect(await logins().save(ridge, 'open sesame', DateTime(2026)), isTrue);
      expect(await logins().passwordFor(ridge.toLowerCase()), 'open sesame');
      expect(await logins().passwordFor(lake), isNull);
      expect(container.read(savedLoginsProvider).value, [
        (publicKey: ridge.toLowerCase(), savedAt: DateTime(2026)),
      ]);
      // The list never carries the password.
      expect(
        '${container.read(savedLoginsProvider).value}',
        isNot(contains('sesame')),
      );
    });

    test(
      'the list has the newest first; one or all can be forgotten',
      () async {
        await logins().save(ridge, 'a', DateTime(2026, 1, 1));
        await logins().save(lake, 'b', DateTime(2026, 1, 2));
        expect(
          [
            for (final l in container.read(savedLoginsProvider).value!)
              l.publicKey,
          ],
          [lake, ridge.toLowerCase()],
        );
        await logins().forget(ridge);
        expect(await logins().passwordFor(ridge), isNull);
        expect(await logins().passwordFor(lake), 'b');
        await logins().save(ridge, 'a', DateTime(2026, 1, 3));
        await logins().forgetAll();
        expect(container.read(savedLoginsProvider).value, isEmpty);
        expect(vault.entries, isEmpty);
      },
    );

    test('saving again replaces the password', () async {
      await logins().save(ridge, 'old', DateTime(2026, 1, 1));
      await logins().save(ridge, 'new', DateTime(2026, 1, 2));
      expect(await logins().passwordFor(ridge), 'new');
      expect(container.read(savedLoginsProvider).value, hasLength(1));
    });

    test('no more than the limit are kept; the oldest go first', () async {
      for (var i = 0; i < savedLoginsMax + 2; i++) {
        final key = i.toRadixString(16).padLeft(64, '0');
        await logins().save(key, 'p$i', DateTime(2026).add(Duration(hours: i)));
      }
      expect(
        container.read(savedLoginsProvider).value,
        hasLength(savedLoginsMax),
      );
      expect(await logins().passwordFor('0'.padLeft(64, '0')), isNull);
      expect(await logins().passwordFor('1'.padLeft(64, '0')), isNull);
      expect(await logins().passwordFor('2'.padLeft(64, '0')), 'p2');
    });

    test('a phone without secure storage saves nothing and says so', () async {
      vault.broken = true;
      expect(await logins().save(ridge, 'a', DateTime(2026)), isFalse);
      expect(await logins().passwordFor(ridge), isNull);
      await logins().forget(ridge);
      await logins().forgetAll();
      expect(await container.read(savedLoginsProvider.future), isEmpty);
    });

    test('damaged entries and other apps’ entries are passed over', () async {
      vault.entries['notoryx_rlogin_v1_$lake'] = 'not json';
      vault.entries['notoryx_db_key'] = 'something else';
      await logins().save(ridge, 'a', DateTime(2026));
      expect(container.read(savedLoginsProvider).value, hasLength(1));
      expect(await logins().passwordFor(lake), isNull);
      await logins().forgetAll();
      expect(vault.entries.keys, ['notoryx_db_key']);
    });
  });

  group('trying to log in', () {
    LoginTry script(List<Object?> steps, {bool flooded = false}) {
      var i = 0;
      return () async {
        final step = steps[i++];
        if (step is Exception) throw step;
        if (step == null) return null;
        return (result: step as LoginResult, flooded: flooded);
      };
    }

    test('an answer on the first try ends it', () async {
      final numbers = <int>[];
      final outcome = await tryLogin(
        script([const LoggedIn(ServerRole.admin, serverTime: 42)]),
        onAttempt: numbers.add,
      );
      expect(outcome, isA<LoginAccepted>());
      outcome as LoginAccepted;
      expect(
        (outcome.role, outcome.serverTime, outcome.attempts),
        (ServerRole.admin, 42, 1),
      );
      expect(numbers, [1]);
    });

    test(
      'silence is tried five times, then blamed on the way it went',
      () async {
        final numbers = <int>[];
        final onPath = await tryLogin(
          script(List.filled(5, const LoginNoReply())),
          onAttempt: numbers.add,
        );
        expect(numbers, [1, 2, 3, 4, 5]);
        expect(onPath, isA<LoginGaveUp>());
        expect((onPath as LoginGaveUp).trouble, LoginTrouble.silentOnPath);
        expect(onPath.attempts, 5);
        final byFlood = await tryLogin(
          script(List.filled(5, const LoginNoReply()), flooded: true),
        );
        expect((byFlood as LoginGaveUp).trouble, LoginTrouble.silentOnFlood);
      },
    );

    test('an answer on a later try counts', () async {
      final outcome = await tryLogin(
        script([
          const LoginNoReply(),
          const LoginNoReply(),
          const LoggedIn(ServerRole.guest),
        ]),
      );
      expect((outcome as LoginAccepted).attempts, 3);
      expect(outcome.serverTime, isNull);
    });

    test(
      'a refusal, a failed send and a lost radio each stop at once',
      () async {
        final refused = await tryLogin(
          script([const LoginNoReply(), const LoginRefused()]),
        );
        expect((refused as LoginGaveUp).trouble, LoginTrouble.passwordRefused);
        expect(refused.attempts, 2);

        final notSent = await tryLogin(
          script([const RadioRejected(RadioErrorCode.tableFull)]),
        );
        expect((notSent as LoginGaveUp).trouble, LoginTrouble.radioRefused);
        expect(notSent.attempts, 0);

        final lost = await tryLogin(
          script([const LoginNoReply(), const RadioDisconnected()]),
        );
        expect((lost as LoginGaveUp).trouble, LoginTrouble.notConnected);
        expect(lost.attempts, 1);

        final noRadio = await tryLogin(script([null]));
        expect((noRadio as LoginGaveUp).trouble, LoginTrouble.notConnected);
      },
    );

    test('backing out stops before the next try', () async {
      var tries = 0;
      final outcome = await tryLogin(() async {
        tries++;
        return (result: const LoginNoReply() as LoginResult, flooded: false);
      }, stop: () => tries >= 2);
      expect(tries, 2);
      expect(outcome.attempts, 2);
    });
  });

  group('logging back in', () {
    const quick = [Duration.zero, Duration.zero, Duration.zero];

    test('a blank password is never sent', () async {
      var tries = 0;
      final outcome = await logBackIn(
        password: '',
        delays: quick,
        attempt: () async {
          tries++;
          return (
            result: const LoggedIn(ServerRole.admin) as LoginResult,
            flooded: false,
          );
        },
      );
      expect(outcome, isNull);
      expect(tries, 0);
    });

    test('it stops at the first answer', () async {
      final answers = <LoginResult>[
        const LoginNoReply(),
        const LoggedIn(ServerRole.readOnly, serverTime: 7),
      ];
      var tries = 0;
      final outcome = await logBackIn(
        password: 'pw',
        delays: quick,
        attempt: () async => (result: answers[tries++], flooded: false),
      );
      expect(tries, 2);
      expect((outcome as LoginAccepted).role, ServerRole.readOnly);
      expect(outcome.serverTime, 7);
      expect(outcome.attempts, 2);
    });

    test('three silent tries and it gives up', () async {
      var tries = 0;
      final outcome = await logBackIn(
        password: 'pw',
        delays: quick,
        attempt: () async {
          tries++;
          return (result: const LoginNoReply() as LoginResult, flooded: true);
        },
      );
      expect(tries, 3);
      expect((outcome as LoginGaveUp).trouble, LoginTrouble.silentOnFlood);
      expect(outcome.attempts, 3);
    });

    test('a refusal is not tried again', () async {
      var tries = 0;
      final outcome = await logBackIn(
        password: 'pw',
        delays: quick,
        attempt: () async {
          tries++;
          return (result: const LoginRefused() as LoginResult, flooded: false);
        },
      );
      expect(tries, 1);
      expect((outcome as LoginGaveUp).trouble, LoginTrouble.passwordRefused);
    });

    test('nothing is sent once the page is gone or the link dropped', () async {
      var tries = 0;
      final outcome = await logBackIn(
        password: 'pw',
        delays: quick,
        stop: () => true,
        attempt: () async {
          tries++;
          return null;
        },
      );
      expect(outcome, isNull);
      expect(tries, 0);
    });

    test('the waits are 3, 10 and 30 seconds', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(reloginDelaysProvider), const [
        Duration(seconds: 3),
        Duration(seconds: 10),
        Duration(seconds: 30),
      ]);
      expect(reloginWait, const Duration(seconds: 20));
      expect(
        container.read(loginExtraWaitProvider),
        const Duration(seconds: 2),
      );
      expect(loginAttempts, 5);
    });
  });

  group('a dropped login', () {
    test('answers that read like one', () {
      expect(looksLoggedOut('Err - not logged in'), isTrue);
      expect(looksLoggedOut('ERROR: Unauthorized'), isTrue);
      expect(looksLoggedOut('permission denied'), isTrue);
      expect(looksLoggedOut('> Ridge Relay'), isFalse);
      expect(looksLoggedOut('OK'), isFalse);
    });

    test('two misses in a row after a login raise the doubt', () {
      final doubt = LoginDoubt();
      doubt
        ..missed()
        ..missed();
      expect(doubt.raised, isFalse, reason: 'never logged in');
      doubt
        ..loggedIn()
        ..missed();
      expect(doubt.raised, isFalse);
      doubt.answered();
      doubt.missed();
      expect(doubt.raised, isFalse, reason: 'an answer in between');
      doubt.missed();
      expect(doubt.raised, isTrue);
      doubt.loggedIn();
      expect(doubt.raised, isFalse);
      doubt
        ..missed()
        ..missed()
        ..loggedOut();
      expect(doubt.raised, isFalse);
    });

    test('the shared doubt follows the same rule', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final provider = loginDoubtProvider(lake);
      final sub = container.listen(provider, (_, _) {});
      final doubt = container.read(provider.notifier);
      doubt
        ..loggedIn()
        ..missed()
        ..missed();
      expect(sub.read(), isTrue);
      doubt.answered();
      expect(sub.read(), isFalse);
    });
  });

  group('clock', () {
    final now = DateTime.utc(2026, 12, 30, 12);
    final seconds = now.millisecondsSinceEpoch ~/ 1000;
    ClockAction act(int? repeater, {required bool auto}) =>
        clockActionAfterLogin(repeaterTime: repeater, now: now, autoSync: auto);

    test('how far off', () {
      expect(clockDrift(null, now), isNull);
      expect(clockDrift(seconds + 90, now), const Duration(seconds: 90));
      expect(clockDrift(seconds - 30, now), const Duration(seconds: -30));
    });

    test('with syncing on: more than a minute either way, or unknown', () {
      expect(act(seconds, auto: true), ClockAction.nothing);
      expect(act(seconds + 60, auto: true), ClockAction.nothing);
      expect(act(seconds - 60, auto: true), ClockAction.nothing);
      expect(act(seconds + 61, auto: true), ClockAction.sync);
      expect(act(seconds - 61, auto: true), ClockAction.sync);
      expect(act(null, auto: true), ClockAction.sync);
      expect(act(0, auto: true), ClockAction.sync);
    });

    test('with syncing off: a notice above five minutes', () {
      expect(act(seconds + 61, auto: false), ClockAction.nothing);
      expect(act(seconds + 300, auto: false), ClockAction.nothing);
      expect(act(seconds + 301, auto: false), ClockAction.offer);
      expect(act(seconds - 301, auto: false), ClockAction.offer);
      expect(act(null, auto: false), ClockAction.nothing);
    });

    test('the command and its answers', () {
      expect(clockSyncCommand(now), 'time $seconds');
      expect(readClockReply('OK - clock set: 12:00'), ClockSyncResult.set);
      expect(readClockReply('ok'), ClockSyncResult.set);
      expect(
        readClockReply('ERR: clock cannot go backwards'),
        ClockSyncResult.backwards,
      );
      expect(readClockReply('Error'), ClockSyncResult.failed);
      expect(readClockReply(''), ClockSyncResult.failed);
    });

    test('the switch is on until turned off, for that repeater only', () async {
      final db = MeshDatabase.inMemory();
      addTearDown(db.close);
      final store = MeshStore(db);
      expect(await syncsClockAfterLogin(store, ridge), isTrue);
      await setSyncClockAfterLogin(store, ridge, on: false);
      expect(await syncsClockAfterLogin(store, ridge.toLowerCase()), isFalse);
      expect(await syncsClockAfterLogin(store, lake), isTrue);
      await setSyncClockAfterLogin(store, ridge, on: false);
      await setSyncClockAfterLogin(store, ridge, on: true);
      expect(await syncsClockAfterLogin(store, ridge), isTrue);
      expect(await store.setting('rclock_sync_off_v1'), isNull);
    });

    test('the list of switched off repeaters is capped', () async {
      final db = MeshDatabase.inMemory();
      addTearDown(db.close);
      final store = MeshStore(db);
      String key(int i) => i.toRadixString(16).padLeft(64, '0');
      for (var i = 0; i < clockOffMax + 3; i++) {
        await setSyncClockAfterLogin(store, key(i), on: false);
      }
      expect(await syncsClockAfterLogin(store, key(0)), isTrue);
      expect(await syncsClockAfterLogin(store, key(3)), isFalse);
      expect(await syncsClockAfterLogin(store, key(clockOffMax + 2)), isFalse);
    });
  });

  group('one command and its answer', () {
    test('tags are two capital hex digits', () {
      final random = Random(1);
      for (var i = 0; i < 200; i++) {
        expect(commandTag(random), matches(RegExp(r'^[0-9A-F]{2}$')));
      }
    });

    test('the answer carries the tag, or none at all', () {
      final lines = [
        _line(1, 'OK old'),
        _line(5, '4F|time 1', outgoing: true),
        _line(6, '2A|OK for someone else'),
        _line(7, '4F|OK - clock set'),
        _line(8, 'OK later'),
      ];
      expect(answerTo(lines, sentId: 5, tag: '4F'), 'OK - clock set');
      expect(answerTo(lines, sentId: 5, tag: '00'), 'OK later');
      expect(answerTo(lines.sublist(0, 3), sentId: 5, tag: '4F'), isNull);
      expect(answerTo(lines, sentId: 8, tag: '4F'), isNull);
    });
  });
}
