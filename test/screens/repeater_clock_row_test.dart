import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/mesh_alerts.dart';
import 'package:notoryx_core/app/repeater_command_line.dart';
import 'package:notoryx_core/app/repeater_logins.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/server_screen.dart';

import '../support/connected_app.dart';
import '../support/memory_login_vault.dart';
import '../support/radio_frames.dart';

/// Logged in before the page opens, with [role].
class _Roles extends ServerRoles {
  _Roles(this.key, this.role);

  final String key;
  final ServerRole role;

  @override
  Map<String, ServerRole> build() => {key: role};
}

class _Covered extends CoverMode {
  @override
  bool build() => true;
}

class _Updating extends UpdatingFirmware {
  @override
  bool build() => true;
}

void main() {
  final ridge = PublicKey(List.filled(32, 0x42));
  // Noon wherever the test runs, so the day shown is the same.
  final start = DateTime(2027, 1, 1, 12);

  late DateTime now;
  setUp(() => now = start);

  String said(DateTime local) {
    final t = local.toUtc();
    String two(int n) => '$n'.padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)} - ${t.day}/${t.month}/${t.year} '
        'UTC';
  }

  Future<ConnectedApp> open(
    WidgetTester tester, {
    ServerRole role = ServerRole.admin,
    String? Function(String command)? answer,
    List<Override> overrides = const [],
    Future<void> Function(ConnectedApp app)? before,
    double textScale = 1,
    Locale locale = const Locale('en'),
    Size size = const Size(800, 2400),
  }) {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return ConnectedApp.open(
      tester,
      clock: () => now,
      textScale: textScale,
      locale: locale,
      overrides: [
        loginVaultProvider.overrideWithValue(MemoryLoginVault()),
        repeaterReplyWaitProvider.overrideWithValue(
          const Duration(milliseconds: 300),
        ),
        clockReplyWaitProvider.overrideWithValue(
          const Duration(milliseconds: 300),
        ),
        serverRolesProvider.overrideWith(() => _Roles(ridge.hex, role)),
        ...overrides,
      ],
      before: before,
      prepare: (radio) => radio
        ..servers[0x42] = (password: 'secret', status: repeaterStatusBlock())
        ..contacts.add(
          contactFrame('Ridge Relay', keyByte: 0x42, type: NodeType.repeater),
        )
        ..consoleAnswer = (command) {
          final text = (answer ?? (_) => said(now))(command.substring(3));
          return text == null ? null : '${command.substring(0, 3)}$text';
        },
      home: (_) => ServerScreen(
        node: (
          publicKey: ridge.hex,
          name: 'Ridge Relay',
          type: NodeType.repeater,
          latitude: null,
          longitude: null,
          lastAdvert: 0,
          isContact: true,
          favourite: false,
          outPathLength: 0,
        ),
      ),
    );
  }

  String shown(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey('tclk-time'))).data!;

  List<String> asked(ConnectedApp app) => [
    for (final c in app.radio.consoleCommands) c.substring(3),
  ];

  testWidgets('asks once on opening, and then counts along', (tester) async {
    final app = await open(tester);
    await app.settle();
    expect(asked(app), ['clock']);
    expect(shown(tester), '12:00 PM');
    expect(find.byKey(const ValueKey('tclk-off')), findsNothing);
    now = now.add(const Duration(minutes: 5));
    await tester.pump(const Duration(seconds: 61));
    expect(shown(tester), '12:05 PM');
    expect(asked(app), ['clock']);
    await app.close();
  });

  testWidgets('says how far it is off, and an admin can set it', (
    tester,
  ) async {
    final app = await open(
      tester,
      answer: (command) => command == 'clock'
          ? said(start.subtract(const Duration(hours: 2)))
          : 'OK - clock set',
    );
    await app.settle();
    expect(shown(tester), '10:00 AM');
    expect(find.text('Behind by 2 h 0 min'), findsNothing);
    expect(find.textContaining('Behind by 1 h 59 min'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('tclk-sync')));
    await app.settle();
    expect(asked(app).last, startsWith('time '));
    expect(shown(tester), '12:00 PM');
    expect(find.byKey(const ValueKey('tclk-off')), findsNothing);
    await app.close();
  });

  testWidgets('no answer: not known, with a button to ask', (tester) async {
    String? reply;
    final app = await open(tester, answer: (_) => reply);
    await tester.pump(const Duration(milliseconds: 400));
    await app.settle();
    expect(shown(tester), 'Not known');
    expect(asked(app), ['clock']);
    reply = said(start);
    await app.tap(find.byKey(const ValueKey('tclk-ask')));
    await app.settle();
    expect(shown(tester), '12:00 PM');
    await app.close();
  });

  testWidgets('a guest sends nothing and gets no buttons', (tester) async {
    final app = await open(tester, role: ServerRole.guest);
    expect(asked(app), isEmpty);
    expect(shown(tester), 'Not known');
    expect(find.byKey(const ValueKey('tclk-ask')), findsNothing);
    await app.close();
  });

  testWidgets('nothing is sent or shown under the cover', (tester) async {
    final app = await open(
      tester,
      overrides: [coverModeProvider.overrideWith(_Covered.new)],
    );
    expect(asked(app), isEmpty);
    expect(find.byKey(const ValueKey('tclk-time')), findsNothing);
    await app.close();
  });

  testWidgets('nothing is asked during a firmware update', (tester) async {
    final app = await open(
      tester,
      overrides: [updatingFirmwareProvider.overrideWith(_Updating.new)],
    );
    expect(asked(app), isEmpty);
    await app.close();
  });

  testWidgets('nothing is asked during an SOS', (tester) async {
    final app = await open(
      tester,
      before: (app) => app.store.saveSetting(
        sosSinceSetting,
        '${now.millisecondsSinceEpoch}',
      ),
    );
    expect(asked(app), isEmpty);
    await app.close();
  });

  testWidgets('the login notice goes when the console sets the clock', (
    tester,
  ) async {
    final app = await open(
      tester,
      answer: (command) => command == 'clock'
          ? said(start.subtract(const Duration(hours: 2)))
          : 'OK - clock set',
      before: (app) => setSyncClockAfterLogin(app.store, ridge.hex, on: false),
    );
    await app.settle();
    expect(find.byKey(const ValueKey('rclock-notice')), findsOneWidget);
    // Not awaited: a write can wait for ever behind what the page reads.
    await tester.runAsync(() async {
      unawaited(
        app.sync.sendCommand(
          ridge,
          'AB|time ${now.millisecondsSinceEpoch ~/ 1000}',
          now: now,
        ),
      );
    });
    await app.settle();
    expect(find.byKey(const ValueKey('rclock-notice')), findsNothing);
    await app.close();
  });

  testWidgets('fits a narrow phone with large text in German', (tester) async {
    final app = await open(
      tester,
      size: const Size(360, 740),
      textScale: 2,
      locale: const Locale('de'),
      answer: (_) => '20:50 - 15/5/2024 UTC',
    );
    await app.settle();
    await app.scrollTo(find.byKey(const ValueKey('tclk-sync')));
    expect(tester.takeException(), isNull);
    await app.close();
  });
}
