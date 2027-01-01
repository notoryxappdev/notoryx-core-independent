import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/chat_mark.dart';
import 'package:notoryx_core/app/chat_translation.dart';
import 'package:notoryx_core/app/kept_text.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/read_aloud.dart';
import 'package:notoryx_core/app/read_new.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/translate.dart';
import 'package:notoryx_core/data/data.dart';

import '../support/fake_translator.dart';
import '../support/fake_voice.dart';
import '../support/heard_rig.dart';

const _german = 'Das Treffen ist heute Abend am Fluss';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('what must stay as it is', () {
    List<String> kept(String text) => [
      for (final p in partsOf(text))
        if (p.kept) p.text,
    ];
    expect(
      kept(
        '@[Sam] see https://a.example.org/x and meshcore://contact/add?n=1 '
        'in #trail, at 📍 46.50000,-121.25000 or #x',
      ),
      [
        '@[Sam]',
        'https://a.example.org/x',
        'meshcore://contact/add?n=1',
        '#trail',
        '📍 46.50000,-121.25000',
        '#x',
      ],
    );
    expect(kept('nothing a#b special 3.5'), isEmpty);
    const all = 'a @[b] c ] d https://e.org f';
    expect([for (final p in partsOf(all)) p.text].join(), all);
  });

  test('what is worth translating', () {
    expect(worthTranslating(_german), _german);
    expect(worthTranslating('@[Sam] $_german'), _german);
    expect(worthTranslating('今天晚上在河边见面'), isNotNull);
    for (final no in [
      'Guten Morgen',
      'a b c d e',
      '👍 re "$_german"',
      'g:abcdef123456',
      '!ping das ist ein langer Text',
      'https://example.org/das/ist/ein/langer/link',
      '📍 46.50000,-121.25000',
    ]) {
      expect(worthTranslating(no), isNull, reason: no);
    }
  });

  test('own calls for help, check-ins and commands are never translated', () {
    expect(canTranslateOwn('See you at the river'), isTrue);
    for (final no in [
      'SOS broken leg at the river',
      'Check-in: all good at camp',
      'Missed check-in from Sam',
      '!ping',
      '👍 re "Net at 7"',
      '📍 46.50000,-121.25000',
      '12',
    ]) {
      expect(canTranslateOwn(no), isFalse, reason: no);
    }
  });

  test('names, links, positions and numbers come through', () async {
    final t = FakeTranslator()..makes = (s) => s.toUpperCase();
    Future<String> go(String text) =>
        translateKeeping(t, text, from: 'en', to: 'de');
    expect(
      await go('hey @[Sam], see https://a.org/b at 7:30'),
      'HEY @[Sam], SEE https://a.org/b AT 7:30',
    );
    // A translator that writes numbers its own way.
    t.makes = (s) => s.toUpperCase().replaceAll('7:30', '7.30 UHR');
    expect(
      await go('we meet at 7:30 by the mill'),
      'WE MEET AT 7:30 BY THE MILL',
    );
  });

  test('what is missing is forgotten with another reading language', () async {
    final rig = await HeardRig.open();
    final missing = rig.container.listen(missingLanguagesProvider, (_, _) {});
    rig.container
        .read(missingLanguagesProvider.notifier)
        .add('mark', const NeedsDownload('de', ['de']));
    expect(missing.read(), hasLength(1));
    await rig.container.read(translationChoicesProvider).setReadIn('es');
    await pumpEventQueue();
    expect(missing.read(), isEmpty);
  });

  group('the desk', () {
    test('takes the newest first and remembers', () async {
      final t = FakeTranslator()..models.add('de');
      final desk = TranslationDesk(t);
      Future<TranslationResult?> ask(int id) async =>
          desk.ask('$_german Nummer $id', to: 'en', order: id);
      await Future.wait([ask(1), ask(3), ask(2)]);
      expect([for (final s in t.asked) s.split(' ').last], ['3', '2', '1']);
      final again = desk.ask('$_german Nummer 1', to: 'en', order: 9);
      expect(again, isA<Translated>(), reason: 'at once');
      expect(t.asked, hasLength(3));
    });

    test('says what is missing and downloads nothing', () async {
      final t = FakeTranslator();
      final result = await TranslationDesk(t).ask(_german, to: 'en', order: 1);
      expect((result! as NeedsDownload).codes, ['de']);
      expect(t.downloaded, isEmpty);
      expect(t.asked, isEmpty);
    });

    test(
      'shows nothing for the same language, the same text, or a failure',
      () async {
        final t = FakeTranslator()..models.add('de');
        Future<TranslationResult?> ask(String text) async =>
            TranslationDesk(t).ask(text, to: 'en', order: 1);
        expect(await ask('We are at the river now'), isNull);
        t.makes = (s) => '${s.toUpperCase()} ';
        expect(await ask(_german), isNull);
        t.fails = true;
        expect(await ask(_german), isNull);
      },
    );

    test('what waited is dropped when the cover comes up', () async {
      final t = FakeTranslator()..models.add('de');
      final desk = TranslationDesk(t);
      final asked = Future.value(desk.ask(_german, to: 'en', order: 1));
      desk.forget();
      expect(await asked, isNull);
      await pumpEventQueue();
      expect(t.asked, isEmpty);
    });
  });

  test('choices are kept by chat, and languages asked for again', () async {
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    final store = MeshStore(db);
    final choices = TranslationChoices(store);
    await choices.setReads(on: true);
    await choices.setReadsIn('c:abc', on: false);
    await choices.setWriteIn('d:1', 'de');
    await choices.decline('ru');
    var now = await readTranslationSetup(store);
    expect(now.reads, isTrue);
    expect(now.notIn, ['c:abc']);
    expect(now.writeIn, {'d:1': 'de'});
    expect(now.declined, ['ru']);
    await choices.setReadsIn('c:abc', on: true);
    await choices.setReads(on: false);
    await choices.setReads(on: true);
    now = await readTranslationSetup(store);
    expect(now.notIn, isEmpty);
    expect(now.declined, isEmpty);
    await store.saveSetting(translationSetting, 'broken {');
    expect((await readTranslationSetup(store)).reads, isFalse);
  });

  test(
    'new messages are read aloud translated, calls for help as they are',
    () async {
      final voice = FakeVoice();
      final t = FakeTranslator()..models.add('de');
      final rig = await HeardRig.open(
        overrides: [
          voiceProvider.overrideWithValue(voice),
          translatorProvider.overrideWithValue(t),
          callPauseProvider.overrideWithValue(Duration.zero),
        ],
      );
      rig.inFront = true;
      rig.container
        ..listen(messageAlertsProvider, (_, _) {})
        ..listen(readingAloudProvider, (_, _) {})
        ..listen(appLockProvider, (_, _) {})
        ..listen(safetyProvider, (_, _) {});
      await pumpEventQueue(times: 50);
      await setReadNew(rig.store, ReadNew.all);
      final choices = TranslationChoices(rig.store);
      await rig.post('Bob: $_german');
      expect(voice.said.last, 'Bob in trail says: $_german');
      await choices.setReads(on: true);
      await rig.post('Bob: $_german jetzt');
      expect(voice.said.last, 'Bob in trail says: [en] $_german jetzt');
      expect(
        rig.notifier.shown.last.body,
        'Bob: $_german jetzt',
        reason: 'alerts show the original',
      );
      await rig.post('Bob: SOS das Bein ist gebrochen, bitte kommt');
      expect(voice.said.last, startsWith('Bob in trail says: S O S das Bein'));
      final mark = await chatMark(rig.store, rig.key, rig.trail);
      await choices.setReadsIn(mark!, on: false);
      await rig.post('Bob: $_german morgen');
      expect(voice.said.last, 'Bob in trail says: $_german morgen');
      rig.container.read(coverModeProvider.notifier).raise();
      final before = t.asked.length;
      await rig.post('Bob: $_german nie');
      expect(voice.said.last, isNot(contains('nie')));
      expect(t.asked, hasLength(before));
    },
  );
}
