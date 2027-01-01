/// Radios on the local network: finding the ones that announce themselves,
/// and reading an address typed by hand.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart' show EventChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';
import 'cover_mode.dart';
import 'mdns.dart';
import 'multicast_lock.dart';
import 'radio_connector.dart';

/// What radios on the network offer themselves as.
const wifiRadioService = '_meshcore._tcp.local';

/// The port Wi-Fi radios listen on unless they say otherwise.
const wifiRadioPort = 5000;

/// How long one search lasts, and when the question goes out in it. Answers
/// get lost on Wi-Fi, so it is asked more than once.
const wifiSearchTime = Duration(seconds: 8);
const wifiAskAt = [
  Duration.zero,
  Duration(seconds: 1),
  Duration(seconds: 3),
  Duration(seconds: 5),
];

/// The most radios one search lists.
const wifiMostRadios = 32;

/// The most host names whose address is kept during a search.
const _mostHosts = 64;

/// Where the address last used is kept.
const wifiAddressSetting = 'wifi_radio_address';

// Addresses

/// What is wrong with a typed address.
enum WifiAddressProblem { noHost, badHost, badPort }

/// Reads `host`, `host:port`, an IPv6 address or `[IPv6]:port`.
({TcpTarget? target, WifiAddressProblem? problem}) parseWifiAddress(
  String typed,
) {
  final text = typed.trim();
  ({TcpTarget? target, WifiAddressProblem? problem}) no(
    WifiAddressProblem problem,
  ) => (target: null, problem: problem);

  if (text.isEmpty) return no(WifiAddressProblem.noHost);
  // A web address, for one.
  if (text.contains('/')) return no(WifiAddressProblem.badHost);
  String host = text;
  String? port;
  if (text.startsWith('[')) {
    final close = text.indexOf(']');
    if (close < 0) return no(WifiAddressProblem.badHost);
    host = text.substring(1, close);
    final rest = text.substring(close + 1);
    if (rest.isNotEmpty) {
      if (!rest.startsWith(':')) return no(WifiAddressProblem.badHost);
      port = rest.substring(1);
    }
  } else if (':'.allMatches(text).length == 1) {
    final colon = text.indexOf(':');
    host = text.substring(0, colon);
    port = text.substring(colon + 1);
  }
  host = host.trim();
  if (host.isEmpty) return no(WifiAddressProblem.noHost);
  final plain = host.contains(':')
      ? InternetAddress.tryParse(host) != null
      : RegExp(r'^[^\s/\\@?#%\[\]]{1,253}$').hasMatch(host);
  if (!plain) return no(WifiAddressProblem.badHost);
  if (port == null) {
    return (target: TcpTarget(host: host), problem: null);
  }
  final number = RegExp(r'^\d{1,5}$').hasMatch(port.trim())
      ? int.parse(port.trim())
      : 0;
  if (number < 1 || number > 65535) return no(WifiAddressProblem.badPort);
  return (target: TcpTarget(host: host, port: number), problem: null);
}

/// [target] as it is typed and shown.
String wifiAddressText(TcpTarget target) {
  final host = target.host.contains(':') ? '[${target.host}]' : target.host;
  return target.port == wifiRadioPort ? host : '$host:${target.port}';
}

/// The address last used, or null.
final lastWifiAddressProvider = FutureProvider<String?>(
  (ref) async => ref.watch(coverModeProvider)
      ? null
      : await ref.watch(storeProvider).setting(wifiAddressSetting),
);

// The search

/// One radio that announced itself.
final class WifiRadio {
  const WifiRadio({
    required this.id,
    required this.name,
    required this.target,
    this.firmware,
  });

  /// What it is announced as, which stays the same within a search.
  final String id;

  /// The name it goes by.
  final String name;
  final String? firmware;
  final TcpTarget target;
}

/// Puts the answers of one search together. Works on whatever arrives, in
/// any order, and never keeps more than a fixed number of anything.
final class WifiRadioFinder {
  final _offers = <String, String>{}; // lower case name to its spelling
  final _services = <String, MdnsService>{};
  final _texts = <String, Map<String, String>>{};
  final _v4 = <String, String>{};
  final _v6 = <String, String>{};
  final _senders = <String, String>{};

