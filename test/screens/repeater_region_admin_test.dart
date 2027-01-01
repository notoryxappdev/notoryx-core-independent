// The region switches on a repeater's page and the region setup page,
// against a scripted repeater command line.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/repeater_command_line.dart';
import 'package:notoryx_core/app/repeater_settings_form.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/region_setup_screen.dart';
import 'package:notoryx_core/screens/repeater_region_switches_card.dart';
import 'package:notoryx_core/screens/server_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_repeater.dart';
import '../support/radio_frames.dart';

void main() {
  final ridge = PublicKey(List.filled(32, 0x42));
  late FakeRepeater repeater;
  const tree = '*\n usa F\n  ny^ F\n  ct\n canada F';

  setUp(() => repeater = FakeRepeater());

  Future<ConnectedApp> open(
    WidgetTester tester, {
    required Widget Function(ConnectedApp app) home,
    Locale locale = const Locale('en'),
    double textScale = 1,
    Duration wait = const Duration(seconds: 8),
  }) async {
    tester.view.physicalSize = const Size(1200, 5000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    return ConnectedApp.open(
      tester,
      locale: locale,
      textScale: textScale,
      home: home,
      prepare: (radio) {
        radio.contacts.add(
          contactFrame(
            'Ridge Relay',
            keyByte: 0x42,
            type: NodeType.repeater,
            lastModified: 11,
          ),
        );
        radio.consoleAnswer = repeater.answer;
      },
      overrides: [
        repeaterReplyWaitProvider.overrideWithValue(wait),
        repeaterSaveGapProvider.overrideWithValue(Duration.zero),
      ],
    );
  }

  Widget card(ConnectedApp _) => Scaffold(
    body: SingleChildScrollView(
      child: RepeaterRegionSwitchesCard(publicKey: ridge.hex),
    ),
  );

  /// Lets the radio work until [done] says so.
  Future<void> until(ConnectedApp app, bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await app.settle(3);
    }
    expect(done(), isTrue, reason: 'never got there');
  }

  bool idle(WidgetTester tester, String key) =>
      find.byKey(ValueKey(key)).evaluate().isNotEmpty &&
      find.byType(LinearProgressIndicator).evaluate().isEmpty;

  Future<void> read(WidgetTester tester, ConnectedApp app) async {
    await tester.tap(find.byKey(const ValueKey('region-admin-read')));
    await app.settle(2);
    await until(app, () => idle(tester, 'region-admin-read'));
  }

  bool on(WidgetTester tester, String name) => tester
      .widget<SwitchListTile>(find.byKey(ValueKey('region-switch-$name')))
      .value;

  Future<void> flip(WidgetTester tester, ConnectedApp app, String name) async {
    await tester.tap(find.byKey(ValueKey('region-switch-$name')));
    await app.settle(1);
  }

  Future<void> apply(WidgetTester tester, ConnectedApp app) async {
    await tester.tap(find.byKey(const ValueKey('region-admin-apply')));
    await app.settle(2);
  }

  IconData lineIcon(WidgetTester tester, String command) => tester
      .widget<Icon>(
        find.descendant(
          of: find.byKey(ValueKey('command-line-$command')),
          matching: find.byType(Icon),
        ),
      )
      .icon!;

  group('switches', () {
    testWidgets('nothing is sent until the list is read', (tester) async {
      final app = await open(tester, home: card);
      expect(find.text('Regions on this repeater'), findsOneWidget);
      expect(find.byKey(const ValueKey('region-admin-apply')), findsNothing);
      expect(repeater.commands, isEmpty);
      await app.close();
    });

    testWidgets('reading shows each region with its switch', (tester) async {
      repeater.answers['region'] = tree;
      final app = await open(tester, home: card);
      await read(tester, app);
      expect(repeater.commands, ['region']);
      expect(on(tester, '*'), isFalse);
      expect(on(tester, 'usa'), isTrue);
      expect(on(tester, 'ny'), isTrue);
      expect(on(tester, 'ct'), isFalse);
      expect(on(tester, 'canada'), isTrue);
      expect(find.text('Posts with no region (*)'), findsOneWidget);
      expect(find.text('Home region'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('region-admin-incomplete')),
        findsNothing,
      );
      // Nothing moved yet, so there is nothing to apply.
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('region-admin-apply')),
            )
            .onPressed,
        isNull,
      );
      await app.close();
    });

    testWidgets('apply sends only the switches that moved, then saves', (
      tester,
    ) async {
      repeater.answers.addAll({
        'region': tree,
        'region allowf ct': 'OK',
        'region denyf canada': 'OK',
        'region save': 'OK',
      });
      final app = await open(tester, home: card);
      await read(tester, app);
      repeater.commands.clear();
      await flip(tester, app, 'ct');
      await flip(tester, app, 'canada');
      // Moved and moved back: not a change.
      await flip(tester, app, 'usa');
      await flip(tester, app, 'usa');
      await apply(tester, app);
      await until(app, () => idle(tester, 'command-line-region save'));
      expect(repeater.commands, [
        'region allowf ct',
        'region denyf canada',
        'region save',
      ]);
      expect(lineIcon(tester, 'region save'), Icons.check_circle_outline);
      expect(
        find.byKey(const ValueKey('region-admin-save-failed')),
        findsNothing,
      );
      expect(on(tester, 'ct'), isTrue);
      expect(on(tester, 'canada'), isFalse);
      // What was applied is now the starting point.
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('region-admin-apply')),
            )
            .onPressed,
        isNull,
      );
      await app.close();
    });

    testWidgets('stops at the first failure, still saves, and shows why', (
      tester,
    ) async {
      repeater.answers.addAll({
        'region': tree,
        'region allowf ct': 'OK',
        'region denyf usa': 'Err - unknown region',
        'region save': 'OK',
      });
      final app = await open(tester, home: card);
      await read(tester, app);
      repeater.commands.clear();
      await flip(tester, app, 'usa');
      await flip(tester, app, 'ct');
      await flip(tester, app, 'canada');
      await apply(tester, app);
      await until(app, () => idle(tester, 'command-line-region save'));
      expect(repeater.commands, [
        'region allowf ct',
        'region denyf usa',
        'region save',
      ]);
      expect(lineIcon(tester, 'region allowf ct'), Icons.check_circle_outline);
      expect(lineIcon(tester, 'region denyf usa'), Icons.cancel_outlined);
      expect(find.byKey(const ValueKey('region-held-back')), findsNothing);
      expect(find.text('Err - unknown region'), findsOneWidget);
      expect(lineIcon(tester, 'region denyf canada'), Icons.remove);
      expect(find.text('Not sent'), findsOneWidget);
      // The two that did not go through are still waiting to be applied.
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('region-admin-apply')),
            )
            .onPressed,
        isNotNull,
      );
      await app.close();
    });

    testWidgets('a region that cannot be allowed leaves the rest alone', (
      tester,
    ) async {
      repeater.answers.addAll({
        'region': '* F\n nc',
        'region allowf nc': 'Err - unknown region',
        'region denyf *': 'OK',
        'region save': 'OK',
      });
      final app = await open(tester, home: card);
      await read(tester, app);
      repeater.commands.clear();
      await flip(tester, app, '*');
      await flip(tester, app, 'nc');
      await apply(tester, app);
      await tester.tap(find.byKey(const ValueKey('region-star-off-confirm')));
      await app.settle(2);
      await until(app, () => idle(tester, 'region-held-back'));
      expect(repeater.commands, ['region allowf nc']);
      expect(find.textContaining('so nothing was saved'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('region-admin-save-failed')),
        findsNothing,
      );
      await app.close();
    });

    testWidgets('a save that fails warns that a restart loses the change', (
      tester,
    ) async {
      repeater.answers.addAll({
        'region': tree,
        'region allowf ct': 'OK',
        'region save': 'Err - write failed',
      });
      final app = await open(tester, home: card);
      await read(tester, app);
      await flip(tester, app, 'ct');
      await apply(tester, app);
      await until(app, () => idle(tester, 'command-line-region save'));
      expect(
        find.byKey(const ValueKey('region-admin-save-failed')),
        findsOneWidget,
      );
      expect(
        find.textContaining('will be lost when it restarts'),
        findsOneWidget,
      );
      await app.close();
    });

    testWidgets('turning off posts with no region asks first', (tester) async {
      repeater.answers.addAll({
        'region': '* F\n usa F',
        'region denyf *': 'OK',
        'region save': 'OK',
      });
      final app = await open(tester, home: card);
      await read(tester, app);
      repeater.commands.clear();
      await flip(tester, app, '*');
      await apply(tester, app);
      expect(find.text('Stop posts with no region?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await app.settle(2);
      expect(repeater.commands, isEmpty);

      await apply(tester, app);
      await tester.tap(find.byKey(const ValueKey('region-star-off-confirm')));
      await app.settle(2);
      await until(app, () => idle(tester, 'command-line-region save'));
      expect(repeater.commands, ['region denyf *', 'region save']);
      await app.close();
    });

    testWidgets('turning posts with no region back on needs no warning', (
      tester,
    ) async {
      repeater.answers.addAll({
        'region': tree,
        'region allowf *': 'OK',
        'region save': 'OK',
      });
      final app = await open(tester, home: card);
      await read(tester, app);
      repeater.commands.clear();
      await flip(tester, app, '*');
      await apply(tester, app);
      await until(app, () => idle(tester, 'command-line-region save'));
      expect(find.text('Stop posts with no region?'), findsNothing);
      expect(repeater.commands, ['region allowf *', 'region save']);
      await app.close();
    });

    testWidgets('a long list is put together from three answers', (
      tester,
    ) async {
      final names = [
        for (var i = 0; i < 17; i++) 'region${i.toString().padLeft(2, '0')}',
      ];
      repeater.answers.addAll({
        'region': [
          '*',
          for (final n in names) ' $n F',
        ].join('\n').substring(0, 143),
        'region list allowed': 'region00,region16',
        'region list denied': '*,region01',
      });
      final app = await open(tester, home: card);
      await read(tester, app);
      expect(repeater.commands, [
        'region',
        'region list allowed',
        'region list denied',
      ]);
      expect(on(tester, 'region16'), isTrue);
      expect(on(tester, 'region01'), isFalse);
      expect(
        find.byKey(const ValueKey('region-admin-incomplete')),
        findsNothing,
      );
      await app.close();
    });

    testWidgets('says so when the list may be incomplete', (tester) async {
      repeater.answers.addAll({
        'region': [
          '*',
          for (var i = 0; i < 17; i++)
            ' region${i.toString().padLeft(2, '0')} F',
        ].join('\n').substring(0, 143),
        'region list allowed': 'region00',
        // The denied list never comes: this repeater does not know it.
        'region list denied': 'Unknown command',
      });
      final app = await open(tester, home: card);
      await read(tester, app);
      expect(
        find.byKey(const ValueKey('region-admin-incomplete')),
        findsOneWidget,
      );
      await app.close();
    });

    testWidgets('a repeater that does not know the command is reported', (
      tester,
    ) async {
      final app = await open(tester, home: card);
      await read(tester, app);
      expect(
        find.text(
          'The repeater did not send a region list. It said: Unknown command',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('region-admin-apply')), findsNothing);
      await app.close();
    });

    testWidgets('fits at large text in Polish', (tester) async {
      repeater.answers['region'] = tree;
      final app = await open(
        tester,
        home: card,
        locale: const Locale('pl'),
        textScale: 2,
      );
      await read(tester, app);
      expect(tester.takeException(), isNull);
      await app.close();
    });
  });

  group('on the repeater page', () {
    Future<ConnectedApp> page(
      WidgetTester tester, {
      required bool admin,
    }) async {
      final app = await open(
        tester,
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
      if (admin) {
        ProviderScope.containerOf(tester.element(find.byType(ServerScreen)))
            .read(serverRolesProvider.notifier)
            .set(ridge.hex, ServerRole.admin);
        await app.settle(2);
      }
      await app.tap(find.byKey(const ValueKey('uipg-settings')));
      return app;
    }

    testWidgets('an admin gets the region switches and the setup page', (
      tester,
    ) async {
      final app = await page(tester, admin: true);
      expect(find.byType(RepeaterRegionSwitchesCard), findsOneWidget);
      await app.tap(find.text('Region setup'));
      expect(find.byType(RegionSetupScreen), findsOneWidget);
      expect(repeater.commands, isEmpty);
      await app.close();
    });

    testWidgets('nobody else sees the switches', (tester) async {
      final app = await page(tester, admin: false);
      expect(find.byType(RepeaterRegionSwitchesCard), findsNothing);
      await app.close();
    });
  });

  group('region setup', () {
    Widget setup(ConnectedApp _) => RegionSetupScreen(publicKey: ridge.hex);

    Future<void> ownList(WidgetTester tester, ConnectedApp app) async {
      await tester.tap(find.text('United States'));
      await app.settle(2);
      await tester.tap(find.text('My own list').last);
      await app.settle(2);
    }

    Future<void> send(WidgetTester tester, ConnectedApp app) async {
      await tester.tap(find.byKey(const ValueKey('region-setup-send')));
      await app.settle(2);
    }

    bool finished(WidgetTester tester) =>
        find.text('Send to repeater').evaluate().isNotEmpty;

    testWidgets('a chain goes out broadest first, with a tick on each line', (
      tester,
    ) async {
      repeater.answers.addAll({
        'region put usa': 'OK',
        'region put ny usa': 'OK',
        'region put nyc ny': 'OK',
        'region allowf usa': 'OK',
        'region allowf ny': 'OK',
        'region allowf nyc': 'OK',
        'region save': 'OK - saved',
      });
      final app = await open(tester, home: setup);
      await ownList(tester, app);
      await tester.enterText(
        find.byKey(const ValueKey('region-setup-chain')),
        'usa, ny, nyc',
      );
      await app.settle(1);
      await tester.tap(find.byKey(const ValueKey('region-setup-allow')));
      await app.settle(1);
      // The commands are shown before anything is sent.
      expect(find.text('region put nyc ny'), findsOneWidget);
      expect(repeater.commands, isEmpty);

      await send(tester, app);
      await until(app, () => finished(tester));
      expect(repeater.commands, [
        'region put usa',
        'region put ny usa',
        'region put nyc ny',
        'region allowf usa',
        'region allowf ny',
        'region allowf nyc',
        'region save',
      ]);
      for (final c in repeater.commands) {
        expect(lineIcon(tester, c), Icons.check_circle_outline, reason: c);
      }
      expect(find.text('OK - saved'), findsOneWidget);
      expect(find.text('The repeater accepted every command.'), findsOneWidget);
      await app.close();
    });

    testWidgets('an error reply is a cross with the reply, never a success', (
      tester,
    ) async {
      repeater.answers.addAll({
        'region put usa': 'OK',
        'region put ny usa': 'Err - table full',
        'region save': 'OK',
      });
      final app = await open(tester, home: setup);
      await ownList(tester, app);
      await tester.enterText(
        find.byKey(const ValueKey('region-setup-chain')),
        'usa ny',
      );
      await app.settle(1);
      await send(tester, app);
      await until(app, () => finished(tester));
      expect(lineIcon(tester, 'region put usa'), Icons.check_circle_outline);
      expect(lineIcon(tester, 'region put ny usa'), Icons.cancel_outlined);
      expect(find.text('Err - table full'), findsOneWidget);
      expect(find.byKey(const ValueKey('region-held-back')), findsOneWidget);
      expect(repeater.commands, isNot(contains('region save')));
      expect(
        find.text('One command did not work. See the list.'),
        findsOneWidget,
      );
      expect(find.text('The repeater accepted every command.'), findsNothing);
      await app.close();
    });

    testWidgets('the default region and the stop for no region are optional', (
      tester,
    ) async {
      for (final c in [
        'region put hills',
        'region default hills',
        'region denyf *',
        'region save',
      ]) {
        repeater.answers[c] = 'OK';
      }
      final app = await open(tester, home: setup);
      await ownList(tester, app);
      await tester.enterText(
        find.byKey(const ValueKey('region-setup-chain')),
        'hills',
      );
      await app.settle(1);
      await tester.tap(find.text('Leave as it is').last);
      await app.settle(2);
      await tester.tap(find.text('hills').last);
      await app.settle(2);
      await tester.tap(find.byKey(const ValueKey('region-setup-deny-star')));
      await app.settle(1);

      await send(tester, app);
      // Stopping posts with no region is confirmed first.
      expect(find.text('Stop posts with no region?'), findsOneWidget);
      expect(repeater.commands, isEmpty);
      await tester.tap(find.byKey(const ValueKey('region-star-off-confirm')));
      await app.settle(2);
      await until(app, () => finished(tester));
      expect(repeater.commands, [
        'region put hills',
        'region default hills',
        'region denyf *',
        'region save',
      ]);
      await app.close();
    });

    testWidgets('a name over 29 characters blocks sending', (tester) async {
      final app = await open(tester, home: setup);
      await ownList(tester, app);
      await tester.enterText(
        find.byKey(const ValueKey('region-setup-chain')),
        'a' * 30,
      );
      await app.settle(1);
      expect(
        find.byKey(const ValueKey('region-setup-problem')),
        findsOneWidget,
      );
      expect(
        find.textContaining('names of up to 29 characters'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('region-setup-send')),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(
        find.byKey(const ValueKey('region-setup-chain')),
        'a' * 29,
      );
      await app.settle(1);
      expect(find.byKey(const ValueKey('region-setup-problem')), findsNothing);
      await app.close();
    });

    testWidgets('more than 32 regions blocks sending', (tester) async {
      final app = await open(tester, home: setup);
      await ownList(tester, app);
      await tester.enterText(
        find.byKey(const ValueKey('region-setup-other')),
        [for (var i = 0; i < 33; i++) 'r$i'].join(' '),
      );
      await app.settle(1);
      expect(
        find.text('That makes 33 regions. A repeater holds 32 at most.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('region-setup-send')),
            )
            .onPressed,
        isNull,
      );
      await app.close();
    });
  });
}
