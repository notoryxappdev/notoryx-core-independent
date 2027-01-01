import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/contact_groups.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/node_journal.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/node_details.dart';
import 'package:notoryx_core/screens/node_page.dart';
import 'package:notoryx_core/screens/server_screen.dart';
import 'package:notoryx_core/screens/trusted_console_screen.dart';
import 'package:notoryx_core/widgets/core_widgets.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

String _key(int byte) => PublicKey(List.filled(32, byte)).hex;

/// Takes its time to look a contact up, so the page knows first that they
/// are gone.
class _SlowStore extends MeshStore {
  _SlowStore(super.db);

  @override
  Future<Contact?> contact(String radioKey, String publicKeyHex) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return super.contact(radioKey, publicKeyHex);
  }
}

/// A page to open the details from, as the map and the lists do.
class _Start extends ConsumerWidget {
  const _Start(this.app, this.byte);

  final ConnectedApp app;
  final int byte;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: TextButton(
      onPressed: () async {
        final contact = await app.store.contact(app.radioKey, _key(byte));
        if (!context.mounted) return;
        await showNodeDetails(context, ref, nodeFromContact(contact!));
      },
      child: const Text('open'),
    ),
  );
}

void main() {
  Future<ConnectedApp> open(
    WidgetTester tester, {
    int byte = 2,
    void Function(ScriptedRadio radio)? prepare,
    Future<void> Function(ConnectedApp app)? before,
    Locale locale = const Locale('en'),
    double textScale = 1,
    List<Override> overrides = const [],
  }) async {
    final app = await ConnectedApp.open(
      tester,
      overrides: overrides,
      home: (app) => _Start(app, byte),
      prepare: (radio) {
        radio.contacts.addAll([
          contactFrame(
            'Bo',
            keyByte: 2,
            lastModified: 10,
            latitude: 35.2,
            longitude: -80.8,
          ),
          contactFrame(
            'Ridge Relay',
            keyByte: 3,
            lastModified: 10,
            type: NodeType.repeater,
          )..[35] = 0,
        ]);
        prepare?.call(radio);
      },
      before: before,
      locale: locale,
      textScale: textScale,
    );
    await app.tap(find.text('open'));
    expect(find.byType(NodePage), findsOneWidget);
    return app;
  }

  Finder keyed(String key) => find.byKey(ValueKey(key));
  SwitchListTile toggle(WidgetTester tester, String key) =>
      tester.widget<SwitchListTile>(keyed(key));

  Future<void> scrollTo(ConnectedApp app, WidgetTester tester, Finder f) async {
    await tester.scrollUntilVisible(
      f,
      150,
      scrollable: find
          .descendant(
            of: find.byType(NodePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await app.settle(2);
  }

  Future<int> flags(ConnectedApp app, [int byte = 2]) async =>
      (await app.run(() => app.store.contact(app.radioKey, _key(byte))))!.flags;

  testWidgets('what matters is at the top, and the star is one tap', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final app = await open(tester);
    expect(find.text('Bo'), findsOneWidget);
    expect(find.text('Person · No route yet (messages flood)'), findsOneWidget);
    for (final tile in ['Message', 'Telemetry', 'Route', 'Share']) {
      expect(find.text(tile), findsOneWidget);
    }
    expect(find.text('Trace route'), findsNothing, reason: 'no route yet');

    await app.tap(keyed('node-copy-key'));
    expect(copied, _key(2));
    await app.tap(keyed('node-star'));
    expect(await flags(app), 1);
    expect(
      tester.widget<IconButton>(keyed('node-star')).tooltip,
      'Remove from favourites',
    );
    await app.tap(find.text('Message'));
    expect(find.byType(ConversationScreen), findsOneWidget);
    await app.close();
  });

  testWidgets('how well and when they were heard', (tester) async {
    final app = await open(
      tester,
      before: (app) async {
        final now = DateTime.now();
        Future<void> heard(int hours, int hops, double snr) => recordSighting(
          app.db,
          app.radioKey,
          nodeKey: _key(2),
          at: now.subtract(Duration(hours: hours)),
          hops: hops,
          snr: snr,
        );
        await heard(5, 0, 7.5);
        await heard(3, 2, -4);
        await GroupEditor(
          app.store,
          app.radioKey,
        ).add('Trail', members: {_key(2)});
      },
    );
    expect(find.text('3 h ago'), findsOneWidget, reason: 'by any means');
    expect(find.text('5 h ago'), findsOneWidget, reason: 'heard directly');
    expect(tester.widget<SnrReading>(find.byType(SnrReading)).db, 7.5);
    expect(find.text('never'), findsOneWidget, reason: 'the last advert');
    expect(find.text('Trail'), findsOneWidget);
    expect(find.text('No answer yet'), findsOneWidget);
    await app.close();
  });

  testWidgets('a clock that is wrong gives no age', (tester) async {
    final app = await open(
      tester,
      prepare: (radio) => radio.contacts
        ..removeWhere((c) => c[1] == 2)
        ..add(
          contactFrame('Bo', keyByte: 2, lastModified: 10, lastAdvert: 86400),
        ),
    );
    expect(find.text('Time not known'), findsNWidgets(2));
    expect(find.textContaining('days ago'), findsNothing);
    await app.close();
  });

  testWidgets('the switches decide what they may read', (tester) async {
    // Chosen contacts get the battery level and position, nobody the rest.
    final app = await open(tester, prepare: (r) => r.telemetry = 1 | 1 << 2);
    await scrollTo(app, tester, keyed('node-read-sensors'));
    expect(
      find.descendant(
        of: keyed('node-read-sensors'),
        matching: find.text('Your radio’s own setting gives this to nobody.'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: keyed('node-read-battery'),
        matching: find.textContaining('own setting'),
      ),
      findsNothing,
    );

    await app.tap(keyed('node-read-position'));
    expect(await flags(app), contactFlagBattery | contactFlagLocation);
    expect(toggle(tester, 'node-read-battery').value, isTrue);
    expect(toggle(tester, 'node-read-position').value, isTrue);
    await app.tap(keyed('node-read-battery'));
    expect(await flags(app), 0);
    expect(toggle(tester, 'node-read-position').value, isFalse);

    // Control over the radio is asked about first.
    await scrollTo(app, tester, keyed('node-allow-cli'));
    await app.tap(keyed('node-allow-cli'));
    expect(find.text('Give Bo control of your radio?'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(await flags(app), 0);
    await app.tap(keyed('node-allow-cli'));
    await app.tap(find.text('Allow'));
    expect(await flags(app), contactFlagRemoteCommands);
    expect(toggle(tester, 'node-allow-cli').value, isTrue);

    await app.setConnected(false);
    expect(toggle(tester, 'node-allow-cli').onChanged, isNull);
    await app.close();
  });

  testWidgets('everything else is there, and removing closes the page', (
    tester,
  ) async {
    final app = await open(tester);
    for (final text in [
      'Compass',
      'Copy coordinates',
      'Follow 15 min',
      'Terrain',
      'Journal',
      'Share signed contact card',
      'Forget last advert time',
    ]) {
      await scrollTo(app, tester, find.text(text));
      expect(find.text(text), findsOneWidget);
    }
    await scrollTo(app, tester, find.text('Use their command line'));
    await app.tap(find.text('Use their command line'));
    expect(find.byType(TrustedConsoleScreen), findsOneWidget);
    await app.settle(); // until the page under it is out of the way
    await app.tap(find.byTooltip('Back'));
    await app.settle();
    await scrollTo(app, tester, find.text('Pass on to nearby radios'));
    await app.tap(find.text('Pass on to nearby radios'));
    expect(app.radio.shared, [2]);

    // Until the notice, which covers the end of the page, has gone.
    await tester.pump(const Duration(seconds: 5));
    await app.settle();
    await scrollTo(app, tester, find.text('Remove contact'));
    await app.tap(find.text('Remove contact'));
    await app.tap(find.text('Cancel'));
    expect(find.byType(NodePage), findsOneWidget);
    await app.tap(find.text('Remove contact'));
    await app.tap(find.text('Remove'));
    await app.settle();
    expect(find.byType(NodePage), findsNothing);
    expect(app.radio.contacts, hasLength(2));
    await app.close();
  });

  testWidgets('removing closes the page, also when it shows at once', (
    tester,
  ) async {
    final app = await open(
      tester,
      overrides: [
        storeProvider.overrideWith(
          (ref) => _SlowStore(ref.watch(databaseProvider)),
        ),
      ],
    );
    await scrollTo(app, tester, find.text('Remove contact'));
    await app.tap(find.text('Remove contact'));
    await app.tap(find.text('Remove'));
    await app.settle(20);
    expect(find.byType(NodePage), findsNothing);
    expect(find.text('open'), findsOneWidget);
    await app.close();
  });

  testWidgets('a repeater opens, and has no switches', (tester) async {
    final app = await open(tester, byte: 3);
    expect(find.text('Repeater · Direct'), findsOneWidget);
    expect(find.text('Trace route'), findsOneWidget);
    expect(find.text('Message'), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    await app.tap(find.text('Open'));
    expect(find.byType(ServerScreen), findsOneWidget);
    await app.close();
  });

  testWidgets('nothing of them shows under the cover', (tester) async {
    final app = await open(tester);
    ProviderScope.containerOf(tester.element(find.byType(NodePage)))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle();
    expect(find.text('Bo'), findsNothing);
    expect(find.textContaining('0202'), findsNothing);
    await app.close();
  });

  testWidgets('a button says what it does to a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await open(tester);
    expect(
      tester.getSemantics(find.text('Share')),
      isSemantics(label: 'Share', isButton: true, hasTapAction: true),
    );
    expect(find.bySemanticsLabel('Photo or colour'), findsOneWidget);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    semantics.dispose();
    await app.close();
  });

  for (final (language, size) in [
    ('en', const Size(320, 640)),
    ('de', const Size(360, 640)),
    ('hu', const Size(320, 640)),
    ('ja', const Size(740, 360)),
  ]) {
    testWidgets('fits large text in $language at ${size.width.round()}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await open(
        tester,
        prepare: (radio) => radio.telemetry = 2 << 2,
        before: (app) => recordSighting(
          app.db,
          app.radioKey,
          nodeKey: _key(2),
          at: DateTime.now(),
          hops: 0,
          snr: -12.5,
        ),
        locale: Locale(language),
        textScale: 2,
      );
      final list = find
          .descendant(
            of: find.byType(NodePage),
            matching: find.byType(Scrollable),
          )
          .first;
      final position = tester.state<ScrollableState>(list).position;
      while (position.pixels < position.maxScrollExtent) {
        position.jumpTo(
          (position.pixels + 200).clamp(0, position.maxScrollExtent),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
      await app.close();
    });
  }
}