  /// Takes one datagram from [sender], an address.
  void heard(Uint8List data, String sender) {
    const service = wifiRadioService;
    for (final r in parseMdns(data)) {
      final ours = r.name.endsWith('.$service');
      switch (r) {
        case MdnsPointer(:final target) when r.name == service:
          final key = target.toLowerCase();
          if (!key.endsWith('.$service')) continue;
          if (r.gone) {
            _offers.remove(key);
          } else if (_offers.containsKey(key) ||
              _offers.length < wifiMostRadios) {
            _offers[key] = target;
          }
        case MdnsService() when ours:
          if (r.gone) {
            _services.remove(r.name);
          } else if (r.port > 0 &&
              (_services.containsKey(r.name) ||
                  _services.length < wifiMostRadios)) {
            _services[r.name] = r;
            _senders[r.name] = sender;
          }
        case MdnsText(:final entries) when ours && !r.gone:
          if (_texts.containsKey(r.name) || _texts.length < wifiMostRadios) {
            _texts[r.name] = entries;
          }
        case MdnsAddress(:final address):
          final text = usableAddress(address);
          final kept = address.length == 4 ? _v4 : _v6;
          if (text == null || r.gone) continue;
          if (kept.containsKey(r.name) || kept.length < _mostHosts) {
            kept[r.name] = text;
          }
        default:
          break;
      }
    }
  }

  /// What is still missing about the radios heard of, to ask next.
  List<(String, int)> get missing => [
    for (final key in _offers.keys)
      if (_services[key] == null) ...[
        (_offers[key]!, MdnsType.srv),
        (_offers[key]!, MdnsType.txt),
      ] else if (_address(key) == null)
        (_services[key]!.host, MdnsType.a),
  ].take(16).toList();

  String? _address(String key) {
    final host = _services[key]?.host;
    if (host == null) return null;
    return _v4[host] ?? _v6[host];
  }

  /// The radios that can be connected to, by name.
  List<WifiRadio> get radios {
    final found = <WifiRadio>[];
    for (final MapEntry(:key, value: spelled) in _offers.entries) {
      final service = _services[key];
      if (service == null) continue;
      // Some radios leave their address out; it is where the answer came
      // from.
      final host = _address(key) ?? _usableSender(_senders[key]);
      if (host == null) continue;
      final text = _texts[key] ?? const {};
      final offered = spelled.substring(
        0,
        spelled.length - wifiRadioService.length - 1,
      );
      final name = _tidy(text['node-name']) ?? _tidy(offered);
      found.add(
        WifiRadio(
          id: key,
          name: name ?? host,
          firmware: _tidy(text['firmware-version']),
          target: TcpTarget(host: host, port: service.port),
        ),
      );
    }
    return found
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  static String? _usableSender(String? sender) {
    final address = sender == null ? null : InternetAddress.tryParse(sender);
    return address == null ? null : usableAddress(address.rawAddress);
  }

  /// A name without anything that could mess up the screen, or null.
  static String? _tidy(String? raw) {
    if (raw == null) return null;
    final text = raw
        .replaceAll(
          // Control characters, and the ones that turn text around.
          RegExp(
            '[\u0000-\u001F\u007F-\u009F\u200B-\u200F\u2028-\u202E'
            '\u2060-\u2069\uFEFF]',
          ),
          '',
        )
        .trim();
    if (text.isEmpty) return null;
    return text.length > 48 ? String.fromCharCodes(text.runes.take(48)) : text;
  }
}

/// [address] (4 or 16 bytes) as text when a radio on the local network can
/// have it, or null. IPv6 addresses that only mean something together with a
/// network card are left out, and so is every address out on the internet:
/// an announcement must not send the person's radio traffic there.
String? usableAddress(List<int> address) {
  if (address.length == 4) {
    final [a, b, _, _] = address;
    final local =
        a == 10 ||
        a == 172 && b >= 16 && b < 32 ||
        a == 192 && b == 168 ||
        a == 169 && b == 254 ||
        a == 100 && b >= 64 && b < 128;
    return local ? address.join('.') : null;
  }
  if (address.length == 16 && address[0] & 0xFE == 0xFC) {
    return InternetAddress.fromRawAddress(Uint8List.fromList(address)).address;
  }
  return null;
}

/// Sends questions to the local network and brings back what is said there.
/// Tests replace it.
abstract interface class MdnsSocket {
  Stream<({Uint8List data, String sender})> get datagrams;
  void ask(Uint8List question);
  void close();
}

/// The real thing: one socket on each network the device is on for asking,
/// which also gets the answers meant for this device alone, and one on the
/// shared port for the answers sent to everyone.
final class UdpMdnsSocket implements MdnsSocket {
  UdpMdnsSocket._(this._askers, this._listener) {
    for (final s in [..._askers, ?_listener]) {
      _subscriptions.add(
        s.listen((event) {
          if (event != RawSocketEvent.read) return;
          for (var i = 0; i < 64; i++) {
            final d = s.receive();
            if (d == null) break;
            if (!_out.isClosed) {
              _out.add((data: d.data, sender: d.address.address));
            }
          }
        }, onError: (Object _) {}),
      );
    }
  }

