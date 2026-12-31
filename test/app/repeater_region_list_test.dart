import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/repeater_command_line.dart';
import 'package:notoryx_core/app/repeater_region_list.dart';

import '../support/fake_repeater.dart';

void main() {
  const tree = '*\n usa F\n  ny^ F\n  ct\n canada F';

  group('the region tree', () {
    test('reads depth, the home mark and the flood mark', () {
      expect(parseRegionTree(tree), const [
        RepeaterRegion(name: '*', allowed: false),
        RepeaterRegion(name: 'usa', depth: 1, allowed: true),
        RepeaterRegion(name: 'ny', depth: 2, home: true, allowed: true),
        RepeaterRegion(name: 'ct', depth: 2, allowed: false),
        RepeaterRegion(name: 'canada', depth: 1, allowed: true),
      ]);
    });

    test('the line for no region can allow floods too', () {
      final regions = parseRegionTree('* F\n hills F^')!;
      expect(regions.first.allowed, isTrue);
      expect(regions.first.isNoRegion, isTrue);
      expect(regions.last.home, isTrue);
      expect(regions.last.allowed, isTrue);
      expect(regions.last.name, 'hills');
    });

    test('an arrow in front, blank lines and carriage returns are fine', () {
      final regions = parseRegionTree('> * F\r\n\r\n usa\r\n')!;
      expect(regions.map((r) => r.name), ['*', 'usa']);
      expect(parseRegionTree('-> *')!.single.name, '*');
    });

    test('anything that is not the list is refused', () {
      expect(parseRegionTree('Unknown command'), isNull);
      expect(parseRegionTree('Err - bad params'), isNull);
      expect(parseRegionTree(''), isNull);
      expect(parseRegionTree('*\n two words F'), isNull);
    });

    test('a repeated name is kept once', () {
      expect(parseRegionTree('*\n ny\n ny F')!.map((r) => r.name), ['*', 'ny']);
    });
  });

  group('allowed and denied lists', () {
    test('commas, spaces and none', () {
      expect(parseRegionNameList('usa, ny,ct'), ['usa', 'ny', 'ct']);
      expect(parseRegionNameList('> *,usa'), ['*', 'usa']);
      expect(parseRegionNameList('-none-'), isEmpty);
    });

    test('a sentence is not a list', () {
      expect(parseRegionNameList('Unknown command'), isNull);
      expect(parseRegionNameList(''), isNull);
    });
  });

  group('putting a cut answer together', () {
    // 17 regions of 8 characters push the tree past the cut.
    final names = [
      for (var i = 0; i < 17; i++) 'region${i.toString().padLeft(2, '0')}',
    ];
    final longTree = ['*', for (final n in names) ' $n F'].join('\n');
    final cutTree = longTree.substring(0, 143);

    test('a short answer is taken as it is', () {
      final list = mergeRegionAnswers(tree: tree);
      expect(list.incomplete, isFalse);
      expect(list.regions, hasLength(5));
      expect(regionReplyMayBeCut(tree), isFalse);
    });

    test('the lists fill in what the cut took', () {
      expect(regionReplyMayBeCut(cutTree), isTrue);
      final list = mergeRegionAnswers(
        tree: cutTree,
        allowed: 'region00,region01,region15,region16',
        denied: '*',
      );
      expect(list.incomplete, isFalse);
      final byName = {for (final r in list.regions) r.name: r};
      expect(byName['region16']!.allowed, isTrue);
      expect(byName['region15']!.allowed, isTrue);
      expect(byName['*']!.allowed, isFalse);
      expect(list.regions.first.name, '*');
      // No half name from the cut end survives.
      for (final r in list.regions) {
        expect(r.name == '*' || names.contains(r.name), isTrue, reason: r.name);
      }
    });

    test('the lists win over marks read from a cut tree', () {
      final list = mergeRegionAnswers(
        tree: cutTree,
        allowed: '*',
        denied: 'region00',
      );
      final byName = {for (final r in list.regions) r.name: r};
      expect(byName['*']!.allowed, isTrue);
      expect(byName['region00']!.allowed, isFalse);
      expect(byName['region01']!.allowed, isTrue);
    });

    test('a list that never came leaves the answer incomplete', () {
      final list = mergeRegionAnswers(tree: cutTree, allowed: 'region00');
      expect(list.incomplete, isTrue);
      expect(list.regions.map((r) => r.name), contains('region00'));
    });

    test('a list that is itself cut loses its last name and says so', () {
      final longList = names.join(',');
      expect(regionReplyMayBeCut(longList), isTrue);
      final list = mergeRegionAnswers(
        tree: cutTree,
        allowed: longList.substring(0, 141),
        denied: '-none-',
      );
      expect(list.incomplete, isTrue);
      for (final r in list.regions) {
        expect(r.name == '*' || names.contains(r.name), isTrue, reason: r.name);
      }
    });

    test('an error in place of a list counts as missing', () {
      final list = mergeRegionAnswers(
        tree: cutTree,
        allowed: 'Unknown command',
        denied: '-none-',
      );
      expect(list.incomplete, isTrue);
    });
  });

  group('reading from a repeater', () {
    test('a short tree needs one question', () async {
      final repeater = FakeRepeater()..answers['region'] = tree;
      final line = repeater.line();
      addTearDown(line.dispose);
      final read = await readRepeaterRegions(line);
      expect(read, isA<RegionReadDone>());
      expect((read as RegionReadDone).list.regions, hasLength(5));
      expect(repeater.commands, ['region']);
    });

    test('a long tree asks for the allowed and denied lists too', () async {
      final names = [
        for (var i = 0; i < 17; i++) 'region${i.toString().padLeft(2, '0')}',
      ];
      final cut = [
        '*',
        for (final n in names) ' $n F',
      ].join('\n').substring(0, 143);
      final repeater = FakeRepeater()
        ..answers['region'] = cut
        ..answers['region list allowed'] = 'region00,region16'
        ..answers['region list denied'] = '*';
      final line = repeater.line();
      addTearDown(line.dispose);
      final read = await readRepeaterRegions(line) as RegionReadDone;
      expect(repeater.commands, [
        'region',
        'region list allowed',
        'region list denied',
      ]);
      expect(read.list.incomplete, isFalse);
      expect(read.list.regions.map((r) => r.name), contains('region16'));
    });

    test('a silent list leaves the answer marked incomplete', () async {
      final cut = [
        '*',
        for (var i = 0; i < 17; i++) ' region${i.toString().padLeft(2, '0')} F',
      ].join('\n').substring(0, 143);
      final repeater = FakeRepeater()
        ..answers['region'] = cut
        ..answers['region list allowed'] = 'region00'
        ..silent.add('region list denied');
      final line = repeater.line();
      addTearDown(line.dispose);
      final read = await readRepeaterRegions(line) as RegionReadDone;
      expect(read.list.incomplete, isTrue);
    });

    test('an error reply is a refusal, with what it said', () async {
      final repeater = FakeRepeater();
      final line = repeater.line();
      addTearDown(line.dispose);
      final read = await readRepeaterRegions(line);
      expect((read as RegionReadRefused).reply, 'Unknown command');
    });

    test('silence is tried twice, then given up on', () async {
      final repeater = FakeRepeater()..silent.add('region');
      final line = repeater.line(wait: const Duration(milliseconds: 20));
      addTearDown(line.dispose);
      final read = await readRepeaterRegions(line);
      expect((read as RegionReadFailed).sent, isTrue);
      expect(repeater.commands, ['region', 'region']);
    });

    test('a radio that cannot send says so', () async {
      final line = RepeaterCommandLine(
        send: (_) async => throw StateError('gone'),
        replies: const Stream.empty(),
        wait: () => const Duration(milliseconds: 20),
      );
      addTearDown(line.dispose);
      final read = await readRepeaterRegions(line);
      expect((read as RegionReadFailed).sent, isFalse);
    });
  });

  group('switches', () {
    final before = parseRegionTree(tree)!;

    test('only the switches that moved become commands', () {
      final after = [
        for (final r in before)
          switch (r.name) {
            'ct' => r.copyWith(allowed: true),
            'usa' => r.copyWith(allowed: false),
            _ => r,
          },
      ];
      expect(regionChangeCommands(before, after), [
        'region allowf ct',
        'region denyf usa',
      ]);
      expect(regionChangeCommands(before, before), isEmpty);
    });

    test('allowing comes first and stopping no region last', () {
      final open = parseRegionTree('* F\n usa F\n nc')!;
      expect(
        regionChangeCommands(open, [
          for (final r in open) r.copyWith(allowed: !r.allowed),
        ]),
        ['region allowf nc', 'region denyf usa', 'region denyf *'],
      );
    });

    test('the line for no region is switched by its star', () {
      final after = [
        for (final r in before) r.isNoRegion ? r.copyWith(allowed: true) : r,
      ];
      expect(regionChangeCommands(before, after), ['region allowf *']);
    });
  });

  group('applying', () {
    FakeRepeater ok(List<String> commands) {
      final repeater = FakeRepeater();
      for (final c in commands) {
        repeater.answers[c] = 'OK';
      }
      return repeater;
    }

    test('each change, then one save', () async {
      final repeater = ok([
        'region allowf ct',
        'region denyf usa',
        'region save',
      ]);
      final line = repeater.line();
      addTearDown(line.dispose);
      final progress = <int>[];
      final result = await applyRegionChanges(line, [
        'region allowf ct',
        'region denyf usa',
      ], onProgress: (soFar) => progress.add(soFar.length));
      expect(repeater.commands, [
        'region allowf ct',
        'region denyf usa',
        'region save',
      ]);
      expect(result.changed, 2);
      expect(result.saved, isTrue);
      expect(
        result.lines.map((l) => l.outcome),
        everyElement(CommandOutcome.ok),
      );
      expect(progress, [1, 2, 3]);
    });

    test('stops at the first failure but saves what changed', () async {
      final repeater = ok(['region allowf ct', 'region save'])
        ..answers['region denyf usa'] = 'Err - unknown region';
      final line = repeater.line();
      addTearDown(line.dispose);
      final result = await applyRegionChanges(line, [
        'region allowf ct',
        'region denyf usa',
        'region allowf canada',
      ]);
      expect(repeater.commands, [
        'region allowf ct',
        'region denyf usa',
        'region save',
      ]);
      expect(result.changed, 1);
      expect(result.saved, isTrue);
      expect(result.lines.map((l) => l.outcome), [
        CommandOutcome.ok,
        CommandOutcome.refused,
        null,
        CommandOutcome.ok,
      ]);
      expect(result.lines[1].reply, 'Err - unknown region');
    });

    test('a region that cannot be allowed stops the save too', () async {
      final repeater = ok(['region allowf ct', 'region denyf *', 'region save'])
        ..silent.add('region allowf nc');
      final line = repeater.line(wait: const Duration(milliseconds: 20));
      addTearDown(line.dispose);
      final result = await applyRegionChanges(line, [
        'region allowf ct',
        'region allowf nc',
        'region denyf *',
      ]);
      expect(repeater.commands, ['region allowf ct', 'region allowf nc']);
      expect(regionRunHeldBack(result.lines), isTrue);
      expect(result.saved, isFalse);
    });

    test('nothing changed means nothing to save', () async {
      final repeater = FakeRepeater()
        ..answers['region allowf ct'] = 'Err - unknown region';
      final line = repeater.line();
      addTearDown(line.dispose);
      final result = await applyRegionChanges(line, ['region allowf ct']);
      expect(repeater.commands, ['region allowf ct']);
      expect(result.changed, 0);
      expect(result.saved, isFalse);
    });

    test('a save that fails is reported', () async {
      final repeater = ok(['region allowf ct'])
        ..answers['region save'] = 'Err - write failed';
      final line = repeater.line();
      addTearDown(line.dispose);
      final result = await applyRegionChanges(line, ['region allowf ct']);
      expect(result.changed, 1);
      expect(result.saved, isFalse);
      expect(result.lines.last.outcome, CommandOutcome.refused);
    });

    test('a save that gets no answer is not counted as saved', () async {
      final repeater = ok(['region allowf ct'])..silent.add('region save');
      final line = repeater.line(wait: const Duration(milliseconds: 20));
      addTearDown(line.dispose);
      final result = await applyRegionChanges(line, ['region allowf ct']);
      expect(result.saved, isFalse);
      expect(result.lines.last.outcome, CommandOutcome.noReply);
    });
  });

  group('region setup run', () {
    test('never stops no region after a region that failed', () async {
      for (final failing in ['region put nc', 'region allowf nc']) {
        final repeater = FakeRepeater();
        for (final c in [
          'region put nc',
          'region allowf nc',
          'region denyf *',
          'region save',
        ]) {
          repeater.answers[c] = 'OK';
        }
        repeater.answers[failing] = 'Err - unknown region';
        final line = repeater.line();
        addTearDown(line.dispose);
        final lines = await runRegionSetup(line, [
          'region put nc',
          'region allowf nc',
          'region denyf *',
          'region save',
        ]);
        expect(repeater.commands, ['region put nc', 'region allowf nc']);
        expect(lines.map((l) => l.outcome).skip(2), [null, null]);
      }
    });

    test(
      'an error reply is a failure, and the other regions still go out',
      () async {
        final repeater = FakeRepeater()
          ..answers['region put usa'] = 'OK'
          ..answers['region put ny usa'] = 'Err - table full'
          ..answers['region put ct usa'] = 'OK'
          ..answers['region save'] = 'OK';
        final line = repeater.line();
        addTearDown(line.dispose);
        final lines = await runRegionSetup(line, [
          'region put usa',
          'region put ny usa',
          'region put ct usa',
          'region save',
        ]);
        expect(lines.map((l) => l.outcome), [
          CommandOutcome.ok,
          CommandOutcome.refused,
          CommandOutcome.ok,
          null,
        ]);
        expect(lines[1].reply, 'Err - table full');
        expect(repeater.commands, hasLength(3));
      },
    );

    test('any reply that does not start with OK is a failure', () async {
      final repeater = FakeRepeater()..answers['region put usa'] = 'v1.18.0';
      final line = repeater.line();
      addTearDown(line.dispose);
      final lines = await runRegionSetup(line, [
        'region put usa',
        'region save',
      ]);
      expect(lines.first.outcome, CommandOutcome.refused);
      // Nothing worked, so there is nothing to save.
      expect(lines.last.outcome, isNull);
      expect(repeater.commands, ['region put usa']);
    });

    test('once the radio cannot send, the rest is not tried', () async {
      var sends = 0;
      final line = RepeaterCommandLine(
        send: (_) async {
          sends++;
          throw StateError('gone');
        },
        replies: const Stream.empty(),
        wait: () => const Duration(milliseconds: 20),
      );
      addTearDown(line.dispose);
      final lines = await runRegionSetup(line, [
        'region put usa',
        'region put ny usa',
        'region save',
      ]);
      expect(lines.map((l) => l.outcome), [CommandOutcome.notSent, null, null]);
      expect(sends, 1);
    });
  });
}
