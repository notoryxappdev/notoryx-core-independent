import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/mesh_links.dart';
import 'package:notoryx_core/app/team_bundle.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:pointycastle/export.dart';

import '../support/fake_radio_link.dart';
import '../support/scripted_radio.dart';

const _pass = 'correct horse battery';

/// The key the format asks for, worked out with the library's own PBKDF2.
Uint8List _key(String pass, List<int> salt, int rounds) =>
    (PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
          ..init(Pbkdf2Parameters(Uint8List.fromList(salt), rounds, 32)))
        .process(Uint8List.fromList(utf8.encode(pass)));

/// A code built here from the written format, not by the app's code.
String _handMade(
  Map<String, Object?> json,
  String pass, {
  required int rounds,
  List<int>? plain,
}) {
  final salt = List.generate(16, (i) => i + 1);
  final nonce = List.generate(12, (i) => 0xA0 + i);
  final cipher = GCMBlockCipher(AESEngine())
    ..init(
      true,
      AEADParameters(
        KeyParameter(_key(pass, salt, rounds)),
        128,
        Uint8List.fromList(nonce),
        Uint8List.fromList(ascii.encode('notoryx-team')),
      ),
    );
  final sealed = cipher.process(
    Uint8List.fromList(plain ?? gzip.encode(utf8.encode(jsonEncode(json)))),
  );
  final text = sealed.sublist(0, sealed.length - 16);
  final tag = sealed.sublist(sealed.length - 16);
  return 'notoryx-team:1:'
      '${base64Url.encode([...salt, ...nonce, ...tag, ...text])}';
}

/// Opens a code here from the written format, not by the app's code.
Map<String, Object?> _handOpen(String code, String pass, int rounds) {
  final raw = base64Url.decode(code.substring('notoryx-team:1:'.length));
  final cipher = GCMBlockCipher(AESEngine())
    ..init(
      false,
      AEADParameters(
        KeyParameter(_key(pass, raw.sublist(0, 16), rounds)),
        128,
        raw.sublist(16, 28),
        Uint8List.fromList(ascii.encode('notoryx-team')),
      ),
    );
  final plain = cipher.process(
    Uint8List.fromList([...raw.sublist(44), ...raw.sublist(28, 44)]),
  );
  return jsonDecode(utf8.decode(gzip.decode(plain))) as Map<String, Object?>;
}

