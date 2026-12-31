// Which repeater IDs are free, and making a key for one.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/key_maker.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/key_maker_screen.dart';
import 'package:notoryx_core/screens/repeater_ids_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

class _Search implements KeySearch {
  _Search(this.start);

  final Uint8List start;
  final _events = StreamController<KeySearchEvent>();
  bool cancelled = false;

  void say(KeySearchEvent event) => _events.add(event);
  void fail() => _events.addError(StateError('no'));

  @override
  Stream<KeySearchEvent> get events => _events.stream;

  @override
  void cancel() => cancelled = true;
}

void _repeaters(ScriptedRadio radio) => radio.contacts.addAll([
  contactFrame('Ridge Relay', keyByte: 0xA1, type: NodeType.repeater),
  contactFrame('Lake Relay', keyByte: 0xB2, type: NodeType.repeater),
]);

void main() {
  group('IDs', () {
    testWidgets('one, two or three bytes, with people counted if wanted', (
      tester,
    ) async {
      final app = await ConnectedApp.open(
        tester,
        home: (_) => const RepeaterIdsScreen(),
        prepare: _repeaters,
      );
      expect(
        find.text('Nodes: 2. IDs in use: 2. Shared: 0. Free: 252.'),
        findsOneWidget,
      );
      await app.tap(find.text('3 bytes'));
      expect(find.textContaining('Free: 16,646,142.'), findsOneWidget);
      await app.tap(find.byKey(const ValueKey('rid-everyone')));
      expect(
        find.text('Nodes: 3. IDs in use: 3. Shared: 0. Free: 16,646,141.'),
        findsOneWidget,
      );
      await app.scrollTo(find.byKey(const ValueKey('rid-more')));
      final chips = tester.widgetList<ActionChip>(find.byType(ActionChip));
      expect(chips, hasLength(12));
      for (final c in chips) {
        final id = (c.label as Text).data!;
        expect(id, hasLength(6));
        expect(id.substring(0, 2), isNot(anyOf('00', 'FF')));
      }
      await app.scrollTo(find.textContaining('only knows the nodes'));
      await app.close();
    });

    testWidgets('a look-up says who has one, or offers to make it', (
      tester,
    ) async {
      final app = await ConnectedApp.open(
        tester,
        home: (_) => const RepeaterIdsScreen(),
        prepare: _repeaters,
        overrides: [keySpeedProvider.overrideWith((_) async => 100000)],
      );
      final field = find.byKey(const ValueKey('rid-lookup'));
      await tester.enterText(field, 'a1a1');
      await app.settle();
      expect(find.text('A1A1 is in use. Nodes with it: 1.'), findsOneWidget);
      expect(find.text('Ridge Relay'), findsOneWidget);
      await tester.enterText(field, '00');
      await app.settle();
      expect(find.textContaining('can’t be used'), findsOneWidget);
      expect(find.byKey(const ValueKey('rid-make')), findsNothing);
      await tester.enterText(field, 'c3d4e5');
      await app.settle();
      expect(find.text('C3D4E5 is free.'), findsOneWidget);
      await app.tap(find.byKey(const ValueKey('rid-make')));
      expect(find.byType(KeyMakerScreen), findsOneWidget);
      // 16,777,216 tries at 100,000 a second.
      expect(find.textContaining('2 min 48 s'), findsOneWidget);
      await app.close();
    });
  });

  group('making a key', () {
    final searches = <_Search>[];
    final keys = (
      publicKey: Uint8List.fromList(List.filled(32, 0xC3)),
      privateKey: Uint8List.fromList(List.filled(64, 0x5D)),
    );
    final secret = '5d' * 64;
    setUp(searches.clear);

    Future<ConnectedApp> open(WidgetTester tester, {bool covered = false}) =>
        ConnectedApp.open(
          tester,
          home: (_) => const KeyMakerScreen(start: 'C3'),
          overrides: [
            keySpeedProvider.overrideWith((_) async => 100000),
            keySearchProvider.overrideWithValue((start) {
              searches.add(_Search(start));
              return searches.last;
            }),
            if (covered) coverModeProvider.overrideWithBuild((_, _) => true),
          ],
        );

    testWidgets('can be stopped, and stops when the page closes', (
      tester,
    ) async {
      final app = await open(tester);
      expect(find.byKey(const ValueKey('rid-estimate')), findsOneWidget);
      await app.tap(find.byKey(const ValueKey('rid-begin')));
      expect(searches.single.start, [0xC3]);
      searches.single.say(const KeysTried(1500));
      await app.settle(3);
      expect(find.text('Tried so far: 1,500'), findsOneWidget);
      await app.tap(find.byKey(const ValueKey('rid-cancel')));
      expect(searches.single.cancelled, isTrue);
      await app.tap(find.byKey(const ValueKey('rid-begin')));
      await app.close();
      expect(searches.last.cancelled, isTrue);
    });

    testWidgets('the private key is hidden, and copied as a secret', (
      tester,
    ) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          calls.add(call);
          if (call.method == 'Clipboard.getData') return {'text': secret};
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
      await app.tap(find.byKey(const ValueKey('rid-begin')));
      searches.single.say(KeyFound(keys, 400));
      await app.settle(3);
      await app.scrollTo(find.byKey(const ValueKey('rid-copy-private')));
      expect(find.text(secret), findsNothing);
      await app.tap(find.byKey(const ValueKey('rid-show')));
      expect(find.text(secret), findsOneWidget);
      await app.tap(find.byKey(const ValueKey('rid-show')));
      expect(find.text(secret), findsNothing);

      calls.clear();
      await app.tap(find.byKey(const ValueKey('rid-copy-private')));
      expect(find.textContaining('Private key copied'), findsOneWidget);
      await tester.pump(keyClipboardFor);
      await app.settle(3);
      final sets = calls.where((c) => c.method == 'Clipboard.setData');
      expect((sets.last.arguments as Map)['text'], isEmpty);
      await app.close();
    });

    testWidgets('an error is said, and it can be tried again', (tester) async {
      final app = await open(tester);
      await app.tap(find.byKey(const ValueKey('rid-begin')));
      searches.single.fail();
      await app.settle(3);
      expect(
        find.textContaining('stopped because of an error'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('rid-begin')), findsOneWidget);
      await app.close();
    });

    testWidgets('00 and FF can’t be begun', (tester) async {
      final app = await open(tester);
      for (final bad in ['00', 'FF12', 'A', '']) {
        await tester.enterText(find.byKey(const ValueKey('rid-start')), bad);
        await app.settle(2);
        final button = tester.widget<FilledButton>(
          find.byKey(const ValueKey('rid-begin')),
        );
        expect(button.onPressed, isNull, reason: bad);
      }
      await app.close();
    });

    testWidgets('nothing of it shows under the cover', (tester) async {
      final app = await open(tester, covered: true);
      expect(find.byKey(const ValueKey('rid-start')), findsNothing);
      await app.close();
    });
  });
}
