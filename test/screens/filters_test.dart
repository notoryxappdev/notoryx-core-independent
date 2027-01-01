import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/appearance.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/message_filters.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/spam_filter.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/filter_rule_screen.dart';
import 'package:notoryx_core/screens/filters_screen.dart';
import 'package:notoryx_core/screens/hidden_posts_screen.dart';
import 'package:notoryx_core/screens/radio_settings_screen.dart';
import 'package:notoryx_core/screens/tools_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_notifier.dart';
import '../support/radio_frames.dart';

/// Christmas Eve, in the morning.
final _sent = DateTime(2026, 12, 24, 10).millisecondsSinceEpoch ~/ 1000;

/// Texts that have to fit on a card and be found by a rule all the same.
const _awkward = [
  'Ann: Donaudampfschifffahrtselektrizitätenhauptbetriebswerkbauunterbeamte',
  'Bob: 👩‍👩‍👧‍👦🏳️‍🌈👍🏽 👩‍👩‍👧‍👦🏳️‍🌈👍🏽 👩‍👩‍👧‍👦🏳️‍🌈👍🏽 👩‍👩‍👧‍👦🏳️‍🌈👍🏽',
  'سارة: اجتماع الشبكة الليلة الساعة 8 عند الجسر، من فضلكم أحضروا البطاريات',
  r'Dot.*: (a+)+$ [z-a] \d{3} ^sale$ ((((',
];

/// [page] with the filters at work behind it, as in the app.
Widget _atWork(Widget page) => Consumer(
  builder: (context, ref, _) {
    ref.watch(filterKeeperProvider);
    return page;
  },
);

extension on ConnectedApp {
  MessageFilters get filters => MessageFilters(store);

  /// Receives [posts], a minute apart, on the #trail channel.
  Future<List<Message>> receive(List<String> posts, {int slot = 1}) async => [
    for (final (i, post) in posts.indexed)
      (await store.saveIncoming(
        radioKey,
        channelPost(post, _sent + i * 60, slot: slot),
        judge: filters.judge,
      ))!,
  ];
}

