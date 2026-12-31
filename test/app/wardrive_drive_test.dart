import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show AsyncData;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/network_scan.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/wardrive.dart';
import 'package:notoryx_core/data/data.dart' hide WardriveHit;
import 'package:notoryx_core/radio/radio.dart';
import 'package:pointycastle/export.dart';

import '../support/offscreen_app.dart';
import '../support/radio_frames.dart';

String _key(int byte) => toHex(List.filled(32, byte));

/// The radio's report of a flooded packet, passed on by [path].
List<int> _heard(
  PayloadKind kind,
  List<int> payload, {
  List<int> path = const [],
  double snr = 4,
  int rssi = -100,
}) => [
  PushCode.rxLog,
  (snr * 4).round() & 0xFF,
  rssi & 0xFF,
  (kind.value << 2) | 1,
  path.length,
  ...path,
  ...payload,
];

/// A channel post saying [text] at [at], under [secret].
List<int> _post(String text, int at, List<int> secret) {
  final said = utf8.encode(text);
  final plain = Uint8List((5 + said.length + 15) ~/ 16 * 16)
    ..setAll(0, u32(at))
    ..setAll(5, said);
  final aes = AESEngine()..init(true, KeyParameter(Uint8List.fromList(secret)));
  final out = Uint8List(3 + plain.length);
  out[0] = sha256.convert(secret).bytes.first;
  for (var i = 0; i < plain.length; i += 16) {
    aes.processBlock(plain, i, out, 3 + i);
  }
  return out;
}

