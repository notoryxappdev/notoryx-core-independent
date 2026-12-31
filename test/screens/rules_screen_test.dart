import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/region_tag.dart';
import 'package:notoryx_core/app/rule_runner.dart';
import 'package:notoryx_core/app/rules.dart';
import 'package:notoryx_core/screens/pin_pad.dart';
import 'package:notoryx_core/screens/rule_edit_screen.dart';
import 'package:notoryx_core/screens/rules_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_notifier.dart';

void main() {
  final trail = RuleTarget(
    isChannel: true,
    key: channelMark(List.filled(16, 0x11)),
    name: '#trail',
  );
  final ready = AutomationRule(
    id: 1,
    name: 'Low battery',
    conditions: const [BatteryCondition()],
    actions: [
      const NotifyAction(text: 'Charge it'),
      SendAction(to: trail, text: 'Battery {battery}'),
    ],
  );
  late FakeNotifier notifier;

  Future<ConnectedApp> open(
    WidgetTester tester, {
    List<AutomationRule> rules = const [],
    Future<void> Function(RuleStore store)? before,
    double textScale = 1,
    Locale locale = const Locale('en'),
    Size size = const Size(400, 1600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    notifier = FakeNotifier();
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const RulesScreen(),
      textScale: textScale,
      locale: locale,
      clock: () => DateTime(2026, 12, 1, 12),
      before: (app) async {
        final store = RuleStore(app.store);
        for (final r in rules) {
          await store.save(r);
        }
        await before?.call(store);
      },
      overrides: [
        messageNotifierProvider.overrideWithValue(notifier),
        ruleMayNotifyProvider.overrideWithValue(() async => true),
      ],
    );
    return app;
  }

  Future<List<AutomationRule>> stored(ConnectedApp app) =>
      app.run(() async => decodeRules(await app.store.setting(rulesSetting)));

  Finder key(String name) => find.byKey(ValueKey(name));

  testWidgets('writes a rule, which starts off, then turns it on', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.text('No rule has run yet.'), findsOneWidget);
    await app.tap(key('automation-add'));
    expect(find.text('Give the rule a name.'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(key('automation-save')).onPressed,
      isNull,
    );
    await tester.enterText(key('automation-name'), 'Tell the trail');
    await app.settle();
    await app.tap(key('automation-add-condition'));
    await app.tap(find.text('A message arrives'));
    await tester.enterText(key('automation-contains'), 'where');
    await app.tap(key('automation-add-action'));
    await app.tap(find.text('Send a message'));
    expect(
      find.text('Something is still missing here: Send a message'),
      findsOneWidget,
    );
    await app.tap(key('automation-send-to'));
    // Public, the trail channel and one person.
    expect(find.text('Alice'), findsOneWidget);
    await app.tap(find.text('#trail'));
    await tester.enterText(key('automation-send-text'), 'SOS - I need help.');
    await app.settle();
    expect(
      find.text('A rule can’t send an SOS or a check-in.'),
      findsOneWidget,
    );
    await tester.enterText(key('automation-send-text'), 'Here, {node}');
    await app.settle();
    expect(key('automation-problem'), findsNothing);
    await app.tap(key('automation-save'));

    var rule = (await stored(app)).single;
    expect(rule.on, isFalse);
    expect((rule.conditions.single as MessageCondition).contains, 'where');
    expect((rule.actions.single as SendAction).to, trail);
    expect(find.text('A message arrives · “where”'), findsOneWidget);
    await app.tap(find.byType(Switch).first);
    rule = (await stored(app)).single;
    expect(rule.on, isTrue);
    await app.close();
  });

  testWidgets('trying a rule out sends nothing until confirmed', (
    tester,
  ) async {
    final app = await open(tester, rules: [ready]);
    await app.tap(find.text('Low battery'));
    await app.tap(key('automation-try'));
    expect(find.text('“[auto] Battery ?”'), findsOneWidget);
    expect(find.text('This would happen'), findsNWidgets(2));
    await app.tap(key('automation-real'));
    expect(app.radio.sentTexts, isEmpty);
    await app.tap(find.text('Cancel'));
    expect(app.radio.sentTexts, isEmpty);
    await app.tap(key('automation-real'));
    await app.tap(key('automation-real-yes'));
    expect(app.radio.sentTexts, ['[auto] Battery ?']);
    expect(notifier.shown.single.body, 'Charge it');
    await tester.pageBack();
    await app.settle();
    expect(find.textContaining('By hand'), findsOneWidget);
    expect(find.text('Send a message: Done'), findsOneWidget);
    await app.close();
  });

  testWidgets('deleting asks first', (tester) async {
    final app = await open(tester, rules: [ready]);
    await app.tap(find.text('Low battery'));
    await app.tap(find.byTooltip('Delete rule'));
    await app.tap(find.text('Cancel'));
    expect(await stored(app), hasLength(1));
    await app.tap(find.byTooltip('Delete rule'));
    await app.tap(key('automation-delete-yes'));
    expect(await stored(app), isEmpty);
    expect(find.text('Low battery'), findsNothing);
    await app.close();
  });

  testWidgets('says when a chat is not on this radio', (tester) async {
    final app = await open(
      tester,
      rules: [
        ready.copyWith(
          actions: const [
            SendAction(
              to: RuleTarget(isChannel: true, key: 'gone', name: '#ridge'),
              text: 'x',
            ),
          ],
        ),
      ],
    );
    expect(
      find.text('“#ridge” isn’t on this radio. Nothing is sent there.'),
      findsOneWidget,
    );
    await app.close();
  });

  testWidgets('web requests are off until switched on, and explained', (
    tester,
  ) async {
    final app = await open(
      tester,
      rules: [
        ready.copyWith(
          actions: const [WebAction(address: 'https://example.org/key')],
        ),
      ],
    );
    expect(find.text('Needs the internet'), findsOneWidget);
    expect(find.textContaining('example.org'), findsNothing);
    expect(find.textContaining('only these five things'), findsOneWidget);
    await app.tap(find.text('Low battery'));
    expect(
      find.descendant(
        of: find.byType(RuleEditScreen),
        matching: find.textContaining('only these five things'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('are switched off on'), findsOneWidget);
    await tester.enterText(key('automation-address'), 'http://example.org');
    await app.settle();
    expect(find.textContaining('Use an https address.'), findsOneWidget);
    await tester.pageBack();
    await app.settle();
    await app.tap(key('automation-web'));
    final options = await app.run(RuleStore(app.store).options);
    expect(options.web, isTrue);
    await app.close();
  });

  testWidgets('under the cover the real PIN is asked for', (tester) async {
    final app = await open(tester, rules: [ready]);
    ProviderScope.containerOf(tester.element(find.byType(RulesScreen)))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle();
    expect(find.byType(CoverGate), findsOneWidget);
    expect(find.text('Low battery'), findsNothing);
    await app.close();
  });

  testWidgets('fits large text and long words, with every part open', (
    tester,
  ) async {
    final app = await open(
      tester,
      textScale: 2,
      locale: const Locale('de'),
      size: const Size(320, 700),
      rules: [
        AutomationRule(
          id: 1,
          name: 'Alles auf einmal',
          tripOnly: true,
          conditions: [
            const BatteryCondition(),
            const AreaCondition(latitude: 45, longitude: 7),
            const NodeCondition(
              node: RuleTarget(isChannel: false, key: 'aa', name: 'Sam'),
            ),
            MessageCondition(channel: trail),
            const DailyCondition(),
            const EveryCondition(),
          ],
          actions: [
            const NotifyAction(),
            SendAction(to: trail, text: 'x'),
            const JoinAction(name: 'ridge'),
            const SoundAction(),
            const WebAction(address: 'https://example.org'),
          ],
        ),
      ],
      before: (store) async {
        await store.changeOptions((o) => o.copyWith(quiet: true));
        await store.log(
          RuleLogEntry(
            at: DateTime(2026, 12),
            ruleId: 1,
            rule: 'Alles auf einmal',
            results: const [
              (action: 'send', outcome: RuleOutcome.resting),
              (action: 'time', outcome: RuleOutcome.missed),
            ],
          ),
        );
      },
    );
    expect(tester.takeException(), isNull);
    await app.scrollTo(find.textContaining('Zurückgehalten'));
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(ListView).first, const Offset(0, 9000));
    await app.settle();
    await app.scrollTo(key('automation-1'));
    await app.tap(find.text('Alles auf einmal').first);
    expect(tester.takeException(), isNull);
    await app.tap(key('automation-try'));
    expect(tester.takeException(), isNull);
    await app.close();
  });
}