void main() {
  /// Tall enough for the spam filter's choices and the rules below them.
  void tall() {
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(800, 1000);
    view.devicePixelRatio = 1;
    addTearDown(view.reset);
  }

  /// What stored message [id] is hidden for.
  Future<String?> hiddenBy(WidgetTester tester, ConnectedApp app, int id) =>
      tester.runAsync<String?>(
        () async => (await app.store.message(id))!.hiddenBy,
      );

  Future<List<FilterRule>> rules(WidgetTester tester, ConnectedApp app) async =>
      (await tester.runAsync(() async => (await app.filters.setup()).rules))!;

  void narrow(WidgetTester tester) {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  group('message filters', () {
    setUp(tall);

    testWidgets('starts with nothing hidden, and hides repeats when asked', (
      tester,
    ) async {
      late List<Message> posts;
      final app = await ConnectedApp.open(
        tester,
        before: (app) async => posts = await app.receive([
          for (var i = 0; i < 4; i++) 'Ann: Net tonight at 8',
        ]),
        home: (_) => _atWork(const FiltersScreen()),
      );
      expect(find.textContaining('never hide an SOS'), findsOneWidget);
      expect(find.textContaining('No rules yet.'), findsOneWidget);
      expect(find.textContaining('hold it in its chat'), findsOneWidget);
      expect(find.text('Forget them'), findsNothing);
      await app.scrollTo(find.byKey(const ValueKey('filters-blocked')));
      expect(find.text('Nothing is hidden.'), findsOneWidget);

      await app.scrollTo(find.byType(SpamFilterTile));
      await app.tap(find.byType(SpamFilterTile));
      expect(
        await tester.runAsync(() => app.store.setting(spamFilterSetting)),
        '1',
      );
      expect(await hiddenBy(tester, app, posts[1].id), isNull);
      expect(await hiddenBy(tester, app, posts[2].id), 'repeat');
      await app.scrollTo(find.byKey(const ValueKey('filters-hidden')));
      expect(find.text('2 posts'), findsOneWidget);

      await app.tap(find.byKey(const ValueKey('filters-hidden')));
      expect(find.text('The same person kept posting this.'), findsNWidgets(2));
      await app.close();
    });

    testWidgets('blocked senders are a tap away', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        before: (app) =>
            app.store.saveSetting(MeshStore.blockedNamesSetting, '["Ann"]'),
        home: (_) => const FiltersScreen(),
      );
      await app.scrollTo(find.byKey(const ValueKey('filters-blocked')));
      await app.tap(find.byKey(const ValueKey('filters-blocked')));
      expect(find.widgetWithText(AppBar, 'Blocked senders'), findsOneWidget);
      expect(find.text('Ann'), findsOneWidget);
      await app.close();
    });

    testWidgets('a rule can be made, turned off, changed and deleted', (
      tester,
    ) async {
      late List<Message> posts;
      final app = await ConnectedApp.open(
        tester,
        before: (app) async => posts = await app.receive([
          'Ann: Big SALE today',
          'Bob: rain on the ridge',
          'Cat: hello everyone',
        ]),
        home: (_) => _atWork(const FiltersScreen()),
      );
      await app.tap(find.text('Add a rule'));
      expect(find.widgetWithText(AppBar, 'New rule'), findsOneWidget);
      await tester.enterText(find.byType(TextField), ' sale ');
      await app.settle();
      await app.scrollTo(find.text('Save'));
      await app.tap(find.text('Save'));
      await app.settle();

      expect(find.byType(FilterRuleScreen), findsNothing);
      expect(find.text('Text contains “sale”'), findsOneWidget);
      expect(find.textContaining('No rules yet.'), findsNothing);
      expect(await hiddenBy(tester, app, posts[0].id), 'rule:sale');
      expect(await hiddenBy(tester, app, posts[1].id), isNull);

      final card = find.byKey(
        ValueKey('rule-${(await rules(tester, app)).single.id}'),
      );
      final onOff = find.descendant(of: card, matching: find.byType(Switch));
      await app.tap(onOff);
      expect(tester.widget<Switch>(onOff).value, isFalse);
      expect(await hiddenBy(tester, app, posts[0].id), isNull);

      // Changing it leaves it off and in its place.
      await app.tap(find.text('Text contains “sale”'));
      expect(find.widgetWithText(AppBar, 'Edit rule'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'rain');
      await app.tap(find.byKey(const ValueKey('rule-match')));
      await app.tap(find.text('As a whole word'));
      await app.scrollTo(find.text('Save'));
      await app.tap(find.text('Save'));
      expect(find.text('Text contains “rain” as a whole word'), findsOneWidget);
      expect(card, findsOneWidget);
      expect(tester.widget<Switch>(onOff).value, isFalse);
      await app.tap(onOff);
      expect(await hiddenBy(tester, app, posts[1].id), 'rule:rain');

      await app.tap(find.byTooltip('Delete rule'));
      expect(card, findsNothing);
      expect(find.text('Rule deleted'), findsOneWidget);
      expect(await rules(tester, app), isEmpty);
      expect(await hiddenBy(tester, app, posts[1].id), isNull);

      await app.tap(find.text('Undo'));
      expect(card, findsOneWidget);
      expect((await rules(tester, app)).single.words, 'rain');
      expect(await hiddenBy(tester, app, posts[1].id), 'rule:rain');
      await app.close();
    });

    testWidgets('a deleted rule comes back in its place', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        before: (app) async {
          for (final (i, words) in ['one', 'two', 'three'].indexed) {
            await app.filters.saveRule(FilterRule(id: i + 1, words: words));
          }
        },
        home: (_) => const FiltersScreen(),
      );
      await app.tap(find.byTooltip('Delete rule').at(1));
      expect(find.textContaining('Text contains'), findsNWidgets(2));
      await app.tap(find.text('Undo'));
      double top(String words) =>
          tester.getTopLeft(find.text('Text contains “$words”')).dy;
      expect(top('one'), lessThan(top('two')));
      expect(top('two'), lessThan(top('three')));
      await app.close();
    });

    testWidgets('the message about a deleted rule goes by itself', (
      tester,
    ) async {
      final app = await ConnectedApp.open(
        tester,
        before: (app) => app.filters.saveRule(FilterRule(id: 1, words: 'sale')),
        home: (_) => const FiltersScreen(),
      );
      await app.tap(find.byTooltip('Delete rule'));
      expect(find.text('Rule deleted'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await app.settle();
      expect(find.text('Rule deleted'), findsNothing);
      await app.close();
    });

    testWidgets('a screen reader hears what each switch is for, and has time '
        'to undo', (tester) async {
      final semantics = tester.ensureSemantics();
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final app = await ConnectedApp.open(
        tester,
        before: (app) => app.filters.saveRule(FilterRule(id: 1, words: 'sale')),
        home: (_) => const FiltersScreen(),
      );
      final rule = find.byKey(const ValueKey('rule-1'));
      expect(
        tester.getSemantics(
          find.descendant(of: rule, matching: find.byType(Switch)),
        ),
        isSemantics(
          label: 'Text contains “sale”',
          isToggled: true,
          hasTapAction: true,
        ),
      );
      await app.tap(find.byTooltip('Delete rule'));
      await tester.pump(const Duration(minutes: 1));
      await app.settle();
      await app.tap(find.text('Undo'));
      expect(rule, findsOneWidget);
      await app.close();
      semantics.dispose();
    });

    testWidgets('what was marked as spam can be forgotten', (tester) async {
      late List<Message> posts;
      final app = await ConnectedApp.open(
        tester,
        before: (app) async {
          posts = await app.receive([
            'Ann: cheap antennas at my shop today',
            'Bob: cheap antennas at my shop tomorrow',
            'Cat: come to the club dinner on Friday',
          ]);
          await app.filters.markSpam(posts[0]);
        },
        home: (_) => _atWork(const FiltersScreen()),
      );
      expect(
        find.text('You marked 1 post as spam. Posts like it are hidden too.'),
        findsOneWidget,
      );
      expect(await hiddenBy(tester, app, posts[1].id), 'alike');

      await app.tap(find.text('Forget them'));
      expect(find.text('Forget what you marked?'), findsOneWidget);
      await app.tap(find.text('Cancel'));
      expect(await hiddenBy(tester, app, posts[0].id), 'marked');

      await app.tap(find.text('Forget them'));
      await app.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Forget them'),
        ),
      );
      expect(find.textContaining('hold it in its chat'), findsOneWidget);
      expect(await hiddenBy(tester, app, posts[0].id), isNull);
      expect(await hiddenBy(tester, app, posts[1].id), isNull);
      await app.close();
    });

    test('every kind of rule says what it does', () {
      final l10n = lookupAppLocalizations(const Locale('en'));
      String said(RuleField field, RuleMatch match) => filterRuleText(
        l10n,
        FilterRule(id: 1, words: 'sale', field: field, match: match),
      );
      expect(
        {
          for (final f in RuleField.values)
            for (final m in RuleMatch.values) said(f, m),
        },
        {
          'Text contains “sale”',
          'Text contains “sale” as a whole word',
          'Text is exactly “sale”',
          'Sender’s name contains “sale”',
          'Sender’s name contains “sale” as a whole word',
          'Sender’s name is exactly “sale”',
          'Text or sender’s name contains “sale”',
          'Text or sender’s name contains “sale” as a whole word',
          'Text or sender’s name is exactly “sale”',
        },
      );
    });
  });

  group('writing a rule', () {
    setUp(tall);

    final save = find.widgetWithText(FilledButton, 'Save');
    bool canSave(WidgetTester tester) =>
        tester.widget<FilledButton>(save).onPressed != null;

    /// Types [words] and waits for what they would hide.
    Future<void> write(
      WidgetTester tester,
      ConnectedApp app,
      String words,
    ) async {
      await tester.enterText(find.byType(TextField), words);
      await app.settle(12);
    }

    testWidgets('shows what it would hide, but never an SOS', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        before: (app) => app.receive([
          'Ann: sale number one',
          'Bob: SOS my sale stand is on fire',
          'Cat: sale number two',
          'Dan: sale number three',
          'Eve: sale number four',
          for (var i = 0; i < 6; i++) 'Fay: rain report $i',
        ]),
        home: (_) => const FilterRuleScreen(),
      );
      expect(canSave(tester), isFalse);
      expect(find.textContaining('It would hide'), findsNothing);

      await write(tester, app, 'sale');
      expect(canSave(tester), isTrue);
      expect(find.text('It would hide 4 posts'), findsOneWidget);
      expect(
        find.text('Tried on the newest 11 channel posts on this phone.'),
        findsOneWidget,
      );
      // The newest three.
      expect(find.text('Eve\nsale number four'), findsOneWidget);
      expect(find.text('Cat\nsale number two'), findsOneWidget);
      expect(find.text('Ann\nsale number one'), findsNothing);
      expect(find.textContaining('on fire'), findsNothing);
      expect(find.textContaining('more than half'), findsNothing);

      await write(tester, app, 'a');
      expect(find.text('It would hide 10 posts'), findsOneWidget);
      expect(find.textContaining('more than half'), findsOneWidget);

      await write(tester, app, 'nobody says this');
      expect(find.text('It would hide nothing'), findsOneWidget);

      for (final nothing in ['', '   ']) {
        await write(tester, app, nothing);
        expect(find.textContaining('It would hide'), findsNothing);
        expect(canSave(tester), isFalse);
      }
      expect(await rules(tester, app), isEmpty);
      await app.close();
    });

    testWidgets('looks where it’s told to', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        before: (app) => app.receive([
          'Shop: open until six',
          'Ann: the shop is shut',
          'Ann: new shops in town',
          'Bob: shop',
          for (var i = 0; i < 9; i++) 'Cat: rain report $i',
        ]),
        home: (_) => const FilterRuleScreen(),
      );
      Future<void> choose(String tile, String choice) async {
        await app.tap(find.byKey(ValueKey(tile)));
        await app.tap(
          find.descendant(
            of: find.byType(SimpleDialog),
            matching: find.text(choice),
          ),
        );
        await app.settle(4);
      }

      await write(tester, app, 'shop');
      expect(find.text('It would hide 3 posts'), findsOneWidget);
      await choose('rule-where', 'The text or the sender’s name');
      expect(find.text('It would hide 4 posts'), findsOneWidget);
      await choose('rule-match', 'As a whole word');
      expect(find.text('It would hide 3 posts'), findsOneWidget);
      await choose('rule-match', 'Exactly these words, nothing else');
      expect(find.text('It would hide 2 posts'), findsOneWidget);
      await choose('rule-where', 'The sender’s name');
      expect(find.text('It would hide 1 post'), findsOneWidget);
      expect(find.text('Shop\nopen until six'), findsOneWidget);

      await app.scrollTo(save);
      await app.tap(save);
      final rule = (await rules(tester, app)).single;
      expect(
        (rule.words, rule.field, rule.match, rule.on),
        ('shop', RuleField.sender, RuleMatch.exact, true),
      );
      await app.close();
    });

    testWidgets('waits for a pause in the typing', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        before: (app) => app.receive(['Ann: sale', 'Bob: rain', 'Cat: snow']),
        home: (_) => const FilterRuleScreen(),
      );
      await write(tester, app, 'sale');
      expect(find.text('It would hide 1 post'), findsOneWidget);
      for (final words in ['s', 'sn', 'sno']) {
        await tester.enterText(find.byType(TextField), words);
        await tester.pump(const Duration(milliseconds: 200));
        // Still about the words before.
        expect(find.text('Ann\nsale'), findsOneWidget);
      }
      await app.settle();
      expect(find.text('Cat\nsnow'), findsOneWidget);
      expect(find.text('Ann\nsale'), findsNothing);
      await app.close();
    });

    testWidgets('says so when there is nothing to try it on', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        home: (_) => const FilterRuleScreen(),
      );
      await write(tester, app, 'sale');
      expect(find.textContaining('There are no channel posts'), findsOneWidget);
      expect(find.textContaining('more than half'), findsNothing);
      expect(canSave(tester), isTrue);
      await app.close();
    });

    testWidgets('an old rule shows what it hides straight away', (
      tester,
    ) async {
      final rule = FilterRule(id: 1, words: 'sale');
      final app = await ConnectedApp.open(
        tester,
        before: (app) async {
          await app.filters.saveRule(rule);
          await app.receive(['Ann: big sale', 'Bob: rain', 'Cat: snow']);
        },
        home: (_) => FilterRuleScreen(rule: rule),
      );
      await app.settle();
      expect(find.text('It would hide 1 post'), findsOneWidget);
      expect(find.text('Ann\nbig sale'), findsOneWidget);
      await app.close();
    });

    testWidgets('tapping Save twice only closes this page', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        home: (_) => const FiltersScreen(),
      );
      await app.tap(find.text('Add a rule'));
      await write(tester, app, 'sale');
      await tester.ensureVisible(save);
      await tester.pump();
      await tester.tap(save);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tap(save, warnIfMissed: false);
      await app.settle();
      expect(find.byType(FiltersScreen), findsOneWidget);
      expect(await rules(tester, app), hasLength(1));
      await app.close();
    });

    testWidgets('leaving before it was tried is fine', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        home: (_) => const FiltersScreen(),
      );
      await app.tap(find.text('Add a rule'));
      await tester.enterText(find.byType(TextField), 'sale');
      await tester.pageBack();
      await app.settle();
      expect(tester.takeException(), isNull);
      expect(await rules(tester, app), isEmpty);
      await app.close();
    });
  });

  group('hidden posts', () {
    testWidgets('says why each is hidden, newest first', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        before: (app) async {
          await setSpamFilter(app.store, on: true);
          await app.filters.saveRule(FilterRule(id: 1, words: 'raffle'));
          final posts = await app.receive([
            'Ann: cheap antennas at my shop today',
            'Bob: cheap antennas at my shop tomorrow',
            'Cat: raffle tickets here',
            for (var i = 0; i < 3; i++) 'Dan: Net tonight at 8',
          ]);
          await app.filters.markSpam(posts[0]);
          await app.receive(['Eve: raffle on Public'], slot: 0);
          await app.receive([
            'Fay: raffle on a channel since removed',
          ], slot: 2);
        },
        home: (app) => HiddenPostsScreen(radioKey: app.radioKey),
      );
      final said = [
        for (final card in tester.widgetList(
          find.byWidgetPredicate(
            (w) => w.key is ValueKey<String> && '${w.key}'.contains('hidden-'),
          ),
        ))
          [
            for (final text in tester.widgetList<Text>(
              find.descendant(
                of: find.byWidget(card),
                matching: find.byType(Text),
              ),
            ))
              text.data,
          ],
      ];
      expect(said.take(4), [
        [
          'Channel 2',
          'Dec 24',
          'Fay',
          'raffle on a channel since removed',
          'It matches your rule “raffle”.',
          'Show it',
        ],
        [
          'Public',
          'Dec 24',
          'Eve',
          'raffle on Public',
          'It matches your rule “raffle”.',
          'Show it',
        ],
        [
          '#trail',
          'Dec 24',
          'Dan',
          'Net tonight at 8',
          'The same person kept posting this.',
          'Show it',
        ],
        [
          '#trail',
          'Dec 24',
          'Cat',
          'raffle tickets here',
          'It matches your rule “raffle”.',
          'Show it',
        ],
      ]);
      await app.scrollTo(find.text('You marked it as spam.'));
      expect(find.text('It’s like posts you marked as spam.'), findsOneWidget);
      expect(find.text('Not spam'), findsNWidgets(2));
      await app.close();
    });

    testWidgets('shows one again, and hides it when undone', (tester) async {
      late Message post;
      final app = await ConnectedApp.open(
        tester,
        before: (app) async {
          await app.filters.saveRule(FilterRule(id: 1, words: 'sale'));
          post = (await app.receive(['Ann: big sale'])).single;
        },
        home: (app) => _atWork(HiddenPostsScreen(radioKey: app.radioKey)),
      );
      await app.tap(find.text('Show it'));
      expect(find.text('Nothing is hidden.'), findsOneWidget);
      expect(find.text('It’s back in its chat.'), findsOneWidget);
      expect(await hiddenBy(tester, app, post.id), '');

      await app.tap(find.text('Undo'));
      expect(find.text('big sale'), findsOneWidget);
      expect(await hiddenBy(tester, app, post.id), 'rule:sale');
      await app.close();
    });

    testWidgets('what isn’t spam after all brings back others like it', (
      tester,
    ) async {
      late List<Message> posts;
      final app = await ConnectedApp.open(
        tester,
        before: (app) async {
          posts = await app.receive([
            'Ann: cheap antennas at my shop today',
            'Bob: cheap antennas at my shop tomorrow',
          ]);
          await app.filters.markSpam(posts[0]);
        },
        home: (app) => _atWork(HiddenPostsScreen(radioKey: app.radioKey)),
      );
      await app.tap(find.text('Not spam').last);
      expect(
        find.text('It’s back in its chat. Posts like it show again too.'),
        findsOneWidget,
      );
      expect(find.text('Nothing is hidden.'), findsOneWidget);
      expect(await hiddenBy(tester, app, posts[1].id), isNull);

      await app.tap(find.text('Undo'));
      expect(await hiddenBy(tester, app, posts[0].id), 'marked');
      expect(await hiddenBy(tester, app, posts[1].id), 'alike');
      expect(find.text('Not spam'), findsNWidgets(2));
      await app.close();
    });

    testWidgets('can be about one chat, and says when nothing is hidden', (
      tester,
    ) async {
      final app = await ConnectedApp.open(
        tester,
        before: (app) async {
          await app.filters.saveRule(FilterRule(id: 1, words: 'sale'));
          await app.receive(['Ann: sale on the trail']);
          await app.receive(['Bob: sale in public'], slot: 0);
        },
        home: (app) => HiddenPostsScreen(
          radioKey: app.radioKey,
          thread: Threads.channel(1),
        ),
      );
      expect(find.text('sale on the trail'), findsOneWidget);
      expect(find.text('sale in public'), findsNothing);
      await app.close();

      final empty = await ConnectedApp.open(
        tester,
        home: (app) => HiddenPostsScreen(radioKey: app.radioKey),
      );
      expect(find.text('Nothing is hidden.'), findsOneWidget);
      await empty.close();
    });

    testWidgets('says when there are more than it lists', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        before: (app) async {
          final post = (await app.receive(['Ann: big sale'])).single;
          await app.db.batch(
            (batch) => batch.insertAll(app.db.messages, [
              for (var i = 0; i < hiddenPostsListed + 10; i++)
                post
                    .toCompanion(true)
                    .copyWith(
                      id: const Value.absent(),
                      dedupeKey: Value('copy $i'),
                      body: Value('sale $i'),
                      hiddenBy: const Value('rule:sale'),
                    ),
            ]),
          );
        },
        home: (_) => const FiltersScreen(),
      );
      await app.scrollTo(find.byKey(const ValueKey('filters-hidden')));
      expect(find.text('500 or more posts'), findsOneWidget);
      await app.tap(find.byKey(const ValueKey('filters-hidden')));
      final list = find.byType(ListView).last;
      tester.widget<ListView>(list);
      final position = Scrollable.of(
        tester.element(find.text('sale ${hiddenPostsListed + 9}')),
      ).position;
      position.jumpTo(position.maxScrollExtent);
      await app.settle(2);
      position.jumpTo(position.maxScrollExtent);
      await app.settle(2);
      expect(find.text('This list stops at the newest 500.'), findsOneWidget);
      await app.close();
    });
  });

  group('getting there', () {
    setUp(tall);

    testWidgets('from Tools, also by searching for blocked senders', (
      tester,
    ) async {
      final app = await ConnectedApp.open(
        tester,
        home: (_) => const ToolsScreen(),
      );
      await tester.enterText(
        find.byKey(const ValueKey('tools-search')),
        'blocked',
      );
      await app.settle();
      expect(find.byKey(const ValueKey('tool-filters')), findsOneWidget);
      await app.tap(find.byKey(const ValueKey('tool-filters')));
      expect(find.byType(FiltersScreen), findsOneWidget);
      await app.close();
    });

    testWidgets('from Radio settings', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        home: (_) => const RadioSettingsScreen(),
      );
      final tile = find.byKey(const ValueKey('settings-filters'));
      await app.scrollTo(tile);
      await app.tap(tile);
      expect(find.byType(FiltersScreen), findsOneWidget);
      await app.close();
    });

    testWidgets('with no radio, where there are no hidden posts to list', (
      tester,
    ) async {
      final db = MeshDatabase.inMemory();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            messageNotifierProvider.overrideWithValue(FakeNotifier()),
          ],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: RadioSettingsScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('offline-filters')));
      for (var i = 0; i < 16; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(find.text('Add a rule'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Blocked senders'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Hidden posts'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
      );
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('large text on a narrow phone', () {
    Future<void> scrollThrough(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -350));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
    }

    testWidgets('the filters fit', (tester) async {
      narrow(tester);
      final app = await ConnectedApp.open(
        tester,
        textScale: 2,
        before: (app) async {
          final posts = await app.receive(_awkward);
          await app.filters.markSpam(posts.first);
          for (final (i, post) in posts.indexed) {
            await app.filters.saveRule(
              FilterRule(
                id: i,
                words: post.body,
                field: RuleField.either,
                match: RuleMatch.word,
              ),
            );
          }
        },
        home: (_) => const FiltersScreen(),
      );
      await scrollThrough(tester);
      await app.tap(find.text('Forget them'));
      expect(tester.takeException(), isNull);
      await app.tap(find.text('Cancel'));
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await app.scrollTo(find.byKey(const ValueKey('rule-0')));
      await app.tap(find.byTooltip('Delete rule').first);
      expect(find.text('Undo'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await app.close();
    });

    testWidgets('writing a rule fits', (tester) async {
      narrow(tester);
      final app = await ConnectedApp.open(
        tester,
        textScale: 2,
        before: (app) => app.receive(_awkward),
        home: (_) => FilterRuleScreen(
          rule: FilterRule(id: 1, words: '', field: RuleField.either),
        ),
      );
      for (final post in _awkward) {
        final colon = post.indexOf(': ');
        await tester.enterText(
          find.byType(TextField),
          post.substring(colon + 2),
        );
        await app.settle(12);
        expect(tester.takeException(), isNull);
        expect(find.text('It would hide 1 post'), findsOneWidget);
      }
      await tester.enterText(find.byType(TextField), 'o');
      await app.settle(12);
      expect(find.textContaining('more than half'), findsOneWidget);
      await scrollThrough(tester);
      for (final tile in ['rule-where', 'rule-match']) {
        await app.tap(find.byKey(ValueKey(tile)));
        expect(tester.takeException(), isNull);
        await tester.tapAt(const Offset(2, 2));
        await app.settle();
      }
      await app.close();
    });

    testWidgets('the hidden posts fit', (tester) async {
      narrow(tester);
      final app = await ConnectedApp.open(
        tester,
        textScale: 2,
        before: (app) async {
          for (final (i, post) in (await app.receive(_awkward)).indexed) {
            if (i.isEven) await app.filters.markSpam(post);
            await app.filters.saveRule(FilterRule(id: i, words: post.body));
          }
          await app.filters.reapply();
        },
        home: (app) => HiddenPostsScreen(radioKey: app.radioKey),
      );
      await scrollThrough(tester);
      await app.tap(find.text('Not spam').last);
      expect(find.text('Undo'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await app.close();
    });
  });

  testWidgets('can be read and used by everyone in every theme', (
    tester,
  ) async {
    final rule = FilterRule(id: 1, words: 'sale');
    final failed = <String>[];
    for (final page in <Widget Function(ConnectedApp)>[
      (_) => const FiltersScreen(),
      (_) => FilterRuleScreen(rule: rule),
      (app) => HiddenPostsScreen(radioKey: app.radioKey),
    ]) {
      final theme = ValueNotifier(themeFor(AppThemeChoice.values.first, .dark));
      final app = await ConnectedApp.open(
        tester,
        before: (app) async {
          await app.filters.saveRule(rule);
          final posts = await app.receive([
            'Ann: big sale',
            'Bob: cheap antennas at my shop today',
          ]);
          await app.filters.markSpam(posts[1]);
        },
        home: (app) => ValueListenableBuilder(
          valueListenable: theme,
          builder: (context, data, child) => Theme(data: data, child: child!),
          child: page(app),
        ),
      );
      await app.settle();
      for (final choice in AppThemeChoice.values) {
        for (final brightness in Brightness.values) {
          theme.value = themeFor(choice, brightness);
          await tester.pump();
          // Colours fade into the new ones.
          await tester.pump(const Duration(seconds: 1));
          final semantics = tester.ensureSemantics();
          await tester.pump();
          for (final guideline in [
            labeledTapTargetGuideline,
            androidTapTargetGuideline,
            textContrastGuideline,
          ]) {
            final result = await guideline.evaluate(tester);
            if (!result.passed) {
              failed.add('${choice.name} ${brightness.name}: ${result.reason}');
            }
          }
          semantics.dispose();
        }
      }
      await app.close();
      theme.dispose();
    }
    expect(failed, isEmpty, reason: failed.join('\n\n'));
  });
}