  static Future<MdnsSocket> open() async {
    final group = InternetAddress(mdnsGroup);
    final cards = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLinkLocal: true,
    );
    final askers = <RawDatagramSocket>[];
    for (final card in cards.take(8)) {
      for (final address in card.addresses.take(1)) {
        try {
          final s = await RawDatagramSocket.bind(address, 0);
          s.multicastHops = 255;
          s.setRawOption(
            RawSocketOption(
              RawSocketOption.levelIPv4,
              RawSocketOption.IPv4MulticastInterface,
              address.rawAddress,
            ),
          );
          askers.add(s);
        } on Object {
          // That network can't be asked.
        }
      }
    }
    if (askers.isEmpty) {
      throw const SocketException('no network to search');
    }
    RawDatagramSocket? listener;
    try {
      listener = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        mdnsPort,
        reuseAddress: true,
        reusePort: !Platform.isWindows && !Platform.isAndroid,
      );
      for (final card in cards.take(8)) {
        try {
          listener.joinMulticast(group, card);
        } on Object {
          // Without it, answers sent back to the asker still arrive.
        }
      }
    } on Object {
      // Something else has the port to itself.
    }
    return UdpMdnsSocket._(askers, listener);
  }

  final List<RawDatagramSocket> _askers;
  final RawDatagramSocket? _listener;
  final _subscriptions = <StreamSubscription<RawSocketEvent>>[];
  final _out = StreamController<({Uint8List data, String sender})>();

  @override
  Stream<({Uint8List data, String sender})> get datagrams => _out.stream;

  @override
  void ask(Uint8List question) {
    final group = InternetAddress(mdnsGroup);
    for (final s in _askers) {
      try {
        s.send(question, group, mdnsPort);
      } on Object {
        // The network went away; the others may still answer.
      }
    }
  }

  @override
  void close() {
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    for (final s in [..._askers, ?_listener]) {
      s.close();
    }
    unawaited(_out.close());
  }
}

final mdnsSocketProvider = Provider<Future<MdnsSocket> Function()>(
  (ref) => UdpMdnsSocket.open,
);

/// Whether this device can look for radios by itself. A browser can't.
final wifiSearchSupportedProvider = Provider<bool>((ref) => !kIsWeb);

const _systemSearch = EventChannel('notoryx/wifi_radios');

/// The system's own search, or null where this app asks the network itself.
/// An iPhone only lets apps with a special permission from Apple do that,
/// but it looks for the services the app named in advance. Each event is
/// everything found so far.
final systemRadioSearchProvider = Provider<Stream<Object?> Function()?>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
      ? _systemSearch.receiveBroadcastStream
      : null,
);

