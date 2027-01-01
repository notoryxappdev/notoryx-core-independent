import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/bot_commands.dart';
import 'package:notoryx_core/app/bots.dart';
import 'package:notoryx_core/screens/bots_screen.dart';

import '../support/connected_app.dart';

void main() {
  testWidgets('a reply leaves room for the automatic mark', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const BotsScreen(),
    );
    await app.tap(find.byType(FloatingActionButton));
    TextButton save() => tester.widget(find.widgetWithText(TextButton, 'Save'));
    final reply = find.byType(TextField).last;
    await tester.enterText(reply, 'a' * 152);
    await tester.pump();
    expect(save().onPressed, isNotNull);
    await tester.enterText(reply, 'a' * 153);
    await tester.pump();
    expect(save().onPressed, isNull);
    await app.close();
  });

  Future<BotSettings> saved(ConnectedApp app) async => BotSettings.fromJson(
    await app.run(() => app.store.setting(botSetting)),
  );

  testWidgets('picks commands, channels and who may ask', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const BotsScreen(),
    );
    await app.tap(find.text('Answer commands'));
    Finder command(String name) => find.byKey(ValueKey('bot-command-$name'));
    // Nothing that tells where the person is starts out on.
    await app.scrollTo(command('where'));
    for (final name in ['where', 'distance']) {
      expect(tester.widget<CheckboxListTile>(command(name)).value, isFalse);
    }
    await app.tap(command('where'));
    await app.scrollTo(find.byKey(const ValueKey('bot-people')));
    await app.tap(find.byKey(const ValueKey('bot-people')));
    await app.tap(find.widgetWithText(CheckboxListTile, 'Alice'));
    await app.tap(find.text('Close'));
    expect(find.text('Only people you picked: 1'), findsOneWidget);
    await app.scrollTo(find.text('#trail'));
    await app.tap(find.text('#trail'));
    final s = await saved(app);
    expect(s.answered, contains(BotCommand.where));
    expect(s.people.single.name, 'Alice');
    expect(s.commandChannels[app.radioKey], {1});
    expect(s.channelMarks, hasLength(1));
    await app.close();
  });

  testWidgets('changes a rule, switches it off and moves it', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const BotsScreen(),
      before: (app) => app.store.saveSetting(
        botSetting,
        const BotSettings(
          rules: [
            BotRule(id: 1, trigger: 'hut', reply: 'open'),
            BotRule(id: 2, trigger: 'lake', reply: 'cold'),
          ],
        ).toJson(),
      ),
    );
    final first = find.byKey(const ValueKey('bot-rule-1'));
    await app.scrollTo(first);
    await app.tap(
      find.descendant(of: first, matching: find.byType(Switch)),
    );
    await app.tap(
      find.descendant(
        of: first,
        matching: find.byIcon(Icons.more_vert),
      ),
    );
    await app.tap(find.text('Move down'));
    await app.tap(find.byKey(const ValueKey('bot-rule-2')));
    await app.tap(find.text('Only when the message is exactly this'));
    await tester.enterText(find.byType(TextField).last, 'warm');
    await tester.pump();
    await app.tap(find.widgetWithText(TextButton, 'Save'));
    final s = await saved(app);
    expect([for (final r in s.rules) r.id], [2, 1]);
    expect(s.rules.first.reply, 'warm');
    expect(s.rules.first.whole, isTrue);
    expect(s.rules.last.on, isFalse);
    await app.close();
  });
}
