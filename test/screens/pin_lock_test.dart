// The app PIN and the duress PIN on screen: the pad, the lock, the wait
// after wrong tries, the cover, and the settings that set them up.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/app_pin.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/db_encryption_control.dart';
import 'package:notoryx_core/app/storage_check.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/data/secure_storage.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/connection_log_screen.dart';
import 'package:notoryx_core/screens/app_lock_screen.dart';
import 'package:notoryx_core/screens/backup_screen.dart';
import 'package:notoryx_core/screens/chats_tab.dart';
import 'package:notoryx_core/screens/nodes_tab.dart';
import 'package:notoryx_core/screens/pin_pad.dart';
import 'package:notoryx_core/screens/search_screen.dart';
import 'package:notoryx_core/screens/tools_screen.dart';

import '../support/connected_app.dart';
import '../support/pin_fakes.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late MeshDatabase db;
  late MemoryPinVault vault;
  late List<AuthResult> answers;
  late DateTime now;

  const pinLock = '{"enabled":true,"seconds":60,"method":"pin"}';
  const eitherLock = '{"enabled":true,"seconds":60,"method":"either"}';
  const phoneLock = '{"enabled":true,"seconds":60}';
  const locked = 'NOTORYX Independent is locked';
  const wrong = 'That PIN didn’t work.';

  setUp(() {
    vault = MemoryPinVault();
    answers = [];
    now = DateTime(2026, 12, 30, 9);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Sets the PINs as an earlier run of the app would have.
  Future<void> havePins(
    WidgetTester tester, {
    String pin = '2580',
    String? duress,
  }) async {
    // That run was before the person started over, if they did.
    final over = startedOverBefore;
    startedOverBefore = false;
    await tester.runAsync(() async {
      final container = ProviderContainer(overrides: pinTestOverrides(vault));
      final pins = container.read(appPinProvider.notifier);
      expect(await pins.setPin(pin), isNull);
      if (duress != null) expect(await pins.setDuress(duress), isNull);
      container.dispose();
    });
    startedOverBefore = over;
  }

  Future<void> open(
    WidgetTester tester, {
    String? saved,
    Widget home = const AppLockSettingsScreen(),
    Locale locale = const Locale('en'),
    double textScale = 1,
    bool sameDatabase = false,
    List<Override> more = const [],
  }) async {
    if (!sameDatabase) db = MeshDatabase.inMemory();
    if (saved != null) {
      await tester.runAsync(
        () => MeshStore(db).saveSetting(appLockSetting, saved),
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        // A new scope each time, as when the app starts again.
        key: UniqueKey(),
        overrides: [
          ...pinTestOverrides(vault),
          databaseProvider.overrideWithValue(db),
          appAuthenticatorProvider.overrideWithValue(
            () async => answers.removeAt(0),
          ),
          appLockClockProvider.overrideWithValue(() => now),
          ...more,
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: AppLockGate(child: child!),
          ),
          home: home,
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

  Finder padKey(String name) => find.byKey(ValueKey('pin-$name'));

  Future<void> type(WidgetTester tester, String digits) async {
    for (final d in digits.split('')) {
      await tester.ensureVisible(padKey('key-$d'));
      await tester.tap(padKey('key-$d'));
      await tester.pump();
    }
  }

  /// Types [digits] and presses the pad's button.
  Future<void> enter(WidgetTester tester, String digits) async {
    await type(tester, digits);
    await tester.ensureVisible(padKey('submit'));
    await tester.tap(padKey('submit'));
    await settle(tester);
  }

  /// Scrolls the settings list, from its top, until [finder] can be tapped.
  /// The list builds only what is near the screen.
  Future<void> reach(WidgetTester tester, Finder finder) async {
    final list = find.byType(Scrollable).first;
    await tester.drag(list, const Offset(0, 20000));
    await tester.pump();
    await tester.scrollUntilVisible(finder, 100, scrollable: list);
    await tester.pump();
    await tester.ensureVisible(finder);
    await tester.pump();
  }

  Future<void> tapTile(WidgetTester tester, String name) async {
    await reach(tester, padKey(name));
    // With very large text a tile can be taller than the screen, so tap
    // the part of it that shows.
    final screen =
        Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
    await tester.tapAt(tester.getRect(padKey(name)).intersect(screen).center);
    await settle(tester);
  }

  final lockSwitch = find.byType(Switch).first;

  Future<void> tapSwitch(WidgetTester tester) async {
    await reach(tester, lockSwitch);
    await tester.tap(lockSwitch);
    await settle(tester);
  }

  bool enabled(WidgetTester tester, String name) =>
      tester.widget<ButtonStyleButton>(padKey(name)).onPressed != null;

  Future<String?> savedLock(WidgetTester tester) async => await tester
      .runAsync<String?>(() => MeshStore(db).setting(appLockSetting));

  group('the PIN pad', () {
    Future<List<String>> pad(
      WidgetTester tester, {
      VoidCallback? onPhone,
      bool padEnabled = true,
    }) async {
      final got = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: PinPad(
                submitLabel: 'Unlock',
                enabled: padEnabled,
                onSubmit: got.add,
                onPhone: onPhone,
              ),
            ),
          ),
        ),
      );
      return got;
    }

    testWidgets('needs 4 digits, takes 8 at most, and empties itself', (
      tester,
    ) async {
      final got = await pad(tester);
      expect(find.bySemanticsLabel('Digits entered: 0'), findsOneWidget);
      await type(tester, '258');
      expect(enabled(tester, 'submit'), isFalse);
      await type(tester, '0');
      expect(enabled(tester, 'submit'), isTrue);
      expect(find.bySemanticsLabel('Digits entered: 4'), findsOneWidget);
      // The digits themselves are never on screen, beyond the keys.
      expect(find.text('2580'), findsNothing);

      await type(tester, '13579');
      expect(find.bySemanticsLabel('Digits entered: 8'), findsOneWidget);
      await tester.tap(padKey('submit'));
      await tester.pump();
      expect(got, ['25801357']);
      expect(find.bySemanticsLabel('Digits entered: 0'), findsOneWidget);
    });

    testWidgets('the delete key takes the last digit away', (tester) async {
      final got = await pad(tester);
      expect(tester.widget<IconButton>(padKey('delete')).onPressed, isNull);
      await type(tester, '25809');
      await tester.tap(find.byTooltip('Delete the last digit'));
      await tester.pump();
      await tester.tap(padKey('submit'));
      expect(got, ['2580']);
    });

    testWidgets('a keyboard types into it too', (tester) async {
      final got = await pad(tester);
      await tester.pump();
      for (final key in [
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit5,
        LogicalKeyboardKey.digit8,
        LogicalKeyboardKey.digit0,
        LogicalKeyboardKey.digit7,
        LogicalKeyboardKey.backspace,
      ]) {
        await tester.sendKeyEvent(key, character: key.keyLabel);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(got, ['2580']);
    });

    testWidgets('has a key for the phone’s unlock only when asked to', (
      tester,
    ) async {
      await pad(tester);
      expect(padKey('phone'), findsNothing);
      var asked = 0;
      await pad(tester, onPhone: () => asked++);
      await tester.tap(find.byTooltip('Use fingerprint, face or screen lock'));
      expect(asked, 1);
    });

    testWidgets('takes nothing while it is switched off', (tester) async {
      final got = await pad(tester, padEnabled: false);
      expect(enabled(tester, 'key-1'), isFalse);
      await type(tester, '2580');
      expect(find.bySemanticsLabel('Digits entered: 0'), findsOneWidget);
      expect(got, isEmpty);
    });

    testWidgets('every key is big enough to hit', (tester) async {
      await pad(tester, onPhone: () {});
      for (final name in [
        for (var d = 0; d < 10; d++) 'key-$d',
        'phone',
        'delete',
        'submit',
      ]) {
        final size = tester.getSize(padKey(name));
        expect(size.width, greaterThanOrEqualTo(44), reason: name);
        expect(size.height, greaterThanOrEqualTo(44), reason: name);
      }
    });
  });

  group('the lock with a PIN', () {
    testWidgets('a wrong PIN stays locked, the right one opens', (
      tester,
    ) async {
      await havePins(tester);
      await open(tester, saved: pinLock);
      expect(find.text(locked), findsOneWidget);
      expect(find.text('Enter your PIN'), findsOneWidget);
      // The phone isn't asked, and has no key on the pad.
      expect(padKey('phone'), findsNothing);
      expect(find.text('SOS and check-ins'), findsOneWidget);

      await enter(tester, '1111');
      expect(find.text(wrong), findsOneWidget);
      expect(find.text(locked), findsOneWidget);

      await enter(tester, '2580');
      expect(find.text(locked), findsNothing);
      expect(containerOf(tester).read(coverModeProvider), isFalse);
      expect(answers, isEmpty);
      await close(tester);
    });

    testWidgets('5 wrong tries start a wait that is counted down', (
      tester,
    ) async {
      await havePins(tester);
      await open(tester, saved: pinLock);
      for (var i = 0; i < 4; i++) {
        await enter(tester, '1111');
        expect(padKey('wait'), findsNothing);
      }
      await enter(tester, '1111');
      expect(
        find.text('Too many wrong tries. You can try again in 0:30.'),
        findsOneWidget,
      );
      expect(enabled(tester, 'key-2'), isFalse);

      now = now.add(const Duration(seconds: 12));
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.text('Too many wrong tries. You can try again in 0:18.'),
        findsOneWidget,
      );

      now = now.add(const Duration(seconds: 18));
      await tester.pump(const Duration(seconds: 1));
      expect(padKey('wait'), findsNothing);
      expect(enabled(tester, 'key-2'), isTrue);

      // The sixth wrong try waits twice as long.
      await enter(tester, '1111');
      expect(
        find.text('Too many wrong tries. You can try again in 1:00.'),
        findsOneWidget,
      );
      now = now.add(const Duration(seconds: 61));
      await tester.pump(const Duration(seconds: 1));
      await enter(tester, '2580');
      expect(find.text(locked), findsNothing);
      await close(tester);
    });

    testWidgets('the wait is still running when the app starts again', (
      tester,
    ) async {
      await havePins(tester);
      await open(tester, saved: pinLock);
      for (var i = 0; i < 5; i++) {
        await enter(tester, '1111');
      }
      expect(padKey('wait'), findsOneWidget);

      now = now.add(const Duration(seconds: 10));
      await open(tester, sameDatabase: true);
      expect(find.text(locked), findsOneWidget);
      expect(
        find.text('Too many wrong tries. You can try again in 0:20.'),
        findsOneWidget,
      );
      expect(enabled(tester, 'key-2'), isFalse);
      await close(tester);
    });

    testWidgets('with either method the pad has a key for the phone', (
      tester,
    ) async {
      await havePins(tester);
      answers = [AuthResult.failed, AuthResult.unavailable, AuthResult.success];
      await open(tester, saved: eitherLock);
      // Nothing is asked of the phone until its key is pressed.
      expect(answers, hasLength(3));
      await tester.tap(padKey('phone'));
      await settle(tester);
      expect(find.textContaining('didn’t unlock'), findsOneWidget);

      // A phone with no lock set doesn't open a lock that has a PIN.
      await tester.tap(padKey('phone'));
      await settle(tester);
      expect(find.text(locked), findsOneWidget);

      await tester.tap(padKey('phone'));
      await settle(tester);
      expect(find.text(locked), findsNothing);
      await close(tester);
    });

    testWidgets('a PIN lock whose PIN is gone asks the phone', (tester) async {
      answers = [AuthResult.success];
      await open(tester, saved: pinLock);
      expect(find.text(locked), findsNothing);
      expect(answers, isEmpty);
      await close(tester);
    });
  });

  group('the duress PIN', () {
    testWidgets('opens the app under the cover, the same way as the real one', (
      tester,
    ) async {
      await havePins(tester, duress: '1379');
      await open(
        tester,
        saved: pinLock,
        home: const Scaffold(body: Text('inside')),
      );
      await enter(tester, '1111');
      expect(find.text(wrong), findsOneWidget);
      await enter(tester, '1379');
      expect(find.text(locked), findsNothing);
      expect(find.text('inside'), findsOneWidget);
      final container = containerOf(tester);
      expect(container.read(coverModeProvider), isTrue);

      // Away long enough to lock: the cover stays up behind the lock, and
      // the real PIN takes it down.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      now = now.add(const Duration(minutes: 2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(find.text(locked), findsOneWidget);
      expect(container.read(coverModeProvider), isTrue);
      await enter(tester, '2580');
      expect(find.text(locked), findsNothing);
      expect(container.read(coverModeProvider), isFalse);
      await close(tester);
    });

    testWidgets('under the cover the lock settings ask for the real PIN', (
      tester,
    ) async {
      await havePins(tester, duress: '1379');
      await open(tester, saved: pinLock);
      await enter(tester, '1379');
      expect(find.text('Enter your PIN to open this'), findsOneWidget);
      expect(find.text('Duress PIN'), findsNothing);
      expect(find.text('Lock the app'), findsNothing);

      // The duress PIN is just a wrong PIN here.
      await enter(tester, '1379');
      expect(find.text(wrong), findsOneWidget);
      expect(find.text('Lock the app'), findsNothing);

      await enter(tester, '2580');
      expect(find.text('Lock the app'), findsOneWidget);
      expect(containerOf(tester).read(coverModeProvider), isFalse);
      await close(tester);
    });

    testWidgets('under the cover backup asks for the real PIN', (tester) async {
      await havePins(tester, duress: '1379');
      await open(tester, saved: pinLock, home: const BackupScreen());
      await enter(tester, '1379');
      expect(find.text('Enter your PIN to open this'), findsOneWidget);
      expect(find.text('Backup and restore'), findsNothing);
      await enter(tester, '2580');
      expect(find.text('Backup and restore'), findsOneWidget);
      await close(tester);
    });
  });

  group('the settings', () {
    testWidgets('explain the duress PIN and what the cover hides', (
      tester,
    ) async {
      await open(tester);
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('What it does not hide'),
        200,
        scrollable: list,
      );
      await tester.pump();
      expect(find.text('What the cover hides'), findsOneWidget);
      expect(
        find.textContaining(
          'nothing is sent over the radio unless you choose that below',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Chats, messages, drafts'), findsOneWidget);
      expect(find.textContaining('Bookmarks, message search'), findsOneWidget);
      expect(find.textContaining('Track logs, drives'), findsOneWidget);
      expect(find.textContaining('may notice that it looks empty'), findsOne);
      await close(tester);
    });

    testWidgets('PIN methods wait for a PIN to be set', (tester) async {
      await open(tester);
      expect(find.text('Set an app PIN first.'), findsNWidgets(2));
      await tapTile(tester, 'method-pin');
      expect(
        containerOf(tester).read(appLockProvider).method,
        LockMethod.phone,
      );
      expect(tester.widget<ListTile>(padKey('duress-set')).enabled, isFalse);
      await close(tester);
    });

    testWidgets('setting a PIN asks twice and turns weak ones down', (
      tester,
    ) async {
      await open(tester);
      await tapTile(tester, 'set');
      expect(find.text('Choose a PIN'), findsOneWidget);
      expect(find.text('Use 4 to 8 digits.'), findsOneWidget);

      await enter(tester, '1234');
      expect(find.textContaining('straight run of digits'), findsOneWidget);
      await enter(tester, '7777');
      expect(find.textContaining('one digit repeated'), findsOneWidget);
      expect(vault.values, isEmpty);

      await enter(tester, '2580');
      expect(find.text('Enter it again'), findsOneWidget);
      await enter(tester, '2581');
      expect(find.text('Those two didn’t match. Start again.'), findsOneWidget);
      expect(find.text('Choose a PIN'), findsOneWidget);
      expect(vault.values, isEmpty);

      await enter(tester, '2580');
      await enter(tester, '2580');
      expect(find.text('PIN saved.'), findsOneWidget);
      expect(find.text('Change the app PIN'), findsOneWidget);
      expect(find.text('An app PIN is set.'), findsOneWidget);
      expect(vault.values[appPinName], isNot(contains('2580')));
      await close(tester);
    });

    testWidgets('choosing the PIN method and turning the lock on', (
      tester,
    ) async {
      await havePins(tester);
      await open(tester);
      await tapTile(tester, 'method-pin');
      expect(containerOf(tester).read(appLockProvider).method, LockMethod.pin);

      // Turning it on asks for the PIN, not the phone.
      await tapSwitch(tester);
      expect(find.text('Enter your current PIN'), findsOneWidget);
      expect(padKey('phone'), findsNothing);
      await enter(tester, '1111');
      expect(find.text(wrong), findsOneWidget);
      await enter(tester, '2580');
      await reach(tester, lockSwitch);
      expect(tester.widget<Switch>(lockSwitch).value, isTrue);
      expect(await savedLock(tester), contains('"method":"pin"'));
      expect(await savedLock(tester), contains('"enabled":true'));
      expect(answers, isEmpty);

      // Backing out of the PIN check changes nothing.
      await tapSwitch(tester);
      await tester.pageBack();
      await settle(tester);
      await reach(tester, lockSwitch);
      expect(tester.widget<Switch>(lockSwitch).value, isTrue);
      await close(tester);
    });

    testWidgets('either needs the phone’s unlock to work here', (tester) async {
      await havePins(tester);
      answers = [AuthResult.unavailable, AuthResult.success];
      await open(tester);
      await tapTile(tester, 'method-either');
      expect(
        find.text('Set a screen lock on this device first.'),
        findsOneWidget,
      );
      expect(
        containerOf(tester).read(appLockProvider).method,
        LockMethod.phone,
      );
      await tapTile(tester, 'method-either');
      expect(
        containerOf(tester).read(appLockProvider).method,
        LockMethod.either,
      );
      await close(tester);
    });

    testWidgets('the duress PIN needs the real one, and must differ', (
      tester,
    ) async {
      await havePins(tester);
      await open(tester, saved: pinLock);
      await enter(tester, '2580');

      await tapTile(tester, 'duress-set');
      expect(find.text('Enter your current PIN'), findsOneWidget);
      await enter(tester, '2580');
      expect(find.text('Set a duress PIN'), findsWidgets);
      await enter(tester, '2580');
      await enter(tester, '2580');
      expect(
        find.text('That is already your other PIN. The two must be different.'),
        findsOneWidget,
      );
      expect(vault.values.containsKey(duressPinName), isFalse);
      await enter(tester, '1379');
      await enter(tester, '1379');
      expect(find.text('Duress PIN saved.'), findsOneWidget);
      expect(vault.values.containsKey(duressPinName), isTrue);

      await reach(tester, padKey('duress-set'));
      expect(find.text('A duress PIN is set.'), findsOneWidget);
      expect(find.text('Change the duress PIN'), findsOneWidget);

      // Removing it: the duress PIN itself doesn't count as the owner.
      await tapTile(tester, 'duress-remove');
      await enter(tester, '1379');
      expect(find.text(wrong), findsOneWidget);
      await enter(tester, '2580');
      expect(vault.values.containsKey(duressPinName), isFalse);
      await close(tester);
    });

    testWidgets('removing the PIN needs it, and goes back to the phone', (
      tester,
    ) async {
      await havePins(tester, duress: '1379');
      await open(tester, saved: pinLock);
      await enter(tester, '2580');

      await tapTile(tester, 'remove');
      await enter(tester, '2580');
      expect(
        find.textContaining('The duress PIN is removed with it'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(vault.values.containsKey(appPinName), isTrue);

      await tapTile(tester, 'remove');
      await enter(tester, '2580');
      await tester.tap(find.text('Remove'));
      await settle(tester);
      expect(find.text('PIN removed.'), findsOneWidget);
      expect(vault.values, isEmpty);
      expect(
        containerOf(tester).read(appLockProvider).method,
        LockMethod.phone,
      );
      expect(await savedLock(tester), isNot(contains('method')));
      expect(find.text('Set an app PIN'), findsOneWidget);
      await close(tester);
    });

    testWidgets('with either on, the phone can stand in to change the PIN', (
      tester,
    ) async {
      await havePins(tester);
      answers = [AuthResult.success];
      await open(tester, saved: eitherLock);
      await enter(tester, '2580');
      await tapTile(tester, 'set');
      await tester.tap(padKey('phone'));
      await settle(tester);
      expect(find.text('Choose a PIN'), findsOneWidget);
      await enter(tester, '4682');
      await enter(tester, '4682');
      expect(find.text('PIN saved.'), findsOneWidget);
      expect(answers, isEmpty);
      await close(tester);
    });

    testWidgets('lock now locks at once', (tester) async {
      await havePins(tester);
      await open(tester, saved: pinLock);
      await enter(tester, '2580');
      await tapTile(tester, 'lock-now');
      expect(find.text(locked), findsOneWidget);
      await close(tester);
    });
  });

  group('large text in a long language on a small screen', () {
    Future<void> small(WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    for (final scale in [1.0, 2.0, 3.0]) {
      testWidgets('the lock and its wait fit at $scale', (tester) async {
        await small(tester);
        await havePins(tester);
        await open(
          tester,
          saved: eitherLock,
          locale: const Locale('de'),
          textScale: scale,
        );
        expect(find.text('PIN eingeben'), findsOneWidget);
        for (var i = 0; i < 5; i++) {
          await enter(tester, '1111');
        }
        expect(padKey('wait'), findsOneWidget);
        expect(find.text('Diese PIN hat nicht geklappt.'), findsOneWidget);
        expect(tester.takeException(), isNull);
        for (final name in ['key-1', 'key-0', 'phone', 'delete', 'submit']) {
          final size = tester.getSize(padKey(name));
          expect(size.width, greaterThanOrEqualTo(44), reason: name);
          expect(size.height, greaterThanOrEqualTo(44), reason: name);
        }
        await close(tester);
      });

      testWidgets('choosing a PIN and the settings fit at $scale', (
        tester,
      ) async {
        await small(tester);
        await open(tester, locale: const Locale('de'), textScale: scale);
        final list = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.text('Was sie nicht verbirgt'),
          200,
          scrollable: list,
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        await tapTile(tester, 'set');
        expect(find.text('PIN wählen'), findsOneWidget);
        await enter(tester, '1234');
        expect(find.textContaining('einfache Ziffernfolge'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await close(tester);
      });
    }
  });

  group('under the cover', () {
    Future<void> raise(
      WidgetTester tester,
      ConnectedApp app,
      Type screen,
    ) async {
      ProviderScope.containerOf(tester.element(find.byType(screen)))
          .read(coverModeProvider.notifier)
          .raise();
      await app.settle();
    }

    testWidgets('Chats shows its ordinary empty state', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        home: (app) => Scaffold(body: ChatsTab(radioKey: app.radioKey)),
      );
      expect(find.text('Public'), findsOneWidget);
      await raise(tester, app, ChatsTab);
      expect(find.text('Public'), findsNothing);
      expect(find.text('No chats yet'), findsOneWidget);
      await app.close();
    });

    testWidgets('Nodes shows its ordinary empty state', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        home: (app) => Scaffold(body: NodesTab(radioKey: app.radioKey)),
      );
      expect(find.text('Alice'), findsOneWidget);
      await raise(tester, app, NodesTab);
      expect(find.text('Alice'), findsNothing);
      expect(find.text('No contacts on this radio'), findsOneWidget);
      await app.close();
    });

    testWidgets('search finds nothing', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        home: (app) => SearchScreen(radioKey: app.radioKey),
        before: (app) => app.store.saveOutgoing(
          app.radioKey,
          thread: 'c:0',
          body: 'meet at the ford',
          sentAt: 1700000000,
        ),
      );
      await tester.enterText(find.byType(TextField), 'ford');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
      expect(find.textContaining('meet at the'), findsOneWidget);

      await raise(tester, app, SearchScreen);
      await tester.enterText(find.byType(TextField), 'meet');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
      expect(find.text('Nothing found for “meet”.'), findsOneWidget);
      await app.close();
    });

    testWidgets('the connection log is shut, and its button gone', (
      tester,
    ) async {
      final app = await ConnectedApp.open(
        tester,
        home: (app) => Scaffold(
          appBar: AppBar(actions: const [ConnectionLogButton()]),
          body: const ConnectionLogScreen(),
        ),
      );
      expect(find.byType(IconButton), findsWidgets);
      expect(find.byTooltip('Connection log'), findsOneWidget);
      expect(find.byType(CoverGate), findsNothing);
      await raise(tester, app, ConnectionLogScreen);
      expect(find.byTooltip('Connection log'), findsNothing);
      expect(find.byType(CoverGate), findsOneWidget);
      await app.close();
    });

    testWidgets('Tools leaves out what would give it away', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        home: (app) => const ToolsScreen(),
      );
      Future<bool> listed(String id, String title) async {
        await tester.enterText(
          find.byKey(const ValueKey('tools-search')),
          title,
        );
        await app.settle(2);
        return find.byKey(ValueKey('tool-$id')).evaluate().isNotEmpty;
      }

      const hidden = {
        'app-lock': 'App lock',
        'backup': 'Backup and restore',
        'scheduled': 'Scheduled messages',
        'trip': 'Trip plan',
        'zone-alerts': 'Zone',
        'identity-key': 'Identity key',
        'team-setup': 'Team setup',
        'team-tracking': 'Team tracking',
        'day-replay': 'Replay a day',
        'communities': 'Communities',
        'fleet': 'My repeaters',
        'battery-watch': 'Battery watch',
        'saved-logins': 'Saved logins',
        'tak': 'Share with TAK',
        'map-download': 'Download a map area',
        'trails': 'Trails and walking routes',
        'contacts-export': 'Export contacts',
        'node-import': 'Import nodes',
        'automation': 'Automation',
        'auto-replies': 'Auto-replies',
        'weather-warnings': 'Weather warnings',
        'mqtt': 'MQTT bridge',
        'radios': 'Radios',
        'connection-log': 'Connection log',
        'field-stats': 'Field statistics',
        'signal-stats': 'Signal statistics',
      };
      expect(hidden.keys.toSet(), coverHiddenTools);
      for (final MapEntry(:key, :value) in hidden.entries) {
        expect(await listed(key, value), isTrue, reason: key);
      }
      await raise(tester, app, ToolsScreen);
      for (final MapEntry(:key, :value) in hidden.entries) {
        expect(await listed(key, value), isFalse, reason: key);
      }
      expect(await listed('quick-messages', 'Quick messages'), isTrue);
      expect(
        coverHiddenTools.difference({for (final t in allTools) t.id}),
        isEmpty,
      );
      await app.close();
    });
  });

  testWidgets('a PIN that can’t be checked now is not called wrong', (
    tester,
  ) async {
    final flaky = FlakyPinVault();
    vault = flaky;
    await havePins(tester);
    await open(tester, saved: pinLock, home: const Text('inside'));
    flaky.broken = true;
    await type(tester, '2580');
    await tester.ensureVisible(padKey('submit'));
    await tester.tap(padKey('submit'));
    await settle(tester);
    expect(find.textContaining('can’t be checked now'), findsOneWidget);
    expect(find.text(wrong), findsNothing);

    flaky.broken = false;
    await type(tester, '2580');
    await tester.ensureVisible(padKey('submit'));
    await tester.tap(padKey('submit'));
    await settle(tester);
    expect(containerOf(tester).read(appLockProvider).locked, isFalse);
    await close(tester);
  });

  group('when the PIN can’t be read any more', () {
    final wayOut = find.byKey(const ValueKey('lock-way-out'));
    late FlakyPinVault flaky;
    late int left;
    late bool leaves;

    setUp(() {
      vault = flaky = FlakyPinVault();
      left = 0;
      leaves = true;
    });

    Future<void> launch(WidgetTester tester, {String lock = pinLock}) => open(
      tester,
      saved: lock,
      home: const Text('inside'),
      more: [
        leaveLockedChatsProvider.overrideWithValue(() async {
          left++;
          return leaves;
        }),
      ],
    );

    Future<void> tap(WidgetTester tester, String name) async {
      final button = find.byKey(ValueKey(name));
      await tester.ensureVisible(button);
      await tester.pump();
      await tester.tap(button);
      await settle(tester);
    }

    testWidgets('a way out comes after a try, the phone and a second yes', (
      tester,
    ) async {
      await havePins(tester);
      flaky.broken = true;
      await launch(tester);
      expect(wayOut, findsNothing, reason: 'not tried again yet');
      await enter(tester, '2580');
      expect(wayOut, findsOneWidget);

      await tap(tester, 'lock-way-out');
      expect(find.textContaining('The app then begins empty'), findsOneWidget);
      answers.add(AuthResult.failed);
      await tap(tester, 'way-out-go');
      expect(find.byKey(const ValueKey('way-out-sure')), findsNothing);

      answers.add(AuthResult.success);
      await tap(tester, 'way-out-go');
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(left, 0);

      answers.add(AuthResult.success);
      await tap(tester, 'way-out-go');
      expect(find.textContaining('can’t show your saved'), findsOneWidget);
      // It turns out to be readable: back to the pad, still locked.
      leaves = false;
      await tap(tester, 'way-out-sure');
      expect(left, 1);
      expect(padKey('submit'), findsOneWidget);
      expect(containerOf(tester).read(appLockProvider).locked, isTrue);
      await close(tester);
    });

    testWidgets('none while the PIN can be read', (tester) async {
      await havePins(tester, duress: '9137');
      await launch(tester);
      await enter(tester, '1111');
      expect(wayOut, findsNothing);
      // Only the count of wrong tries is spoiled: the PIN still opens it.
      flaky.brokenNames = {pinTriesName};
      await enter(tester, '2580');
      expect(containerOf(tester).read(appLockProvider).locked, isFalse);
      await close(tester);
    });

    testWidgets('one also where the phone may open the lock too', (
      tester,
    ) async {
      await havePins(tester);
      flaky.broken = true;
      await launch(tester, lock: eitherLock);
      await enter(tester, '2580');
      expect(wayOut, findsOneWidget);
      await close(tester);
    });

    testWidgets('none where only the phone opens it, nor under the cover', (
      tester,
    ) async {
      await havePins(tester, duress: '9137');
      flaky.broken = true;
      answers.add(AuthResult.failed);
      await launch(tester, lock: phoneLock);
      expect(wayOut, findsNothing);
      await close(tester);

      flaky.broken = false;
      await launch(tester);
      await enter(tester, '9137');
      final app = containerOf(tester);
      expect(app.read(coverModeProvider), isTrue);
      app.read(appLockProvider.notifier).lockNow();
      await settle(tester);
      flaky.broken = true;
      await enter(tester, '2580');
      expect(wayOut, findsNothing);
      await close(tester);
    });
  });

  group('after starting over', () {
    late FlakyPinVault flaky;

    setUp(() {
      vault = flaky = FlakyPinVault();
      startedOverBefore = chatsAsideBefore = true;
    });
    tearDown(() {
      startedOverBefore = chatsAsideBefore = false;
      secretsHeldBack = false;
    });

    testWidgets('a PIN from before locks the app', (tester) async {
      await havePins(tester);
      await open(tester, home: const Text('inside'));
      final lock = containerOf(tester).read(appLockProvider);
      expect((lock.locked, lock.method), (true, LockMethod.pin));
      await enter(tester, '2580');
      expect(containerOf(tester).read(appLockProvider).locked, isFalse);

      // The person may turn it off after that, for good.
      final app = containerOf(tester);
      await tester.runAsync(
        () => app.read(appLockProvider.notifier).apply(enabled: false),
      );
      await open(tester, home: const Text('inside'), sameDatabase: true);
      expect(containerOf(tester).read(appLockProvider).locked, isFalse);
      await close(tester);
    });

    testWidgets('one that turns up later locks it then, and nothing secret is '
        'given out until it is known', (tester) async {
      await havePins(tester);
      flaky.broken = true;
      await open(tester, home: const Text('inside'));
      expect(containerOf(tester).read(appLockProvider).locked, isFalse);
      expect(secretsHeldBack, isTrue);

      // Also after another start, and with a lock of the person's own.
      await open(
        tester,
        home: const Text('inside'),
        sameDatabase: true,
        saved: '{"enabled":false,"seconds":60}',
      );
      expect(secretsHeldBack, isTrue);
      flaky.broken = false;
      await tester.pump(pinLookAgain);
      await settle(tester);
      final lock = containerOf(tester).read(appLockProvider);
      expect((lock.locked, lock.method), (true, LockMethod.pin));
      expect(secretsHeldBack, isFalse);
      expect(await savedLock(tester), contains('"method":"pin"'));
      await close(tester);
    });

    testWidgets('without one the app stays open, until storage finds it', (
      tester,
    ) async {
      await open(tester, home: const Text('inside'));
      expect(containerOf(tester).read(appLockProvider).enabled, isFalse);
      expect(secretsHeldBack, isFalse);

      await havePins(tester);
      final lock = containerOf(tester).read(appLockProvider.notifier);
      lock
        ..left()
        ..returned();
      await settle(tester);
      expect(containerOf(tester).read(appLockProvider).locked, isTrue);
      await close(tester);
    });

    testWidgets('a new PIN doesn’t turn the lock on by itself', (tester) async {
      await open(tester, home: const Text('inside'));
      final app = containerOf(tester);
      await tester.runAsync(
        () => app.read(appPinProvider.notifier).setPin('2580'),
      );
      await open(tester, home: const Text('inside'), sameDatabase: true);
      expect(containerOf(tester).read(appLockProvider).enabled, isFalse);
      await close(tester);
    });

    testWidgets('a reset of secure storage is offered while it fails', (
      tester,
    ) async {
      flaky.broken = true;
      var resets = 0;
      await open(
        tester,
        more: [
          resetSecretsProvider.overrideWithValue(() async {
            resets++;
            return false;
          }),
        ],
      );
      final reset = find.byKey(const ValueKey('storage-reset'));
      await reach(tester, reset);
      await tester.tap(reset);
      await settle(tester);
      expect(find.textContaining('saved passwords and keys'), findsOneWidget);
      expect(find.textContaining('chats that were set aside'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);

      answers.addAll([AuthResult.failed, AuthResult.success]);
      for (final done in [0, 1]) {
        await tester.tap(reset);
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('way-out-sure')));
        await settle(tester);
        expect(resets, done);
      }
      await close(tester);

      flaky.broken = false;
      await open(tester);
      expect(reset, findsNothing);
      await close(tester);
    });
  });

  testWidgets('the settings say when the chats could not be encrypted', (
    tester,
  ) async {
    db = MeshDatabase.inMemory();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...pinTestOverrides(vault),
          databaseProvider.overrideWithValue(db),
          dbKeyStoreProvider.overrideWithValue(const _NoKeys()),
          dbEncryptionDefaultProvider.overrideWith(
            (ref) async => EncryptionDefault.failed,
          ),
        ],
        retry: (_, _) => null,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppLockSettingsScreen(),
        ),
      ),
    );
    await settle(tester);
    await tester.scrollUntilVisible(
      find.textContaining('saved on this device without encryption'),
      200,
    );
    await close(tester);
  });

  testWidgets('a new PIN that can’t be saved says so and can be tried again', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NewPinScreen(
          title: 'New PIN',
          save: (_) async => throw StateError('keystore says no'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await type(tester, '2580');
      await tester.ensureVisible(padKey('submit'));
      await tester.tap(padKey('submit'));
      await tester.pump();
    }
    await tester.pump();
    expect(find.textContaining('nothing changed'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}

/// A phone whose secure storage doesn't answer.
final class _NoKeys implements DbKeyStore {
  const _NoKeys();

  @override
  Future<String?> read() => Future.error(StateError('keystore says no'));

  @override
  Future<void> write(String key) => read();

  @override
  Future<void> delete() => read();

  @override
  Future<void> putAside(String at) => read();
}
