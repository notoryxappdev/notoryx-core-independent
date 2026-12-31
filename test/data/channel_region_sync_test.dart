import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/region_tag.dart';
import 'package:notoryx_core/app/channel_regions.dart';
import 'package:notoryx_core/app/outbox.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/protocol/region_scope.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:pointycastle/export.dart' hide PublicKey;

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late ScriptedRadio radio;
  late FakeRadioLink link;
  late MeshDatabase db;
  late MeshStore store;
  late MeshSync sync;
  late String key;

  setUp(() async {
    link = FakeRadioLink();
    radio = ScriptedRadio(link);
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
    sync = MeshSync(RadioSession(link), store);
    key = (await sync.start(now: DateTime.utc(2026, 12, 29))).key;
  });

  tearDown(() async {
    await sync.stop();
    await db.close();
  });

  Future<List<Message>> posts(int slot) =>
      store.watchThread(key, Threads.channel(slot), newest: 30).first;

  group('sending', () {
    test(
      'a channel with a region sets the scope, sends, and clears it',
      () async {
        await setChannelRegion(store, key, 1, 'ny');
        await sync.sendChannel(
          1,
          'trail is open',
          region: await sendRegionForThread(store, key, 'c:1'),
        );
        expect(radio.postScopes, [regionKey('ny')]);
        expect(radio.floodScope, isNull);
        expect((await posts(1)).single.region, 'ny');
      },
    );

    test('a channel on the whole mesh sends with no scope', () async {
      await setChannelRegion(store, key, 1, 'ny');
      await sync.sendChannel(
        0,
        'hello all',
        region: await sendRegionForThread(store, key, 'c:0'),
      );
      expect(radio.postScopes, [null]);
      expect((await posts(0)).single.region, isNull);
    });

    test('a failed post sent again keeps to its channel’s region', () async {
      await setChannelRegion(store, key, 1, 'ny');
      radio.refuseText = true;
      await expectLater(
        sync.sendChannel(1, 'trail is open', region: 'ny'),
        throwsA(isA<RadioRequestException>()),
      );
      radio.refuseText = false;
      radio.postScopes.clear();
      final failed = (await posts(1)).single;
      await sync.resend(
        failed.id,
        region: await sendRegionForThread(store, key, failed.thread),
      );
      expect(radio.postScopes, [regionKey('ny')]);
      expect(radio.floodScope, isNull);
      final sent = (await posts(1)).single;
      expect(sent.region, 'ny');
      expect(sent.status, MessageStatus.sent);
    });

    test('posts sent at the same moment each keep their own region', () async {
      await Future.wait([
        sync.sendChannel(0, 'one', region: 'ny'),
        sync.sendChannel(1, 'two'),
        sync.sendChannel(0, 'three', region: 'ct'),
        sync.sendChannel(1, 'four'),
      ]);
      final byText = {
        for (final (i, text) in radio.sentTexts.indexed)
          text.split(': ').last: radio.postScopes[i],
      };
      expect(byText['one'], regionKey('ny'));
      expect(byText['two'], isNull);
      expect(byText['three'], regionKey('ct'));
      expect(byText['four'], isNull);
      expect(radio.floodScope, isNull);
    });

    test(
      'a refused post still clears the scope and frees the next one',
      () async {
        radio.refusePosts = true;
        await expectLater(
          sync.sendChannel(0, 'lost', region: 'ny'),
          throwsA(isA<RadioRequestException>()),
        );
        expect(radio.floodScope, isNull);
        radio.refusePosts = false;
        await sync.sendChannel(0, 'found');
        expect(radio.postScopes, [null]);
      },
    );
  });

  group('only the post goes out in its region', () {
    /// The region set when each message left, by its text.
    late Map<String, List<int>?> scopes;

    setUp(() {
      scopes = {};
      final answer = link.onSend!;
      link.onSend = (f) {
        if (f[0] == CommandCode.sendTextMessage ||
            f[0] == CommandCode.sendChannelText ||
            f[0] == CommandCode.sendChannelData) {
          final kind = f[0] == CommandCode.sendTextMessage ? 'direct' : 'post';
          scopes['$kind ${scopes.length}'] = radio.floodScope;
        }
        return answer(f);
      };
    });

    test('a direct message beside it does not', () async {
      final to = (await store.contacts(key)).first;
      await Future.wait([
        sync.sendChannel(0, 'one', region: 'ny'),
        sync.sendDirect(PublicKey.fromHex(to.publicKey), 'hello'),
        sync.sendChannel(0, 'two', region: 'ny'),
        RadioSession.urgently(
          () => sync.sendDirect(PublicKey.fromHex(to.publicKey), 'SOS'),
        ),
        sync.sendPhoto(
          0,
          Uint8List.fromList([1, 2, 3]),
          hold: () => null,
          region: 'ny',
          gap: Duration.zero,
        ),
      ]);
      expect(scopes, hasLength(6));
      for (final MapEntry(key: name, value: scope) in scopes.entries) {
        expect(
          scope,
          name.startsWith('direct') ? isNull : regionKey('ny'),
          reason: name,
        );
      }
    });
  });

  test('a region left by a connection that broke off is cleared', () async {
    // The link goes right after the region was set.
    link.onSend = (f) {
      if (f[0] != CommandCode.setFloodScope) return const [];
      Future.microtask(link.drop);
      return [okFrame()];
    };
    await expectLater(
      sync.sendChannel(0, 'one', region: 'ny'),
      throwsA(isA<RadioDisconnected>()),
    );
    await sync.stop();
    link = FakeRadioLink();
    radio = ScriptedRadio(link)..floodScope = regionKey('ny');
    sync = MeshSync(RadioSession(link), store);
    await sync.start(now: DateTime.utc(2026, 12, 30));
    expect(radio.floodScope, isNull);
  });

  test('a stored message goes out in its own channel\'s region', () async {
    await setChannelRegion(store, key, 1, 'ny');
    final id = await store.saveWaiting(key, thread: 'c:1', body: 'later');
    await sendStoredMessage(sync, store, id);
    expect(radio.postScopes, [regionKey('ny')]);
  });

  group('a slot that gets another channel', () {
    Future<String?> stored(int slot) =>
        store.setting(channelRegionSetting(key, slot));

    test('does not hand its region on', () async {
      await setChannelRegion(store, key, 1, 'ny');
      expect(await stored(1), isNot(contains('11' * 16)));
      await sync.leaveChannel(1);
      expect(await sendRegionFor(store, key, 1), isNull);
      expect(await sync.addChannel('#hills', List.filled(16, 0x22)), 1);
      final region = await sendRegionForThread(store, key, 'c:1');
      expect(region, isNull);
      expect(await stored(1), isNull, reason: 'the old choice is gone');
      await sync.sendChannel(1, 'hello', region: region);
      expect(radio.postScopes, [null]);
    });

    test('a new name for the same channel keeps the region', () async {
      await setChannelRegion(store, key, 1, 'ny');
      await sync.renameChannel(1, 'Trail news');
      expect(await sendRegionFor(store, key, 1), 'ny');
    });

    test('a whole mesh choice is not handed on either', () async {
      await store.saveSetting('region_send', 'ct');
      await setChannelRegion(store, key, 1, null);
      expect(await sendRegionFor(store, key, 1), isNull);
      await sync.leaveChannel(1);
      await sync.addChannel('#hills', List.filled(16, 0x22));
      expect(await sendRegionFor(store, key, 1), 'ct');
    });

    test('a choice from before counts for the channel there now', () async {
      await store.saveSetting(channelRegionSetting(key, 1), 'ny');
      expect(await sendRegionFor(store, key, 1), 'ny');
      await sync.leaveChannel(1);
      await sync.addChannel('#hills', List.filled(16, 0x22));
      expect(await sendRegionFor(store, key, 1), isNull);
    });

    test('deleting a region still finds the channels using it', () async {
      await addMyRegion(store, 'ny');
      await setChannelRegion(store, key, 1, 'ny');
      expect(await channelsUsingRegion(store, 'ny'), 1);
      await removeMyRegion(store, 'ny');
      expect(await stored(1), isNull);
    });
  });

  group('receiving', () {
    /// A heard channel post on slot 1, sent [at], scoped with [region].
    List<int> heard(int at, String region) {
      final secret = Uint8List.fromList(radio.channels[1]!.$2);
      final plain = Uint8List(16)
        ..buffer.asByteData().setUint32(0, at, Endian.little);
      final cipher = Uint8List(16);
      (AESEngine()..init(true, KeyParameter(secret))).processBlock(
        plain,
        0,
        cipher,
        0,
      );
      final payload = Uint8List.fromList([
        sha256.convert(secret).bytes.first,
        9,
        9,
        ...cipher,
      ]);
      final code = regionCode(regionKey(region), 5, payload);
      return [
        PushCode.rxLog,
        20,
        -90 & 0xFF,
        5 << 2, // a channel post, flooded with region codes
        code & 0xFF,
        code >> 8,
        0,
        0,
        0, // no hops
        ...payload,
      ];
    }

    Future<Message> arrive(String text, int at, String region) async {
      link.emit(heard(at, region));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      radio.queue.add(
        channelMessageFrame(text, channel: 1)..replaceRange(7, 11, u32(at)),
      );
      link.emit([PushCode.messagesWaiting]);
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        final found = (await posts(1))
            .where((m) => m.body.contains(text.split(': ').last));
        if (found.isNotEmpty) return found.first;
      }
      fail('the post never arrived');
    }

    test('a post in one of my regions shows its name', () async {
      await addMyRegion(store, 'ny');
      final post = await arrive('Sam: bridge is out', 1700000500, 'ny');
      expect(post.region, 'ny');
    });

    test('a post in a region this phone does not know is regional', () async {
      await addMyRegion(store, 'ny');
      final post = await arrive('Sam: far away news', 1700000600, 'elsewhere');
      expect(post.region, unknownRegionMark);
    });

    test(
      'a channel\'s own region is recognised without being in the list',
      () async {
        await setChannelRegion(store, key, 0, 'hills');
        final post = await arrive('Sam: fog on top', 1700000700, 'hills');
        expect(post.region, 'hills');
      },
    );
  });
}