TeamBundleProblem? _problem(void Function() work) {
  try {
    work();
  } on TeamBundleException catch (e) {
    return e.problem;
  }
  return null;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final full = TeamBundle(
    radio: (
      frequencyMhz: 869.525,
      bandwidthKhz: 62.5,
      spreadingFactor: 8,
      codingRate: 5,
      powerDbm: 14,
    ),
    channels: [
      (name: 'Ridge team', key: Uint8List.fromList(List.filled(16, 7))),
    ],
    waypoints: [
      (name: 'Hut', lat: 46.5, lon: 8.25, ele: 1890, note: 'water'),
      (name: 'Ford', lat: -12.125, lon: 130.5, ele: null, note: ''),
    ],
    routes: [
      (name: 'Up', points: [(lat: 46.5, lon: 8.25), (lat: 46.51, lon: 8.26)]),
    ],
  );

  test('the format constants are the agreed ones', () {
    expect(teamBundlePrefix, 'notoryx-team:1:');
    expect(teamBundleRounds, 310000);
    expect(teamBundleMaxBytes, 1024 * 1024);
    expect(teamBundleQrLimit, 1800);
    expect(teamPassphraseMin, 12);
    expect(teamBundleFileName, 'team-setup.notoryx');
  });

  test('the key is PBKDF2-HMAC-SHA256, and progress reaches the end', () {
    final salt = List.generate(16, (i) => 200 - i);
    final seen = <double>[];
    final key = deriveTeamKey(_pass, salt, rounds: 2500, onProgress: seen.add);
    expect(key, _key(_pass, salt, 2500));
    expect(seen.last, 1);
    expect(seen.length, greaterThan(50));
    expect(seen, orderedEquals([...seen]..sort()));
    expect(
      deriveTeamKey('é漢字 passphrase', salt, rounds: 3),
      _key('é漢字 passphrase', salt, 3),
    );
  });

  test('writes the JSON and layout the format describes', () {
    final code = sealTeamBundle(
      full,
      _pass,
      rounds: 1200,
      salt: List.filled(16, 9),
      nonce: List.filled(12, 3),
    );
    expect(code, startsWith('notoryx-team:1:'));
    expect(code, isNot(contains('=')), reason: 'this size needs no padding');
    final raw = base64Url.decode(code.substring(15));
    expect(raw.sublist(0, 16), List.filled(16, 9));
    expect(raw.sublist(16, 28), List.filled(12, 3));
    expect(_handOpen(code, _pass, 1200), {
      'r': [869.525, 62.5, 8, 5, 14],
      'c': [
        ['Ridge team', base64.encode(List.filled(16, 7))],
      ],
      'w': [
        ['Hut', 46.5, 8.25, 1890.0, 'water'],
        ['Ford', -12.125, 130.5, null, ''],
      ],
      'p': [
        [
          'Up',
          [
            [46.5, 8.25],
            [46.51, 8.26],
          ],
        ],
      ],
    });
  });

  test('opens a code made by hand from the written format', () {
    final code = _handMade(
      {
        'r': [910.525, 250, 10, 6, 20],
        'c': [
          ['Camp', base64.encode(List.generate(16, (i) => i + 1))],
        ],
        'w': [
          ['Spring', 35.5, -83.25, 1200, 'cold'],
        ],
        'p': [
          [
            'Loop',
            [
              [35.5, -83.25],
              [35.6, -83.3],
            ],
          ],
        ],
      },
      _pass,
      rounds: 1500,
    );
    final b = openTeamBundle(code, _pass, rounds: 1500);
    expect(b.radio, (
      frequencyMhz: 910.525,
      bandwidthKhz: 250.0,
      spreadingFactor: 10,
      codingRate: 6,
      powerDbm: 20,
    ));
    expect(b.channels!.single.name, 'Camp');
    expect(b.channels!.single.key, List.generate(16, (i) => i + 1));
    expect(b.waypoints!.single, (
      name: 'Spring',
      lat: 35.5,
      lon: -83.25,
      ele: 1200.0,
      note: 'cold',
    ));
    expect(b.routes!.single.name, 'Loop');
    expect(b.routes!.single.points, [
      (lat: 35.5, lon: -83.25),
      (lat: 35.6, lon: -83.3),
    ]);
    // Line breaks and spaces from a file or a chat don't matter.
    final wrapped = '  ${code.substring(0, 40)}\n${code.substring(40)}\n';
    expect(openTeamBundle(wrapped, _pass, rounds: 1500).channels, hasLength(1));
  });

  test('goes there and back at the full 310,000 rounds', () {
    final code = sealTeamBundle(full, _pass);
    final back = openTeamBundle(code, _pass);
    expect(back.toJson(), full.toJson());
    expect(_handOpen(code, _pass, 310000)['c'], hasLength(1));
  });

  test('parts that were not shared are left out, not empty', () {
    const none = TeamBundle();
    expect(none.toJson(), isEmpty);
    expect(none.hasPlaces, isFalse);
    final onlyPlaces = TeamBundle.fromJson({
      'w': <Object?>[],
      'p': <Object?>[],
    });
    expect(onlyPlaces.hasPlaces, isTrue);
    expect(onlyPlaces.placeCount, 0);
    expect(onlyPlaces.channels, isNull);
    expect(onlyPlaces.radio, isNull);
  });

  test('reads objects too, and drops what makes no sense', () {
    final b = TeamBundle.fromJson({
      'r': [869.5, 125, 4, 5, 10], // spreading factor out of range
      'c': [
        ['Good', base64.encode(List.filled(16, 1))],
        ['Short key', base64.encode(List.filled(8, 1))],
        ['', base64.encode(List.filled(16, 2))],
        ['Empty key', base64.encode(List.filled(16, 0))],
        'nonsense',
        {'name': 'As object', 'key': base64.encode(List.filled(16, 3))},
      ],
      'w': [
        {'name': 'Named', 'lat': 10, 'lon': 20, 'ele': 5, 'note': 'n'},
        ['Three', 1.5, 2.5],
        ['Too far north', 91, 0, null, ''],
        ['No numbers', 'a', 'b'],
        42,
      ],
      'p': [
        {
          'name': 'Objects',
          'points': [
            {'lat': 1, 'lon': 2},
            [3, 4],
            [300, 4],
          ],
        },
        ['Empty', <Object?>[]],
        ['Not a list', 5],
      ],
    });
    expect(b.radio, isNull);
    expect([for (final c in b.channels!) c.name], ['Good', 'As object']);
    expect(b.waypoints, [
      (name: 'Named', lat: 10.0, lon: 20.0, ele: 5.0, note: 'n'),
      (name: 'Three', lat: 1.5, lon: 2.5, ele: null, note: ''),
    ]);
    expect(b.routes!.single.points, [
      (lat: 1.0, lon: 2.0),
      (lat: 3.0, lon: 4.0),
    ]);
  });

  test('a wrong passphrase and a damaged code are the same problem', () {
    final code = sealTeamBundle(full, _pass, rounds: 1000);
    expect(
      _problem(() => openTeamBundle(code, 'wrong horse battery', rounds: 1000)),
      TeamBundleProblem.cannotOpen,
    );
    // One character changed in the middle of the sealed part.
    final at = code.length - 20;
    final damaged = code.replaceRange(at, at + 1, code[at] == 'A' ? 'B' : 'A');
    expect(
      _problem(() => openTeamBundle(damaged, _pass, rounds: 1000)),
      TeamBundleProblem.cannotOpen,
    );
    // The tag changed.
    final raw = base64Url.decode(code.substring(15));
    raw[30] ^= 1;
    expect(
      _problem(
        () => openTeamBundle(
          'notoryx-team:1:${base64Url.encode(raw)}',
          _pass,
          rounds: 1000,
        ),
      ),
      TeamBundleProblem.cannotOpen,
    );
    // Sealed properly, but not gzip, or not the JSON it should be.
    for (final plain in [
      utf8.encode('{"c":[]}'),
      gzip.encode(utf8.encode('[1,2,3]')),
      gzip.encode(utf8.encode('not json')),
    ]) {
      expect(
        _problem(
          () => openTeamBundle(
            _handMade(const {}, _pass, rounds: 1000, plain: plain),
            _pass,
            rounds: 1000,
          ),
        ),
        TeamBundleProblem.cannotOpen,
      );
    }
  });

  test('refuses what is not a code, and anything over 1 MB', () {
    expect(looksLikeTeamBundle('  notoryx-team:1:abcd'), isTrue);
    expect(looksLikeTeamBundle('meshcore://abcd'), isFalse);
    for (final text in [
      '',
      'hello',
      'notoryx-team:2:AAAA',
      'notoryx-team:1:',
      'notoryx-team:1:!!!!',
      'notoryx-team:1:${base64Url.encode(List.filled(40, 1))}',
    ]) {
      expect(
        _problem(() => teamBundleBytes(text)),
        TeamBundleProblem.notACode,
        reason: text,
      );
    }
    final huge = 'notoryx-team:1:${'A' * (1024 * 1024)}';
    expect(_problem(() => teamBundleBytes(huge)), TeamBundleProblem.tooBig);
    expect(
      _problem(() => openTeamBundle(huge, _pass, rounds: 1)),
      TeamBundleProblem.tooBig,
    );
    // A small code that unpacks to far too much is stopped as well.
    final bomb = _handMade(
      const {},
      _pass,
      rounds: 1000,
      plain: gzip.encode(Uint8List(20 * 1024 * 1024)),
    );
    expect(bomb.length, lessThan(teamBundleMaxBytes));
    expect(
      _problem(() => openTeamBundle(bomb, _pass, rounds: 1000)),
      TeamBundleProblem.tooBig,
    );
  });

  test('a passphrase under 12 characters makes no code', () {
    expect(
      _problem(() => sealTeamBundle(full, 'elevenchars', rounds: 1)),
      TeamBundleProblem.shortPassphrase,
    );
    expect(passphraseStrength('elevenchars'), PassphraseStrength.tooShort);
    expect(passphraseStrength('aaaaaaaaaaaa'), PassphraseStrength.weak);
    expect(passphraseStrength('123456789012'), PassphraseStrength.weak);
    expect(passphraseStrength('ridgecamp2026'), PassphraseStrength.fair);
    expect(
      passphraseStrength('Ridge camp at 7, bring rope'),
      PassphraseStrength.strong,
    );
  });

  test('the public channel and hashtag channels count as open', () {
    expect(isOpenChannel('Public', publicChannelSecret), isTrue);
    expect(isOpenChannel('#trail', hashtagSecret('#trail')), isTrue);
    expect(isOpenChannel('#trail', List.filled(16, 5)), isFalse);
    expect(isOpenChannel('Team', List.filled(16, 5)), isFalse);
    // Named without the #, the key still gives it away.
    expect(isOpenChannel('Trail', hashtagSecret('#trail')), isTrue);
    // A well-known hashtag channel that was given another name.
    expect(isOpenChannel('Hike team', hashtagSecret('#hiking')), isTrue);
  });

  test('says what a code would have to leave out', () {
    const fine = (
      frequencyMhz: 869.618,
      bandwidthKhz: 62.5,
      spreadingFactor: 8,
      codingRate: 8,
      powerDbm: 14,
    );
    final good = (
      name: 'Ridge team',
      key: Uint8List.fromList(List.filled(16, 7)),
    );
    final nothing = teamBundleLeftOut(
      TeamBundle(radio: fine, channels: [good]),
    );
    expect(nothing.radio, isFalse);
    expect(nothing.channels, isEmpty);
    expect(teamBundleLeftOut(const TeamBundle()).radio, isFalse);
    final missing = teamBundleLeftOut(
      TeamBundle(
        radio: (
          frequencyMhz: 869.618,
          bandwidthKhz: 62.5,
          spreadingFactor: 8,
          codingRate: 8,
          powerDbm: -20,
        ),
        channels: [
          good,
          (name: 'Long key', key: Uint8List.fromList(List.filled(32, 7))),
          (name: 'Empty key', key: Uint8List(16)),
        ],
      ),
    );
    expect(missing.radio, isTrue);
    expect(missing.channels, ['Long key', 'Empty key']);
  });

  group('with a radio', () {
    late MeshDatabase db;
    late MeshStore store;

    setUp(() {
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
    });
    tearDown(() => db.close());

    Future<(ScriptedRadio, MeshSync)> connect({
      void Function(ScriptedRadio radio)? prepare,
    }) async {
      final link = FakeRadioLink();
      final radio = ScriptedRadio(link);
      prepare?.call(radio);
      final sync = MeshSync(RadioSession(link), store);
      await sync.start(now: DateTime.utc(2026, 12, 30));
      addTearDown(sync.stop);
      return (radio, sync);
    }

    test('collects radio settings and every channel but slot 0', () async {
      final (_, sync) = await connect(
        prepare: (r) => r.channels[2] = ('Ridge team', List.filled(16, 0x22)),
      );
      final key = sync.radio!.key;
      final b = await collectTeamBundle(
        radio: true,
        channels: true,
        places: true,
        self: sync.radio!.self,
        saved: await store.channels(key),
        teamPlaces: const NoTeamPlaces(),
      );
      expect(b.radio, (
        frequencyMhz: 910.525,
        bandwidthKhz: 62.5,
        spreadingFactor: 7,
        codingRate: 5,
        powerDbm: 22,
      ));
      expect([for (final c in b.channels!) c.name], ['#trail', 'Ridge team']);
      expect(b.waypoints, isEmpty);
      expect(b.routes, isEmpty);

      final less = await collectTeamBundle(
        radio: false,
        channels: false,
        places: false,
        self: sync.radio!.self,
        saved: await store.channels(key),
        teamPlaces: const NoTeamPlaces(),
      );
      expect(less.toJson(), isEmpty);
    });

    test('applies places, then channels, then radio settings', () async {
      final (radio, sync) = await connect();
      final places = _Places();
      final bundle = TeamBundle(
        radio: (
          frequencyMhz: 869.525,
          bandwidthKhz: 125,
          spreadingFactor: 9,
          codingRate: 6,
          powerDbm: 40,
        ),
        channels: [
          // Already on the radio, by key, under another name.
          (name: 'Trail again', key: Uint8List.fromList(List.filled(16, 0x11))),
          (name: 'One', key: Uint8List.fromList(List.filled(16, 0x31))),
          (name: 'Two', key: Uint8List.fromList(List.filled(16, 0x32))),
          (name: 'Three', key: Uint8List.fromList(List.filled(16, 0x33))),
        ],
        waypoints: [(name: 'Hut', lat: 1, lon: 2, ele: null, note: '')],
        routes: const [],
      );
      final result = await applyTeamBundle(
        bundle,
        places: true,
        channels: true,
        radio: true,
        teamPlaces: places,
        store: store,
        sync: sync,
      );
      expect(result.placesAdded, 1);
      expect(result.channelsAlready, 1);
      // The scripted radio has three slots and two were taken.
      expect(result.channelsAdded, 1);
      expect(result.channelsLeftOut, 2);
      expect(result.radioChanged, isTrue);
      expect(result.stoppedAt, isNull);
      expect(radio.channels[2]!.$1, 'One');
      expect(radio.channels[1]!.$1, '#trail');
      expect(radio.frequencyKhz, 869525);
      expect(radio.bandwidthHz, 125000);
      expect(radio.spreadingFactor, 9);
      expect(radio.codingRate, 6);
      // Never more than the radio says it can do.
      expect(radio.txPower, 30);
      expect(places.order, ['places']);
    });

    test('only what is ticked is applied', () async {
      final (radio, sync) = await connect();
      final places = _Places();
      final result = await applyTeamBundle(
        TeamBundle(
          radio: (
            frequencyMhz: 869.525,
            bandwidthKhz: 125,
            spreadingFactor: 9,
            codingRate: 6,
            powerDbm: 10,
          ),
          channels: [
            (name: 'One', key: Uint8List.fromList(List.filled(16, 0x31))),
          ],
          waypoints: const [],
          routes: const [],
        ),
        places: false,
        channels: true,
        radio: false,
        teamPlaces: places,
        store: store,
        sync: sync,
      );
      expect(result.placesAdded, isNull);
      expect(result.channelsAdded, 1);
      expect(result.radioChanged, isFalse);
      expect(places.order, isEmpty);
      expect(radio.radioParamChanges, 0);
      expect(radio.frequencyKhz, 910525);
    });

    test(
      'places go in with no radio; the rest says where it stopped',
      () async {
        final places = _Places();
        final bundle = TeamBundle(
          channels: [
            (name: 'One', key: Uint8List.fromList(List.filled(16, 0x31))),
          ],
          waypoints: [(name: 'Hut', lat: 1, lon: 2, ele: null, note: '')],
        );
        final alone = await applyTeamBundle(
          bundle,
          places: true,
          channels: false,
          radio: false,
          teamPlaces: places,
          store: store,
        );
        expect(alone.placesAdded, 1);
        expect(alone.stoppedAt, isNull);

        final stopped = await applyTeamBundle(
          bundle,
          places: true,
          channels: true,
          radio: true,
          teamPlaces: places,
          store: store,
        );
        expect(stopped.placesAdded, 1);
        expect(stopped.stoppedAt, TeamApplyStep.channels);
        expect(stopped.radioChanged, isFalse);
      },
    );

    test('stops before the radio settings when places fail', () async {
      final (radio, sync) = await connect();
      final result = await applyTeamBundle(
        TeamBundle(
          radio: (
            frequencyMhz: 869.525,
            bandwidthKhz: 125,
            spreadingFactor: 9,
            codingRate: 6,
            powerDbm: 10,
          ),
          waypoints: [(name: 'Hut', lat: 1, lon: 2, ele: null, note: '')],
        ),
        places: true,
        channels: true,
        radio: true,
        teamPlaces: _Places(fail: true),
        store: store,
        sync: sync,
      );
      expect(result.stoppedAt, TeamApplyStep.places);
      expect(result.radioChanged, isFalse);
      expect(radio.radioParamChanges, 0);
    });
  });
}

class _Places implements TeamPlaces {
  _Places({this.fail = false});

  final bool fail;
  final order = <String>[];

  @override
  Future<({List<TeamWaypoint> waypoints, List<TeamRoute> routes})>
  read() async =>
      (waypoints: const <TeamWaypoint>[], routes: const <TeamRoute>[]);

  @override
  Future<int> add({
    required List<TeamWaypoint> waypoints,
    required List<TeamRoute> routes,
  }) async {
    if (fail) throw StateError('no room');
    order.add('places');
    return waypoints.length + routes.length;
  }
}
