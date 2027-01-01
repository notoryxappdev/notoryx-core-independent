import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/read_aloud.dart';
import 'package:notoryx_core/app/read_new.dart';
import 'package:notoryx_core/screens/message_options_screen.dart';
import 'package:notoryx_core/screens/reading_bar.dart';

import '../support/connected_app.dart';
import '../support/fake_voice.dart';

void main() {
  testWidgets('choosing, trying and stopping', (tester) async {
    final voice = FakeVoice()..holds = true;
    final app = await ConnectedApp.open(
      tester,
      overrides: [voiceProvider.overrideWithValue(voice)],
      home: (_) => const ReadingBar(child: MessageOptionsScreen()),
    );
    await app.scrollTo(find.byKey(const ValueKey('read-new')));
    await app.tap(find.byKey(const ValueKey('read-new')));
    await app.tap(find.text('Direct messages and channels'));
    expect(await app.run(() => app.store.setting(readNewSetting)), 'all');

    expect(find.text('Reading aloud'), findsNothing);
    await app.scrollTo(find.byKey(const ValueKey('read-try')));
    await app.tap(find.byKey(const ValueKey('read-try')));
    expect(voice.said, ['This is how new messages sound.']);
    expect(find.text('Reading aloud'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('reading-stop')));
    expect(voice.speaking, isFalse);
    expect(find.text('Reading aloud'), findsNothing);
    await app.close();
  });

  testWidgets('a device without a voice says so', (tester) async {
    final voice = FakeVoice()
      ..present = false
      ..fails = true;
    final app = await ConnectedApp.open(
      tester,
      overrides: [voiceProvider.overrideWithValue(voice)],
      home: (_) => const MessageOptionsScreen(),
    );
    await app.scrollTo(find.byKey(const ValueKey('read-try')));
    expect(find.textContaining('has no voice'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('read-try')));
    expect(find.text('This device can’t read aloud.'), findsOneWidget);
    await app.close();
  });
}
