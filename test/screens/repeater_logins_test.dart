import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/repeater_logins.dart';
import 'package:notoryx_core/app/repeater_report.dart';
import 'package:notoryx_core/app/server_history.dart';
import 'package:notoryx_core/app/status_check.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/saved_logins_screen.dart';
import 'package:notoryx_core/screens/server_screen.dart';
import 'package:notoryx_core/screens/tools_screen.dart';

import 'package:notoryx_core/app/fleet.dart';
import 'package:notoryx_core/app/fleet_radio.dart';
import 'package:notoryx_core/app/repeater_command_line.dart';
import 'package:notoryx_core/app/repeater_settings_form.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../support/connected_app.dart';
import '../support/fake_fleet_radio.dart';
import '../support/memory_login_vault.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

void main() {
  final ridge = PublicKey(List.filled(32, 0x42));
  final now = DateTime.utc(2026, 12, 30, 12);
  final nowSeconds = now.millisecondsSinceEpoch ~/ 1000;

  late MemoryLoginVault vault;
  setUp(() => vault = MemoryLoginVault());

  Future<ConnectedApp> open(
    WidgetTester tester, {
    void Function(ScriptedRadio radio)? prepare,
    Future<void> Function(ConnectedApp app)? before,
    bool route = true,
    NodeType type = NodeType.repeater,
    Widget Function(ConnectedApp app)? home,
    List<Override> overrides = const [],
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) => ConnectedApp.open(
    tester,
    clock: () => now,
    locale: locale,
    textScale: textScale,
    overrides: [
      loginVaultProvider.overrideWithValue(vault),
      loginExtraWaitProvider.overrideWithValue(Duration.zero),
      clockReplyWaitProvider.overrideWithValue(
        const Duration(milliseconds: 400),
      ),
      reloginDelaysProvider.overrideWithValue(const [
        Duration(milliseconds: 50),
        Duration(milliseconds: 50),
        Duration(milliseconds: 50),
      ]),
      ...overrides,
    ],
    home:
        home ??
        (app) => ServerScreen(
          node: (
            publicKey: ridge.hex,
            name: 'Ridge Relay',
            type: type,
            latitude: null,
            longitude: null,
            lastAdvert: 0,
            isContact: true,
            favourite: false,
            outPathLength: route ? 0 : null,
          ),
        ),
    prepare: (radio) {
      radio
        ..serverTime = nowSeconds
        ..servers[0x42] = (password: 'secret', status: repeaterStatusBlock())
        ..contacts.add(
          contactFrame(
            'Ridge Relay',
            keyByte: 0x42,
            type: type,
            lastModified: 11,
          ),
        );
      prepare?.call(radio);
    },
    before: (app) async {
      if (route) await app.sync.setRoute(ridge, const [], hashBytes: 1);
      await before?.call(app);
    },
  );

  final openLogin = find.byKey(const ValueKey('rlogin-open'));
  final go = find.byKey(const ValueKey('rlogin-go'));
  final passwordField = find.byKey(const ValueKey('rlogin-password'));

  Future<void> logIn(
    WidgetTester tester,
    ConnectedApp app,
    String password, {
    bool save = false,
  }) async {
    await app.tap(openLogin);
    await tester.enterText(passwordField, password);
    if (save) await app.tap(find.byKey(const ValueKey('rlogin-save')));
    await app.tap(go);
  }

  /// Lets every try at a login nobody answers run out.
  Future<void> waitOut(
    WidgetTester tester,
    ConnectedApp app, [
    int tries = 5,
  ]) async {
    for (var i = 0; i < tries; i++) {
      await tester.pump(const Duration(milliseconds: 2100));
      await app.settle(3);
    }
  }

  Future<List<String>> commands(ConnectedApp app) async => [
    for (final m in await app.run(
      () => app.store
          .watchThread(app.radioKey, Threads.direct(ridge.hex), console: true)
          .first,
    ))
      if (m.outgoing) m.body,
  ];

  group('login dialog', () {
    testWidgets('logs in, and saves the password only when asked', (
      tester,
    ) async {
      final app = await open(tester);
      await app.tap(openLogin);
      expect(find.text('Log in to Ridge Relay'), findsOneWidget);
      expect(find.text('Current path: Direct'), findsOneWidget);
      await tester.enterText(passwordField, 'secret');
      await app.tap(go);
      expect(find.text('Logged in as Admin'), findsOneWidget);
      expect(find.text('Log in to Ridge Relay'), findsNothing);
      expect(vault.entries, isEmpty);
      expect(app.radio.logins, ['secret']);

      await app.tap(find.text('Log out'));
      await tester.pump(const Duration(seconds: 6));
      await app.settle(3);
      await logIn(tester, app, 'secret', save: true);
      expect(find.text('Logged in as Admin'), findsOneWidget);
      expect(vault.entries.keys, ['notoryx_rlogin_v1_${ridge.hex}']);
      expect(vault.entries.values.single, contains('secret'));
      await app.close();
    });

    testWidgets('a saved password is filled in and ticked, not sent', (
      tester,
    ) async {
      vault.entries['notoryx_rlogin_v1_${ridge.hex}'] = jsonEncode({
        'p': 'secret',
        'at': 5,
      });
      final app = await open(tester);
      await app.tap(openLogin);
      expect(app.radio.logins, isEmpty, reason: 'the person presses Log in');
      final field = tester.widget<TextField>(passwordField);
      expect(field.controller!.text, 'secret');
      expect(field.obscureText, isTrue);
      expect(
        tester
            .widget<CheckboxListTile>(find.byKey(const ValueKey('rlogin-save')))
            .value,
        isTrue,
      );
      await app.tap(find.byTooltip('Show password'));
      expect(tester.widget<TextField>(passwordField).obscureText, isFalse);
      expect(find.byTooltip('Hide password'), findsOneWidget);

      // Unticking the box forgets it once the login works.
      await app.tap(find.byKey(const ValueKey('rlogin-save')));
      await app.tap(go);
      expect(find.text('Logged in as Admin'), findsOneWidget);
      expect(vault.entries, isEmpty);
      await app.close();
    });

    testWidgets('a wrong password is tried five times over the saved path', (
      tester,
    ) async {
      final app = await open(tester);
      await logIn(tester, app, 'wrong', save: true);
      expect(find.text('Attempt 1 of 5'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 2100));
      await app.settle(3);
      expect(find.text('Attempt 2 of 5'), findsOneWidget);
      await waitOut(tester, app, 4);
      expect(app.radio.logins, List.filled(5, 'wrong'));
      expect(
        find.byKey(const ValueKey('rlogin-help-silentOnPath')),
        findsOneWidget,
      );
      expect(find.textContaining('try by flood'), findsOneWidget);
      expect(vault.entries, isEmpty, reason: 'saved only after it works');
      expect(app.radio.pathResets, 0);

      // By flood: the path is forgotten first, and put back when nobody
      // answers.
      await app.tap(find.byKey(const ValueKey('rlogin-flood')));
      await app.tap(go);
      await waitOut(tester, app);
      expect(app.radio.pathResets, 1);
      expect(
        find.byKey(const ValueKey('rlogin-help-silentOnFlood')),
        findsOneWidget,
      );
      expect(find.textContaining('Try from closer'), findsOneWidget);
      final contact = await app.run(
        () => app.store.contact(app.radioKey, ridge.hex),
      );
      expect(contact!.outPathLength, 0, reason: 'direct again');

      await app.tap(find.text('Cancel'));
      expect(find.text('Log in to Ridge Relay'), findsNothing);
      expect(find.textContaining('Logged in as'), findsNothing);
      await app.close();
    });

    testWidgets('Cancel during a flood still puts the path back', (
      tester,
    ) async {
      final app = await open(tester);
      await app.tap(openLogin);
      await tester.enterText(passwordField, 'wrong');
      await app.tap(find.byKey(const ValueKey('rlogin-flood')));
      await app.tap(go);
      expect(app.radio.pathResets, 1);
      await app.tap(find.text('Cancel'));
      await waitOut(tester, app, 2);
      expect(tester.takeException(), isNull);
      expect(app.radio.logins, hasLength(1), reason: 'no more tries');
      expect(
        app.radio.link.sent
            .skipWhile((f) => f[0] != CommandCode.resetPath)
            .where((f) => f[0] == CommandCode.addUpdateContact),
        hasLength(1),
        reason: 'the path went back to the radio',
      );
      await app.close();
    });

    testWidgets('a radio that refuses the flood gets its path back', (
      tester,
    ) async {
      final app = await open(tester, prepare: (r) => r.refuseLogin = true);
      await app.tap(openLogin);
      await tester.enterText(passwordField, 'secret');
      await app.tap(find.byKey(const ValueKey('rlogin-flood')));
      await app.tap(go);
      await app.settle();
      expect(app.radio.pathResets, 1);
      expect(
        find.byKey(const ValueKey('rlogin-help-radioRefused')),
        findsOneWidget,
      );
      expect(
        app.radio.link.sent
            .skipWhile((f) => f[0] != CommandCode.resetPath)
            .where((f) => f[0] == CommandCode.addUpdateContact),
        hasLength(1),
        reason: 'the path went back to the radio',
      );
      await app.close();
    });

    testWidgets('an answer after Cancel changes nothing', (tester) async {
      vault.entries['notoryx_rlogin_v1_${ridge.hex}'] = jsonEncode({
        'p': 'kept',
        'at': 0,
      });
      final app = await open(tester, prepare: (radio) => radio.servers.clear());
      await app.tap(openLogin);
      await tester.enterText(passwordField, 'secret');
      await app.tap(find.byKey(const ValueKey('rlogin-save')));
      await app.tap(go);
      await app.tap(find.text('Cancel'));
      app.radio.link.emit([
        PushCode.loginSuccess,
        1,
        ...List.filled(6, 0x42),
        ...u32(nowSeconds),
        3,
        2,
      ]);
      await app.settle();
      expect(tester.takeException(), isNull);
      expect(vault.entries.values.single, contains('kept'));
      expect(find.textContaining('Logged in as'), findsNothing);
      await app.close();
    });

    testWidgets('without a saved path only a flood is on offer', (
      tester,
    ) async {
      final app = await open(tester, route: false);
      await app.tap(openLogin);
      expect(
        tester
            .widget<RadioListTile<bool>>(
              find.byKey(const ValueKey('rlogin-saved-path')),
            )
            .enabled,
        isFalse,
      );
      expect(find.textContaining('Current path: No route yet'), findsOneWidget);
      await app.close();
    });

    testWidgets('a refusal from the repeater stops at once', (tester) async {
      final app = await open(
        tester,
        prepare: (radio) => radio.refusingServers.add(0x42),
      );
      await logIn(tester, app, 'wrong');
      expect(find.text('The repeater refused the password.'), findsOneWidget);
      expect(app.radio.logins, ['wrong']);
      await app.close();
    });

    testWidgets('a radio that will not send, and no radio at all', (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (radio) => radio.refuseLogin = true,
      );
      await logIn(tester, app, 'secret');
      expect(
        find.byKey(const ValueKey('rlogin-help-radioRefused')),
        findsOneWidget,
      );
      expect(find.textContaining('Reconnect the radio'), findsOneWidget);

      await app.setConnected(false);
      await app.tap(go);
      expect(
        find.byKey(const ValueKey('rlogin-help-notConnected')),
        findsOneWidget,
      );
      expect(find.textContaining('Connect it and try again'), findsOneWidget);
      await app.close();
    });

    testWidgets('a phone that cannot keep the password says so', (
      tester,
    ) async {
      final app = await open(tester);
      await app.tap(openLogin);
      await tester.enterText(passwordField, 'secret');
      await app.tap(find.byKey(const ValueKey('rlogin-save')));
      vault.broken = true;
      await app.tap(go);
      expect(find.text('Logged in as Admin'), findsOneWidget);
      expect(
        find.textContaining('could not store the password'),
        findsOneWidget,
      );
      await app.close();
    });
  });

  group('clock', () {
    testWidgets('a clock that is right is left alone', (tester) async {
      final app = await open(tester);
      await logIn(tester, app, 'secret');
      await app.settle();
      expect(await commands(app), isEmpty);
      await app.close();
    });

    testWidgets('a clock more than a minute off is set after login', (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (radio) => radio
          ..serverTime = nowSeconds - 90
          ..consoleReply = 'OK - clock set',
      );
      await logIn(tester, app, 'secret');
      await app.settle();
      final sent = await commands(app);
      expect(sent, hasLength(1));
      expect(sent.single, matches(RegExp('^[0-9A-F]{2}\\|time $nowSeconds\$')));
      expect(find.text('The repeater’s clock is set.'), findsOneWidget);
      await app.close();
    });

    testWidgets('a repeater that is ahead explains the restart', (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (radio) => radio
          ..serverTime = nowSeconds + 4000
          ..consoleReply = 'ERR: clock cannot go backwards',
      );
      await logIn(tester, app, 'secret');
      await app.settle();
      expect(find.textContaining('cannot be set back'), findsOneWidget);
      await app.close();
    });

    testWidgets('switched off: a notice above five minutes, with Sync', (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (radio) => radio
          ..serverTime = nowSeconds - 7500
          ..consoleReply = 'OK',
      );
      await app.tap(find.byKey(const ValueKey('uipg-settings')));
      final toggle = find.byKey(const ValueKey('rclock-switch'));
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await app.tap(toggle);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      expect(
        await app.run(() => syncsClockAfterLogin(app.store, ridge.hex)),
        isFalse,
      );

      await logIn(tester, app, 'secret');
      await app.settle();
      expect(await commands(app), isEmpty);
      expect(
        find.text('The repeater’s clock is behind by 2 h 5 min.'),
        findsOneWidget,
      );
      await app.tap(
        find.descendant(
          of: find.byKey(const ValueKey('rclock-notice')),
          matching: find.text('Sync clock'),
        ),
      );
      await app.settle();
      expect(await commands(app), hasLength(1));
      expect(find.text('The repeater’s clock is set.'), findsOneWidget);
      expect(find.byKey(const ValueKey('rclock-notice')), findsNothing);
      await app.close();
    });

    testWidgets('switched off and four minutes out: nothing is said', (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (radio) => radio.serverTime = nowSeconds + 240,
        before: (app) =>
            setSyncClockAfterLogin(app.store, ridge.hex, on: false),
      );
      await logIn(tester, app, 'secret');
      await app.settle();
      expect(await commands(app), isEmpty);
      expect(find.byKey(const ValueKey('rclock-notice')), findsNothing);
      await app.close();
    });

    testWidgets('no answer to the clock command is reported', (tester) async {
      final app = await open(
        tester,
        prepare: (radio) => radio
          ..serverTime = nowSeconds - 600
          // An answer to some other command.
          ..consoleReply = '00|OK',
      );
      await logIn(tester, app, 'secret');
      await app.settle();
      final tag = (await commands(app)).single.substring(0, 2);
      if (tag != '00') {
        await tester.pump(const Duration(milliseconds: 500));
        await app.settle(3);
        expect(
          find.text('No answer when setting the repeater’s clock.'),
          findsOneWidget,
        );
      }
      await app.close();
    });
  });

  group('logging back in', () {
    testWidgets('when the radio link returns, with the same password', (
      tester,
    ) async {
      final app = await open(tester);
      await logIn(tester, app, 'secret');
      expect(app.radio.logins, ['secret']);
      await app.setConnected(false);
      expect(app.radio.logins, hasLength(1));
      await app.setConnected(true);
      await tester.pump(const Duration(milliseconds: 60));
      await app.settle();
      expect(app.radio.logins, ['secret', 'secret']);
      expect(find.text('Logged in again.'), findsOneWidget);
      expect(find.text('Logged in as Admin'), findsOneWidget);
      await app.close();
    });

    testWidgets('with the new password after it was changed', (tester) async {
      final app = await open(
        tester,
        overrides: [
          fleetSecretsProvider.overrideWithValue(MemoryFleetSecrets()),
        ],
      );
      await logIn(tester, app, 'secret');
      app.radio.servers[0x42] = (
        password: 'fresh',
        status: repeaterStatusBlock(),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ServerScreen)),
      );
      await app.run(
        () =>
            container.read(onAdminPasswordChangedProvider)(ridge.hex, 'fresh'),
      );
      await app.setConnected(false);
      await app.setConnected(true);
      await tester.pump(const Duration(milliseconds: 60));
      await app.settle();
      expect(app.radio.logins, ['secret', 'fresh']);
      expect(find.text('Logged in again.'), findsOneWidget);
      await app.close();
    });

    testWidgets('two commands without an answer offer Log in again', (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (radio) => radio.consoleAnswer = (_) => null,
        overrides: [
          repeaterReplyWaitProvider.overrideWithValue(
            const Duration(milliseconds: 100),
          ),
        ],
      );
      await logIn(tester, app, 'secret');
      final doubt = find.byKey(const ValueKey('rlogin-doubt'));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ServerScreen)),
      );
      final line = container.listen(
        repeaterCommandLineProvider(ridge.hex),
        (_, _) {},
      );
      Future<void> ask() async {
        final asked = line.read()!.ask('get name');
        await app.settle(12);
        await app.run(() => asked);
      }

      await ask();
      expect(doubt, findsNothing);
      await ask();
      expect(doubt, findsOneWidget);
      // One turned down is one miss, not two, though the console shows it.
      app.radio.consoleAnswer = (c) => '${c.substring(0, 3)}OK';
      await ask();
      expect(doubt, findsNothing);
      app.radio.consoleAnswer = (c) => '${c.substring(0, 3)}Not logged in';
      await ask();
      expect(doubt, findsNothing);
      await ask();
      expect(doubt, findsOneWidget);
      line.close();
      await app.close();
    });

    testWidgets('three tries without an answer, then it stops', (tester) async {
      final app = await open(tester);
      await logIn(tester, app, 'secret');
      await app.setConnected(false);
      app.radio.servers.remove(0x42);
      await app.setConnected(true);
      expect(find.textContaining('Logging in again'), findsOneWidget);
      await waitOut(tester, app, 4);
      expect(app.radio.logins, hasLength(4));
      expect(
        find.text('Could not log in again. Log in by hand.'),
        findsOneWidget,
      );
      await waitOut(tester, app, 2);
      expect(app.radio.logins, hasLength(4), reason: 'it stopped');
      await app.close();
    });

    testWidgets('nothing is sent when nobody logged in on this page', (
      tester,
    ) async {
      final app = await open(tester);
      await app.setConnected(false);
      await app.setConnected(true);
      await waitOut(tester, app, 1);
      expect(app.radio.logins, isEmpty);
      await app.close();
    });

    testWidgets('a blank password is not sent again', (tester) async {
      final app = await open(
        tester,
        prepare: (radio) =>
            radio.servers[0x42] = (password: '', status: repeaterStatusBlock()),
      );
      await logIn(tester, app, '');
      expect(find.text('Logged in as Admin'), findsOneWidget);
      await app.setConnected(false);
      await app.setConnected(true);
      await waitOut(tester, app, 1);
      expect(app.radio.logins, ['']);
      await app.close();
    });

    testWidgets('two status checks without an answer offer Log in again', (
      tester,
    ) async {
      final app = await open(tester);
      await logIn(tester, app, 'secret');
      app.radio.servers.remove(0x42);
      await app.tap(find.text('Refresh'));
      await waitOut(tester, app, statusTries);
      expect(find.byKey(const ValueKey('rlogin-doubt')), findsNothing);
      await app.tap(find.text('Refresh'));
      await waitOut(tester, app, statusTries);
      expect(find.byKey(const ValueKey('rlogin-doubt')), findsOneWidget);

      app.radio.servers[0x42] = (
        password: 'secret',
        status: repeaterStatusBlock(),
      );
      await app.tap(find.text('Log in again'));
      expect(
        tester.widget<TextField>(passwordField).controller!.text,
        'secret',
      );
      await app.tap(go);
      expect(find.byKey(const ValueKey('rlogin-doubt')), findsNothing);
      expect(app.radio.logins, ['secret', 'secret']);
      await app.close();
    });
  });

  group('saved logins', () {
    final lake = 'cd' * 32;

    Future<ConnectedApp> openList(WidgetTester tester) =>
        open(tester, home: (_) => const SavedLoginsScreen());

    testWidgets('lists who has one, and forgets one or all', (tester) async {
      vault.entries['notoryx_rlogin_v1_${ridge.hex}'] = jsonEncode({
        'p': 'secret',
        'at': DateTime(2026, 12, 20, 9).millisecondsSinceEpoch,
      });
      vault.entries['notoryx_rlogin_v1_$lake'] = jsonEncode({
        'p': 'other',
        'at': DateTime(2026, 12, 21, 9).millisecondsSinceEpoch,
      });
      final app = await openList(tester);
      expect(find.text('Ridge Relay'), findsOneWidget);
      expect(find.text('Saved 2026-12-20'), findsOneWidget);
      expect(find.text('Not in contacts: CDCDCDCDCDCD'), findsOneWidget);
      expect(find.textContaining('secret'), findsNothing);
      expect(
        find.byTooltip('Forget the login for Ridge Relay'),
        findsOneWidget,
      );

      await app.tap(
        find.descendant(
          of: find.byKey(ValueKey('rlogin-saved-$lake')),
          matching: find.byType(IconButton),
        ),
      );
      expect(find.text('Not in contacts: CDCDCDCDCDCD'), findsNothing);
      expect(vault.entries.keys, ['notoryx_rlogin_v1_${ridge.hex}']);

      final forgetAll = find.byKey(const ValueKey('rlogin-forget-all'));
      await app.tap(forgetAll);
      expect(find.text('Forget all saved logins?'), findsOneWidget);
      await app.tap(find.text('Cancel'));
      expect(vault.entries, hasLength(1));
      await app.tap(forgetAll);
      await app.tap(find.widgetWithText(FilledButton, 'Forget all'));
      expect(vault.entries, isEmpty);
      expect(find.textContaining('No saved logins'), findsOneWidget);
      expect(find.text('Forget all'), findsNothing);
      await app.close();
    });

    testWidgets('has the fleet page’s passwords, and forgets them', (
      tester,
    ) async {
      final fleet = MemoryFleetSecrets()..saved[lake] = 'other';
      final app = await open(
        tester,
        home: (_) => const SavedLoginsScreen(),
        overrides: [fleetSecretsProvider.overrideWithValue(fleet)],
        before: (app) async {
          await FleetStore(app.store).add(lake, name: 'Lake Relay');
        },
      );
      expect(find.text('Lake Relay'), findsOneWidget);
      expect(find.text('Used on the page “My repeaters”'), findsOneWidget);
      await app.tap(find.byKey(const ValueKey('rlogin-forget-all')));
      await app.tap(find.widgetWithText(FilledButton, 'Forget all'));
      expect(fleet.saved, isEmpty);
      expect(find.textContaining('No saved logins'), findsOneWidget);
      await app.close();
    });

    test('Tools lists it with privacy', () {
      final entry = allTools.singleWhere((e) => e.id == 'saved-logins');
      expect(entry.section, ToolSection.privacy);
      expect(entry.needsRadio, isFalse);
    });
  });

  group('report card', () {
    Future<void> seed(ConnectedApp app) async {
      Future<void> keep(DateTime at, int battery, int upTime) =>
          keepServerCheck(
            app.store,
            app.radioKey,
            ridge.hex,
            ServerStatus.parse(
              repeaterStatusBlock(battery: battery, upTime: upTime),
            )!,
            at,
          );
      await keep(now.subtract(const Duration(days: 14)), 4200, 5000);
      await keep(now.subtract(const Duration(days: 7)), 3900, 600000);
      await keep(now.subtract(const Duration(hours: 1)), 4000, 300);
      await keepNeighboursSeen(app.store, app.radioKey, ridge.hex, [
        (prefix: 'aa', secondsAgo: 60),
      ], now.subtract(const Duration(days: 1)));
      await keepNeighboursSeen(app.store, app.radioKey, ridge.hex, [
        (prefix: 'bb', secondsAgo: 0),
      ], now.subtract(const Duration(days: 10)));
    }

    String valueOf(WidgetTester tester, String label) {
      final row = find.ancestor(
        of: find.text(label),
        matching: find.byType(Row),
      );
      return tester
          .widget<Text>(
            find.descendant(of: row.first, matching: find.byType(Text)).last,
          )
          .data!;
    }

    testWidgets('sums up what is kept on the phone', (tester) async {
      final app = await open(tester, before: seed);
      await app.scrollTo(find.text('Report card'));
      await app.scrollTo(find.text('Not heard in the last 7 days'));
      expect(valueOf(tester, 'Status checks'), '3');
      expect(valueOf(tester, 'Days covered'), '14');
      expect(valueOf(tester, 'Restarts seen'), '1');
      expect(valueOf(tester, 'Longest time up'), '6 d 22 h');
      expect(valueOf(tester, 'Battery now'), '4.00 V');
      expect(valueOf(tester, 'Lowest battery'), '3.90 V');
      expect(valueOf(tester, 'Battery change per week'), '-0.10 V');
      expect(valueOf(tester, 'Average noise floor'), '-110 dBm');
      expect(valueOf(tester, 'Worst noise floor'), '-110 dBm');
      expect(valueOf(tester, 'New errors'), '0');
      expect(valueOf(tester, 'Neighbors heard'), '2');
      expect(valueOf(tester, 'New in the last 7 days'), '1');
      expect(valueOf(tester, 'Not heard in the last 7 days'), '1');
      await app.close();
    });

    testWidgets('starts empty and fills after a status check', (tester) async {
      final app = await open(tester);
      await app.scrollTo(find.text('Report card'));
      await tester.pump();
      expect(find.textContaining('No status checks kept yet'), findsOneWidget);
      expect(find.text('Export CSV'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Get status'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await app.tap(find.text('Get status'));
      await app.scrollTo(find.text('Status checks'));
      expect(valueOf(tester, 'Status checks'), '1');
      await app.close();
    });

    testWidgets('exports the checks as CSV', (tester) async {
      String? savedName;
      Uint8List? savedBytes;
      var works = true;
      final app = await open(
        tester,
        before: seed,
        overrides: [
          reportFileSaverProvider.overrideWithValue((name, bytes) async {
            savedName = name;
            savedBytes = bytes;
            return works;
          }),
        ],
      );
      await app.scrollTo(find.text('Export CSV'));
      await app.tap(find.text('Export CSV'));
      expect(savedName, 'Ridge-Relay-checks.csv');
      final lines = const LineSplitter().convert(utf8.decode(savedBytes!));
      expect(lines, hasLength(4));
      expect(lines.first, startsWith('time_utc,battery_v'));
      expect(
        lines[1],
        startsWith('2026-12-16T12:00:00.000Z,4.200,-85,6.50,-110,0,5000'),
      );
      expect(find.text('Checks saved.'), findsOneWidget);

      works = false;
      await tester.pump(const Duration(seconds: 5));
      await app.settle(2);
      await app.tap(find.text('Export CSV'));
      expect(find.text('Nothing was saved.'), findsOneWidget);
      await app.close();
    });

    testWidgets('repeats the check while switched on, off by default', (
      tester,
    ) async {
      final app = await open(
        tester,
        overrides: [
          reportRepeatEveryProvider.overrideWithValue(
            const Duration(seconds: 30),
          ),
        ],
      );
      Future<int> kept() async => (await app.run(
        () => loadServerChecks(app.store, app.radioKey, ridge.hex),
      )).length;
      final toggle = find.byKey(const ValueKey('rcard-repeat'));
      // Half a minute in small steps, so an answer never waits on the clock.
      Future<void> halfMinute() async {
        for (var i = 0; i < 31; i++) {
          await tester.pump(const Duration(seconds: 1));
          await app.settle(1);
        }
      }

      await app.scrollTo(toggle);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await halfMinute();
      expect(await kept(), 0);

      await app.tap(toggle);
      await halfMinute();
      expect(await kept(), 1);
      await halfMinute();
      expect(await kept(), 2);

      await app.scrollTo(toggle);
      await app.tap(toggle);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await halfMinute();
      expect(await kept(), 2);
      await app.close();
    });
  });

  // Long words, a narrow phone and large text together.
  for (final language in ['de', 'pl', 'ja']) {
    testWidgets('the login dialog and saved logins fit in $language', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      vault.entries['notoryx_rlogin_v1_${ridge.hex}'] = jsonEncode({
        'p': 'secret',
        'at': 5,
      });
      final app = await ConnectedApp.open(
        tester,
        locale: Locale(language),
        textScale: 1.6,
        overrides: [loginVaultProvider.overrideWithValue(vault)],
        home: (_) => const SavedLoginsScreen(),
      );
      expect(tester.takeException(), isNull);
      await app.close();

      final page = await open(tester, locale: Locale(language), textScale: 1.6);
      await page.tap(openLogin);
      expect(find.byKey(const ValueKey('rlogin-flood')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await page.close();
    });
  }
}
