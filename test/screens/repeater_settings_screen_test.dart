import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/app/repeater_command_line.dart';
import 'package:notoryx_core/app/repeater_settings_form.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/path_filter_sheet.dart';
import 'package:notoryx_core/screens/repeater_settings_screen.dart';
import 'package:notoryx_core/screens/server_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_repeater.dart';
import '../support/radio_frames.dart';

void main() {
  final ridge = PublicKey(List.filled(32, 0x42));
  late FakeRepeater repeater;
  final passwordChanges = <String>[];

  setUp(() {
    repeater = FakeRepeater();
    passwordChanges.clear();
  });

  Future<ConnectedApp> open(
    WidgetTester tester, {
    Widget Function(ConnectedApp app)? home,
    Locale locale = const Locale('en'),
    double textScale = 1,
    Size size = const Size(600, 1300),
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    return ConnectedApp.open(
      tester,
      locale: locale,
      textScale: textScale,
      home:
          home ??
          (_) =>
              RepeaterSettingsScreen(publicKey: ridge.hex, name: 'Ridge Relay'),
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
        repeaterReplyWaitProvider.overrideWithValue(
          const Duration(milliseconds: 600),
        ),
        repeaterSaveGapProvider.overrideWithValue(Duration.zero),
        onAdminPasswordChangedProvider.overrideWithValue((_, password) async {
          passwordChanges.add(password);
        }),
      ],
    );
  }

  /// Lets the radio work until [done] says so.
  Future<void> until(ConnectedApp app, bool Function() done) async {
    for (var i = 0; i < 80 && !done(); i++) {
      await app.settle(3);
    }
    expect(done(), isTrue, reason: 'never got there');
  }

  Finder field(String name) => find.byKey(Key('rset-field-$name'));
  String shown(WidgetTester tester, String name) =>
      tester.widget<TextField>(field(name)).controller!.text;
  String? status(WidgetTester tester, String name) {
    final finder = find.byKey(Key('rset-status-$name'));
    return finder.evaluate().isEmpty ? null : tester.widget<Text>(finder).data;
  }

  Future<void> show(WidgetTester tester, ConnectedApp app, Finder what) async {
    await tester.scrollUntilVisible(
      what,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await app.settle(1);
  }

  Future<void> readAll(WidgetTester tester, ConnectedApp app) async {
    await tester.tap(find.byKey(const Key('rset-read-all')));
    await app.settle(2);
    await until(
      app,
      () => find.byKey(const Key('rset-read-all')).evaluate().isNotEmpty,
    );
    repeater.commands.clear();
  }

  Future<void> save(WidgetTester tester, ConnectedApp app) async {
    await tester.tap(find.byKey(const Key('rset-save')));
    await app.settle(2);
  }

  testWidgets('nothing is shown or sent until it is read', (tester) async {
    final app = await open(tester);
    expect(find.text('Repeater settings'), findsOneWidget);
    expect(find.text('Read all'), findsOneWidget);
    expect(shown(tester, 'name'), '');
    expect(shown(tester, 'txPower'), '');
    expect(status(tester, 'name'), 'Not read yet');
    expect(status(tester, 'txPower'), 'Not read yet');
    // Switches show neither on nor off.
    expect(tester.widget<ChoiceChip>(field('rxGain-on')).selected, isFalse);
    expect(tester.widget<ChoiceChip>(field('rxGain-off')).selected, isFalse);
    expect(find.byKey(const Key('rset-save')), findsNothing);
    expect(repeater.commands, isEmpty);
    await app.close();
  });

  testWidgets('read all fills the form', (tester) async {
    final app = await open(tester);
    await tester.tap(find.byKey(const Key('rset-read-all')));
    await app.settle(1);
    expect(find.text('Stop'), findsOneWidget);
    await until(
      app,
      () => find.byKey(const Key('rset-read-all')).evaluate().isNotEmpty,
    );
    expect(shown(tester, 'name'), 'Ridge Relay');
    expect(shown(tester, 'txPower'), '22');
    expect(shown(tester, 'radio-freq'), '910.525');
    expect(status(tester, 'name'), isNull);
    expect(tester.widget<ChoiceChip>(field('rxGain-off')).selected, isTrue);
    expect(tester.widget<ChoiceChip>(field('rxGain-on')).selected, isFalse);
    // 910 MHz is in the shared band.
    expect(find.textContaining('902 and 928 MHz'), findsOneWidget);
    // Advanced settings were hidden, so they were not asked for.
    expect(repeater.commands, contains('get tx'));
    expect(repeater.commands, isNot(contains('get txdelay')));
    expect(repeater.commands.where((c) => !c.startsWith('get ')), isEmpty);
    expect(find.byKey(const Key('rset-save')), findsNothing);
    await app.close();
  });

  testWidgets('one setting can be read on its own', (tester) async {
    final app = await open(tester);
    await tester.tap(find.byKey(const Key('rset-read-txPower')));
    await until(app, () => shown(tester, 'txPower') == '22');
    expect(repeater.commands, ['get tx']);
    expect(shown(tester, 'name'), '');
    await app.close();
  });

  testWidgets('a setting the repeater does not know says so', (tester) async {
    repeater.values.remove('radio.rxgain');
    final app = await open(tester);
    await tester.tap(find.byKey(const Key('rset-read-rxGain')));
    await until(app, () => status(tester, 'rxGain') != 'Not read yet');
    await app.settle(4);
    expect(status(tester, 'rxGain'), 'The repeater answered: unknown config');
    await app.close();
  });

  testWidgets('no reply is shown as no reply', (tester) async {
    repeater.silent.add('get tx');
    final app = await open(tester);
    await tester.tap(find.byKey(const Key('rset-read-txPower')));
    await until(app, () => status(tester, 'txPower') == 'No reply');
    expect(shown(tester, 'txPower'), '');
    await app.close();
  });

  testWidgets('a value out of range blocks saving, with the reason', (
    tester,
  ) async {
    final app = await open(tester);
    await readAll(tester, app);
    await tester.enterText(field('txPower'), '31');
    await app.settle(2);
    expect(find.text('Enter a value from 1 to 30'), findsOneWidget);
    expect(find.text('Fix these first: Transmit power (dBm)'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('rset-save'))).onPressed,
      isNull,
    );
    await app.close();
  });

  testWidgets('saving sends only what changed and confirms it', (tester) async {
    final app = await open(tester);
    await readAll(tester, app);
    await tester.enterText(field('txPower'), '20');
    await app.settle(2);
    expect(status(tester, 'txPower'), 'Changed, not saved yet');
    expect(find.text('Save changes (1)'), findsOneWidget);
    await save(tester, app);
    await until(
      app,
      () => find.byKey(const Key('rset-summary')).evaluate().isNotEmpty,
    );
    expect(
      find.text('Saved. The repeater confirmed every change.'),
      findsOneWidget,
    );
    expect(repeater.commands, ['set tx 20', 'get tx']);
    expect(repeater.values['tx'], '20');
    await tester.tap(find.text('Close'));
    await app.settle(2);
    expect(find.byKey(const Key('rset-save')), findsNothing);
    expect(status(tester, 'txPower'), isNull);
    await app.close();
  });

  testWidgets('a switch is saved and read back', (tester) async {
    final app = await open(tester);
    await readAll(tester, app);
    await tester.tap(field('rxGain-on'));
    await app.settle(2);
    await save(tester, app);
    await until(
      app,
      () => find.byKey(const Key('rset-summary')).evaluate().isNotEmpty,
    );
    expect(repeater.commands, ['set radio.rxgain on', 'get radio.rxgain']);
    await app.close();
  });

  testWidgets('failures are listed and stay marked for another try', (
    tester,
  ) async {
    final app = await open(tester);
    await readAll(tester, app);
    repeater.answers['set tx 20'] = 'Error: not allowed';
    await tester.enterText(field('txPower'), '20');
    await tester.enterText(field('name'), 'Ridge Two');
    await app.settle(2);
    await save(tester, app);
    await until(
      app,
      () => find.byKey(const Key('rset-summary')).evaluate().isNotEmpty,
    );
    expect(find.text('Some changes were not saved'), findsOneWidget);
    expect(
      find.text(
        'Transmit power (dBm): the repeater answered Error: not allowed',
      ),
      findsWidgets,
    );
    await tester.tap(find.text('Close'));
    await app.settle(2);
    expect(find.text('Save changes (1)'), findsOneWidget);
    expect(shown(tester, 'txPower'), '20');
    expect(shown(tester, 'name'), 'Ridge Two');
    expect(repeater.values['name'], 'Ridge Two');
    await app.close();
  });

  testWidgets('a radio change warns, asks, and offers the reboot', (
    tester,
  ) async {
    final app = await open(tester);
    await readAll(tester, app);
    await tester.enterText(field('radio-freq'), '915');
    await app.settle(2);
    expect(
      find.text(
        'After a radio change the repeater may drop off the mesh you can '
        'reach.',
      ),
      findsOneWidget,
    );
    await save(tester, app);
    expect(find.text('Change the radio settings?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await app.settle(2);
    await until(
      app,
      () => find.byKey(const Key('rset-summary')).evaluate().isNotEmpty,
    );
    expect(repeater.commands, ['set radio 915,62.5,7,5']);
    expect(
      find.text('Saved. The repeater must reboot before this takes effect.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Reboot now'));
    await app.settle(2);
    // The reboot is confirmed like any risky command.
    expect(find.text('Run this command?'), findsOneWidget);
    await tester.tap(find.text('Run it'));
    await until(app, () => repeater.commands.contains('reboot'));
    await app.settle(2);
    expect(find.text('Reboot sent'), findsOneWidget);
    await app.close();
  });

  testWidgets('an incomplete radio blocks saving', (tester) async {
    final app = await open(tester);
    await tester.enterText(field('radio-freq'), '915');
    await app.settle(2);
    expect(find.text('Fill in all four radio values'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('rset-save'))).onPressed,
      isNull,
    );
    expect(repeater.commands, isEmpty);
    await app.close();
  });

  testWidgets('the admin password is typed twice and the hook is told', (
    tester,
  ) async {
    final app = await open(tester);
    expect(field('adminAgain'), findsNothing);
    await tester.enterText(field('adminPassword'), 'new-pass');
    await app.settle(2);
    expect(
      tester.widget<TextField>(field('adminPassword')).obscureText,
      isTrue,
    );
    await tester.enterText(field('adminAgain'), 'new-pas');
    await app.settle(2);
    expect(find.text('The two passwords don’t match'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('rset-save'))).onPressed,
      isNull,
    );
    await tester.enterText(field('adminAgain'), 'new-pass');
    await app.settle(2);
    await save(tester, app);
    await until(
      app,
      () => find.byKey(const Key('rset-summary')).evaluate().isNotEmpty,
    );
    expect(repeater.commands, ['password new-pass']);
    expect(passwordChanges, ['new-pass']);
    // The password is not left in the console history.
    final lines = await app.run(
      () => app.store.threadSnapshot(
        app.radioKey,
        Threads.direct(ridge.hex),
        console: true,
      ),
    );
    expect(lines.where((m) => m.body.contains('new-pass')), isEmpty);
    await tester.tap(find.text('Close'));
    await app.settle(2);
    expect(shown(tester, 'adminPassword'), '');
    await app.close();
  });

  testWidgets('advanced settings and the actions', (tester) async {
    final app = await open(tester);
    expect(field('txDelay'), findsNothing);
    await show(tester, app, find.byKey(const Key('rset-advanced')));
    await tester.tap(find.byKey(const Key('rset-advanced')));
    await app.settle(2);
    await show(tester, app, field('agcResetInterval'));
    await tester.enterText(field('agcResetInterval'), '6');
    await app.settle(2);
    expect(find.text('Must be a multiple of 4'), findsOneWidget);
    await tester.enterText(field('agcResetInterval'), '');
    await app.settle(2);
    await show(tester, app, find.text('Set its clock from this phone'));
    await tester.tap(find.text('Send an advert across the mesh'));
    await until(
      app,
      () => find.text('The repeater answered: OK').evaluate().isNotEmpty,
    );
    expect(repeater.commands, ['advert']);
    await app.close();
  });

  testWidgets('leaving with unsaved changes asks first', (tester) async {
    final app = await open(tester);
    await tester.enterText(field('name'), 'Ridge Two');
    await app.settle(2);
    await tester.binding.handlePopRoute();
    await app.settle(2);
    expect(find.text('Leave without saving?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await app.settle(2);
    expect(shown(tester, 'name'), 'Ridge Two');
    expect(repeater.commands, isEmpty);
    await app.close();
  });

  testWidgets('it cannot be left while saving', (tester) async {
    repeater.silent.add('set name Ridge Two');
    final app = await open(tester);
    await tester.enterText(field('name'), 'Ridge Two');
    await app.settle(1);
    await save(tester, app);
    expect(find.text('Saving 0 of 1'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await app.settle(1);
    expect(find.textContaining('Still saving.'), findsOneWidget);
    expect(find.text('Leave without saving?'), findsNothing);
    await until(
      app,
      () => find.byKey(const Key('rset-summary')).evaluate().isNotEmpty,
    );
    await app.close();
  });

  testWidgets('with no radio nothing can be read', (tester) async {
    final app = await open(tester);
    await app.setConnected(false);
    expect(find.text('Connect to the radio first.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('rset-read-all')))
          .onPressed,
      isNull,
    );
    await app.close();
  });

  for (final lang in [
    'bg', 'de', 'es', 'fr', 'hu', 'it', 'ja', 'ko', 'nl', //
    'pl', 'pt', 'ru', 'sk', 'sl', 'sv', 'uk', 'zh',
  ]) {
    testWidgets('fits a small phone with large text in $lang', (tester) async {
      final app = await open(
        tester,
        locale: Locale(lang),
        textScale: 2,
        size: const Size(360, 720),
      );
      await tester.tap(find.byKey(const Key('rset-read-all')));
      await until(
        app,
        () => find.byKey(const Key('rset-read-all')).evaluate().isNotEmpty,
      );
      await show(tester, app, field('name'));
      await tester.enterText(field('name'), '');
      await app.settle(2);
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('rset-advanced')),
        250,
        scrollable: list,
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('rset-advanced')));
      await app.settle(2);
      for (var i = 0; i < 12; i++) {
        await tester.drag(list, const Offset(0, -500));
        await app.settle(1);
      }
      final problem = tester.takeException();
      expect(
        problem,
        isNull,
        reason: problem is FlutterError ? problem.toStringDeep() : '',
      );
      await app.close();
    });
  }

  group('path width filter', () {
    Future<String?> pick(
      WidgetTester tester,
      Future<void> Function() choose,
    ) async {
      String? result = 'unset';
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async =>
                    result = await showPathFilterSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await choose();
      await tester.ensureVisible(find.text('Write it into the console'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Write it into the console'));
      await tester.pumpAndSettle();
      return result;
    }

    Future<void> choose(WidgetTester tester, String key, String item) async {
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item).last);
      await tester.pumpAndSettle();
    }

    testWidgets('warns, and drops everything by default', (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final command = await pick(tester, () async {
        expect(find.textContaining('get fr'), findsOneWidget);
        expect(find.textContaining('forwarding rules'), findsOneWidget);
        expect(find.text('set fr any pb=* d'), findsOneWidget);
      });
      expect(command, 'set fr any pb=* d');
    });

    testWidgets('width, traffic and a limit', (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final command = await pick(tester, () async {
        await choose(tester, 'path-filter-width', '2 bytes and up');
        await choose(tester, 'path-filter-traffic', 'Bridge and crossover');
        await tester.tap(find.text('Limit'));
        await tester.pumpAndSettle();
        // Ten a minute is suggested.
        expect(find.text('set fr any pb=2+ m=bc q=10'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('path-filter-limit')),
          '70000',
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Enter a whole number from 1 to 65534'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Write it into the console'),
              )
              .onPressed,
          isNull,
        );
        await tester.enterText(
          find.byKey(const Key('path-filter-limit')),
          '25',
        );
        await tester.pumpAndSettle();
      });
      expect(command, 'set fr any pb=2+ m=bc q=25');
    });
  });

  group('from the repeater page', () {
    Future<ConnectedApp> page(WidgetTester tester) async {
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
      ProviderScope.containerOf(tester.element(find.byType(ServerScreen)))
          .read(serverRolesProvider.notifier)
          .set(ridge.hex, ServerRole.admin);
      await app.settle(2);
      return app;
    }

    testWidgets('an admin opens the settings form', (tester) async {
      final app = await page(tester);
      await app.tap(find.byKey(const ValueKey('uipg-settings')));
      await show(tester, app, find.text('Repeater settings'));
      await tester.tap(find.text('Repeater settings'));
      await app.settle(4);
      expect(find.byType(RepeaterSettingsScreen), findsOneWidget);
      expect(repeater.commands, isEmpty);
      await app.close();
    });

    testWidgets('typed commands are tagged on the air, not on screen', (
      tester,
    ) async {
      repeater.answers['ver'] = 'v1.18.0';
      final app = await page(tester);
      await app.tap(find.byKey(const ValueKey('uipg-commands')));
      final sendButton = find.byTooltip('Send command');
      await show(tester, app, sendButton);
      final box = find.byType(TextField).last;
      await tester.enterText(box, 'ver');
      await tester.tap(sendButton);
      await app.settle(6);
      expect(
        app.radio.consoleCommands.single,
        matches(RegExp(r'^[0-9A-F]{2}\|ver$')),
      );
      expect(find.text('> ver'), findsOneWidget);
      expect(find.text('v1.18.0'), findsOneWidget);
      await app.close();
    });

    testWidgets('a risky command typed in the console asks first', (
      tester,
    ) async {
      final app = await page(tester);
      await app.tap(find.byKey(const ValueKey('uipg-commands')));
      final sendButton = find.byTooltip('Send command');
      await show(tester, app, sendButton);
      final box = find.byType(TextField).last;
      for (final command in ['start ota', 'region denyf *', 'reboot']) {
        await tester.enterText(box, command);
        await tester.tap(sendButton);
        await app.settle(3);
        expect(find.text('Run this command?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await app.settle(3);
      }
      expect(repeater.commands, isEmpty);
      await tester.tap(sendButton);
      await app.settle(3);
      await tester.tap(find.byKey(const ValueKey('console-risky-confirm')));
      await app.settle(4);
      expect(repeater.commands, ['reboot']);
      await app.close();
    });

    testWidgets('the filter helper writes into the console and sends nothing', (
      tester,
    ) async {
      final app = await page(tester);
      await app.tap(find.byKey(const ValueKey('uipg-commands')));
      await show(tester, app, find.text('Path width filter'));
      await tester.tap(find.text('Path width filter'));
      await app.settle(4);
      await tester.tap(find.text('Write it into the console'));
      await app.settle(4);
      expect(
        find.widgetWithText(TextField, 'set fr any pb=* d'),
        findsOneWidget,
      );
      expect(repeater.commands, isEmpty);
      await app.close();
    });
  });
}
