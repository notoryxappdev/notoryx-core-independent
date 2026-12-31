import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/communities.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/scripted_radio.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final secret = List.generate(32, (i) => (i * 7 + 3) & 0xFF);

  group('the keys', () {
    /// HMAC-SHA256 put together from SHA-256 alone, as RFC 2104 writes it.
    List<int> hmac(List<int> key, List<int> message) {
      final block = [...key, ...List.filled(64 - key.length, 0)];
      final inner = sha256.convert([
        for (final b in block) b ^ 0x36,
        ...message,
      ]).bytes;
      return sha256.convert([for (final b in block) b ^ 0x5c, ...inner]).bytes;
    }

    test('a channel key is the first half of the HMAC', () {
      for (final name in ['__public__', 'hiking', 'été', 'a b']) {
        expect(
          communityChannelKey(secret, name),
          hmac(secret, utf8.encode('channel:v1:$name')).sublist(0, 16),
          reason: name,
        );
      }
      expect(communityChannelKey(secret, 'hiking'), hasLength(16));
      expect(
        communityChannelKey(secret, 'hiking'),
        isNot(communityChannelKey(secret, 'Hiking')),
      );
      final c = Community(name: 'Ridge Walkers', secret: secret);
      expect(c.mainKey, communityChannelKey(secret, '__public__'));
      expect(communityMainChannel, '__public__');
    });

    test('matches a vector worked out outside the app', () {
      // RFC 4231 test case 2 checks the HMAC helper used above.
      expect(
        hmac(
          utf8.encode('Jefe'),
          utf8.encode('what do ya want for nothing?'),
        ).map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843',
      );
      final zero = List.filled(32, 0);
      expect(
        toHex(communityChannelKey(zero, '__public__')),
        toHex(
          Hmac(
            sha256,
            zero,
          ).convert(ascii.encode('channel:v1:__public__')).bytes,
        ).substring(0, 32),
      );
    });

    test('the shown id is eight hex characters of a hash', () {
      final expected = sha256
          .convert([...ascii.encode('community:v1'), ...secret])
          .bytes
          .take(4)
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      expect(communityId(secret), expected);
      expect(Community(name: 'x', secret: secret).id, expected);
      expect(communityId(secret), hasLength(8));
    });

    test('hashtags are lower case, trimmed, without the #', () {
      expect(communityTag('  #Hiking '), 'hiking');
      expect(communityTag('##Trail Crew'), 'trail crew');
      expect(communityTag('camp'), 'camp');
      expect(communityTag(' # '), '');
    });
  });

  group('the code', () {
    test('is the agreed JSON', () {
      final c = Community(name: 'Ridge Walkers', secret: secret);
      expect(jsonDecode(c.qrText), {
        'v': 1,
        'type': 'meshcore_community',
        'name': 'Ridge Walkers',
        'k': base64Url.encode(secret),
      });
      final back = parseCommunityCode(c.qrText)!;
      expect(back.name, 'Ridge Walkers');
      expect(back.secret, secret);
      expect(back.id, c.id);
    });

    test('is read with or without padding, and refused when wrong', () {
      final k = base64Url.encode(secret);
      String code(Map<String, Object?> change) => jsonEncode({
        'v': 1,
        'type': 'meshcore_community',
        'name': 'Ridge Walkers',
        'k': k,
        ...change,
      });
      expect(parseCommunityCode(code({'k': k.replaceAll('=', '')})), isNotNull);
      expect(parseCommunityCode('  ${code({})}\n'), isNotNull);
      expect(parseCommunityCode(code({'extra': true})), isNotNull);
      expect(parseCommunityCode(code({'v': 2})), isNull);
      expect(parseCommunityCode(code({'type': 'meshcore_channel'})), isNull);
      expect(parseCommunityCode(code({'name': '  '})), isNull);
      expect(parseCommunityCode(code({'name': 5})), isNull);
      expect(
        parseCommunityCode(code({'k': base64Url.encode(List.filled(16, 1))})),
        isNull,
      );
      expect(parseCommunityCode(code({'k': '***'})), isNull);
      expect(parseCommunityCode('meshcore://abcd'), isNull);
      expect(parseCommunityCode('[1]'), isNull);
      expect(parseCommunityCode(''), isNull);
      expect(
        parseCommunityCode(code({'name': 'x' * 80}))!.name,
        hasLength(communityNameMax),
      );
    });

    test('a new community gets 32 random bytes', () {
      final a = newCommunity(' Ridge Walkers ', Random(1));
      final b = newCommunity('Ridge Walkers', Random(2));
      expect(a.name, 'Ridge Walkers');
      expect(a.secret, hasLength(32));
      expect(a.secret, isNot(b.secret));
      expect(a.id, isNot(b.id));
    });
  });

  group('on a radio', () {
    late MeshDatabase db;
    late MeshStore store;
    late ProviderContainer container;

    setUp(() {
      db = MeshDatabase.inMemory();
      store = MeshStore(db);
      container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
    });
    tearDown(() async {
      container.dispose();
      await db.close();
    });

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

    CommunityEditor edit(String key) =>
        container.read(communityEditorProvider(key));

    test('each radio keeps its own list', () async {
      final a = 'aa' * 32, b = 'bb' * 32;
      final walkers = Community(name: 'Ridge Walkers', secret: secret);
      await edit(a).save(walkers);
      expect(await edit(a).has(secret), isTrue);
      expect(await edit(b).has(secret), isFalse);
      container.listen(communitiesProvider(a), (_, _) {});
      await pumpEventQueue(times: 50);
      expect(
        container.read(communitiesProvider(a)).requireValue.single.name,
        'Ridge Walkers',
      );
      await expectLater(
        edit(a).save(Community(name: 'Same again', secret: secret)),
        throwsA(CommunityProblem.alreadyMember),
      );
      await expectLater(
        edit(a).save(Community(name: ' ', secret: List.filled(32, 1))),
        throwsA(CommunityProblem.noName),
      );
      for (var i = 1; i < communitiesMax; i++) {
        await edit(a).save(Community(name: 'C$i', secret: List.filled(32, i)));
      }
      await expectLater(
        edit(a).save(Community(name: 'One more', secret: List.filled(32, 99))),
        throwsA(CommunityProblem.tooMany),
      );
      expect(await edit(a).all(), hasLength(communitiesMax));
    });

    test('adds the main channel and hashtag channels by derived key', () async {
      final (radio, sync) = await connect(prepare: (r) => r.channels.remove(1));
      final key = sync.radio!.key;
      final walkers = Community(name: 'Ridge Walkers', secret: secret);
      await edit(key).save(walkers);
      expect(
        await edit(key).addMainChannel(walkers, sync),
        CommunityChannelResult.added,
      );
      expect(radio.channels[1]!.$1, 'Ridge Walkers');
      expect(radio.channels[1]!.$2, walkers.mainKey);
      expect(
        await edit(key).addMainChannel(walkers, sync),
        CommunityChannelResult.already,
      );
      expect(
        await edit(key).addTagChannel(walkers, ' #Hiking ', sync),
        CommunityChannelResult.added,
      );
      expect(radio.channels[2]!.$1, '#hiking');
      expect(radio.channels[2]!.$2, communityChannelKey(secret, 'hiking'));
      expect((await edit(key).all()).single.tags, ['hiking']);
      expect(
        await edit(key).addTagChannel(walkers, '#', sync),
        CommunityChannelResult.failed,
      );
      // The radio's three slots are all taken now.
      expect(
        await edit(key).addTagChannel(walkers, 'camp', sync),
        CommunityChannelResult.noRoom,
      );
      expect((await edit(key).all()).single.tags, ['hiking']);
      expect(
        [for (final c in await edit(key).channelsOf(walkers)) c.name],
        ['Ridge Walkers', '#hiking'],
      );
    });

    test('says so when there is no radio or it refuses', () async {
      final walkers = Community(name: 'Ridge Walkers', secret: secret);
      final other = 'cc' * 32;
      await edit(other).save(walkers);
      expect(
        await edit(other).addMainChannel(walkers, null),
        CommunityChannelResult.noRadio,
      );
      // A different radio is connected than the one the list belongs to.
      final (_, sync) = await connect();
      expect(
        await edit(other).addMainChannel(walkers, sync),
        CommunityChannelResult.noRadio,
      );
      // Both of its free slots... the scripted radio has one free slot.
      final key = sync.radio!.key;
      await edit(key).save(walkers);
      await sync.addChannel('Filler', List.filled(16, 0x44));
      expect(
        await edit(key).addMainChannel(walkers, sync),
        CommunityChannelResult.noRoom,
      );
    });

    test(
      'leaving removes its channels from the radio, and only those',
      () async {
        final (radio, sync) = await connect(
          prepare: (r) => r.channels.remove(1),
        );
        final key = sync.radio!.key;
        final walkers = Community(name: 'Ridge Walkers', secret: secret);
        await edit(key).save(walkers);
        await edit(key).addMainChannel(walkers, sync);
        // Added on another phone: found by its name and key all the same.
        await sync.addChannel('#camp', communityChannelKey(secret, 'camp'));
        final mine = (await edit(key).all()).single;
        expect(await edit(key).channelsOf(mine), hasLength(2));

        // Without the radio nothing is removed and the community stays.
        expect(await edit(key).leave(mine, null), isNull);
        expect(await edit(key).has(secret), isTrue);

        expect(await edit(key).leave(mine, sync), 2);
        expect(radio.channels.keys, [0]);
        expect(await edit(key).has(secret), isFalse);
        expect(await store.setting('communities:$key'), isNull);
      },
    );

    test('leaving one with no channels needs no radio', () async {
      final key = 'dd' * 32;
      final walkers = Community(name: 'Ridge Walkers', secret: secret);
      await edit(key).save(walkers);
      expect(await edit(key).leave(walkers, null), 0);
      expect(await edit(key).all(), isEmpty);
    });

    test('unreadable storage reads as no communities', () async {
      final key = 'ee' * 32;
      await store.saveSetting('communities:$key', 'not json');
      expect(await edit(key).all(), isEmpty);
      await store.saveSetting(
        'communities:$key',
        jsonEncode([
          {'name': 'Bad', 'k': 'AAAA'},
          {
            'name': 'Good',
            'k': base64Url.encode(secret),
            'tags': ['a', 5],
          },
          'x',
        ]),
      );
      final list = await edit(key).all();
      expect(list.single.name, 'Good');
      expect(list.single.tags, ['a']);
    });
  });
}