void main() {
  late OffscreenApp app;
  late StreamController<WardriveFix> gps;

  Future<void> open({
    WardriveSettings settings = const WardriveSettings(),
    void Function(OffscreenApp app)? prepare,
  }) async {
    gps = StreamController.broadcast();
    app = await OffscreenApp.open(
      prepare: (app) {
        app.radio.nearRepeaters[0xAB] = (there: 5, here: 3, rssi: -95);
        app.radio.channels[2] = (wardriveChannelName, List.filled(16, 0x22));
        prepare?.call(app);
      },
      overrides: [
        wardriveFixesProvider.overrideWithValue(
          ({required ask, required screenOff}) => gps.stream,
        ),
        wardriveListenProvider.overrideWithValue(
          const Duration(milliseconds: 60),
        ),
      ],
    );
    await app.container.read(wardriveSettingsProvider.future);
    await app.container.read(wardriveSettingsProvider.notifier).save(settings);
    app.container.listen(wardriveProvider, (_, _) {});
  }

  tearDown(() async {
    await app.close();
    await gps.close();
  });

  Wardrive drive() => app.container.read(wardriveProvider.notifier);

  void at(double lat, double lon, {double speed = 10, double accuracy = 8}) =>
      gps.add((
        latitude: lat,
        longitude: lon,
        accuracy: accuracy,
        at: app.now,
        speed: speed,
      ));

  Future<List<WardriveRecord>> records() async =>
      (await loadDrives(app.db)).first.records;

  Future<void> ping({bool now = false}) async {
    await settle(20);
    await drive().ping(now: now);
  }

  test('nothing is sent before the start; the first fix pings', () async {
    await open();
    await settle();
    expect(app.radio.discoverPings, 0);
    expect(await drive().start(), WardriveStart.started);
    expect(await drive().start(), WardriveStart.running);
    await settle();
    expect(app.radio.discoverPings, 0, reason: 'no place to record it at');
    at(35, -83);
    await settle(150);
    expect(app.radio.discoverPings, 1);
    final r = (await records()).single;
    expect((r.kind, r.latitude, r.accuracy), (WardriveKind.discovery, 35, 8));
    expect(r.replies.single.repeater, _key(0xAB));
    expect(
      (r.replies.single.there, r.replies.single.here, r.replies.single.rssi),
      (5, 3, -95),
    );
    expect(r.noise, -112);
    await drive().stop();
    final saved = (await loadDrives(app.db)).single;
    expect(saved.endedAt, app.now.millisecondsSinceEpoch);
    expect(saved.noise, isNotEmpty);
    await ping(now: true);
    expect(app.radio.discoverPings, 1, reason: 'stopped');
  });

  test('timed pings wait for movement and leave known squares', () async {
    await open();
    await drive().start();
    at(35, -83);
    await settle(150);
    await ping();
    expect(app.radio.discoverPings, 1);
    expect(drive().lastResult, startsWith('Waiting until you have moved'));
    // 110 m on, still in the same square of 300 m or its neighbour.
    at(35.0002, -83);
    await ping();
    await ping(now: true);
    expect(app.radio.discoverPings, 2, reason: 'asked for by hand');
    app.radio.nearRepeaters.clear();
    at(35.02, -83);
    await ping();
    at(35.0203, -83);
    await ping();
    expect(
      app.radio.discoverPings,
      4,
      reason: 'a square nobody answered in is tried again',
    );
    expect(
      (await records()).where((r) => r.kind == WardriveKind.skipped),
      isNotEmpty,
    );
    // The next drive knows the first one's squares, until they are old.
    await drive().stop();
    await drive().start();
    at(35, -83);
    await settle(150);
    expect(app.radio.discoverPings, 4);
    await drive().stop();
    app.now = app.now.add(const Duration(days: 15));
    await drive().start();
    at(35, -83);
    await settle(150);
    expect(app.radio.discoverPings, 5);
  });

  test(
    'the radio’s own position is marked, and only used without GPS',
    () async {
      await open(
        prepare: (app) {
          app.radio.latitude = 36;
          app.radio.longitude = -84;
        },
      );
      await drive().start();
      await ping();
      var all = await records();
      expect((all.single.latitude, all.single.fromRadio), (36, true));
      at(35, -83, accuracy: 900);
      await ping(now: true);
      all = await records();
      expect(all.last.fromRadio, isTrue, reason: 'far too rough');
      at(35, -83);
      await ping(now: true);
      all = await records();
      expect((all.last.latitude, all.last.fromRadio), (35, false));
    },
  );

  test('a carried repeater and very strong signals don’t count', () async {
    await open(
      settings: WardriveSettings(carKey: _key(0xAB)),
      prepare: (app) => app.radio.nearRepeaters
        ..[0xCD] = (there: 10, here: 10, rssi: -20)
        ..[0xEF] = (there: 1, here: 1, rssi: -110),
    );
    await drive().start();
    at(35, -83);
    await settle(150);
    final r = (await records()).single;
    expect([for (final x in r.replies) x.repeater], [_key(0xEF)]);
  });

  test('trace: one repeater, both ways', () async {
    await open(
      settings: WardriveSettings(
        mode: WardriveMode.trace,
        traceKey: _key(0xAB),
      ),
    );
    await drive().start();
    at(35, -83);
    await settle(150);
    expect(app.radio.discoverPings, 0);
    expect(app.radio.traces, hasLength(1));
    final r = (await records()).single;
    expect(r.kind, WardriveKind.trace);
    expect((r.replies.single.there, r.replies.single.here), (-5, 6));
    expect(r.replies.single.rssi, isNull);
  });

  test('trace needs a repeater', () async {
    await open(settings: const WardriveSettings(mode: WardriveMode.trace));
    expect(await drive().start(), WardriveStart.noRepeater);
    expect(app.container.read(wardriveProvider), isNull);
  });

  test('channel: asks first, then hears who passes it on', () async {
    await open(settings: const WardriveSettings(mode: WardriveMode.channel));
    expect(await drive().start(), WardriveStart.askChannel);
    expect(app.radio.sentTexts, isEmpty);
    final settings = app.container.read(wardriveSettingsProvider).value!;
    await app.container
        .read(wardriveSettingsProvider.notifier)
        .save(settings.copyWith(agreedChannel: wardriveChannelName));
    expect(await drive().start(), WardriveStart.started);

    // Its echoes: straight from one repeater, and over another.
    final answer = app.link.onSend!;
    app.link.onSend = (frame) {
      final replies = answer(frame);
      if (frame[0] == CommandCode.sendChannelText) {
        expect(frame[2], 2, reason: 'the slot of #wardriving');
        final time = ByteData.sublistView(frame).getUint32(3, Endian.little);
        final name = app.sync.radio!.self.name;
        final own = _post(
          '$name: $wardrivePingText',
          time,
          List.filled(16, 0x22),
        );
        final other = _post('Sam: hi', time, List.filled(16, 0x22));
        return [
          ...replies,
          _heard(PayloadKind.groupText, own, path: [0xAB]),
          _heard(PayloadKind.groupText, own, path: [0xCD, 0xAB]),
          _heard(PayloadKind.groupText, other, path: [0x77]),
        ];
      }
      return replies;
    };
    at(35, -83);
    await settle(200);
    expect(app.radio.sentTexts, ['wardrive ping']);
    final r = (await records()).singleWhere((r) => r.kind.sent);
    expect(r.kind, WardriveKind.channel);
    expect(
      {for (final x in r.replies) x.repeater: (x.there, x.here, x.rssi)},
      {'ab': (null, 4.0, -100), 'cd': (null, null, null)},
    );
    expect(
      await app.db.select(app.db.messages).get(),
      isEmpty,
      reason: 'the chat isn’t filled with pings',
    );
  });

  test('channel: agreeing to one channel doesn’t cover another', () async {
    await open(
      settings: const WardriveSettings(
        mode: WardriveMode.hybrid,
        channel: '#trail',
        agreedChannel: wardriveChannelName,
      ),
    );
    expect(await drive().start(), WardriveStart.askChannel);
  });

  test('channel: never the public one, and says when there is none', () async {
    await open(
      settings: const WardriveSettings(
        mode: WardriveMode.hybrid,
        channel: 'Public',
        agreedChannel: 'Public',
      ),
    );
    expect(await drive().start(), WardriveStart.noChannel);
    expect(app.radio.sentTexts, isEmpty);
  });

  test('mixed takes turns', () async {
    await open(
      settings: const WardriveSettings(
        mode: WardriveMode.hybrid,
        agreedChannel: wardriveChannelName,
      ),
    );
    await drive().start();
    at(35, -83);
    await settle(150);
    expect((app.radio.discoverPings, app.radio.sentTexts.length), (1, 0));
    await ping(now: true);
    expect((app.radio.discoverPings, app.radio.sentTexts.length), (1, 1));
    await ping(now: true);
    expect((app.radio.discoverPings, app.radio.sentTexts.length), (2, 1));
  });

  test('repeaters heard in passing: one point in each square', () async {
    await open();
    await drive().start();
    at(35, -83);
    await settle(150);
    final before = app.radio.discoverPings;
    for (var i = 0; i < 3; i++) {
      app.link.emit(
        _heard(PayloadKind.groupText, [1, 2, 3, i], path: [0x55, 0xCD]),
      );
    }
    await settle();
    final passive = [
      for (final r in await records())
        if (r.kind == WardriveKind.passive) r,
    ];
    expect(passive, hasLength(1));
    expect(
      (
        passive.single.replies.single.repeater,
        passive.single.replies.single.here,
      ),
      ('cd', 4),
      reason: 'the last to pass it on is the one heard',
    );
    expect(app.radio.discoverPings, before);
  });

  test('an SOS keeps the air free', () async {
    await open();
    await app.container.read(safetyProvider.future);
    await drive().start();
    app.container.read(safetyProvider.notifier).state = AsyncData(
      SafetyState(sosSince: app.now),
    );
    at(35, -83);
    await settle(150);
    expect(app.radio.discoverPings, 0);
    expect(drive().lastResult, startsWith('Paused'));
  });

  test('not while a scan has the radio elsewhere', () async {
    await open();
    await app.store.saveSetting(scanRestoreSetting(app.radioKey), '{}');
    expect(await drive().start(), WardriveStart.scanning);
    app.disconnect();
    expect(await drive().start(), WardriveStart.noRadio);
  });

  test('a full list asks before the oldest goes', () async {
    await open();
    for (var i = 0; i < maxDrives; i++) {
      await app.db
          .into(app.db.wardrives)
          .insert(WardrivesCompanion.insert(name: 'd$i', startedAt: i));
    }
    expect(await drive().start(), WardriveStart.full);
    expect(await app.db.select(app.db.wardrives).get(), hasLength(maxDrives));
    expect(await drive().start(makeRoom: true), WardriveStart.started);
    final names = [
      for (final d in await app.db.select(app.db.wardrives).get()) d.name,
    ];
    expect(names, hasLength(maxDrives));
    expect(names, isNot(contains('d0')));
  });

  test('a drive the app closed in the middle of is kept', () async {
    await open();
    await app.db
        .into(app.db.wardrives)
        .insert(WardrivesCompanion.insert(name: 'cut', startedAt: 7));
    app.container.invalidate(wardriveProvider); // the app opens again
    expect(await drive().start(), WardriveStart.started);
    final cut = (await loadDrives(app.db)).last;
    expect((cut.name, cut.endedAt, cut.meta?.cutShort), ('cut', 7, true));
  });

  group('rules', () {
    final now = DateTime.utc(2026, 12, 31);
    const here = LatLng(35, -83);

    test('standing still keeps the last good place while GPS runs', () {
      WardriveFix fix({required double speed, required Duration age}) => (
        latitude: 35,
        longitude: -83,
        accuracy: 5,
        at: now.subtract(age),
        speed: speed,
      );
      bool? fromRadio(WardriveFix? f, {bool runs = true, LatLng? radio}) =>
          wardrivePlace(
            fix: f,
            gpsRuns: runs,
            now: now,
            radio: radio,
          )?.fromRadio;
      const hour = Duration(hours: 1);
      const radio = LatLng(1, 1);
      final parked = fix(speed: 0, age: hour);
      expect(fromRadio(parked, radio: radio), isFalse);
      expect(fromRadio(parked, runs: false, radio: radio), isTrue);
      expect(fromRadio(fix(speed: 20, age: hour), radio: radio), isTrue);
      expect(fromRadio(fix(speed: 20, age: hour)), isNull);
      expect(
        fromRadio(fix(speed: 20, age: const Duration(minutes: 1))),
        isFalse,
      );
      expect(fromRadio(null), isNull);
    });

    test('0 days never holds a known square', () {
      final rules = HoldingRules()..pinged(here, now, answered: true);
      const near = LatLng(35.0004, -83);
      final later = now.add(const Duration(hours: 1));
      expect(rules.hold(here, later, quietDays: 0), HoldReason.notMoved);
      expect(rules.hold(near, later, quietDays: 0), isNull);
      expect(squareOf(near, 300), squareOf(here, 300));
      expect(rules.hold(near, later, quietDays: 1), HoldReason.knownSquare);
      expect(
        rules.hold(near, now.add(const Duration(days: 2)), quietDays: 1),
        isNull,
      );
    });

    test('settings survive saving; junk gives the standard ones', () {
      final s = WardriveSettings(
        mode: WardriveMode.hybrid,
        every: const Duration(minutes: 2),
        traceKey: _key(0xAB),
        channel: '#trail',
        agreedChannel: '#trail',
        quietDays: 0,
        passive: false,
        carKey: _key(0xCD),
        ignoreStrong: false,
        noise: false,
        screenOff: true,
        square: 100,
      );
      expect(WardriveSettings.decode(s.encode()).encode(), s.encode());
      final standard = const WardriveSettings().encode();
      for (final bad in [
        null,
        'junk',
        '[]',
        '{"every":1,"days":3,"square":5,"trace":"x"}',
      ]) {
        expect(WardriveSettings.decode(bad).encode(), standard);
      }
    });

    test('the ping text names no app', () {
      expect(wardrivePingText.toLowerCase(), isNot(contains('notoryx')));
    });
  });
}
