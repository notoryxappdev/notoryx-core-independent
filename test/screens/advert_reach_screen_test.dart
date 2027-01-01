import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/advert_reach.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/advert_reach_screen.dart';
import 'package:notoryx_core/screens/manage_actions.dart';
import 'package:notoryx_core/screens/who_repeats_me_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

class _Idle extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}

void main() {
  Future<ConnectedApp> open(
    WidgetTester tester, {
    Widget home = const AdvertReachScreen(),
    List<List<int>> contacts = const [],
    Future<void> Function(ConnectedApp app)? before,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) => ConnectedApp.open(
    tester,
    home: (_) => home,
    prepare: (radio) => radio.contacts.addAll(contacts),
    before: before,
    locale: locale,
    textScale: textScale,
    clock: () => tester.binding.clock.now(),
  );

  /// The radio hears the advert it just sent, or one [older] by so many
  /// seconds, passed on by [path].
  Future<void> hear(
    ConnectedApp app,
    List<int> path, {
    double snr = 5,
    int older = 0,
  }) async {
    app.radio.link.emit(
      heardAdvertFrame(
        at: app.radio.deviceTime - older,
        path: [
          for (final id in path) [id],
        ],
        snr: snr,
      ),
    );
    await app.settle(3);
  }

  /// Lets [seconds] go by, and the page catch up.
  Future<void> wait(WidgetTester tester, ConnectedApp app, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await app.settle(2);
  }

  final send = find.widgetWithText(FilledButton, 'Send my advert');
  final again = find.widgetWithText(FilledButton, 'Send again');
  bool enabled(WidgetTester tester, Finder button) =>
      tester.widget<FilledButton>(button).enabled;

  testWidgets('lists who passed it on, and keeps the result', (tester) async {
    final app = await open(
      tester,
      contacts: [contactFrame('Hill', keyByte: 0xC4, type: NodeType.repeater)],
    );
    expect(find.textContaining('passed it on'), findsNothing);
    await app.tap(send);
    expect(app.radio.adverts, [true]);
    expect(find.text('Listening for repeaters'), findsOneWidget);
    expect(find.text('30 seconds left'), findsOneWidget);
    expect(enabled(tester, again), isFalse);

    await hear(app, [0xC4], snr: 2);
    expect(find.text('Hill'), findsOneWidget);
    expect(find.text('you → Hill → you'), findsOneWidget);
    await hear(app, [0x1F, 0xC4], snr: 6.5);
    await hear(app, [0x2E], snr: 9);
    expect(find.text('6.5'), findsOneWidget, reason: 'its best signal');
    expect(find.text('2.0'), findsNothing);
    expect(find.text('you → 1F → Hill → you'), findsOneWidget);
    expect(find.text('Your radio didn’t hear this one itself'), findsOneWidget);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('2E'), lessThan(top('Hill')));
    expect(top('Hill'), lessThan(top('1F')));

    await wait(tester, app, 15);
    expect(find.text('Listening for repeaters'), findsOneWidget);
    await wait(tester, app, 15);
    expect(find.text('Listening for repeaters'), findsNothing);
    expect(find.text('3 repeaters passed it on'), findsOneWidget);
    expect(find.textContaining('so others may have passed'), findsOneWidget);
    expect(find.textContaining('a name can be wrong'), findsOneWidget);

    // Too late to count.
    await hear(app, [0x77]);
    expect(find.text('77'), findsNothing);
    await wait(tester, app, 300);
    expect(find.text('3 repeaters passed it on'), findsOneWidget);
    expect(find.text('Hill'), findsOneWidget);
    await app.close();
  });

  testWidgets('a result no page asks for goes, also after a second advert', (
    tester,
  ) async {
    final app = await open(tester, home: const Scaffold());
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
    );
    Future<void> send() async {
      unawaited(container.read(advertReachProvider.notifier).sendInPassing());
      await app.settle();
    }

    await send();
    await wait(tester, app, 60);
    await send();
    expect(app.radio.adverts, [true, true]);
    // Longer than the first one is kept for.
    await wait(tester, app, 270);
    expect(container.exists(advertReachProvider), isTrue);
    await wait(tester, app, 60);
    expect(container.exists(advertReachProvider), isFalse);
    await app.close();
  });

  testWidgets('says so when none was heard, without claiming too much', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(send);
    // Not this advert: an older one of yours.
    await hear(app, [0xC4], older: 40);
    await wait(tester, app, 31);
    expect(
      find.text('Your radio didn’t hear a repeater pass it on'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Others may still have received it.'),
      findsOneWidget,
    );
    expect(find.textContaining('a name can be wrong'), findsNothing);
    await app.close();
  });

  testWidgets('sends again only after a minute', (tester) async {
    final app = await open(tester);
    await app.tap(send);
    await hear(app, [0xC4]);
    await wait(tester, app, 40);
    expect(enabled(tester, again), isFalse);
    expect(
      find.textContaining('To keep the mesh clear, you can send again in'),
      findsOneWidget,
    );
    await wait(tester, app, 20);
    expect(find.textContaining('To keep the mesh clear'), findsNothing);
    expect(find.text('1 repeater passed it on'), findsOneWidget);

    app.radio.deviceTime += 60;
    await app.tap(again);
    expect(app.radio.adverts, [true, true]);
    expect(find.text('C4'), findsNothing, reason: 'a new result starts');
    // The first one is still going round.
    await hear(app, [0xC4], older: 60);
    expect(find.text('C4'), findsNothing);
    await hear(app, [0x1F]);
    expect(find.text('1F'), findsOneWidget);
    await app.close();
  });

  testWidgets('leaving stops listening but not the wait', (tester) async {
    final app = await open(
      tester,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const AdvertReachScreen()),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await app.tap(find.text('open'));
    await app.tap(send);
    await hear(app, [0xC4]);
    Navigator.of(tester.element(find.byType(AdvertReachScreen))).pop();
    await app.settle();

    await app.tap(find.text('open'));
    await hear(app, [0x1F]);
    expect(find.text('C4'), findsNothing);
    expect(find.text('1F'), findsNothing);
    expect(find.text('Listening for repeaters'), findsNothing);
    expect(enabled(tester, send), isFalse);
    expect(find.textContaining('To keep the mesh clear'), findsOneWidget);
    await wait(tester, app, 60);
    expect(enabled(tester, send), isTrue);
    expect(app.radio.adverts, [true]);
    await app.close();
  });

  testWidgets('an advert sent elsewhere leads to who passes it on', (
    tester,
  ) async {
    final app = await open(
      tester,
      home: Consumer(
        builder: (context, ref, _) => Scaffold(
          body: TextButton(
            onPressed: () => showAdvertChoice(context, ref),
            child: const Text('advert'),
          ),
        ),
      ),
    );
    Future<void> flood() async {
      await app.tap(find.text('advert'));
      await app.tap(find.byKey(const Key('advert-flood')));
    }

    await flood();
    expect(find.text('Advert sent across the mesh'), findsOneWidget);
    // Heard before the page is open.
    await hear(app, [0xC4]);
    await app.tap(find.text('See who passes it on'));
    expect(find.byType(AdvertReachScreen), findsOneWidget);
    expect(find.text('C4'), findsOneWidget);
    await hear(app, [0x1F]);
    expect(find.text('1F'), findsOneWidget);
    expect(app.radio.adverts, [true], reason: 'not sent a second time');

    // The result waits for a while, and a new advert starts a new one.
    Navigator.of(tester.element(find.byType(AdvertReachScreen))).pop();
    await app.settle();
    app.radio.deviceTime += 20;
    await flood();
    expect(app.radio.adverts, [true, true]);
    await hear(app, [0xC4], older: 20);
    await hear(app, [0x2E]);
    await app.tap(find.text('See who passes it on'));
    expect(find.text('2E'), findsOneWidget);
    expect(find.text('C4'), findsNothing);
    expect(find.text('1F'), findsNothing);
    await app.close();
  });

  testWidgets('an advert the radio won’t send says so', (tester) async {
    final app = await open(
      tester,
      home: Consumer(
        builder: (context, ref, _) => Scaffold(
          body: TextButton(
            onPressed: () => sendAdvertAcrossMesh(context, ref),
            child: const Text('advert'),
          ),
        ),
      ),
    );
    app.radio.refuseAdvert = true;
    await app.tap(find.text('advert'));
    expect(find.text('The radio could not send it.'), findsOneWidget);
    expect(find.text('See who passes it on'), findsNothing);
    await app.close();
  });

  for (final language in ['en', 'de', 'hu']) {
    testWidgets('its notice fits a small screen in $language', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await open(
        tester,
        home: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: TextButton(
              onPressed: () => sendAdvertAcrossMesh(context, ref),
              child: const Text('advert'),
            ),
          ),
        ),
        locale: Locale(language),
        textScale: 2,
      );
      await app.tap(find.text('advert'));
      final see = find.byKey(const ValueKey('advert-see-who'));
      expect(tester.takeException(), isNull);
      final button = tester.getRect(see);
      expect(button.left, greaterThanOrEqualTo(0));
      expect(button.right, lessThanOrEqualTo(320));
      await app.tap(see);
      await app.settle();
      expect(find.byType(AdvertReachScreen), findsOneWidget);
      expect(see, findsNothing);
      await app.close();
    });
  }

  testWidgets('a radio that won’t send leaves things as they were', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(send);
    await hear(app, [0xC4]);
    await wait(tester, app, 61);
    app.radio
      ..refuseAdvert = true
      ..deviceTime += 61;
    await app.tap(again);
    expect(find.text('The radio could not send it.'), findsOneWidget);
    expect(find.text('1 repeater passed it on'), findsOneWidget);
    expect(find.text('C4'), findsOneWidget);
    await hear(app, [0x1F]);
    expect(find.text('1F'), findsNothing);
    expect(enabled(tester, again), isTrue, reason: 'nothing was sent');

    app.radio.refuseAdvert = false;
    await app.tap(again);
    expect(app.radio.adverts, [true, true]);
    await app.close();
  });

  group('the radio disconnecting', () {
    const early =
        'The radio disconnected before the 30 seconds were up, so some '
        'repeaters may be missing.';

    testWidgets('keeps what was heard', (tester) async {
      final app = await open(tester);
      await app.tap(send);
      await hear(app, [0xC4]);
      app.radio.link.drop();
      await app.settle();
      expect(find.text('Listening for repeaters'), findsNothing);
      expect(find.text('1 repeater passed it on'), findsOneWidget);
      expect(find.textContaining(early), findsOneWidget);
      await wait(tester, app, 31);
      expect(find.textContaining(early), findsOneWidget);
      await app.close();
    });

    testWidgets('doesn’t say that nothing passed it on', (tester) async {
      final app = await open(tester);
      await app.tap(send);
      app.radio.link.drop();
      await app.settle();
      expect(find.textContaining(early), findsOneWidget);
      expect(find.textContaining('No repeater'), findsNothing);
      await app.close();
    });
  });

  testWidgets('needs a radio', (tester) async {
    final db = MeshDatabase.inMemory();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(_Idle.new),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdvertReachScreen(),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Connect to the radio first.'), findsOneWidget);
    expect(enabled(tester, send), isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the page on who repeats you leads here', (tester) async {
    final app = await open(
      tester,
      home: const WhoRepeatsMeScreen(),
      contacts: [contactFrame('Hill', keyByte: 0xC4, type: NodeType.repeater)],
      before: (app) => app.db
          .into(app.db.heardPaths)
          .insert(
            HeardPathsCompanion.insert(
              radioKey: app.radioKey,
              hops: '1f>c4',
              hashBytes: 1,
              count: 2,
              lastSnr: const Value(4),
              lastAt: 1,
            ),
          ),
    );
    expect(find.text('Hill'), findsOneWidget);
    await app.tap(find.text('Who passed on my advert'));
    expect(find.byType(AdvertReachScreen), findsOneWidget);
    expect(send, findsOneWidget);
    await app.close();
  });

  // Long names, a narrow phone and large text together.
  for (final language in ['en', 'de', 'ja']) {
    testWidgets('fits a small screen in $language', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await open(
        tester,
        contacts: [
          contactFrame(
            'Mountain-Rescue-Repeater-North',
            keyByte: 0xC4,
            type: NodeType.repeater,
          ),
        ],
        locale: Locale(language),
        textScale: 2,
      );
      Future<void> look() async {
        final list = find.byType(Scrollable).first;
        for (final way in [-400.0, 400.0]) {
          for (var i = 0; i < 6; i++) {
            expect(tester.takeException(), isNull);
            await tester.drag(list, Offset(0, way));
            await tester.pump(const Duration(milliseconds: 100));
          }
        }
      }

      await look();
      await app.scrollTo(find.byIcon(Icons.campaign_outlined));
      await app.tap(find.byIcon(Icons.campaign_outlined));
      await hear(app, [0xC4]);
      await hear(app, [0xC4, 0x1F, 0x2E, 0x3D, 0x4C, 0x5B, 0xC4]);
      await look();
      await wait(tester, app, 31);
      await look();
      await app.close();
    });
  }
}
