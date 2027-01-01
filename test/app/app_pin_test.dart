import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/app_pin.dart';

import '../support/pin_fakes.dart';

void main() {
  group('choosing a PIN', () {
    test('needs 4 to 8 digits and nothing else', () {
      expect(checkNewPin('123'), PinProblem.length);
      expect(checkNewPin('123456789'), PinProblem.length);
      expect(checkNewPin('12a4'), PinProblem.length);
      expect(checkNewPin('12 4'), PinProblem.length);
      expect(checkNewPin(''), PinProblem.length);
      expect(checkNewPin('2580'), isNull);
      expect(checkNewPin('19283746'), isNull);
    });

    test('turns down one digit repeated', () {
      expect(checkNewPin('0000'), PinProblem.allSame);
      expect(checkNewPin('77777777'), PinProblem.allSame);
      expect(checkNewPin('7778'), isNull);
    });

    test('turns down straight runs, up or down', () {
      expect(checkNewPin('1234'), PinProblem.run);
      expect(checkNewPin('4321'), PinProblem.run);
      expect(checkNewPin('23456789'), PinProblem.run);
      expect(checkNewPin('98765'), PinProblem.run);
      expect(checkNewPin('0123'), PinProblem.run);
      expect(checkNewPin('1235'), isNull);
      expect(checkNewPin('1357'), isNull);
    });
  });

  group('the stored form', () {
    final salt = Uint8List.fromList(List.generate(16, (i) => i));

    test('is PBKDF2-HMAC-SHA256, checked against a known answer', () {
      // The published test vector for the password "password", the salt
      // "salt" and 2 rounds, first 32 bytes.
      final got = derivePin(
        'password',
        Uint8List.fromList(utf8.encode('salt')),
        2,
      );
      expect(
        got.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
      );
    });

    test('is the same for the same PIN and salt, and no other', () {
      final a = derivePin('2580', salt, 50);
      expect(derivePin('2580', salt, 50), a);
      expect(derivePin('2581', salt, 50), isNot(a));
      expect(derivePin('2580', Uint8List(16), 50), isNot(a));
      expect(derivePin('2580', salt, 51), isNot(a));
      expect(a, hasLength(32));
    });

    test('survives being written down and read back', () {
      final record = PinRecord(
        salt: salt,
        hash: derivePin('2580', salt, 50),
        rounds: 50,
      );
      final back = PinRecord.decode(record.encode())!;
      expect(back.salt, record.salt);
      expect(back.hash, record.hash);
      expect(back.rounds, 50);
      expect(record.encode(), isNot(contains('2580')));
    });

    test('a damaged record reads as no PIN', () {
      expect(PinRecord.decode(null), isNull);
      expect(PinRecord.decode('junk'), isNull);
      expect(PinRecord.decode('{"salt":"00","hash":"00","rounds":5}'), isNull);
      expect(PinRecord.decode('{"salt":"zz","hash":"zz","rounds":5}'), isNull);
    });

    test('bytes compare as a whole', () {
      expect(sameBytes([1, 2, 3], [1, 2, 3]), isTrue);
      expect(sameBytes([1, 2, 3], [1, 2, 4]), isFalse);
      expect(sameBytes([9, 2, 3], [1, 2, 3]), isFalse);
      expect(sameBytes([1, 2, 3], [1, 2]), isFalse);
      expect(sameBytes([], []), isTrue);
    });

    test('the real number of rounds is at least 100,000', () {
      expect(pinRounds, greaterThanOrEqualTo(100000));
      final watch = Stopwatch()..start();
      derivePin('2580', salt, pinRounds);
      // ignore: avoid_print
      print('PBKDF2 at $pinRounds rounds: ${watch.elapsedMilliseconds} ms');
    });
  });

  group('the wait after wrong tries', () {
    test('starts after 5, doubles, and stops at 15 minutes', () {
      expect(pinWaitAfter(0), Duration.zero);
      expect(pinWaitAfter(4), Duration.zero);
      expect(pinWaitAfter(5), const Duration(seconds: 30));
      expect(pinWaitAfter(6), const Duration(minutes: 1));
      expect(pinWaitAfter(7), const Duration(minutes: 2));
      expect(pinWaitAfter(8), const Duration(minutes: 4));
      expect(pinWaitAfter(9), const Duration(minutes: 8));
      expect(pinWaitAfter(10), const Duration(minutes: 15));
      expect(pinWaitAfter(11), const Duration(minutes: 15));
      expect(pinWaitAfter(5000), const Duration(minutes: 15));
    });

    test('a clock set back can never mean more than 15 minutes', () {
      final now = DateTime(2026, 12, 30, 9);
      final tries = PinTries(wrong: 9, until: now.add(const Duration(days: 3)));
      expect(tries.waitLeft(now), const Duration(minutes: 15));
      expect(PinTries.decode(tries.encode()).wrong, 9);
      expect(PinTries.decode('junk').wrong, 0);
    });
  });

  group('checking a PIN', () {
    late MemoryPinVault vault;
    late DeriveCount count;
    late DateTime now;

    ProviderContainer start({Duration Function()? uptime}) {
      final container = ProviderContainer(
        overrides: [
          ...pinTestOverrides(vault, count: count, uptime: uptime),
          appLockClockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    setUp(() {
      vault = MemoryPinVault();
      count = DeriveCount();
      now = DateTime(2026, 12, 30, 9);
    });

    test('a set PIN opens, another does not, and neither is stored', () async {
      final pin = start().read(appPinProvider.notifier);
      expect((await start().read(appPinProvider.future)).hasPin, isFalse);
      expect(await pin.setPin('1111'), PinProblem.allSame);
      expect(vault.values, isEmpty);
      expect(await pin.setPin('2580'), isNull);
      expect(vault.values[appPinName], isNot(contains('2580')));
      expect((await pin.check('2580')).match, PinMatch.real);
      expect((await pin.check('2581')).match, PinMatch.wrong);
      expect((await start().read(appPinProvider.future)).hasPin, isTrue);
    });

    test('the two PINs must differ, either way round', () async {
      final container = start();
      final pin = container.read(appPinProvider.notifier);
      await expectLater(pin.setDuress('1379'), throwsStateError);
      await pin.setPin('2580');
      expect(await pin.setDuress('2580'), PinProblem.sameAsOther);
      expect(await pin.setDuress('4321'), PinProblem.run);
      expect(await pin.setDuress('1379'), isNull);
      expect(await pin.setPin('1379'), PinProblem.sameAsOther);
      expect((await pin.check('1379')).match, PinMatch.duress);
      expect((await pin.check('2580')).match, PinMatch.real);
      final setup = await container.read(appPinProvider.future);
      expect(setup.hasPin && setup.hasDuress, isTrue);
    });

    test('every try does the same work, whichever PIN it is', () async {
      final pin = start().read(appPinProvider.notifier);
      await pin.setPin('2580');
      Future<int> cost(String tried) async {
        final before = count.calls;
        await pin.check(tried);
        return count.calls - before;
      }

      // With no duress PIN set, the work for one is still done.
      expect(await cost('2580'), 2);
      expect(await cost('9999'), 2);
      await pin.setDuress('1379');
      expect(await cost('2580'), 2);
      expect(await cost('1379'), 2);
      expect(await cost('9999'), 2);
    });

    test('removing the app PIN takes the duress PIN with it', () async {
      final container = start();
      final pin = container.read(appPinProvider.notifier);
      await pin.setPin('2580');
      await pin.setDuress('1379');
      await pin.removeDuress();
      expect((await pin.check('1379')).match, PinMatch.wrong);
      await pin.setDuress('1379');
      await pin.removePin();
      expect(vault.values, isEmpty);
      final setup = await container.read(appPinProvider.future);
      expect(setup.hasPin || setup.hasDuress, isFalse);
    });

    test(
      '5 wrong tries start a wait that doubles and is counted down',
      () async {
        final pin = start().read(appPinProvider.notifier);
        await pin.setPin('2580');
        for (var i = 0; i < 4; i++) {
          expect(await pin.check('0000'), (
            match: PinMatch.wrong,
            wait: Duration.zero,
          ));
        }
        expect(await pin.check('0000'), (
          match: PinMatch.wrong,
          wait: const Duration(seconds: 30),
        ));

        // Even the right PIN isn't looked at while the wait runs.
        final before = count.calls;
        now = now.add(const Duration(seconds: 10));
        expect(await pin.check('2580'), (
          match: PinMatch.waiting,
          wait: const Duration(seconds: 20),
        ));
        expect(count.calls, before);
        expect(await pin.waitLeft(), const Duration(seconds: 20));

        now = now.add(const Duration(seconds: 20));
        expect(await pin.waitLeft(), Duration.zero);
        expect((await pin.check('0000')).wait, const Duration(minutes: 1));
        now = now.add(const Duration(minutes: 1));
        expect((await pin.check('0000')).wait, const Duration(minutes: 2));
        now = now.add(const Duration(minutes: 2));
        expect((await pin.check('0000')).wait, const Duration(minutes: 4));
        now = now.add(const Duration(minutes: 4));
        expect((await pin.check('0000')).wait, const Duration(minutes: 8));
        now = now.add(const Duration(minutes: 8));
        expect((await pin.check('0000')).wait, const Duration(minutes: 15));
        now = now.add(const Duration(minutes: 15));
        expect((await pin.check('0000')).wait, const Duration(minutes: 15));

        // Nothing was wiped along the way, and the right PIN clears the count.
        now = now.add(const Duration(minutes: 15));
        expect((await pin.check('2580')).match, PinMatch.real);
        expect(await pin.check('0000'), (
          match: PinMatch.wrong,
          wait: Duration.zero,
        ));
      },
    );

    test('the count and the wait outlive the app being closed', () async {
      final first = start();
      final pin = first.read(appPinProvider.notifier);
      await pin.setPin('2580');
      for (var i = 0; i < 3; i++) {
        await pin.check('0000');
      }
      first.dispose();

      // Started again: two more wrong tries make five.
      final again = start().read(appPinProvider.notifier);
      expect((await again.check('0000')).wait, Duration.zero);
      expect((await again.check('0000')).wait, const Duration(seconds: 30));

      // And again, in the middle of the wait.
      now = now.add(const Duration(seconds: 12));
      final third = start().read(appPinProvider.notifier);
      expect(await third.waitLeft(), const Duration(seconds: 18));
      expect((await third.check('2580')).match, PinMatch.waiting);
      now = now.add(const Duration(seconds: 18));
      expect((await third.check('2580')).match, PinMatch.real);
    });

    test('a try is counted before its answer is known', () async {
      final pin = start().read(appPinProvider.notifier);
      await pin.setPin('2580');
      await pin.check('0000');
      expect(PinTries.decode(vault.values[pinTriesName]).wrong, 1);
      await pin.check('2580');
      expect(PinTries.decode(vault.values[pinTriesName]).wrong, 0);
    });

    test('the duress PIN clears the count like the real one', () async {
      final pin = start().read(appPinProvider.notifier);
      await pin.setPin('2580');
      await pin.setDuress('1379');
      for (var i = 0; i < 4; i++) {
        await pin.check('0000');
      }
      expect((await pin.check('1379')).match, PinMatch.duress);
      expect(PinTries.decode(vault.values[pinTriesName]).wrong, 0);
    });

    test('where only the real PIN will do, the duress PIN is a wrong try '
        'that counts', () async {
      final pin = start().read(appPinProvider.notifier);
      await pin.setPin('2580');
      await pin.setDuress('1379');
      // Knowing the duress PIN buys no extra tries at the real one.
      for (var i = 0; i < 3; i++) {
        await pin.check('0000', realOnly: true);
      }
      expect(await pin.check('1379', realOnly: true), (
        match: PinMatch.wrong,
        wait: Duration.zero,
      ));
      expect(PinTries.decode(vault.values[pinTriesName]).wrong, 4);
      // And it leads to the wait like any wrong PIN, so it can't be told
      // from one.
      expect(await pin.check('1379', realOnly: true), (
        match: PinMatch.wrong,
        wait: const Duration(seconds: 30),
      ));
      now = now.add(const Duration(seconds: 30));
      expect((await pin.check('2580', realOnly: true)).match, PinMatch.real);
      expect(PinTries.decode(vault.values[pinTriesName]).wrong, 0);
    });

    test('a clock set back means one more wait, not a wait that keeps '
        'starting over', () async {
      final pin = start().read(appPinProvider.notifier);
      await pin.setPin('2580');
      // Wrong tries while the phone's clock was a year ahead.
      final real = now;
      now = now.add(const Duration(days: 365));
      for (var i = 0; i < 5; i++) {
        await pin.check('0000');
      }
      now = real;

      // Started again with the clock put right.
      final again = start().read(appPinProvider.notifier);
      expect(await again.waitLeft(), const Duration(seconds: 30));
      expect(
        PinTries.decode(vault.values[pinTriesName]).until,
        real.add(const Duration(seconds: 30)),
      );
      expect((await again.check('2580')).match, PinMatch.waiting);
      now = now.add(const Duration(seconds: 30));
      expect((await again.check('2580')).match, PinMatch.real);
    });

    test('setting the clock forward does not skip the wait', () async {
      var running = Duration.zero;
      final pin = start(uptime: () => running).read(appPinProvider.notifier);
      await pin.setPin('2580');
      for (var i = 0; i < 5; i++) {
        await pin.check('0000');
      }
      // The clock jumps an hour, but only 10 seconds really went by.
      now = now.add(const Duration(hours: 1));
      running += const Duration(seconds: 10);
      final before = count.calls;
      expect(await pin.waitLeft(), const Duration(seconds: 20));
      expect(await pin.check('2580'), (
        match: PinMatch.waiting,
        wait: const Duration(seconds: 20),
      ));
      expect(count.calls, before);

      running += const Duration(seconds: 20);
      expect((await pin.check('2580')).match, PinMatch.real);
      expect(await pin.waitLeft(), Duration.zero);
    });

    test('storage that can not be read is an error, not "no PIN", and '
        'opens nothing', () async {
      final flaky = FlakyPinVault();
      final container = ProviderContainer(
        overrides: [
          ...pinTestOverrides(flaky),
          appLockClockProvider.overrideWithValue(() => now),
        ],
        retry: (_, _) => null,
      );
      addTearDown(container.dispose);
      await container.read(appPinProvider.notifier).setPin('2580');
      container.invalidate(appPinProvider);
      flaky.broken = true;
      container.listen(appPinProvider, (_, _) {});
      await pumpEventQueue(times: 20);
      expect(container.read(appPinProvider).hasError, isTrue);
      expect(container.read(appPinProvider).value?.hasPin, isNot(false));
      final pin = container.read(appPinProvider.notifier);
      expect(await pin.check('2580'), (
        match: PinMatch.wrong,
        wait: Duration.zero,
      ));
      expect(pin.unreadable, isTrue);

      // Once storage answers again, the PIN works and is known to be set.
      flaky.broken = false;
      expect((await pin.check('2580')).match, PinMatch.real);
      expect(container.read(appPinProvider).value?.hasPin, isTrue);
      expect(pin.unreadable, isFalse);
    });

    test('a try that storage cuts short is not counted', () async {
      final flaky = FlakyPinVault();
      final container = ProviderContainer(
        overrides: [
          ...pinTestOverrides(flaky),
          appLockClockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);
      final pin = container.read(appPinProvider.notifier);
      await pin.setPin('2580');
      // The count can be read, the PIN can't.
      flaky.brokenNames = {appPinName};
      for (var i = 0; i < 12; i++) {
        expect((await pin.check('2580')).match, PinMatch.wrong);
      }
      flaky.brokenNames = {};
      expect((await pin.check('2580')).match, PinMatch.real);
    });

    test('a duress PIN that can not be read does not shut the owner out, '
        'and gives no free tries', () async {
      final flaky = FlakyPinVault();
      final container = ProviderContainer(
        overrides: [
          ...pinTestOverrides(flaky),
          appLockClockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);
      final pin = container.read(appPinProvider.notifier);
      await pin.setPin('2580');
      await pin.setDuress('1470');
      flaky.brokenNames = {duressPinName};
      expect((await pin.check('2580')).match, PinMatch.real);
      expect((await pin.check('1470')).match, PinMatch.wrong);
      expect(PinTries.decode(flaky.values[pinTriesName]).wrong, 1);

      flaky.brokenNames = {};
      expect((await pin.check('1470')).match, PinMatch.duress);
    });
  });
}
