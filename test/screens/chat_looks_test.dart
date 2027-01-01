// How a chat is used: replying by swipe and mouse, Enter, the plus menu, the
// title bar's menu, bubbles, and the note about adding each other.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/appearance.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/theme/core_palette.dart';
import 'package:notoryx_core/widgets/fade_in.dart';
import 'package:notoryx_core/widgets/swipe_to_reply.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

const trail = 'c:1';
final alice = Threads.direct('01' * 32);

void main() {
  Future<ConnectedApp> openChat(
    WidgetTester tester, {
    String thread = trail,
    List<String> posts = const [],
    void Function(ScriptedRadio radio)? prepare,
    double textScale = 1,
    Locale locale = const Locale('en'),
  }) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    return ConnectedApp.open(
      tester,
      prepare: prepare,
      textScale: textScale,
      locale: locale,
      before: (app) async {
        for (final (i, text) in posts.indexed) {
          await app.store.saveIncoming(
            app.radioKey,
            channelPost(text, 1700000000 + i, slot: 1),
          );
        }
      },
      home: (_) => ConversationScreen(
        thread: thread,
        title: thread == trail ? '#trail' : 'Alice',
        isChannel: thread == trail,
      ),
    );
  }

  TextEditingController box(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!;

  final replying = find.byTooltip('Cancel reply');
  final plus = find.byKey(const ValueKey('chat-plus'));
  final menu = find.byKey(const ValueKey('chat-menu'));

  /// Counts the small buzzes.
  List<Object?> buzzes(WidgetTester tester) {
    final felt = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') felt.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    return felt;
  }

  group('swiping a message', () {
    Future<void> pull(
      WidgetTester tester,
      Offset from,
      double by, {
      PointerDeviceKind kind = PointerDeviceKind.touch,
    }) async {
      final finger = await tester.startGesture(from, kind: kind);
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(Offset(by / 10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await tester.pump();
    }

    testWidgets('far enough replies to it, with a buzz', (tester) async {
      final felt = buzzes(tester);
      final app = await openChat(tester, posts: ['Ridge: hi']);
      final at = tester.getCenter(find.text('hi'));
      await pull(tester, at, replyPull - 10);
      await app.settle();
      expect(replying, findsNothing);
      expect(felt, isEmpty);

      await pull(tester, at, -replyPull * 2);
      await app.settle();
      expect(replying, findsNothing, reason: 'the other way');

      await pull(tester, at, replyPull + 10);
      await app.settle();
      expect(replying, findsOneWidget);
      expect(felt, ['HapticFeedbackType.lightImpact']);
      expect(tester.getCenter(find.text('hi').first).dx, at.dx);

      await tester.enterText(find.byType(TextField), 'yes');
      await app.tap(find.byTooltip('Send'));
      expect(app.radio.sentTexts.single, '@[Ridge] yes');
      await app.close();
    });

    testWidgets('works in a direct chat too', (tester) async {
      final app = await openChat(tester, thread: alice);
      await tester.enterText(find.byType(TextField), 'ping');
      await app.tap(find.byTooltip('Send'));
      await pull(tester, tester.getCenter(find.text('ping')), 90);
      await app.settle();
      expect(replying, findsOneWidget);
      await app.close();
    });

    testWidgets('leaves the side of the screen to Back', (tester) async {
      final app = await openChat(tester, posts: ['Ridge: hi there']);
      final row = tester.getRect(find.text('hi there'));
      await pull(tester, Offset(27, row.center.dy), 120);
      await app.settle();
      expect(replying, findsNothing);
      await pull(tester, Offset(30, row.center.dy), 120);
      await app.settle();
      expect(replying, findsOneWidget);
      await app.close();
    });

    testWidgets('two fingers change the text size and reply to nothing', (
      tester,
    ) async {
      final app = await openChat(tester, posts: ['Ridge: ${'hi there ' * 20}']);
      final at = tester.getCenter(find.textContaining('hi there'));
      final a = await tester.startGesture(at);
      final b = await tester.startGesture(
        at + const Offset(40, 0),
        pointer: 99,
      );
      for (var i = 0; i < 10; i++) {
        await b.moveBy(const Offset(12, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await app.settle();
      expect(replying, findsNothing);
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(TextField)),
      );
      expect(scope.read(appearanceProvider).chatScale, greaterThan(1));
      await app.close();
    });

    testWidgets('a finger the system takes away replies to nothing', (
      tester,
    ) async {
      final app = await openChat(tester, posts: ['Ridge: hi']);
      final finger = await tester.startGesture(
        tester.getCenter(find.text('hi')),
      );
      await finger.moveBy(const Offset(50, 0));
      await finger.moveBy(const Offset(50, 0));
      await finger.cancel();
      await app.settle();
      expect(replying, findsNothing);
      await app.close();
    });

    testWidgets('a mouse does not swipe', (tester) async {
      final app = await openChat(tester, posts: ['Ridge: hi']);
      await pull(
        tester,
        tester.getCenter(find.text('hi')),
        90,
        kind: PointerDeviceKind.mouse,
      );
      await app.settle();
      expect(replying, findsNothing);
      await app.close();
    });
  });

  group('without a touch screen', () {
    testWidgets('right click opens the menu, and a button replies', (
      tester,
    ) async {
      final app = await openChat(tester, posts: ['Ridge: hi']);
      final hover = find.byKey(const ValueKey('hover-reply'));
      expect(hover, findsNothing);
      final before = tester.getRect(find.text('hi'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: before.center);
      await tester.pump();
      expect(hover, findsOneWidget);
      expect(tester.getRect(find.text('hi')), before, reason: 'nothing moves');
      await tester.tap(hover);
      await app.settle();
      expect(replying, findsOneWidget);
      await mouse.removePointer();

      await tester.tap(find.text('hi').first, buttons: kSecondaryButton);
      await app.settle();
      expect(find.byKey(const ValueKey('message-copy')), findsOneWidget);
      await app.close();
    });

    testWidgets('the keyboard reaches a message and its menu', (tester) async {
      final app = await openChat(tester, posts: ['Ridge: hi']);
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final at = FocusManager.instance.primaryFocus?.context;
        if (at?.findAncestorWidgetOfExactType<SwipeToReply>() != null) break;
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(find.byKey(const ValueKey('message-copy')), findsOneWidget);
      await app.close();
    });

    testWidgets('a screen reader has Reply as an action', (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await openChat(tester, posts: ['Ridge: one', 'Ridge: two']);
      final row = tester.getSemantics(find.text('two'));
      final ids = row.getSemanticsData().customSemanticsActionIds!;
      expect(
        ids.map((id) => CustomSemanticsAction.getAction(id)!.label),
        contains('Reply'),
      );
      expect(row.label, contains('Ridge'), reason: 'though it shows once');
      await app.close();
      semantics.dispose();
    });
  });

  group('the message box', () {
    testWidgets('Enter sends, with Shift it starts a new line', (tester) async {
      final app = await openChat(tester);
      await tester.enterText(find.byType(TextField), 'one');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await app.settle();
      expect(box(tester).text, 'one\n');
      expect(app.radio.sentTexts, isEmpty);

      box(tester).value = const TextEditingValue(
        text: 'one\ntwo',
        selection: TextSelection.collapsed(offset: 7),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(app.radio.sentTexts, ['one\ntwo']);
      expect(box(tester).text, isEmpty);
      // And it is ready for the next one.
      expect(
        tester
            .state<EditableTextState>(find.byType(EditableText))
            .widget
            .focusNode
            .hasFocus,
        isTrue,
      );
      await app.close();
    });

    testWidgets('Enter stays with letters that are being put together', (
      tester,
    ) async {
      final app = await openChat(tester);
      await tester.showKeyboard(find.byType(TextField));
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'やま',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(app.radio.sentTexts, isEmpty);
      await app.close();
    });

    testWidgets('a phone has a send key, which keeps the keyboard', (
      tester,
    ) async {
      final app = await openChat(tester);
      await tester.enterText(find.byType(TextField), 'on my way');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await app.settle();
      expect(app.radio.sentTexts, ['on my way']);
      expect(tester.testTextInput.isVisible, isTrue);
      await app.close();
    });

    testWidgets('Send is off while empty, and holding it schedules', (
      tester,
    ) async {
      final felt = buzzes(tester);
      final app = await openChat(tester);
      IconButton send() => tester.widget(
        find.ancestor(
          of: find.byIcon(Icons.send),
          matching: find.byType(IconButton),
        ),
      );
      expect(send().onPressed, isNull);
      await tester.enterText(find.byType(TextField), '  ');
      await tester.pump();
      expect(send().onPressed, isNull);
      await tester.enterText(find.byType(TextField), 'back at six');
      await tester.pump();
      expect(send().onPressed, isNotNull);

      await tester.longPress(find.byIcon(Icons.send));
      await app.settle();
      expect(find.text('In 1 hour'), findsOneWidget);
      expect(app.radio.sentTexts, isEmpty);
      Navigator.of(tester.element(find.text('In 1 hour'))).pop();
      await app.settle();
      felt.clear();
      await app.tap(find.byTooltip('Send'));
      expect(app.radio.sentTexts, ['back at six']);
      expect(felt, ['HapticFeedbackType.lightImpact']);
      await app.close();
    });

    testWidgets('one plus menu in words, and room to type on a small phone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await openChat(tester, textScale: 2, posts: ['Ridge: hi']);
      expect(
        tester.getSize(find.byType(TextField)).width,
        greaterThan(360 / 2),
      );
      await app.tap(plus);
      for (final words in ['Quick messages', 'My position', 'A contact']) {
        expect(find.text(words), findsOneWidget);
      }
      Navigator.of(tester.element(find.text('My position'))).pop();
      await app.settle();
      await app.tap(menu);
      expect(find.text('Region for this channel'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await app.close();
    });
  });

  group('the title bar', () {
    testWidgets('has the name and the route on the left', (tester) async {
      final app = await openChat(tester, thread: alice);
      expect(tester.getTopLeft(find.text('Alice').first).dx, lessThan(60));
      expect(find.byKey(const ValueKey('chat-route')), findsOneWidget);
      await app.tap(menu);
      await app.tap(find.byKey(const ValueKey('chat-menu-route')));
      await app.settle(15);
      expect(find.byType(ConversationScreen), findsNothing);
      await app.close();
    });

    testWidgets('clears the chat once that is confirmed', (tester) async {
      final app = await openChat(tester, posts: ['Ridge: hi']);
      await app.tap(menu);
      await app.tap(find.byKey(const ValueKey('chat-menu-clear')));
      await app.tap(find.text('Cancel'));
      expect(find.text('hi'), findsOneWidget);
      await app.tap(menu);
      await app.tap(find.byKey(const ValueKey('chat-menu-clear')));
      await app.tap(find.widgetWithText(TextButton, 'Clear chat'));
      expect(find.text('hi'), findsNothing);
      expect(find.text('No messages yet'), findsOneWidget);
      await app.close();
    });
  });

  group('bubbles', () {
    testWidgets('a run shows the name once and sits closer', (tester) async {
      final app = await openChat(
        tester,
        posts: ['Ridge: one', 'Ridge: two', 'Camp: three', 'Ridge: four'],
      );
      expect(find.text('Ridge'), findsNWidgets(2));
      expect(find.text('Camp'), findsOneWidget);
      expect(
        tester
            .renderObject<RenderParagraph>(
              find.descendant(
                of: find.text('one'),
                matching: find.byType(RichText),
              ),
            )
            .text
            .style!
            .fontSize,
        16,
      );
      await app.close();
    });

    testWidgets('a wide chat keeps its two sides together', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await openChat(tester, posts: ['Ridge: ${'walk ' * 60}']);
      final text = tester.getRect(find.textContaining('walk'));
      expect(text.left, greaterThan(340));
      expect(text.width, inInclusiveRange(600, 920 * 0.84));
      await app.close();
    });

    testWidgets('one that failed is red', (tester) async {
      final app = await openChat(
        tester,
        thread: alice,
        prepare: (r) => r.refuseText = true,
      );
      await tester.enterText(find.byType(TextField), 'ping');
      await app.tap(find.byTooltip('Send'));
      final colours = tester
          .widgetList<Container>(
            find.ancestor(
              of: find.text('ping'),
              matching: find.byType(Container),
            ),
          )
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .map((d) => d.color);
      expect(
        colours,
        contains(
          failedBubble(CorePalette.of(tester.element(find.text('ping')))),
        ),
      );
      await app.close();
    });

    for (final still in [false, true]) {
      testWidgets(
        'a new one fades in${still ? ', but not with less motion' : ''}',
        (tester) async {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              FakeAccessibilityFeatures(disableAnimations: still);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
          final app = await openChat(tester, posts: ['Ridge: one']);
          double opacity(String text) => tester
              .widget<FadeTransition>(
                find
                    .descendant(
                      of: find.ancestor(
                        of: find.text(text),
                        matching: find.byType(FadeIn),
                      ),
                      matching: find.byType(FadeTransition),
                    )
                    .first,
              )
              .opacity
              .value;
          expect(opacity('one'), 1);
          await tester.runAsync(
            () => app.store.saveIncoming(
              app.radioKey,
              channelPost('Ridge: two', 1700000009, slot: 1),
            ),
          );
          for (var i = 0; find.text('two').evaluate().isEmpty; i++) {
            expect(i, lessThan(50));
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await tester.pump();
          }
          expect(opacity('two'), still ? 1 : lessThan(0.5));
          expect(opacity('one'), 1);
          await app.settle();
          expect(opacity('two'), 1);
          await app.close();
        },
      );
    }
  });

  group('the note about adding each other', () {
    final note = find.byKey(const ValueKey('add-each-other'));

    testWidgets('can be closed for good', (tester) async {
      final app = await openChat(tester, thread: alice);
      expect(note, findsOneWidget);
      await app.tap(find.byKey(const ValueKey('add-each-other-close')));
      expect(note, findsNothing);
      expect(
        await app.run(
          () => app.store.setting('add_each_other:${app.radioKey}'),
        ),
        contains('01' * 32),
      );
      await app.close();
    });

    testWidgets('goes once they have written, also when that is cleared', (
      tester,
    ) async {
      final app = await openChat(tester, thread: alice);
      expect(note, findsOneWidget);
      await app.run(
        () => app.store.saveIncoming(
          app.radioKey,
          ContactMessage(
            senderPrefix: Uint8List(6)..fillRange(0, 6, 1),
            pathLength: pathUnknown,
            type: TextType.plain,
            timestamp: 1700000000,
            text: 'hello',
          ),
        ),
      );
      expect(find.text('hello'), findsOneWidget);
      expect(note, findsNothing);
      await app.run(() => app.store.clearThread(app.radioKey, alice));
      expect(find.text('hello'), findsNothing);
      expect(note, findsNothing);
      await app.close();
    });
  });
}
