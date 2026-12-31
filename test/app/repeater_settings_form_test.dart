import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/repeater_command_line.dart';
import 'package:notoryx_core/app/repeater_settings.dart';
import 'package:notoryx_core/app/repeater_settings_form.dart';
import 'package:notoryx_core/app/safety.dart';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_repeater.dart';
import '../support/radio_frames.dart';

const _hex = '42';

void main() {
  late FakeRepeater repeater;
  late ProviderContainer container;
  final passwordChanges = <(String, String)>[];
  final forgotten = <(String, bool)>[];

  ProviderContainer open({
    Duration wait = const Duration(milliseconds: 80),
    Duration answerAfter = Duration.zero,
  }) {
    final line = repeater.line(wait: wait, answerAfter: answerAfter);
    final c = ProviderContainer(
      overrides: [
        repeaterCommandLineProvider(_hex).overrideWithValue(line),
        repeaterSaveGapProvider.overrideWithValue(Duration.zero),
        safetyClockProvider.overrideWithValue(
          () => DateTime.fromMillisecondsSinceEpoch(1767000000000),
        ),
        forgetPasswordLinesProvider.overrideWithValue(
          (hex) => ({required watchLate}) async {
            forgotten.add((hex, watchLate));
          },
        ),
        onAdminPasswordChangedProvider.overrideWithValue((hex, password) async {
          passwordChanges.add((hex, password));
        }),
      ],
    );
    addTearDown(() {
      c.dispose();
      line.dispose();
    });
    // Keep the form alive for the whole test.
    c.listen(repeaterSettingsProvider(_hex), (_, _) {});
    return c;
  }

  RepeaterSettingsForm form() =>
      container.read(repeaterSettingsProvider(_hex).notifier);
  RepeaterSettingsState state() =>
      container.read(repeaterSettingsProvider(_hex));

  setUp(() {
    repeater = FakeRepeater();
    passwordChanges.clear();
    forgotten.clear();
    container = open();
  });

  test('nothing is known before it is read', () {
    for (final s in RepeaterSetting.values) {
      expect(state().field(s).value, isNull);
      expect(state().field(s).status, ReadStatus.unread);
    }
    expect(state().changed, isEmpty);
  });

  test('reading one setting', () async {
    expect(await form().read(RepeaterSetting.name), isTrue);
    expect(state().field(RepeaterSetting.name).value, 'Ridge Relay');
    expect(state().field(RepeaterSetting.name).status, ReadStatus.read);
    expect(repeater.commands, ['get name']);
  });

  test('a reply that is not a value is kept as a failure', () async {
    repeater.values.remove('radio.rxgain');
    await form().read(RepeaterSetting.rxGain);
    final field = state().field(RepeaterSetting.rxGain);
    expect(field.status, ReadStatus.refused);
    expect(field.reply, 'unknown config');
    expect(field.value, isNull);
  });

  test('no reply', () async {
    repeater.silent.add('get tx');
    expect(await form().read(RepeaterSetting.txPower), isFalse);
    expect(state().field(RepeaterSetting.txPower).status, ReadStatus.noReply);
  });

  test('read all reads every readable setting once, in turn', () async {
    await form().readAll();
    expect(repeater.commands, [
      for (final s in RepeaterSetting.values)
        if (s.readable) s.readCommand,
    ]);
    expect(state().readingAll, isNull);
    expect(state().field(RepeaterSetting.radio).value, '910.525,62.5,7,5');
    expect(state().field(RepeaterSetting.dutyCycle).value, '50');
    expect(state().field(RepeaterSetting.multiAcks).value, 'on');
    expect(state().field(RepeaterSetting.ownerInfo).value, 'Sam\nHill club');
    expect(state().field(RepeaterSetting.adminPassword).value, isNull);
    expect(state().changed, isEmpty);
  });

  test('read all can leave the advanced settings out', () async {
    await form().readAll(advanced: false);
    expect(repeater.commands, isNot(contains('get txdelay')));
    expect(repeater.commands, contains('get tx'));
  });

  test('read all stops when asked', () async {
    final progress = <int>[];
    container.listen(repeaterSettingsProvider(_hex), (_, next) {
      final reading = next.readingAll;
      if (reading == null) return;
      progress.add(reading.done);
      if (reading.done == 3) form().stopReading();
    });
    await form().readAll();
    expect(repeater.commands, hasLength(3));
    expect(state().readingAll, isNull);
    expect(state().readAllGaveUp, isFalse);
  });

  test('read all gives up after two silences in a row', () async {
    repeater.silent.addAll(['get radio', 'get tx']);
    await form().readAll();
    expect(repeater.commands, ['get name', 'get radio', 'get tx']);
    expect(state().readAllGaveUp, isTrue);
  });

  test('a late answer fills in a reading that was given up on', () async {
    container = open(
      wait: const Duration(milliseconds: 40),
      answerAfter: const Duration(milliseconds: 120),
    );
    await form().read(RepeaterSetting.name);
    expect(state().field(RepeaterSetting.name).status, ReadStatus.noReply);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final field = state().field(RepeaterSetting.name);
    expect(field.value, 'Ridge Relay');
    expect(field.status, ReadStatus.read);
    expect(field.late, isTrue);
  });

  group('saving', () {
    setUp(() async {
      await form().readAll();
      repeater.commands.clear();
    });

    test('nothing changed, nothing to save', () async {
      form().edit(RepeaterSetting.txPower, '22.0');
      form().edit(RepeaterSetting.repeat, 'on');
      expect(state().changed, isEmpty);
      expect(await form().save(), isNull);
      expect(repeater.commands, isEmpty);
    });

    test('only what changed is sent, then read back', () async {
      form().edit(RepeaterSetting.txPower, '20');
      form().edit(RepeaterSetting.repeat, 'off');
      form().edit(RepeaterSetting.name, 'Ridge Relay');
      expect(state().changed, [
        RepeaterSetting.txPower,
        RepeaterSetting.repeat,
      ]);
      final summary = (await form().save())!;
      expect(repeater.commands, [
        'set tx 20',
        'get tx',
        'set repeat off',
        'get repeat',
      ]);
      expect(summary.saved, 2);
      expect(summary.failures, isEmpty);
      expect(summary.unconfirmed, isEmpty);
      expect(summary.rebootNeeded, isFalse);
      expect(forgotten, isEmpty);
      expect(state().changed, isEmpty);
      expect(state().field(RepeaterSetting.txPower).value, '20');
      expect(state().field(RepeaterSetting.txPower).draft, isNull);
      expect(state().field(RepeaterSetting.repeat).value, 'off');
    });

    test('an invalid value blocks the save', () async {
      form().edit(RepeaterSetting.txPower, '31');
      form().edit(RepeaterSetting.repeat, 'off');
      expect(state().valid, isFalse);
      expect(
        state().problem(RepeaterSetting.txPower)?.kind,
        SettingProblemKind.outOfRange,
      );
      expect(await form().save(), isNull);
      expect(repeater.commands, isEmpty);
    });

    test('a refused change stays marked with the reply', () async {
      repeater.answers['set tx 20'] = 'Error: not allowed';
      form().edit(RepeaterSetting.txPower, '20');
      form().edit(RepeaterSetting.floodMax, '8');
      final summary = (await form().save())!;
      expect(summary.saved, 1);
      expect(summary.failures, [
        (
          setting: RepeaterSetting.txPower,
          kind: SaveFailureKind.refused,
          detail: 'Error: not allowed',
        ),
      ]);
      expect(state().changed, [RepeaterSetting.txPower]);
      expect(state().field(RepeaterSetting.txPower).failure, isNotNull);
      expect(state().field(RepeaterSetting.txPower).value, '22');
      // Trying again sends only the one that failed.
      repeater.answers.clear();
      repeater.commands.clear();
      final again = (await form().save())!;
      expect(repeater.commands, ['set tx 20', 'get tx']);
      expect(again.failures, isEmpty);
      expect(state().field(RepeaterSetting.txPower).failure, isNull);
    });

    test('no reply to a change is a failure', () async {
      repeater.silent.add('set tx 20');
      form().edit(RepeaterSetting.txPower, '20');
      final summary = (await form().save())!;
      expect(summary.saved, 0);
      expect(summary.failures.single.kind, SaveFailureKind.noReply);
      expect(state().changed, [RepeaterSetting.txPower]);
    });

    test('a value that reads back different is a failure', () async {
      repeater.stuck.add('tx');
      form().edit(RepeaterSetting.txPower, '20');
      final summary = (await form().save())!;
      expect(summary.failures, [
        (
          setting: RepeaterSetting.txPower,
          kind: SaveFailureKind.differs,
          detail: '22',
        ),
      ]);
      expect(state().field(RepeaterSetting.txPower).draft, '20');
      expect(state().field(RepeaterSetting.txPower).value, '22');
    });

    test('a read back with no reply leaves the change unconfirmed', () async {
      repeater.silent.add('get tx');
      form().edit(RepeaterSetting.txPower, '20');
      final summary = (await form().save())!;
      expect(summary.saved, 1);
      expect(summary.failures, isEmpty);
      expect(summary.unconfirmed, [RepeaterSetting.txPower]);
      expect(state().changed, isEmpty);
      expect(state().field(RepeaterSetting.txPower).value, '20');
      expect(state().field(RepeaterSetting.txPower).unconfirmed, isTrue);
    });

    test('values compare by meaning when read back', () async {
      // The repeater reports 50.0% for 50, and 1 for on.
      form().edit(RepeaterSetting.dutyCycle, '25');
      form().edit(RepeaterSetting.multiAcks, 'off');
      repeater.answers['get multi.acks'] = '> false';
      final summary = (await form().save())!;
      expect(repeater.commands, [
        'set multi.acks 0',
        'get multi.acks',
        'set dutycycle 25',
        'get dutycycle',
      ]);
      expect(summary.failures, isEmpty);
      expect(summary.unconfirmed, isEmpty);
    });

    test('the radio goes last, is not read back, and needs a reboot', () async {
      form().edit(RepeaterSetting.radio, '915,125,9,5');
      form().edit(RepeaterSetting.floodMax, '8');
      final summary = (await form().save())!;
      expect(repeater.commands, [
        'set flood.max 8',
        'get flood.max',
        'set radio 915,125,9,5',
      ]);
      expect(summary.rebootNeeded, isTrue);
      expect(summary.saved, 2);
      expect(state().field(RepeaterSetting.radio).value, '915,125,9,5');
    });

    test('owner info travels with bars and is not read back', () async {
      form().edit(RepeaterSetting.ownerInfo, 'Sam\nHill club\nChannel 2');
      final summary = (await form().save())!;
      expect(repeater.commands, ['set owner.info Sam|Hill club|Channel 2']);
      expect(summary.saved, 1);
      expect(
        state().field(RepeaterSetting.ownerInfo).value,
        'Sam\nHill club\nChannel 2',
      );
    });

    test('passwords are sent, never read back', () async {
      form().edit(RepeaterSetting.guestPassword, 'hello');
      form().edit(RepeaterSetting.readOnlyPassword, 'look');
      final summary = (await form().save())!;
      expect(repeater.commands, [
        'set guest.password hello',
        'set ro.password look',
      ]);
      expect(summary.saved, 2);
      expect(state().field(RepeaterSetting.guestPassword).draft, isNull);
      expect(state().field(RepeaterSetting.guestPassword).value, isNull);
      expect(passwordChanges, isEmpty);
    });

    test('the admin password must be typed twice the same', () async {
      form().edit(RepeaterSetting.adminPassword, 'new-pass');
      expect(state().adminMismatch, isTrue);
      expect(state().valid, isFalse);
      expect(await form().save(), isNull);
      form().editAdminAgain('new-pass');
      expect(state().valid, isTrue);
      final summary = (await form().save())!;
      expect(repeater.commands, ['password new-pass']);
      expect(summary.saved, 1);
      expect(passwordChanges, [(_hex, 'new-pass')]);
      expect(forgotten, [(_hex, false)]);
      expect(state().adminAgain, '');
    });

    test('a password is cleaned up even when the page is gone', () async {
      container.dispose();
      container = open(answerAfter: const Duration(milliseconds: 30));
      form().edit(RepeaterSetting.guestPassword, 'hello');
      form().edit(RepeaterSetting.txPower, '20');
      final saving = form().save();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(repeater.commands, ['set guest.password hello']);
      container.dispose();
      expect(await saving, isNull);
      expect(forgotten, [(_hex, false)]);
      expect(repeater.commands, hasLength(1), reason: 'the rest is not sent');
      container = open();
    });

    test('with no answer, a late one is watched for', () async {
      repeater.silent.add('set guest.password hello');
      form().edit(RepeaterSetting.guestPassword, 'hello');
      final summary = (await form().save())!;
      expect(summary.failures.single.kind, SaveFailureKind.noReply);
      expect(forgotten, [(_hex, true)]);
    });

    test('changes dropped while saving do not break it', () async {
      container.dispose();
      container = open(answerAfter: const Duration(milliseconds: 30));
      form().edit(RepeaterSetting.name, 'Ridge Two');
      form().edit(RepeaterSetting.txPower, '20');
      final saving = form().save();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      form().discard();
      await saving;
      expect(state().saving, isNull);
      expect(repeater.commands, ['set name Ridge Two', 'get name']);
    });

    test('a refused admin password does not touch the saved login', () async {
      repeater.answers['password new-pass'] = 'Error';
      form().edit(RepeaterSetting.adminPassword, 'new-pass');
      form().editAdminAgain('new-pass');
      final summary = (await form().save())!;
      expect(summary.failures.single.setting, RepeaterSetting.adminPassword);
      expect(passwordChanges, isEmpty);
    });

    test('discard puts everything back', () {
      form().edit(RepeaterSetting.txPower, '20');
      form().edit(RepeaterSetting.adminPassword, 'x');
      form().editAdminAgain('x');
      form().discard();
      expect(state().changed, isEmpty);
      expect(state().adminAgain, '');
    });
  });

  test('a setting never read can still be changed', () async {
    form().edit(RepeaterSetting.txPower, '20');
    expect(state().changed, [RepeaterSetting.txPower]);
    final summary = (await form().save())!;
    expect(repeater.commands, ['set tx 20', 'get tx']);
    expect(summary.saved, 1);
    expect(state().field(RepeaterSetting.txPower).value, '20');
  });

  test('password lines go, also late ones and with the radio gone', () async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = MeshDatabase.inMemory();
    final store = MeshStore(db);
    final c = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        radioKeyProvider.overrideWith((ref) => ref.watch(_radioKey)),
      ],
    );
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    final server = '42' * 32;
    final self = decodeFrame(selfInfoFrame()) as SelfInfo;
    await store.rememberRadio(self);
    final radioKey = self.publicKey.hex;
    c.read(_radioKey.notifier).use(radioKey);
    Future<void> line(String body) => store.saveOutgoing(
      radioKey,
      thread: Threads.direct(server),
      body: body,
      sentAt: 1767000000,
      textType: TextType.cliData.value,
    );
    Future<List<String>> left() async => [
      for (final m in await store.threadSnapshot(
        radioKey,
        Threads.direct(server),
        console: true,
      ))
        m.body,
    ];

    final forget = c.read(forgetPasswordLinesProvider)(server);
    await line('4E|get name');
    await line('4F|password s3cret');
    // The radio goes before the clean-up runs.
    c.read(_radioKey.notifier).use(null);
    expect(c.read(radioKeyProvider), isNull);
    await forget(watchLate: true);
    expect(await left(), ['4E|get name']);
    await line('50|password s3cret');
    for (var i = 0; i < 50 && (await left()).length > 1; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(await left(), ['4E|get name']);
  });

  test('which console lines give a password away', () {
    expect(revealsPassword('4F|password s3cret', outgoing: true), isTrue);
    expect(revealsPassword('50|set guest.password hi', outgoing: true), isTrue);
    expect(revealsPassword('51|set ro.password look', outgoing: true), isTrue);
    expect(revealsPassword('52|password now: s3cret', outgoing: false), isTrue);
    expect(revealsPassword('password now: s3cret', outgoing: false), isTrue);
    expect(revealsPassword('4F|set name Ridge', outgoing: true), isFalse);
    expect(revealsPassword('4F|get name', outgoing: true), isFalse);
    expect(revealsPassword('4F|OK', outgoing: false), isFalse);
    // Typed in the console before typed commands got a tag.
    expect(revealsPassword('password s3cret', outgoing: true), isFalse);
  });

  test('actions', () async {
    expect(
      ((await form().run(floodAdvertCommand)) as CommandAnswered).text,
      'OK',
    );
    expect(await form().run(zeroHopAdvertCommand), isA<CommandAnswered>());
    expect(await form().syncClock(), isA<CommandAnswered>());
    expect(await form().reboot(), isTrue);
    expect(repeater.commands, [
      'advert',
      'advert.zerohop',
      'time 1767000000',
      'reboot',
    ]);
  });

  test('old firmware: one lost reply does not shift the others', () async {
    repeater
      ..echoTags = false
      ..silent.add('get name');
    await form().read(RepeaterSetting.name);
    await form().read(RepeaterSetting.radio);
    expect(state().field(RepeaterSetting.name).value, isNull);
    expect(state().field(RepeaterSetting.radio).value, '910.525,62.5,7,5');
  });

  test('untagged replies from old firmware still work', () async {
    repeater.echoTags = false;
    await form().read(RepeaterSetting.name);
    expect(state().field(RepeaterSetting.name).value, 'Ridge Relay');
  });
}

final _radioKey = NotifierProvider<_RadioKey, String?>(_RadioKey.new);

class _RadioKey extends Notifier<String?> {
  @override
  String? build() => null;

  void use(String? key) => state = key;
}
