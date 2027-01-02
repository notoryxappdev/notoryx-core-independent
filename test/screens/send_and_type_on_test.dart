// Typing and sending on while a message is still on its way to the radio.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_radio_link.dart';

final _thread = Threads.channel(1);

/// Keeps the radio's answers to posts back until [release].
class _SlowRadio {
  _SlowRadio(ConnectedApp app) : _link = app.radio.link {
    final answer = _link.onSend!;
    _link.onSend = (Uint8List frame) {
      final replies = answer(frame);
      if (frame[0] != CommandCode.sendChannelText || !slow) return replies;
      _kept.addAll(replies);
      return const [];
    };
  }

  final FakeRadioLink _link;
  bool slow = true;
  final _kept = <List<int>>[];

  void release() {
    final now = [..._kept];
    _kept.clear();
    for (final reply in now) {
      _link.emit(reply);
    }
  }
}

void main() {
  Future<ConnectedApp> open(WidgetTester tester) => ConnectedApp.open(
    tester,
    home: (_) => Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ConversationScreen(
                thread: _thread,
                title: '#trail',
                isChannel: true,
              ),
            ),
          ),
          child: const Text('Open the chat'),
        ),
      ),
    ),
  );

  final box = find.byType(TextField);
  String typed(WidgetTester tester) =>
      tester.widget<TextField>(box).controller!.text;
  final send = find.widgetWithIcon(IconButton, Icons.send);

  testWidgets('what is typed right after Send stays in the box', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.text('Open the chat'));
    final radio = _SlowRadio(app);
    await tester.enterText(box, 'one');
    await tester.pump();
    await tester.tap(send);
    await tester.pump();
    expect(typed(tester), isEmpty);
    await tester.enterText(box, 'two');
    await app.settle();
    radio.release();
    await app.settle();
    expect(app.radio.sentTexts, ['one']);
    expect(typed(tester), 'two');
    await app.close();
  });

  testWidgets('a second Send goes out after the first, and only once', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.text('Open the chat'));
    final radio = _SlowRadio(app);
    await tester.enterText(box, 'one');
    await tester.pump();
    await tester.tap(send);
    await tester.pump();
    // A double tap on an empty box does nothing.
    await tester.tap(send);
    await tester.enterText(box, 'two');
    await app.settle();
    await tester.tap(send);
    await tester.pump();
    await tester.enterText(box, 'two and a half');
    await app.settle();
    expect(app.radio.sentTexts, ['one']);
    radio.slow = false;
    radio.release();
    await app.settle(16);
    expect(app.radio.sentTexts, ['one', 'two']);
    expect(typed(tester), 'and a half');
    await app.close();
  });

  testWidgets('one that is too long comes back to the box', (tester) async {
    final app = await open(tester);
    await app.tap(find.text('Open the chat'));
    final long = 'a' * 400;
    await tester.enterText(box, long);
    await tester.pump();
    await tester.tap(send);
    await app.settle();
    expect(typed(tester), long);
    expect(app.radio.sentTexts, isEmpty);
    await app.close();
  });

  testWidgets('leaving the chat keeps what was typed since as the draft', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.text('Open the chat'));
    final radio = _SlowRadio(app);
    await tester.enterText(box, 'one');
    await tester.pump();
    await tester.tap(send);
    await tester.pump();
    await tester.enterText(box, 'two');
    await tester.pump();
    await tester.tap(send);
    await tester.pump();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await app.settle(20);
    expect(find.byType(ConversationScreen), findsNothing);
    radio.slow = false;
    radio.release();
    await app.settle();
    expect(app.radio.sentTexts, ['one']);
    expect(await app.run(() => app.store.draft(app.radioKey, _thread)), 'two');
    expect(tester.takeException(), isNull);
    await app.close();
  });
}