/// The radios in one [event] of [systemRadioSearchProvider], by name. Goes
/// by the same rules as [WifiRadioFinder]: what was announced is not to be
/// trusted.
List<WifiRadio> radiosFromSystem(Object? event) {
  final found = <WifiRadio>[];
  for (final entry in event is List ? event.take(wifiMostRadios) : const []) {
    if (entry
        case {
          'name': final String offered,
          'port': final int port,
          'addresses': final List<Object?> addresses,
          'txt': final Map<Object?, Object?> text,
        }
        when port > 0 && port < 65536) {
      final usable = [
        for (final a in addresses.whereType<String>())
          if (InternetAddress.tryParse(a) case final address?)
            ?usableAddress(address.rawAddress),
      ];
      // An IPv4 address first, like the app's own search.
      final host =
          usable.where((a) => !a.contains(':')).firstOrNull ??
          usable.firstOrNull;
      if (host == null) continue;
      String? said(String key) => switch (text[key]) {
        final String s => WifiRadioFinder._tidy(s),
        _ => null,
      };
      found.add(
        WifiRadio(
          id: offered.toLowerCase(),
          name: said('node-name') ?? WifiRadioFinder._tidy(offered) ?? host,
          firmware: said('firmware-version'),
          target: TcpTarget(host: host, port: port),
        ),
      );
    }
  }
  return found
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// Where a search is.
enum WifiSearchPhase { idle, searching, done, failed }

final class WifiSearch {
  const WifiSearch({this.phase = WifiSearchPhase.idle, this.radios = const []});

  final WifiSearchPhase phase;

  /// What was found so far.
  final List<WifiRadio> radios;
}

/// Looks for radios on the local network, for [wifiSearchTime] at a time.
class WifiSearcher extends Notifier<WifiSearch> {
  int _run = 0;
  void Function()? _end;

  @override
  WifiSearch build() {
    ref.onDispose(() {
      _run++;
      _end?.call();
    });
    return const WifiSearch();
  }

  Future<void> start() async {
    if (!ref.read(wifiSearchSupportedProvider)) return;
    _end?.call();
    final run = ++_run;
    final system = ref.read(systemRadioSearchProvider);
    if (system != null) return _startSystem(system);
    final lock = ref.read(multicastLockProvider);
    final holder = 'wifi-search-$run';
    state = const WifiSearch(phase: WifiSearchPhase.searching);
    lock.set(holder, hold: true);
    final MdnsSocket socket;
    try {
      socket = await ref.read(mdnsSocketProvider)();
    } on Object {
      lock.set(holder, hold: false);
      if (ref.mounted && run == _run) {
        state = const WifiSearch(phase: WifiSearchPhase.failed);
      }
      return;
    }
    if (!ref.mounted || run != _run) {
      socket.close();
      lock.set(holder, hold: false);
      return;
    }
    final finder = WifiRadioFinder();
    final timers = <Timer>[];
    var budget = 2000; // datagrams looked at in one search
    late final StreamSubscription<Object> listening;
    void end() {
      _end = null;
      for (final t in timers) {
        t.cancel();
      }
      unawaited(listening.cancel());
      socket.close();
      lock.set(holder, hold: false);
    }

    void show(WifiSearchPhase phase) =>
        state = WifiSearch(phase: phase, radios: finder.radios);

    listening = socket.datagrams.listen((d) {
      if (budget-- <= 0) return;
      finder.heard(d.data, d.sender);
      final now = finder.radios;
      if (!_same(now, state.radios)) show(WifiSearchPhase.searching);
    });
    _end = end;
    for (final at in wifiAskAt) {
      timers.add(
        Timer(at, () {
          socket.ask(mdnsQuestion(const [(wifiRadioService, MdnsType.ptr)]));
          final missing = finder.missing;
          if (missing.isNotEmpty) socket.ask(mdnsQuestion(missing));
        }),
      );
    }
    timers.add(
      Timer(wifiSearchTime, () {
        end();
        show(WifiSearchPhase.done);
      }),
    );
  }

  void _startSystem(Stream<Object?> Function() search) {
    state = const WifiSearch(phase: WifiSearchPhase.searching);
    Timer? timer;
    StreamSubscription<Object?>? listening;
    void end() {
      _end = null;
      timer?.cancel();
      unawaited(listening?.cancel());
    }

    _end = end;
    timer = Timer(wifiSearchTime, () {
      end();
      state = WifiSearch(phase: WifiSearchPhase.done, radios: state.radios);
    });
    listening = search().listen(
      (event) {
        final now = radiosFromSystem(event);
        if (_same(now, state.radios)) return;
        state = WifiSearch(phase: WifiSearchPhase.searching, radios: now);
      },
      // The person said no to the local network, for one.
      onError: (Object _) {
        end();
        state = WifiSearch(phase: WifiSearchPhase.failed, radios: state.radios);
      },
    );
  }

  /// Ends a search that is running, keeping what it found.
  void stop() {
    if (state.phase != WifiSearchPhase.searching) return;
    _run++;
    _end?.call();
    state = WifiSearch(phase: WifiSearchPhase.done, radios: state.radios);
  }

  static bool _same(List<WifiRadio> a, List<WifiRadio> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].name != b[i].name ||
          a[i].firmware != b[i].firmware ||
          a[i].target.label != b[i].target.label) {
        return false;
      }
    }
    return true;
  }
}

final wifiSearchProvider =
    NotifierProvider.autoDispose<WifiSearcher, WifiSearch>(WifiSearcher.new);
