import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notoryx_core/app/analyzer_server.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/demo_mode.dart';
import 'package:notoryx_core/app/internet_posts.dart';
import 'package:notoryx_core/app/missed_posts.dart';
import 'package:notoryx_core/app/observer_reach.dart';
import 'package:notoryx_core/app/safety.dart' show safetyClockProvider;
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/mesh_packets.dart';

final _secret = Uint8List.fromList(List.filled(16, 0x11));
final _mark = channelMark(_secret);
const _key = 'radio';

void main() {
  late MeshDatabase db;
  late MeshStore store;
  late DateTime now;
  late List<Uri> asked;
  late List<Map<String, Object?>> packets;
  late http.Response? Function() instead;

  /// Done while the server thinks.
  late Future<void> Function() during;

  setUp(() async {
    db = MeshDatabase.inMemory();
    addTearDown(db.close);
    store = MeshStore(db);
    now = DateTime.utc(2026, 1, 2, 12);
    asked = [];
    packets = [];
    instead = () => null;
    during = () async {};
    await db
        .into(db.radios)
        .insert(
          RadiosCompanion.insert(
            publicKey: _key,
            name: 'Base',
            lastConnectedAt: 0,
          ),
        );
    await store.saveChannels(_key, [
      ChannelInfo(index: 1, name: '#trail', secret: _secret),
    ]);
  });

  /// A packet the server heard [ago].
  Map<String, Object?> packet(
    String text, {
    Duration ago = const Duration(minutes: 30),
    Uint8List? secret,
  }) {
    final raw = postPacket(
      text,
      secret: secret ?? _secret,
      at: now.subtract(ago).millisecondsSinceEpoch ~/ 1000,
    );
    return {
      'hash': toHex(raw).substring(10, 26),
      'raw_hex': toHex(raw),
      'payload_type': 5,
      'first_seen': now.subtract(ago).toIso8601String(),
    };
  }

  /// Answers as the server does: what was seen from "since" on, a page.
  http.Client client() => MockClient((r) async {
    asked.add(r.url);
    await during();
    if (instead() case final other?) return other;
    final since = DateTime.parse(r.url.queryParameters['since']!);
    final list = [
      for (final p in packets)
        if (!(DateTime.tryParse('${p['first_seen']}') ?? since).isBefore(since))
          p,
    ];
    return http.Response(
      jsonEncode({'packets': list.take(missedPostsPage).toList()}),
      200,
    );
  });

  MissedPostsLooker looker({String area = 'AMS', String? name}) =>
      MissedPostsLooker(
        store: store,
        radioKey: _key,
        area: area,
        clock: () => now,
        client: client,
        radioName: () => name,
      );

  Future<List<InternetPost>> kept() async {
    final raw = await store.setting('inetposts:$_key');
    return [
      if (raw != null)
        for (final j in jsonDecode(raw) as List) ?InternetPost.fromJson(j),
    ];
  }

  test('an area is one to five codes', () {
    expect(readMissedArea(' ams, RTM ams;eham '), 'AMS,RTM,EHAM');
    for (final bad in [
      '',
      ' ,',
      'A',
      'AMSTERDAM',
      'A1B',
      'AMS&x=1',
      '*',
      'AAA,BBB,CCC,DDD,EEE,FFF',
    ]) {
      expect(readMissedArea(bad), isNull, reason: bad);
    }
  });

  test('can’t be on without an area', () async {
    await saveMissedPosts(store, const MissedPosts(on: true));
    final read = MissedPosts.decode(await store.setting(missedPostsSetting));
    expect((read.on, read.asks), (false, null));
    expect(const MissedPosts(area: 'AMS').asks, isNull);
    expect(const MissedPosts(on: true, area: 'AMS').asks, 'AMS');
    expect(MissedPosts.decode('{"on":true,"area":"*"}').asks, isNull);
    expect(MissedPosts.decode('junk').asks, isNull);
  });

  test('sends the area and a time, never the channel', () async {
    await looker(area: 'AMS,RTM').look();
    final url = asked.single;
    expect('${url.origin}${url.path}', '$defaultReachServer/api/packets');
    expect(url.queryParameters, {
      'type': '5',
      'since': '2026-01-02T06:00:00.000Z',
      'order': 'asc',
      'limit': '200',
      'region': 'AMS,RTM',
    });
  });

  test(
    'keeps the posts of your channels, at the time they were heard',
    () async {
      packets = [
        packet('Sam: early', ago: const Duration(hours: 2)),
        packet('Sam: ${smazWrap('the weather at the hut')}'),
        packet(
          'Kim: elsewhere',
          secret: Uint8List.fromList(List.filled(16, 3)),
        ),
        {'raw_hex': 'zz', 'first_seen': 'never'},
        {'raw_hex': 5},
      ];
      await looker().look();
      final posts = await kept();
      expect(posts.map((p) => p.body), ['early', 'the weather at the hut']);
      expect(posts.map((p) => p.channel).toSet(), {_mark});
      expect(
        posts.first.gotAt,
        now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000,
      );
      // Nothing became a message, so nothing alerts or counts as unread.
      expect(await db.select(db.messages).get(), isEmpty);
    },
  );

  test('goes on from where it was, and never twice', () async {
    packets = [packet('Sam: one')];
    await looker().look();
    now = now.add(const Duration(minutes: 3));
    // Deleted in between: it stays away.
    await forgetInternetPosts(store, _key);
    packets.add(packet('Sam: two', ago: const Duration(minutes: 1)));
    await looker().look();
    expect(asked.last.queryParameters['since'], packets.first['first_seen']);
    expect((await kept()).map((p) => p.body), ['two']);
  });

  test('another area or server starts at the window again', () async {
    packets = [packet('Sam: one')];
    await looker().look();
    now = now.add(const Duration(minutes: 3));
    await looker(area: 'RTM').look();
    expect(asked.last.queryParameters['since'], '2026-01-02T06:03:00.000Z');
    now = now.add(const Duration(minutes: 3));
    await store.saveSetting(
      observerReachSetting,
      '{"on":false,"server":"https://other.example.org"}',
    );
    await looker(area: 'RTM').look();
    expect(asked.last.host, 'other.example.org');
    expect(asked.last.queryParameters['since'], '2026-01-02T06:06:00.000Z');
  });

  test('reads on while pages are full, up to a limit', () async {
    packets = [
      for (var i = 0; i < 450; i++)
        packet('Sam: $i', ago: Duration(seconds: 9000 - i * 10)),
    ];
    await looker().look();
    expect(asked, hasLength(3));
    expect((await kept()).last.body, '449');

    // A page that never moves on can't hold it.
    now = now.add(const Duration(hours: 1));
    asked.clear();
    final same = packet('Sam: same', ago: Duration.zero)..['hash'] = 'x';
    instead = () => http.Response(
      jsonEncode({'packets': List.filled(missedPostsPage, same)}),
      200,
    );
    await looker().look();
    expect(asked, hasLength(missedPostsPages));
  });

  test('a time still to come doesn’t make it miss the rest', () async {
    packets = [packet('Sam: odd', ago: const Duration(days: -400))];
    await looker().look();
    final gotAt = (await kept()).single.gotAt;
    expect(gotAt, now.millisecondsSinceEpoch ~/ 1000);
    now = now.add(const Duration(minutes: 3));
    await looker().look();
    expect(
      DateTime.parse(asked.last.queryParameters['since']!).isAfter(now),
      isFalse,
    );
  });

  test('asks at most every two minutes, and slower after errors', () async {
    await looker().look();
    now = now.add(const Duration(seconds: 119));
    await looker().look();
    expect(asked, hasLength(1));
    now = now.add(const Duration(seconds: 1));
    instead = () => http.Response('', 500);
    await looker().look();
    expect(asked, hasLength(2));
    for (final minutes in [4, 8, 15, 15]) {
      expect(await looker().dueIn(), Duration(minutes: minutes));
      now = now.add(Duration(minutes: minutes));
      await looker().look();
    }
    expect(asked, hasLength(6));
    now = now.add(const Duration(minutes: 15));
    instead = () => http.Response('', 429, headers: {'retry-after': '3600'});
    await looker().look();
    expect(await looker().dueIn(), const Duration(hours: 1));
    now = now.add(const Duration(hours: 1));
    instead = () => null;
    await looker().look();
    expect(await looker().dueIn(), missedPostsPace);
  });

  test('one server’s wait doesn’t count for another', () async {
    instead = () => http.Response('', 429, headers: {'retry-after': '999999'});
    await looker().look();
    expect(await looker().dueIn(), missedPostsLongestWait);
    await store.saveSetting(
      observerReachSetting,
      '{"on":false,"server":"https://other.example.org"}',
    );
    // The pace between two looks still holds.
    expect(await looker().dueIn(), missedPostsPace);
    await looker().look();
    expect(asked, hasLength(1));
    now = now.add(missedPostsPace);
    instead = () => http.Response('', 500);
    await looker().look();
    expect(asked.last.host, 'other.example.org');
    expect(await looker().dueIn(), const Duration(minutes: 4));
  });

  test('what is removed while the server is asked stays away', () async {
    packets = [
      packet('Sam: before', ago: const Duration(minutes: 40)),
      packet('Kim: gone', ago: const Duration(minutes: 9)),
      packet('Sam: after', ago: const Duration(minutes: 8)),
    ];
    during = () async {
      await noteChannelCleared(
        store,
        _key,
        _mark,
        now.subtract(const Duration(minutes: 20)),
      );
      await notePostDeleted(
        store,
        _key,
        channel: _mark,
        sentAt:
            now.subtract(const Duration(minutes: 9)).millisecondsSinceEpoch ~/
            1000,
        body: 'gone',
      );
    };
    await looker().look();
    expect((await kept()).map((p) => p.body), ['after']);
  });

  test('what you cleared, deleted or sent stays away', () async {
    packets = [
      packet('Sam: before', ago: const Duration(minutes: 40)),
      packet('Sam: after', ago: const Duration(minutes: 10)),
      packet('Sam: gone', ago: const Duration(minutes: 9)),
      packet('Base: mine', ago: const Duration(minutes: 8)),
      packet('Base: MECP/0/M01 help', ago: const Duration(minutes: 7)),
    ];
    await noteChannelCleared(
      store,
      _key,
      _mark,
      now.subtract(const Duration(minutes: 20)),
    );
    await notePostDeleted(
      store,
      _key,
      channel: _mark,
      sentAt:
          now.subtract(const Duration(minutes: 9)).millisecondsSinceEpoch ~/
          1000,
      body: 'gone',
    );
    await looker(name: 'Base').look();
    expect((await kept()).map((p) => p.body), ['after', 'MECP/0/M01 help']);
  });

  test('without channels, or once stopped, nothing is asked', () async {
    await looker().look();
    final stopped = looker()..stop();
    now = now.add(const Duration(hours: 1));
    await stopped.look();
    await MissedPostsLooker(
      store: store,
      radioKey: 'other',
      area: 'AMS',
      clock: () => now,
      client: client,
    ).look();
    expect(asked, hasLength(1));
  });

  test('a busy channel can’t push out the posts of another', () async {
    final quiet = Uint8List.fromList(List.filled(16, 0x22));
    await store.saveChannels(_key, [
      ChannelInfo(index: 1, name: '#trail', secret: _secret),
      ChannelInfo(index: 2, name: '#hut', secret: quiet),
    ]);
    packets = [
      packet('Kim: rare', ago: const Duration(hours: 5), secret: quiet),
      for (var i = 0; i < 350; i++)
        packet('Sam: $i', ago: Duration(seconds: 9000 - i * 10)),
    ];
    await looker().look();
    final posts = await kept();
    expect(posts, hasLength(internetPostsMax));
    expect(posts.first.body, 'rare');
    expect(posts.last.body, '349');
  });

  group('by itself', () {
    late ProviderContainer container;

    Future<void> settle() async {
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    void open({bool demo = false}) {
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          radioKeyProvider.overrideWithValue(_key),
          radioNameProvider.overrideWithValue('Base'),
          safetyClockProvider.overrideWithValue(() => now),
          analyzerClientProvider.overrideWithValue(client),
          if (demo) demoModeProvider.overrideWithValue(true),
        ],
      );
      addTearDown(container.dispose);
    }

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized()
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    test('asks once switched on, and stops when switched off', () async {
      open();
      container.listen(missedPostsRunnerProvider, (_, _) {});
      await settle();
      expect(asked, isEmpty, reason: 'it starts off');
      const on = MissedPosts(on: true, area: 'AMS');
      await saveMissedPosts(store, on);
      await settle();
      expect(asked, hasLength(1));
      // Switching it off and on doesn't ask faster.
      await saveMissedPosts(store, const MissedPosts(area: 'AMS'));
      await settle();
      await saveMissedPosts(store, on);
      await settle();
      expect(asked, hasLength(1));
      now = now.add(missedPostsPace);
      await saveMissedPosts(store, const MissedPosts(area: 'AMS'));
      await settle();
      expect(asked, hasLength(1));
    });

    test('another server is asked without the last one’s wait', () async {
      await saveMissedPosts(store, const MissedPosts(on: true, area: 'AMS'));
      instead = () => http.Response('', 429, headers: {'retry-after': '7200'});
      open();
      container.listen(missedPostsRunnerProvider, (_, _) {});
      await settle();
      expect(asked, hasLength(1));
      now = now.add(missedPostsPace);
      await store.saveSetting(
        observerReachSetting,
        '{"on":false,"server":"https://other.example.org"}',
      );
      await settle();
      expect(asked, hasLength(2));
      expect(asked.last.host, 'other.example.org');
    });

    test('never under the cover', () async {
      await saveMissedPosts(store, const MissedPosts(on: true, area: 'AMS'));
      open();
      container.read(coverModeProvider.notifier).raise();
      container.listen(missedPostsRunnerProvider, (_, _) {});
      await settle();
      expect(asked, isEmpty);
      container.read(coverModeProvider.notifier).drop();
      await settle();
      expect(asked, hasLength(1));
    });

    test('never in the demo', () async {
      await saveMissedPosts(store, const MissedPosts(on: true, area: 'AMS'));
      open(demo: true);
      container.listen(missedPostsRunnerProvider, (_, _) {});
      await settle();
      expect(asked, isEmpty);
    });

    test('not while the app is out of sight', () async {
      await saveMissedPosts(store, const MissedPosts(on: true, area: 'AMS'));
      open();
      final binding = TestWidgetsFlutterBinding.instance
        ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
      container.listen(missedPostsRunnerProvider, (_, _) {});
      await settle();
      expect(asked, isEmpty);
      // The way back, as a phone reports it.
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        binding.handleAppLifecycleStateChanged(state);
      }
      await settle();
      expect(asked, hasLength(1));
    });
  });
}
