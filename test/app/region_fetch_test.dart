import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/region_fetch.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/radio_frames.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  Map<String, List<String>> shape(List<FetchedRegion> regions) => {
    for (final r in regions) r.name: r.from,
  };

  group('merging', () {
    test('one sorted list without repeats, with who reported each', () {
      final merged = mergeFetchedRegions([
        (repeater: 'Ridge Relay', regions: ['ny', 'ct', '*']),
        (repeater: 'Valley Relay', regions: ['NY', 'ma']),
        (repeater: 'Quiet Relay', regions: null),
      ]);
      expect(shape(merged.regions), {
        'ct': ['Ridge Relay'],
        'ma': ['Valley Relay'],
        'ny': ['Ridge Relay', 'Valley Relay'],
      });
      expect(merged.regions.map((r) => r.name), ['ct', 'ma', 'ny']);
      expect(merged.skipped, 0);
    });

    test('names the list cannot hold are counted, once each', () {
      final merged = mergeFetchedRegions([
        (repeater: 'Ridge Relay', regions: ['new york', 'ny']),
        (repeater: 'Valley Relay', regions: ['new york', 'x' * 31]),
      ]);
      expect(merged.regions.single.name, 'ny');
      expect(merged.skipped, 2);
    });

    test('nothing in, nothing out', () {
      expect(mergeFetchedRegions(const []).regions, isEmpty);
    });
  });

  group('fetching', () {
    late MeshDatabase db;
    late MeshStore store;
    late String radioKey;
    final ridge = PublicKey(List.filled(32, 0x42));
    final valley = PublicKey(List.filled(32, 0x43));
    final quiet = PublicKey(List.filled(32, 0x44));
    final stranger = PublicKey(List.filled(32, 0x45));

    Future<void> addContact(String name, int keyByte) => store.saveContact(
      radioKey,
      (decodeFrame(
                contactFrame(
                  name,
                  keyByte: keyByte,
                  type: NodeType.repeater,
                  lastModified: 11,
                ),
              )
              as ContactEntry)
          .contact,
    );

    setUp(() async {
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      final self = decodeFrame(selfInfoFrame()) as SelfInfo;
      await store.rememberRadio(self);
      radioKey = self.publicKey.hex;
      await addContact('Ridge Relay', 0x42);
      await addContact('Valley Relay', 0x43);
      await addContact('Quiet Relay', 0x44);
    });

    tearDown(() => db.close());

    ProviderContainer container({
      required List<String> heard,
      required Map<String, List<String>?> answers,
      List<String>? asked,
      bool pingFails = false,
    }) {
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          radioKeyProvider.overrideWithValue(radioKey),
          regionPingProvider.overrideWithValue(() async {
            if (pingFails) throw const RadioDisconnected();
            return heard;
          }),
          regionAskProvider.overrideWithValue((repeater) async {
            asked?.add(repeater.hex);
            if (!answers.containsKey(repeater.hex)) {
              throw const NoRouteToNode();
            }
            return answers[repeater.hex];
          }),
        ],
      );
      addTearDown(c.dispose);
      // Keep the notifier alive for the length of the test.
      c.listen(regionFetchProvider, (_, _) {});
      return c;
    }

    test('asks each repeater that is a contact, in turn, and merges', () async {
      final asked = <String>[];
      final c = container(
        heard: [ridge.hex, stranger.hex, valley.hex.toUpperCase(), quiet.hex],
        answers: {
          ridge.hex: ['ny', 'ct'],
          valley.hex: ['ny'],
          quiet.hex: null,
        },
        asked: asked,
      );
      await c.read(regionFetchProvider.notifier).run();
      final state = c.read(regionFetchProvider);
      expect(state.phase, RegionFetchPhase.done);
      expect(asked, [ridge.hex, valley.hex, quiet.hex]);
      expect(state.heard, 4);
      expect(state.repeaters, ['Ridge Relay', 'Valley Relay', 'Quiet Relay']);
      expect(state.silent, ['Quiet Relay']);
      expect(state.anyAnswered, isTrue);
      expect(shape(state.merged.regions), {
        'ct': ['Ridge Relay'],
        'ny': ['Ridge Relay', 'Valley Relay'],
      });
    });

    test('nobody in range', () async {
      final c = container(heard: const [], answers: const {});
      await c.read(regionFetchProvider.notifier).run();
      final state = c.read(regionFetchProvider);
      expect(state.phase, RegionFetchPhase.done);
      expect(state.repeaters, isEmpty);
      expect(state.heard, 0);
      expect(state.anyAnswered, isFalse);
    });

    test('repeaters in range that are not contacts are not asked', () async {
      final asked = <String>[];
      final c = container(
        heard: [stranger.hex],
        answers: const {},
        asked: asked,
      );
      await c.read(regionFetchProvider.notifier).run();
      expect(asked, isEmpty);
      expect(c.read(regionFetchProvider).heard, 1);
      expect(c.read(regionFetchProvider).repeaters, isEmpty);
    });

    test('a repeater that cannot be asked counts as silent', () async {
      final c = container(heard: [ridge.hex, valley.hex], answers: const {});
      await c.read(regionFetchProvider.notifier).run();
      final state = c.read(regionFetchProvider);
      expect(state.silent, ['Ridge Relay', 'Valley Relay']);
      expect(state.anyAnswered, isFalse);
      expect(state.merged.regions, isEmpty);
    });

    test('a ping the radio cannot send ends as failed', () async {
      final c = container(
        heard: const [],
        answers: const {},
        pingFails: true,
      );
      await c.read(regionFetchProvider.notifier).run();
      expect(c.read(regionFetchProvider).phase, RegionFetchPhase.failed);
    });
  });
}
