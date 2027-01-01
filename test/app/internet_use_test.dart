// The privacy page must name every place the app talks to. This reads the
// code itself: a new outside host in lib/, or a new file that opens a
// connection, fails here until lib/app/internet_use.dart tells about it.
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/internet_use.dart';
import 'package:notoryx_core/l10n/l10n.dart';

/// Web addresses that are only names inside files, never opened.
const _onlyNames = {
  'www.topografix.com', // the GPX format
  'www.opengis.net', // the KML format
};

/// Not hosts at all, though they look like one.
const _notHosts = {
  'owner.info', // a setting on a repeater
};

/// Every file in lib/ that can open a connection or load something, with
/// the entry on the privacy page that tells about it. When this test sends
/// you here: write the entry first, then add the file.
const _connects = {
  'app/analyzer_server.dart': 'who-heard', // and missed-posts
  'app/missed_posts.dart': 'missed-posts',
  'app/bot_weather.dart': 'bot-weather',
  'app/weather_warnings.dart': 'weather-warnings',
  'app/capped_fetch.dart': 'links', // used by the others
  'app/coverage_sharing.dart': 'coverage',
  'app/elevation.dart': 'heights',
  'app/fleet_station.dart': 'fleet-station',
  'app/hop_names.dart': 'hop-names',
  'app/link_preview.dart': 'links',
  'app/map_app.dart': 'map-app',
  'app/map_cache.dart': 'map',
  'app/map_download.dart': 'map-download',
  'app/mqtt_bridge.dart': 'mqtt',
  'app/mqtt_client.dart': 'mqtt',
  'app/network_stats_sharing.dart': 'network-stats',
  'app/observer_reach.dart': 'observer-reach',
  'app/rule_web.dart': 'automation',
  'app/sentinel.dart': 'moderation',
  'app/tak_feed.dart': 'tak',
  'app/trail_store.dart': 'trails',
  'app/translate.dart': 'translate',
  'app/updates.dart': 'updates',
  'app/wifi_radios.dart': 'radio-wifi',
  'presets/area_presets_provider.dart': 'areas',
  'radio/link/tcp_radio_link.dart': 'radio-wifi',
  'screens/coverage_share_screen.dart': 'coverage',
  'screens/gif_picker.dart': 'gifs',
  'app/picture_check.dart': 'map',
  'screens/map_tab.dart': 'map',
  'screens/mqtt_server_screen.dart': 'mqtt',
  'screens/sarneg/sarneg_ui.dart': 'map',
  'widgets/linked_text.dart': 'links',
};

/// Files that look like it, but refuse every connection.
const _refuses = {'app/demo.dart'};

final _comment = RegExp(r'^\s*//');

/// Host names in one line of code: web addresses, addresses put together
/// from parts, and a name between quotes that ends like one.
Iterable<String> hostsIn(String line) sync* {
  for (final m in RegExp(
    r'''(?:https?|wss?|mqtts?|ftp|tcp|udp|ssl)://([^/'"\s\\?#:$]+)''',
  ).allMatches(line)) {
    yield m[1]!;
  }
  for (final m in RegExp(
    r'''['"]((?:[a-z0-9-]+\.)+(?:com|org|net|io|de|eu|app|dev|co|us|uk|info|me|cloud|tech|xyz|site|online|gov|edu))(?::\d+)?['"/]''',
  ).allMatches(line)) {
    yield m[1]!;
  }
}

final _opens = RegExp(
  r'HttpClient\(|http\.(?:Client|get|post|put|head|read|send|Request)\b'
  r'|\b(?:Raw)?(?:Secure)?(?:Datagram)?(?:Server)?Socket\.'
  r'|WebSocket|MqttServerClient|MqttBrowserClient|launchUrl'
  r'|TileLayer\(|NetworkTileProvider|Image\.network|NetworkImage'
  r'|OnDeviceTranslator',
);

void main() {
  final files = [
    for (final f in Directory('lib').listSync(recursive: true))
      if (f is File &&
          f.path.endsWith('.dart') &&
          !f.path.endsWith('.g.dart') &&
          !f.path.contains('l10n/generated'))
        f,
  ];
  List<String> code(File f) => [
    for (final line in f.readAsLinesSync())
      if (!_comment.hasMatch(line)) line,
  ];
  String short(File f) => f.path.replaceFirst('lib/', '');

  test('finds a host however it is written', () {
    expect(hostsIn("get('https://a.example.org/x')"), ['a.example.org']);
    expect(hostsIn("Uri.https('api.example.com', '/x')"), ['api.example.com']);
    expect(hostsIn("host = 'mqtt.example.net:8883'"), ['mqtt.example.net']);
    expect(hostsIn("'wss://x.example.io:9001/y'"), ['x.example.io']);
    expect(hostsIn("import 'about.dart';"), isEmpty);
  });

  test('every outside host in the code is on the privacy page', () {
    final listed = {
      for (final u in internetUses) ...u.hosts,
      ..._onlyNames,
      ..._notHosts,
    };
    final missing = <String>{};
    for (final f in files) {
      for (final line in code(f)) {
        for (final host in hostsIn(line)) {
          // The page about a website is that website.
          if (!listed.contains(host) &&
              !listed.contains(host.replaceFirst('www.', ''))) {
            missing.add('${short(f)}: $host');
          }
        }
      }
    }
    expect(
      missing,
      isEmpty,
      reason:
          'Tell about these in lib/app/internet_use.dart and '
          'docs/PRIVACY.md.',
    );
  });

  test('every host on the privacy page is still in the code', () {
    final all = {
      for (final f in files)
        if (!f.path.endsWith('internet_use.dart'))
          for (final line in code(f)) ...hostsIn(line),
    };
    for (final u in internetUses) {
      for (final host in u.hosts) {
        expect(all, contains(host), reason: '${u.id} no longer uses $host');
      }
    }
  });

  test('every file that opens a connection belongs to an entry', () {
    final ids = {for (final u in internetUses) u.id};
    expect(_connects.values.toSet().difference(ids), isEmpty);
    final opening = {
      for (final f in files)
        if (code(f).any(_opens.hasMatch)) short(f),
    };
    expect(
      opening.difference({..._connects.keys, ..._refuses}),
      isEmpty,
      reason: 'Tell about these in lib/app/internet_use.dart, then list them.',
    );
  });

  test('the written policy names the same servers', () {
    final policy = File('docs/PRIVACY.md').readAsStringSync();
    for (final u in internetUses) {
      for (final host in u.hosts) {
        expect(policy, contains(host), reason: '${u.id}: $host');
      }
    }
  });

  test('every entry has its own id and says something in each language', () {
    expect({
      for (final u in internetUses) u.id,
    }, hasLength(internetUses.length));
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(Locale(locale.languageCode));
      for (final u in internetUses) {
        expect(u.title(l10n), isNotEmpty);
        expect(u.text(l10n), isNotEmpty);
      }
    }
  });
}
