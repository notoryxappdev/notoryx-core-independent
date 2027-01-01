import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/repeater_command_line.dart';
import 'package:notoryx_core/app/repeater_logins.dart';
import 'package:notoryx_core/app/repeater_report.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/server_history.dart';
import 'package:notoryx_core/app/status_check.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/server_screen.dart';

import '../support/connected_app.dart';
import '../support/memory_login_vault.dart';
import '../support/radio_frames.dart';

class _Covered extends CoverMode {
  @override
  bool build() => true;
}

void main() {
  final ridge = PublicKey(List.filled(32, 0x42));
  final now = DateTime.utc(2027, 1, 1, 12);

  Future<ConnectedApp> open(
    WidgetTester tester, {
    NodeType type = NodeType.repeater,
    Future<void> Function(ConnectedApp app)? before,
    List<Override> overrides = const [],
    Locale locale = const Locale('en'),
    double textScale = 1,
    bool lessMotion = false,
    bool answers = true,
  }) => ConnectedApp.open(
    tester,
    clock: () => now,
    locale: locale,
    textScale: textScale,
    overrides: [
      loginVaultProvider.overrideWithValue(MemoryLoginVault()),
      loginExtraWaitProvider.overrideWithValue(Duration.zero),
      repeaterReplyWaitProvider.overrideWithValue(
        const Duration(milliseconds: 200),
      ),
      ...overrides,
    ],
    prepare: (radio) {
      radio
        ..serverTime = now.millisecondsSinceEpoch ~/ 1000
        ..servers[0x42] = (
          password: 'secret',
          status: answers ? repeaterStatusBlock() : const [],
        )
        ..contacts.add(contactFrame('Ridge Relay', keyByte: 0x42, type: type))
        ..answers[(0x42, NodeRequestType.neighbours)] = (_) => const [
          0,
          0,
          0,
          0,
        ];
    },
    before: (app) async {
      await app.sync.setRoute(ridge, const [], hashBytes: 1);
      await before?.call(app);
    },
    home: (_) => Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: lessMotion),
        child: ServerScreen(
          node: (
            publicKey: ridge.hex,
            name: 'Ridge Relay',
            type: type,
            latitude: null,
            longitude: null,
            lastAdvert: 0,
            isContact: true,
            favourite: false,
            outPathLength: 0,
          ),
        ),
      ),
    ),
  );

  Finder key(String name) => find.byKey(ValueKey(name));

  Future<void> logIn(WidgetTester tester, ConnectedApp app) async {
    await app.tap(key('rlogin-open'));
    await tester.enterText(key('rlogin-password'), 'secret');
    await app.tap(key('rlogin-go'));
    await app.settle();
  }

  int asked(ConnectedApp app) => app.radio.link.sent
      .where((f) => f[0] == CommandCode.sendStatusRequest)
      .length;

  Finder under(String name, String text) =>
      find.descendant(of: key(name), matching: find.text(text));

  Future<void> pull(WidgetTester tester, ConnectedApp app) async {
    Scrollable.of(tester.element(key('uipg-sections'))).position.jumpTo(0);
    await app.settle(2);
    await tester.fling(
      find.byType(SingleChildScrollView).first,
      const Offset(0, 400),
      1000,
    );
    await app.settle(20);
  }

  testWidgets('the status comes by itself after a login, once', (tester) async {
    final app = await open(tester);
    expect(asked(app), 0);
    expect(under('uipg-last-check', 'Never'), findsOneWidget);
    await logIn(tester, app);
    expect(asked(app), 1);
    expect(under('uipg-battery', '4.10 V'), findsOneWidget);
    expect(under('uipg-last-check', 'just now'), findsOneWidget);
    expect(find.text('1 d 1 h'), findsWidgets);
    await app.tap(find.text('Log out'));
    // This radio never says it logged out.
    await tester.pump(const Duration(seconds: 6));
    await app.settle();
    await logIn(tester, app);
    expect(asked(app), 1);
    await app.close();
  });

  testWidgets('not by itself during an SOS, but when asked', (tester) async {
    final app = await open(
      tester,
      before: (app) => app.store.saveSetting(
        sosSinceSetting,
        '${now.millisecondsSinceEpoch}',
      ),
    );
    await logIn(tester, app);
    expect(asked(app), 0);
    await app.tap(find.text('Get status'));
    expect(asked(app), 1);
    await app.close();
  });

  testWidgets('not by itself under the cover, and nothing kept shows', (
    tester,
  ) async {
    final app = await open(
      tester,
      overrides: [coverModeProvider.overrideWith(_Covered.new)],
    );
    await logIn(tester, app);
    expect(asked(app), 0);
    expect(key('uipg-last-check'), findsNothing);
    await app.close();
  });

  testWidgets('shows the route, the try and the time, then why not', (
    tester,
  ) async {
    final app = await open(tester);
    app.radio.servers.remove(0x42);
    await tester.tap(find.text('Get status'));
    await app.settle(3);
    expect(find.text('Direct · Attempt 1 of 3 · Waiting up to 2 s'), findsOne);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await app.settle(3);
    expect(find.textContaining('Attempt 2 of 3'), findsOneWidget);
    for (var i = 0; i < 2; i++) {
      await tester.pump(const Duration(seconds: 2));
      await app.settle(3);
    }
    expect(asked(app), statusTries);
    expect(key('uipg-progress'), findsNothing);
    expect(key('uipg-trouble'), findsOneWidget);
    await app.close();
  });

  testWidgets('a repeating check asks a silent repeater once a round', (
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
    app.radio.servers.remove(0x42);
    await app.tap(key('rcard-repeat'));
    Future<void> seconds(int count) async {
      for (var i = 0; i < count; i++) {
        await tester.pump(const Duration(seconds: 1));
        await app.settle(1);
      }
    }

    for (var round = 1; round <= 2; round++) {
      // Long enough for the round to begin and for three tries.
      await seconds(round == 1 ? 40 : 28);
      expect(asked(app), round);
      expect(key('uipg-progress'), findsNothing);
      expect(key('uipg-trouble'), findsOneWidget);
    }
    // The button still tries as often as before.
    await app.tap(key('rcard-repeat'));
    await app.tap(find.text('Get status'));
    await seconds(10);
    expect(asked(app), 2 + statusTries);
    await app.close();
  });

  testWidgets('with less motion there are words and no bar', (tester) async {
    final app = await open(tester, lessMotion: true);
    app.radio.servers.remove(0x42);
    await tester.tap(find.text('Get status'));
    await app.settle(3);
    expect(key('uipg-progress'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await app.settle(3);
    await tester.pump(const Duration(seconds: 2));
    await app.settle(3);
    await tester.pump(const Duration(seconds: 2));
    await app.settle(3);
    await app.close();
  });

  testWidgets('pulling down asks for what shows', (tester) async {
    final app = await open(tester);
    await logIn(tester, app);
    await pull(tester, app);
    expect(asked(app), 2);
    await app.tap(key('uipg-neighbours'));
    final before = app.radio.requests.length;
    await pull(tester, app);
    expect(asked(app), 2);
    final after = app.radio.requests.length;
    expect(after, greaterThan(before));
    // Looking at another section and coming back keeps the list.
    await app.tap(key('uipg-more'));
    await app.tap(key('uipg-neighbours'));
    expect(find.textContaining('heard any neighbors'), findsOneWidget);
    expect(app.radio.requests, hasLength(after));
    await app.close();
  });

  testWidgets('every section says what a login would bring', (tester) async {
    final app = await open(tester);
    await app.tap(key('uipg-neighbours'));
    expect(find.textContaining('Log in to see which'), findsOneWidget);
    await app.tap(key('uipg-settings'));
    expect(key('rclock-switch'), findsOneWidget);
    expect(find.textContaining('change its settings'), findsOneWidget);
    await app.tap(key('uipg-commands'));
    expect(find.textContaining('use the command line'), findsOneWidget);
    await app.tap(key('uipg-more'));
    for (final text in ['Ping', 'Antenna hunt', 'Telemetry']) {
      expect(find.text(text), findsOneWidget);
    }
    await app.close();
  });

  testWidgets('a room has no neighbours, and its posts are at the top', (
    tester,
  ) async {
    final app = await open(tester, type: NodeType.room);
    expect(key('uipg-neighbours'), findsNothing);
    expect(find.text('Open the room'), findsOneWidget);
    await app.close();
  });

  testWidgets('what was checked on an earlier visit shows at once', (
    tester,
  ) async {
    final app = await open(
      tester,
      before: (app) => keepServerCheck(
        app.store,
        app.radioKey,
        ridge.hex,
        ServerStatus.parse(repeaterStatusBlock(battery: 3900))!,
        now.subtract(const Duration(hours: 3)),
      ),
    );
    expect(under('uipg-battery', '3.90 V'), findsOneWidget);
    expect(under('uipg-last-check', '3 h ago'), findsOneWidget);
    expect(asked(app), 0);
    await app.close();
  });

  for (final (language, size) in [
    ('de', const Size(360, 740)),
    ('pl', const Size(360, 740)),
    ('ja', const Size(740, 360)),
  ]) {
    testWidgets('every section fits $size with large text in $language', (
      tester,
    ) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await open(tester, locale: Locale(language), textScale: 2);
      await logIn(tester, app);
      for (final section in ServerSection.values) {
        await app.tap(key('uipg-${section.name}'));
        expect(tester.takeException(), isNull, reason: section.name);
      }
      await app.close();
    });
  }
}
