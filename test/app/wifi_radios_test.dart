import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/mdns.dart';
import 'package:notoryx_core/app/multicast_lock.dart';
import 'package:notoryx_core/app/wifi_radios.dart';

import '../support/mdns_answers.dart';

void main() {
  group('a typed address', () {
    test('is read with and without a port', () {
      String? read(String typed) => switch (parseWifiAddress(typed).target) {
        final t? => '${t.host} ${t.port}',
        _ => null,
      };
      expect(read(' 192.168.1.50 '), '192.168.1.50 5000');
      expect(read('radio.local:4403'), 'radio.local 4403');
      expect(read('fd00::1'), 'fd00::1 5000');
      expect(read('[fd00::1]:81'), 'fd00::1 81');
    });

    test('says what is wrong', () {
      WifiAddressProblem? wrong(String typed) =>
          parseWifiAddress(typed).problem;
      expect(wrong('  '), WifiAddressProblem.noHost);
      expect(wrong(':5000'), WifiAddressProblem.noHost);
      expect(wrong('http://radio'), WifiAddressProblem.badHost);
      expect(wrong('two words'), WifiAddressProblem.badHost);
      expect(wrong('[fd00::1'), WifiAddressProblem.badHost);
      expect(wrong('radio:0'), WifiAddressProblem.badPort);
      expect(wrong('radio:65536'), WifiAddressProblem.badPort);
      expect(wrong('radio:abc'), WifiAddressProblem.badPort);
    });

    test('reads back what is shown', () {
      for (final typed in ['radio.local:4403', '[fd00::1]:81', '10.0.0.2']) {
        expect(wifiAddressText(parseWifiAddress(typed).target!), typed);
      }
    });
  });

  group('answers', () {
    test('make a radio', () {
      final finder = WifiRadioFinder()
        ..heard(radioAnnouncement('abc', node: 'Ridge Relay'), '192.168.1.50');
      final radio = finder.radios.single;
      expect(radio.name, 'Ridge Relay');
      expect(radio.target.host, '192.168.1.50');
      expect(radio.target.port, 5000);
      expect(finder.missing, isEmpty);
    });

    test('without an address use where they came from', () {
      final finder = WifiRadioFinder()
        ..heard(radioAnnouncement('abc', withAddress: false), '10.0.0.9');
      expect(finder.radios.single.target.host, '10.0.0.9');
      expect(finder.missing, [('host-abc.local', MdnsType.a)]);
    });

    test('never lead out to the internet', () {
      final finder = WifiRadioFinder()
        ..heard(radioAnnouncement('abc', address: [8, 8, 8, 8]), '8.8.4.4');
      expect(finder.radios, isEmpty);
      expect(usableAddress([127, 0, 0, 1]), isNull);
      expect(usableAddress([172, 32, 0, 1]), isNull);
      expect(usableAddress([172, 31, 0, 1]), '172.31.0.1');
    });

    test('have names cleaned of what turns text around', () {
      final finder = WifiRadioFinder()
        ..heard(radioAnnouncement('abc', node: 'A\u202Eb\nc'), '192.168.1.50');
      expect(finder.radios.single.name, 'Abc');
    });

    test('in great number are cut off', () {
      final finder = WifiRadioFinder();
      for (var i = 0; i < 500; i++) {
        finder.heard(radioAnnouncement('r$i'), '192.168.1.50');
      }
      expect(finder.radios.length, lessThanOrEqualTo(wifiMostRadios));
    });

    test('that are broken or hostile never throw', () {
      final random = Random(1);
      final good = radioAnnouncement('abc', node: 'Ridge Relay');
      final finder = WifiRadioFinder();
      for (var cut = 0; cut < good.length; cut++) {
        finder.heard(Uint8List.sublistView(good, 0, cut), 'x');
      }
      for (var i = 0; i < 3000; i++) {
        final bad = Uint8List.fromList(good);
        for (var n = 0; n < 4; n++) {
          bad[random.nextInt(bad.length)] = random.nextInt(256);
        }
        finder.heard(bad, '192.168.1.50');
      }
      // A name that points at itself.
      expect(
        parseMdns(
          Uint8List.fromList([
            0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 0, //
            0xC0, 12, 0, 12, 0, 1, 0, 0, 0, 9, 0, 2, 0xC0, 12,
          ]),
        ),
        isEmpty,
      );
      expect(finder.radios.length, lessThanOrEqualTo(wifiMostRadios));
    });

    test('are not mistaken for questions', () {
      expect(parseMdns(mdnsQuestion([(wifiRadioService, 12)])), isEmpty);
    });
  });

  group('what an iPhone finds', () {
    Map<Object?, Object?> radio(
      String name, {
      List<Object?> addresses = const ['192.168.4.7'],
      Object? port = 5000,
      Map<Object?, Object?> txt = const {},
    }) => {'name': name, 'port': port, 'addresses': addresses, 'txt': txt};

    test('has the name and firmware the radio tells', () {
      final found = radiosFromSystem([
        radio(
          'mc-1',
          txt: {'node-name': 'Ridge Relay', 'firmware-version': '1.18'},
        ),
        radio('Base', port: 5001),
      ]);
      expect([for (final r in found) r.name], ['Base', 'Ridge Relay']);
      expect(found.first.target.port, 5001);
      expect(found.last.firmware, '1.18');
      expect(found.last.target.host, '192.168.4.7');
    });

    test('leaves out the internet and what makes no sense', () {
      expect(
        radiosFromSystem([
          radio('a', addresses: ['8.8.8.8', 'fe80::1%en0']),
          radio('b', port: 0),
          radio('c', port: 'x'),
          radio('d', addresses: [7]),
          'nonsense',
        ]),
        isEmpty,
      );
      expect(radiosFromSystem(null), isEmpty);
      final mixed = radio('e', addresses: ['fd00::2', '8.8.8.8', '10.0.0.3']);
      expect(radiosFromSystem([mixed]).single.target.host, '10.0.0.3');
      expect(
        radiosFromSystem([for (var i = 0; i < 99; i++) radio('r$i')]),
        hasLength(wifiMostRadios),
      );
    });

    test('shows as it comes, ends by itself, and a refusal is said', () {
      fakeAsync((async) {
        final events = StreamController<Object?>();
        var opened = 0;
        final c = ProviderContainer(
          overrides: [
            systemRadioSearchProvider.overrideWithValue(() {
              opened++;
              return opened == 1
                  ? events.stream
                  : Stream.error(StateError('no local network'));
            }),
            mdnsSocketProvider.overrideWithValue(
              () async => fail('an iPhone must not ask the network itself'),
            ),
          ],
        );
        addTearDown(c.dispose);
        c.listen(wifiSearchProvider, (_, _) {});
        final search = c.read(wifiSearchProvider.notifier)..start();
        events.add([radio('Base')]);
        async.elapse(const Duration(seconds: 1));
        expect(c.read(wifiSearchProvider).phase, WifiSearchPhase.searching);
        expect(c.read(wifiSearchProvider).radios.single.name, 'Base');
        async.elapse(wifiSearchTime);
        expect(c.read(wifiSearchProvider).phase, WifiSearchPhase.done);
        expect(c.read(wifiSearchProvider).radios, hasLength(1));
        expect(events.hasListener, isFalse);
        search.start();
        async.elapse(const Duration(seconds: 1));
        expect(c.read(wifiSearchProvider).phase, WifiSearchPhase.failed);
      });
    });
  });

  group('a search', () {
    late FakeMdnsSocket socket;
    late List<bool> lock;
    ProviderContainer open({bool fails = false, bool supported = true}) {
      socket = FakeMdnsSocket();
      lock = [];
      final c = ProviderContainer(
        overrides: [
          wifiSearchSupportedProvider.overrideWithValue(supported),
          multicastSwitchProvider.overrideWithValue(lock.add),
          mdnsSocketProvider.overrideWithValue(
            () async => fails ? throw StateError('no network') : socket,
          ),
        ],
      );
      addTearDown(c.dispose);
      c.listen(wifiSearchProvider, (_, _) {});
      return c;
    }

    test('ends by itself with nothing found', () {
      fakeAsync((async) {
        final c = open();
        c.read(wifiSearchProvider.notifier).start();
        async.elapse(const Duration(seconds: 2));
        expect(c.read(wifiSearchProvider).phase, WifiSearchPhase.searching);
        expect(socket.asked.length, 2);
        async.elapse(wifiSearchTime);
        expect(c.read(wifiSearchProvider).phase, WifiSearchPhase.done);
        expect(c.read(wifiSearchProvider).radios, isEmpty);
        expect(socket.closed, isTrue);
        expect(lock, [true, false]);
      });
    });

    test('shows a radio as soon as it answers', () {
      fakeAsync((async) {
        final c = open();
        c.read(wifiSearchProvider.notifier).start();
        async.elapse(const Duration(milliseconds: 100));
        socket.say(radioAnnouncement('abc'));
        async.elapse(const Duration(milliseconds: 100));
        expect(c.read(wifiSearchProvider).radios.single.name, 'abc');
        c.read(wifiSearchProvider.notifier).stop();
        expect(c.read(wifiSearchProvider).phase, WifiSearchPhase.done);
        expect(c.read(wifiSearchProvider).radios, hasLength(1));
        expect(lock, [true, false]);
      });
    });

    test('that cannot start says so and lets go of the lock', () {
      fakeAsync((async) {
        final c = open(fails: true);
        c.read(wifiSearchProvider.notifier).start();
        async.elapse(const Duration(milliseconds: 100));
        expect(c.read(wifiSearchProvider).phase, WifiSearchPhase.failed);
        expect(lock, [true, false]);
      });
    });

    test('is not tried where it cannot work', () {
      fakeAsync((async) {
        final c = open(supported: false);
        c.read(wifiSearchProvider.notifier).start();
        async.elapse(const Duration(seconds: 1));
        expect(c.read(wifiSearchProvider).phase, WifiSearchPhase.idle);
        expect(lock, isEmpty);
      });
    });
  });

  test('the multicast switch stays on until the last one lets go', () {
    final switched = <bool>[];
    MulticastLock(switched.add)
      ..set('a', hold: true)
      ..set('b', hold: true)
      ..set('a', hold: false)
      ..set('a', hold: false)
      ..set('b', hold: false);
    expect(switched, [true, false]);
  });
}
