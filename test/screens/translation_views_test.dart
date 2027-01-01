import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/chat_translation.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/short_letters.dart';
import 'package:notoryx_core/app/translate.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/message_options_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_translator.dart';
import '../support/radio_frames.dart';

const _german = 'Das Treffen ist heute Abend am Fluss';

void main() {
  Future<ConnectedApp> openChat(
    WidgetTester tester,
    FakeTranslator? translator, {
    Future<void> Function(TranslationChoices choices)? setUp,
    List<String> posts = const [],
    double textScale = 1,
  }) => ConnectedApp.open(
    tester,
    textScale: textScale,
    overrides: [translatorProvider.overrideWithValue(translator)],
    before: (app) async {
      await setUp?.call(TranslationChoices(app.store));
      for (final (i, post) in posts.indexed) {
        await app.store.saveIncoming(
          app.radioKey,
          channelPost(post, 1700000000 + i, slot: 1),
        );
      }
    },
    home: (_) => ConversationScreen(
      thread: Threads.channel(1),
      title: '#trail',
      isChannel: true,
    ),
  );
  Finder box() => find.byType(TextField);
  String typed(WidgetTester tester) =>
      tester.widget<TextField>(box()).controller!.text;

  testWidgets('a translation stands under the original', (tester) async {
    final t = FakeTranslator()..models.add('de');
    final app = await openChat(
      tester,
      t,
      setUp: (c) => c.setReads(on: true),
      posts: ['Ann: $_german', 'Bob: We are at the river now'],
    );
    expect(find.text(_german), findsOneWidget);
    expect(find.text('[en] $_german'), findsOneWidget);
    expect(find.text('Translated from Deutsch'), findsOneWidget);
    expect(find.byKey(const ValueKey('language-offer')), findsNothing);

    final container = ProviderScope.containerOf(tester.element(box()));
    container.read(coverModeProvider.notifier).raise();
    await app.settle();
    expect(find.text('[en] $_german'), findsNothing);
    await app.close();
  });

  testWidgets('nothing is translated unless asked for', (tester) async {
    final t = FakeTranslator()..models.add('de');
    final app = await openChat(tester, t, posts: ['Ann: $_german']);
    expect(find.text(_german), findsOneWidget);
    expect(t.asked, isEmpty);
    await tester.enterText(box(), 'See you at the river');
    await app.settle();
    expect(find.byKey(const ValueKey('translate-box')), findsNothing);
    await app.close();
  });

  testWidgets('a missing language is offered once, and asks before loading', (
    tester,
  ) async {
    final t = FakeTranslator();
    final app = await openChat(
      tester,
      t,
      setUp: (c) => c.setReads(on: true),
      posts: ['Ann: $_german', 'Bob: $_german morgen'],
    );
    expect(find.textContaining('are in Deutsch'), findsOneWidget);
    await app.tap(find.text('Download'));
    expect(t.downloaded, isEmpty);
    await app.tap(find.text('Download').last);
    expect(t.downloaded, ['de']);
    expect(find.text('[en] $_german'), findsOneWidget);
    expect(find.byKey(const ValueKey('language-offer')), findsNothing);
    await app.close();
  });

  testWidgets('a declined language is not offered again', (tester) async {
    final t = FakeTranslator();
    final app = await openChat(
      tester,
      t,
      setUp: (c) => c.setReads(on: true),
      posts: ['Ann: $_german'],
    );
    await app.tap(find.text('No thanks'));
    expect(find.byKey(const ValueKey('language-offer')), findsNothing);
    final setup = await app.run(() => readTranslationSetup(app.store));
    expect(setup.declined, ['de']);
    expect(t.downloaded, isEmpty);
    await app.close();
  });

  testWidgets('what is written is translated into the box, never sent', (
    tester,
  ) async {
    final t = FakeTranslator()
      ..models.add('de')
      ..makes = (s) => s.toUpperCase();
    final app = await openChat(tester, t, setUp: (c) => c.setWrites(on: true));
    await tester.enterText(box(), 'We meet @[Sam] at 7');
    await app.settle();
    await app.tap(find.byKey(const ValueKey('translate-box')));
    await app.tap(find.text('Deutsch'));
    expect(typed(tester), 'WE MEET @[Sam] AT 7');
    expect(find.text('Original: We meet @[Sam] at 7'), findsOneWidget);
    expect(
      await app.run(
        () => app.store
            .watchThread(app.radioKey, Threads.channel(1), newest: 5)
            .first,
      ),
      isEmpty,
    );
    await app.tap(find.text('Undo'));
    expect(typed(tester), 'We meet @[Sam] at 7');
    // The language is remembered for this chat.
    expect(find.text('Translate to Deutsch'), findsOneWidget);
    await tester.enterText(box(), 'SOS we are at the river');
    await app.settle();
    expect(find.byKey(const ValueKey('translate-box')), findsNothing);
    await app.close();
  });

  testWidgets('a failure and a too long result are told', (tester) async {
    final t = FakeTranslator()
      ..models.add('de')
      ..fails = true;
    final app = await openChat(tester, t, setUp: (c) => c.setWrites(on: true));
    await tester.enterText(box(), 'We are at the river');
    await app.settle();
    await app.tap(find.byKey(const ValueKey('translate-box')));
    await app.tap(find.text('Deutsch'));
    expect(typed(tester), 'We are at the river');
    expect(find.text('Couldn’t translate that.'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(box())).removeCurrentSnackBar();
    t
      ..fails = false
      ..makes = (s) => s * 12;
    await app.tap(find.byKey(const ValueKey('translate-box')));
    expect(typed(tester), 'We are at the river' * 12);
    expect(find.textContaining('too long for one message'), findsOneWidget);
    await app.close();
  });

  testWidgets('the choices for a chat, and short letters counted', (
    tester,
  ) async {
    final t = FakeTranslator();
    final app = await openChat(tester, t, setUp: (c) => c.setReads(on: true));
    final text = 'оса ' * 22;
    await tester.enterText(box(), text);
    await app.settle();
    int counted() => int.parse(
      tester.widget<TextField>(box()).decoration!.counterText!.split('/').first,
    );
    final before = counted();
    await app.tap(find.byKey(const ValueKey('chat-menu')));
    await app.tap(find.text('Text in this chat'));
    await app.tap(find.byKey(const ValueKey('chat-short-letters')));
    await app.tap(find.byKey(const ValueKey('chat-translate')));
    final setup = await app.run(() => readTranslationSetup(app.store));
    expect(setup.notIn, hasLength(1));
    await tester.tapAt(const Offset(10, 10));
    await app.settle();
    final decoration = tester.widget<TextField>(box()).decoration!;
    // Half the bytes may bring it under where the counter shows.
    if (decoration.counterText != null) expect(counted(), lessThan(before));
    expect(typed(tester), text, reason: 'the box keeps what was typed');
    await app.tap(find.byTooltip('Send'));
    final sent = await app.run(
      () => app.store
          .watchThread(app.radioKey, Threads.channel(1), newest: 5)
          .first,
    );
    expect(sent.single.body, withShortLetters(text.trim()));
    expect(sent.single.body, isNot(text.trim()));
    await app.close();
  });

  testWidgets('without a translator and Cyrillic the button only compresses', (
    tester,
  ) async {
    final app = await openChat(tester, null);
    await app.tap(find.byKey(const ValueKey('chat-menu')));
    await app.tap(find.text('Compress messages in this chat'));
    expect(find.byKey(const ValueKey('chat-compress')), findsNothing);
    await app.tap(find.byKey(const ValueKey('chat-menu')));
    expect(find.text('Compression on: tap to send plain text'), findsOneWidget);
    await app.close();
  });

  testWidgets('the options are kept, and say when there is no translator', (
    tester,
  ) async {
    final t = FakeTranslator();
    var app = await ConnectedApp.open(
      tester,
      overrides: [translatorProvider.overrideWithValue(t)],
      home: (_) => const MessageOptionsScreen(),
    );
    await app.scrollTo(find.byKey(const ValueKey('translate-read')));
    await app.tap(find.byKey(const ValueKey('translate-read')));
    await app.scrollTo(find.byKey(const ValueKey('translate-to')));
    await app.tap(find.byKey(const ValueKey('translate-to')));
    await app.tap(find.text('Español'));
    await app.scrollTo(find.byKey(const ValueKey('translate-write')));
    await app.tap(find.byKey(const ValueKey('translate-write')));
    final setup = await app.run(() => readTranslationSetup(app.store));
    expect((setup.reads, setup.readIn, setup.writes), (true, 'es', true));
    await app.close();

    app = await ConnectedApp.open(
      tester,
      overrides: [translatorProvider.overrideWithValue(null)],
      home: (_) => const MessageOptionsScreen(),
    );
    await app.scrollTo(find.byKey(const ValueKey('translate-write')));
    expect(find.textContaining('isn’t available on this'), findsNWidgets(2));
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const ValueKey('translate-write')))
          .onChanged,
      isNull,
    );
    await app.close();
  });

  testWidgets('all of it fits a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final t = FakeTranslator();
    final app = await openChat(
      tester,
      t,
      textScale: 2,
      setUp: (c) async {
        await c.setReads(on: true);
        await c.setWrites(on: true);
      },
      posts: ['Ann: $_german'],
    );
    expect(tester.takeException(), isNull);
    await tester.enterText(box(), 'We are at the river');
    await app.settle();
    expect(tester.takeException(), isNull);
    await app.tap(find.byKey(const ValueKey('chat-menu')));
    await app.tap(find.text('Text in this chat'));
    expect(tester.takeException(), isNull);
    await app.close();
  });
}
