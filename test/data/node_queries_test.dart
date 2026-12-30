import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final repeater = PublicKey(List.filled(32, 0x42));
  final alice = PublicKey(List.filled(32, 1));
  late ScriptedRadio radio;
  late FakeRadioLink link;
  late MeshDatabase db;
  late MeshStore store;
  late MeshSync sync;
  late String key;

  setUp(() async {
    link = FakeRadioLink();
    radio = ScriptedRadio(link)
      ..contacts.add(
        contactFrame(
          'Hill RPT',
          keyByte: 0x42,
          type: NodeType.repeater,
          lastModified: 11,
        ),
      );
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
    sync = MeshSync(
      RadioSession(link),
      store,
      serverReplyFloor: const Duration(milliseconds: 150),
      serverReplyGrace: Duration.zero,
    );
    key = (await sync.start(now: DateTime.utc(2026, 12, 29))).key;
  });

  tearDown(() async {
    await sync.stop();
    await db.close();
  });

  /// A repeater hearing [count] nodes, answering [page] at a time.
  void hears(int count, {int page = 11, int? losePage}) {
    var asked = 0;
    radio.answers[(0x42, NodeRequestType.neighbours)] = (request) {
      if (asked++ == losePage) return const [];
      final offset = request[3] | request[4] << 8;
      final part = [
        for (var i = offset; i < count && i < offset + page; i++) i,
      ];
      return [
        ...u16(count),
        ...u16(part.length),
        for (final i in part) ...[
          ...[i, 0, 0, 0, 0, 1],
          ...u32(i * 60),
          20,
        ],
      ];
    };
  }

  test('neighbours come in pages until the list is complete', () async {
    hears(25);
    final list = await sync.nodes.neighbours(repeater);
    expect(list?.total, 25);
    expect(list?.neighbours, hasLength(25));
    expect(list?.neighbours.last.prefix, '180000000001');
    expect(radio.requests, hasLength(3));
  });

  test('a repeater that hears nobody', () async {
    hears(0);
    final list = await sync.nodes.neighbours(repeater);
    expect(list?.neighbours, isEmpty);
    expect(radio.requests, hasLength(1));
  });

  test('a lost page keeps what did arrive and says how many exist', () async {
    hears(25, losePage: 1);
    final list = await sync.nodes.neighbours(repeater);
    expect(list?.neighbours, hasLength(11));
    expect(list?.total, 25);
  });

  test('no answer is null, not an empty list', () async {
    expect(await sync.nodes.neighbours(repeater), isNull);
    expect(await sync.nodes.accessList(repeater), isNull);
    expect(await sync.nodes.ownerInfo(repeater), isNull);
  });

  test('an answer that overtakes its reply still counts', () async {
    radio
      ..answerFirst = true
      ..answers[(0x42, NodeRequestType.ownerInfo)] = (_) =>
          utf8.encode('v1.18.0\nHill\nnote');
    expect((await sync.nodes.ownerInfo(repeater))?.name, 'Hill');
  });

  test(
    'questions wait for each other, and one failing frees the next',
    () async {
      radio.answers[(0x42, NodeRequestType.accessList)] = (_) => [
        ...List.filled(6, 1),
        3,
      ];
      final stranger = PublicKey(List.filled(32, 0x77));
      final failing = sync.nodes.accessList(stranger);
      final silent = sync.nodes.ownerInfo(repeater);
      final answered = sync.nodes.accessList(repeater);
      await expectLater(failing, throwsA(isA<RadioRejected>()));
      expect(await silent, isNull);
      expect((await answered)?.single.role, 3);
      expect(radio.requests.map((r) => r[33]), [
        NodeRequestType.ownerInfo,
        NodeRequestType.accessList,
      ], reason: 'the second went out only after the first gave up');
    },
  );

  test('losing the radio ends the wait', () async {
    final waiting = sync.nodes.ownerInfo(repeater);
    unawaited(waiting.then<void>((_) {}, onError: (_) {}));
    await pumpEventQueue();
    link.drop();
    expect(await waiting.timeout(const Duration(seconds: 1)), isNull);
  });

  group('regions', () {
    setUp(() {
      radio.answers[(0x42, AnonRequestType.regions)] = (_) => [
        ...u32(1700000000),
        ...utf8.encode('*,nc'),
      ];
    });

    test('ask along the route, with the way back in the question', () async {
      await sync.setRoute(repeater, [0xAA, 0xBB, 0xCC, 0xDD], hashBytes: 2);
      final regions = await sync.nodes.regions(repeater);
      expect(regions?.names, ['nc']);
      expect(regions?.anyRegion, isTrue);
      expect(radio.requests.single.sublist(33), [
        1,
        0x42,
        0xCC,
        0xDD,
        0xAA,
        0xBB,
      ]);
    });

    test(
      'a contact with no route is refused before anything is sent',
      () async {
        await sync.resetRoute(repeater);
        final row = await store.contact(key, repeater.hex);
        if (row!.outPathLength != pathUnknown) {
          await db.customStatement(
            'UPDATE contacts SET out_path_length = $pathUnknown',
          );
        }
        await expectLater(
          sync.nodes.regions(repeater),
          throwsA(isA<NoRouteToNode>()),
        );
        expect(radio.requests, isEmpty);
      },
    );

    test('a node that is not a contact is asked directly', () async {
      final stranger = PublicKey(List.filled(32, 0x77));
      radio.answers[(0x77, AnonRequestType.regions)] = (_) => [
        ...u32(1),
        ...utf8.encode('tn'),
      ];
      expect((await sync.nodes.regions(stranger))?.names, ['tn']);
    });
  });

  test('a path search finds the way there and back', () async {
    radio.paths[1] = (out: [0x02, 0xAA, 0xBB], back: [0x01, 0xCC]);
    final found = await sync.nodes.findPath(alice);
    expect(found?.out, [0xAA, 0xBB]);
    expect(found?.back, [0xCC]);
    expect(await sync.nodes.findPath(repeater), isNull);
  });

  group('radio settings', () {
    test('path size and repeating read back from the radio', () async {
      final after = await sync.changeRadio([SetPathHashSize(3)]);
      expect(after.device.pathHashBytes, 3);
      final self = after.self;
      expect(after.device.clientRepeat, isFalse);
      final repeating = await sync.changeRadio([
        SetRadioParams(
          frequencyMhz: 918,
          bandwidthKhz: self.bandwidthKhz,
          spreadingFactor: self.spreadingFactor,
          codingRate: self.codingRate,
          clientRepeat: true,
        ),
      ]);
      expect(repeating.device.clientRepeat, isTrue);
    });

    test('repeating is refused off the allowed frequencies', () async {
      expect((await sync.repeatFrequencies())?.allows(910.525), isFalse);
      expect((await sync.repeatFrequencies())?.allows(918), isTrue);
      await expectLater(
        sync.changeRadio([
          const SetRadioParams(
            frequencyMhz: 910.525,
            bandwidthKhz: 62.5,
            spreadingFactor: 7,
            codingRate: 5,
            clientRepeat: true,
          ),
        ]),
        throwsA(isA<RadioRejected>()),
      );
    });

    test('board settings, and none on boards without', () async {
      expect(await sync.customSettings(), isEmpty);
      radio.customSettings['gps'] = '0';
      expect(await sync.customSettings(), {'gps': '0'});
      await sync.changeRadio([const SetCustomSetting('gps', '1')]);
      expect(await sync.customSettings(), {'gps': '1'});
    });
  });

  test('pass a contact on, and hand out its advert', () async {
    await sync.shareContact(alice);
    expect(radio.shared, [1]);
    expect(await sync.exportAdvert(alice), radio.advert);
    radio.advert = const [];
    expect(await sync.exportAdvert(alice), isNull);
  });

  test('reading permissions leave the other contact flags alone', () async {
    await sync.setFavourite(alice, true);
    await sync.setReadingsAllowed(
      alice,
      battery: true,
      location: false,
      sensors: true,
    );
    expect(
      (await store.contact(key, alice.hex))?.flags,
      1 | contactFlagBattery | contactFlagSensors,
    );
    await sync.setReadingsAllowed(
      alice,
      battery: false,
      location: false,
      sensors: false,
    );
    expect((await store.contact(key, alice.hex))?.flags, 1);
  });

  group('area limits', () {
    test('region name and planned circles', () async {
      radio
        ..areaLimits = true
        ..areaRoute = const [AreaCircle(latitude: 35, longitude: -83)];
      expect(await sync.areaRegion(), '');
      await sync.setAreaRegion('#hills');
      expect(await sync.areaRegion(), 'hills');
      final circles = await sync.planAreaRoute(latitude: 36, longitude: -84);
      expect(circles?.single.latitude, closeTo(35, 0.02));
      radio.areaRoute = const [];
      expect(await sync.planAreaRoute(latitude: 36, longitude: -84), isNull);
    });

    test('stock firmware has neither', () async {
      expect(await sync.areaRegion(), isNull);
      expect(await sync.planAreaRoute(latitude: 1, longitude: 1), isNull);
    });
  });
}
