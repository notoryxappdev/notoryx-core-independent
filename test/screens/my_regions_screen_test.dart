// My regions and Fetch regions on screen, with no radio needed: the ping
// and the questions to repeaters are replaced.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/channel_regions.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/region_fetch.dart';
import 'package:notoryx_core/app/region_tag.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/fetch_regions_screen.dart';
import 'package:notoryx_core/screens/my_regions_screen.dart';

import '../support/radio_frames.dart';

class _NoRadio extends ConnectionController {
  @override
  RadioConnectionState build() => const Disconnected();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late MeshStore store;
  final ridge = PublicKey(List.filled(32, 0x42));
  final valley = PublicKey(List.filled(32, 0x43));
  final quiet = PublicKey(List.filled(32, 0x44));

  Future<void> settle(WidgetTester tester, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<T> run<T>(WidgetTester tester, Future<T> Function() work) async {
    final result = await tester.runAsync(work);
    await settle(tester);
    return result as T;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 4);
    await tester.runAsync(
      () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
  }

  Future<void> open(
    WidgetTester tester, {
    Widget home = const MyRegionsScreen(),
    Locale locale = const Locale('en'),
    double textScale = 1,
    List<String>? heard,
    Map<String, List<String>?> answers = const {},
    Future<void> Function()? before,
  }) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
    late String radioKey;
    await tester.runAsync(() async {
      final self = decodeFrame(selfInfoFrame()) as SelfInfo;
      await store.rememberRadio(self);
      radioKey = self.publicKey.hex;
      for (final (name, byte) in [
        ('Ridge Relay', 0x42),
        ('Valley Relay', 0x43),
        ('Quiet Relay', 0x44),
      ]) {
        await store.saveContact(
          radioKey,
          (decodeFrame(
                    contactFrame(
                      name,
                      keyByte: byte,
                      type: NodeType.repeater,
                      lastModified: 11,
                    ),
                  )
                  as ContactEntry)
              .contact,
        );
      }
      await before?.call();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(_NoRadio.new),
          radioKeyProvider.overrideWithValue(radioKey),
          regionPingProvider.overrideWithValue(
            heard == null ? null : () async => heard,
          ),
          regionAskProvider.overrideWithValue(
            heard == null ? null : (repeater) async => answers[repeater.hex],
          ),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: home,
        ),
      ),
    );
    await settle(tester);
  }

  Future<List<String>> mine(WidgetTester tester) => run(
    tester,
    () async => decodeMyRegions(await store.setting(myRegionsSetting)),
  );

  Future<void> add(WidgetTester tester, String name) async {
    await tester.enterText(find.byKey(const ValueKey('my-region-name')), name);
    await tester.tap(find.byKey(const ValueKey('my-region-add')));
    await settle(tester);
  }

  group('my regions', () {
    testWidgets('starts empty and says how to fill it', (tester) async {
      await open(tester);
      expect(find.text('My regions'), findsOneWidget);
      expect(
        find.text(
          'No regions yet. Add one by name or fetch them from repeaters '
          'nearby.',
        ),
        findsOneWidget,
      );
      await close(tester);
    });

    testWidgets('added regions show in alphabetical order', (tester) async {
      await open(tester);
      await add(tester, 'ny');
      await add(tester, '#CT');
      await add(tester, 'ma');
      expect(await mine(tester), ['ct', 'ma', 'ny']);
      final tops = [
        for (final name in ['ct', 'ma', 'ny'])
          tester.getTopLeft(find.byKey(ValueKey('my-region-$name'))).dy,
      ];
      expect(tops, [...tops]..sort());
      // The box is ready for the next name.
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('my-region-name')))
            .controller!
            .text,
        isEmpty,
      );
      await close(tester);
    });

    testWidgets('a name with other characters is refused with the reason', (
      tester,
    ) async {
      await open(tester);
      await add(tester, 'new york');
      expect(
        find.text('Use only lowercase letters, digits and hyphens.'),
        findsOneWidget,
      );
      await add(tester, 'a' * 31);
      expect(
        find.text('That name is too long. The limit is 30 characters.'),
        findsOneWidget,
      );
      await add(tester, '');
      expect(find.text('Type a name first.'), findsOneWidget);
      expect(await mine(tester), isEmpty);
      await close(tester);
    });

    testWidgets('a region already in the list is not added twice', (
      tester,
    ) async {
      await open(tester);
      await add(tester, 'ny');
      await add(tester, 'NY');
      expect(find.text('That region is already in your list.'), findsOneWidget);
      expect(await mine(tester), ['ny']);
      await close(tester);
    });

    testWidgets('delete asks first, and cancel keeps the region', (
      tester,
    ) async {
      await open(tester, before: () => addMyRegion(store, 'ny'));
      await tester.tap(find.byKey(const ValueKey('my-region-delete-ny')));
      await settle(tester);
      expect(find.text('Delete ny?'), findsOneWidget);
      expect(find.text('It will be taken off your list.'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(await mine(tester), ['ny']);
      await close(tester);
    });

    testWidgets('deleting says which channels go back, and clears them', (
      tester,
    ) async {
      await open(
        tester,
        before: () async {
          await addMyRegions(store, ['ny', 'ct']);
          await setChannelRegion(store, 'radio-a', 0, 'ny');
          await setChannelRegion(store, 'radio-b', 2, 'ny');
          await setChannelRegion(store, 'radio-a', 1, 'ct');
        },
      );
      await tester.tap(find.byKey(const ValueKey('my-region-delete-ny')));
      await settle(tester);
      expect(
        find.text(
          '2 channels send in this region. They will go back to the whole '
          'mesh.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(await mine(tester), ['ct']);
      expect(find.byKey(const ValueKey('my-region-ny')), findsNothing);
      expect(
        await run(tester, () => sendRegionFor(store, 'radio-a', 0)),
        isNull,
      );
      expect(
        await run(tester, () => sendRegionFor(store, 'radio-b', 2)),
        isNull,
      );
      expect(await run(tester, () => sendRegionFor(store, 'radio-a', 1)), 'ct');
      await close(tester);
    });

    testWidgets('fits at large text in German', (tester) async {
      await open(
        tester,
        locale: const Locale('de'),
        textScale: 2,
        before: () => addMyRegions(store, ['north-ridge-valley-east', 'ny']),
      );
      expect(find.text('Meine Regionen'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });
  });

  group('fetch regions', () {
    testWidgets('one list from several repeaters, with who gave each', (
      tester,
    ) async {
      await open(
        tester,
        home: const FetchRegionsScreen(),
        heard: [ridge.hex, valley.hex, quiet.hex],
        answers: {
          ridge.hex: ['ny', 'ct'],
          valley.hex: ['ny', 'ma'],
        },
        before: () => addMyRegion(store, 'ct'),
      );
      await tester.tap(find.byKey(const ValueKey('fetch-regions-start')));
      await settle(tester, 12);

      expect(find.text('From Ridge Relay, Valley Relay'), findsOneWidget);
      expect(find.text('From Ridge Relay'), findsOneWidget);
      expect(find.text('From Valley Relay'), findsOneWidget);
      // The one already in the list is greyed out.
      expect(find.byKey(const ValueKey('fetched-region-add-ct')), findsNothing);
      expect(find.text('Added'), findsOneWidget);
      // The repeater that stayed silent is named.
      expect(find.text('Did not answer'), findsOneWidget);
      expect(find.text('Quiet Relay'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('fetched-region-add-ny')));
      await settle(tester);
      expect(await mine(tester), ['ct', 'ny']);
      expect(find.text('Added'), findsNWidgets(2));
      await close(tester);
    });

    testWidgets('add all takes every new region at once', (tester) async {
      await open(
        tester,
        home: const FetchRegionsScreen(),
        heard: [ridge.hex, valley.hex],
        answers: {
          ridge.hex: ['ny', 'ct'],
          valley.hex: ['ma'],
        },
      );
      await tester.tap(find.byKey(const ValueKey('fetch-regions-start')));
      await settle(tester, 12);
      await tester.tap(find.byKey(const ValueKey('fetch-regions-add-all')));
      await settle(tester);
      expect(await mine(tester), ['ct', 'ma', 'ny']);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(const ValueKey('fetch-regions-add-all')),
            )
            .onPressed,
        isNull,
      );
      await close(tester);
    });

    testWidgets('says so when none of the repeaters answers', (tester) async {
      await open(
        tester,
        home: const FetchRegionsScreen(),
        heard: [ridge.hex, valley.hex],
      );
      await tester.tap(find.byKey(const ValueKey('fetch-regions-start')));
      await settle(tester, 12);
      expect(
        find.byKey(const ValueKey('fetch-regions-no-answers')),
        findsOneWidget,
      );
      expect(find.text('Ridge Relay'), findsOneWidget);
      expect(find.text('Valley Relay'), findsOneWidget);
      expect(find.byKey(const ValueKey('fetch-regions-add-all')), findsNothing);
      await close(tester);
    });

    testWidgets('says so when no repeater is in range', (tester) async {
      await open(tester, home: const FetchRegionsScreen(), heard: const []);
      await tester.tap(find.byKey(const ValueKey('fetch-regions-start')));
      await settle(tester, 12);
      expect(
        find.text('No repeater answered. Move closer to one and try again.'),
        findsOneWidget,
      );
      await close(tester);
    });

    testWidgets('a repeater in range that is not a contact is explained', (
      tester,
    ) async {
      await open(
        tester,
        home: const FetchRegionsScreen(),
        heard: ['99' * 32],
      );
      await tester.tap(find.byKey(const ValueKey('fetch-regions-start')));
      await settle(tester, 12);
      expect(
        find.text(
          'One repeater answered, but it is not in your contacts. Add it '
          'first.',
        ),
        findsOneWidget,
      );
      await close(tester);
    });

    testWidgets('needs a radio', (tester) async {
      await open(tester, home: const FetchRegionsScreen());
      expect(find.text('Connect to the radio first.'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('fetch-regions-start')),
            )
            .onPressed,
        isNull,
      );
      await close(tester);
    });
  });
}
