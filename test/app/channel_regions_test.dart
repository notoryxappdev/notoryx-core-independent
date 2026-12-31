import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/channel_regions.dart';
import 'package:notoryx_core/app/region_tag.dart';
import 'package:notoryx_core/data/data.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late MeshDatabase db;
  late MeshStore store;

  setUp(() {
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
  });

  tearDown(() => db.close());

  Future<List<String>> mine() async =>
      decodeMyRegions(await store.setting(myRegionsSetting));

  group('names', () {
    test('lowercase letters, digits and hyphens pass', () {
      for (final name in ['ny', 'north-ridge', 'zone7', ' #NY ', 'a' * 30]) {
        expect(myRegionNameProblem(name), isNull, reason: name);
      }
    });

    test('empty, too long and other characters are told apart', () {
      expect(myRegionNameProblem('  '), RegionNameProblem.empty);
      expect(myRegionNameProblem('#'), RegionNameProblem.empty);
      expect(myRegionNameProblem('a' * 31), RegionNameProblem.tooLong);
      expect(myRegionNameProblem('new york'), RegionNameProblem.badCharacters);
      expect(myRegionNameProblem('ny_west'), RegionNameProblem.badCharacters);
      expect(myRegionNameProblem('zürich'), RegionNameProblem.badCharacters);
      expect(myRegionNameProblem('*'), RegionNameProblem.badCharacters);
    });

    test('a stored list is read sorted, without repeats or bad entries', () {
      expect(decodeMyRegions('["ny","ct","NY","bad name",7,"ct"]'), [
        'ct',
        'ny',
      ]);
      expect(decodeMyRegions('not json'), isEmpty);
      expect(decodeMyRegions('{"a":1}'), isEmpty);
      expect(decodeMyRegions(null), isEmpty);
    });
  });

  group('my regions', () {
    test('adding keeps one alphabetical list without repeats', () async {
      expect(await addMyRegion(store, 'ny'), AddRegionResult.added);
      expect(await addMyRegion(store, '#CT'), AddRegionResult.added);
      expect(await addMyRegion(store, ' ny '), AddRegionResult.alreadyThere);
      expect(await addMyRegion(store, 'new york'), AddRegionResult.badName);
      expect(await mine(), ['ct', 'ny']);
    });

    test('the list is capped', () async {
      await store.saveSetting(
        myRegionsSetting,
        encodeMyRegions([for (var i = 0; i < maxMyRegions; i++) 'r$i']),
      );
      expect(await addMyRegion(store, 'one-more'), AddRegionResult.listFull);
      expect(await mine(), hasLength(maxMyRegions));
    });

    test('adding several says how many were new', () async {
      await addMyRegion(store, 'ny');
      expect(await addMyRegions(store, ['ny', 'ct', 'bad name', 'ma']), 2);
      expect(await mine(), ['ct', 'ma', 'ny']);
    });

    test(
      'deleting clears the region from every channel that used it',
      () async {
        await addMyRegions(store, ['ny', 'ct']);
        await setChannelRegion(store, 'radio-a', 0, 'ny');
        await setChannelRegion(store, 'radio-a', 1, 'ct');
        await setChannelRegion(store, 'radio-b', 3, 'ny');
        expect(await channelsUsingRegion(store, 'ny'), 2);

        await removeMyRegion(store, 'ny');

        expect(await mine(), ['ct']);
        expect(await sendRegionFor(store, 'radio-a', 0), isNull);
        expect(await sendRegionFor(store, 'radio-b', 3), isNull);
        expect(await sendRegionFor(store, 'radio-a', 1), 'ct');
        expect(await channelsUsingRegion(store, 'ny'), 0);
      },
    );

    test('deleting the last region leaves no setting behind', () async {
      await addMyRegion(store, 'ny');
      await removeMyRegion(store, 'ny');
      expect(await store.setting(myRegionsSetting), isNull);
    });
  });

  group('a channel\'s region', () {
    test('is the whole mesh until one is picked', () async {
      expect(await sendRegionFor(store, 'radio-a', 0), isNull);
      await setChannelRegion(store, 'radio-a', 0, 'ny');
      expect(await sendRegionFor(store, 'radio-a', 0), 'ny');
    });

    test('is kept apart for each radio and slot', () async {
      await setChannelRegion(store, 'radio-a', 0, 'ny');
      expect(await sendRegionFor(store, 'radio-a', 1), isNull);
      expect(await sendRegionFor(store, 'radio-b', 0), isNull);
    });

    test('clearing goes back to the whole mesh', () async {
      await setChannelRegion(store, 'radio-a', 0, 'ny');
      await setChannelRegion(store, 'radio-a', 0, null);
      expect(await sendRegionFor(store, 'radio-a', 0), isNull);
      expect(await store.setting(channelRegionSetting('radio-a', 0)), isNull);
    });

    test('the general region is used when the channel has none', () async {
      await store.saveSetting(regionSendSetting, 'ct');
      expect(await sendRegionFor(store, 'radio-a', 0), 'ct');
      await setChannelRegion(store, 'radio-a', 0, 'ny');
      expect(await sendRegionFor(store, 'radio-a', 0), 'ny');
    });

    test('the whole mesh can be picked over a general region', () async {
      await store.saveSetting(regionSendSetting, 'ct');
      await setChannelRegion(store, 'radio-a', 0, null);
      expect(await sendRegionFor(store, 'radio-a', 0), isNull);
      expect(await sendRegionFor(store, 'radio-a', 1), 'ct');
    });

    test('threads: only channels have a region', () async {
      await setChannelRegion(store, 'radio-a', 2, 'ny');
      expect(await sendRegionForThread(store, 'radio-a', 'c:2'), 'ny');
      expect(await sendRegionForThread(store, 'radio-a', 'c:0'), isNull);
      expect(await sendRegionForThread(store, 'radio-a', 'd:abcd'), isNull);
      expect(await sendRegionForThread(store, 'radio-a', ''), isNull);
    });

    test('slot 1 does not pick up slot 10\'s region', () async {
      await setChannelRegion(store, 'radio-a', 10, 'ny');
      expect(await sendRegionFor(store, 'radio-a', 1), isNull);
    });
  });

  test(
    'received posts are matched against every name this phone has',
    () async {
      await addMyRegions(store, ['ny', 'ct']);
      await setChannelRegion(store, 'radio-a', 0, 'old-pick');
      await setChannelRegion(store, 'radio-a', 1, null);
      await store.saveSetting(regionSendSetting, 'va');
      await store.saveSetting(regionKnownSetting, 'nc, ny');
      expect((await recognisedRegions(store)).toSet(), {
        'ny',
        'ct',
        'old-pick',
        'va',
        'nc',
      });
    },
  );
}
