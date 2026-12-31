import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/repeater_regions.dart';

void main() {
  test('IDs group by first key byte, and shared ones show', () {
    final used = repeaterIdUsage([
      (name: 'A', publicKey: 'a7${'0' * 62}'),
      (name: 'B', publicKey: 'A7${'1' * 62}'),
      (name: 'C', publicKey: '10${'2' * 62}'),
    ]);
    expect(used[0xA7], hasLength(2));
    expect(used[0x10]!.single.name, 'C');
    final free = freeRepeaterIds(used);
    expect(free, isNot(contains(0xA7)));
    expect(free, isNot(contains(0)));
    expect(free, isNot(contains(0xFF)));
    expect(free, hasLength(252));
    expect(idLabel(0xA), '0A');
  });

  test('commands add under the parent, set home, then save', () {
    expect(
      regionSetupCommands(
        regions: ['CT', '#ny', 'ct'],
        parent: 'usa',
        home: 'ct',
      ),
      [
        'region put usa',
        'region put ct usa',
        'region put ny usa',
        'region home ct',
        'region save',
      ],
    );
  });

  test('a flat list, no home, and nothing picked', () {
    expect(regionSetupCommands(regions: ['hudson']), [
      'region put hudson',
      'region save',
    ]);
    expect(regionSetupCommands(regions: const [], parent: 'usa'), isEmpty);
    expect(
      regionSetupCommands(regions: ['ct'], home: 'ny'),
      isNot(contains('region home ny')),
    );
  });

  test('no region names collide between the US and Canada lists', () {
    expect(usRegions.toSet().intersection(canadaRegions.toSet()), isEmpty);
    expect(usRegions, hasLength(51));
  });

  test('every command fits a console message', () {
    for (final c in regionSetupCommands(
      regions: usRegions,
      parent: 'usa',
      home: 'ct',
    )) {
      expect(c.length, lessThan(160));
    }
  });

  group('region setup with a chain', () {
    test('each region goes inside the one before it', () {
      expect(
        regionSetupCommands(regions: const [], chain: ['USA', 'ny', '#nyc']),
        [
          'region put usa',
          'region put ny usa',
          'region put nyc ny',
          'region save',
        ],
      );
    });

    test('other regions go inside the narrowest of the chain', () {
      expect(
        regionSetupCommands(
          regions: ['hudson', 'ny'],
          parent: 'usa',
          chain: ['ny'],
        ),
        [
          'region put usa',
          'region put ny usa',
          'region put hudson ny',
          'region save',
        ],
      );
    });

    test('flooding, home, default and the stop for no region, in order', () {
      expect(
        regionSetupCommands(
          regions: ['ct'],
          chain: ['usa'],
          allowFlood: true,
          home: 'ct',
          defaultRegion: 'usa',
          denyNoRegion: true,
        ),
        [
          'region put usa',
          'region put ct usa',
          'region allowf usa',
          'region allowf ct',
          'region home ct',
          'region default ct'.replaceFirst('ct', 'usa'),
          'region denyf *',
          'region save',
        ],
      );
    });

    test('a default outside the setup is left out', () {
      expect(regionSetupCommands(regions: ['ct'], defaultRegion: 'ny'), [
        'region put ct',
        'region save',
      ]);
    });

    test(
      'a single chain name alone is a setup; a tree parent alone is not',
      () {
        expect(regionSetupCommands(regions: const [], chain: ['hills']), [
          'region put hills',
          'region save',
        ]);
        expect(regionSetupCommands(regions: const [], parent: 'usa'), isEmpty);
        expect(regionSetupCommands(regions: const []), isEmpty);
      },
    );
  });

  group('limits', () {
    test('names of 29 characters fit, 30 do not', () {
      expect(regionSetupProblem(['a' * 29]), isNull);
      final problem = regionSetupProblem(['ok', 'b' * 30]);
      expect(problem?.problem, RegionSetupProblem.nameTooLong);
      expect(problem?.name, 'b' * 30);
    });

    test('32 regions fit, 33 do not', () {
      expect(regionSetupProblem([for (var i = 0; i < 32; i++) 'r$i']), isNull);
      expect(
        regionSetupProblem([for (var i = 0; i < 33; i++) 'r$i'])?.problem,
        RegionSetupProblem.tooMany,
      );
      // The same name twice counts once.
      expect(
        regionSetupProblem([for (var i = 0; i < 40; i++) 'r${i % 32}']),
        isNull,
      );
    });
  });
}
