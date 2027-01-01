/// Every way this app uses the internet or the local network. The privacy
/// page shows this list, and a test fails when code in lib/ names a host
/// that isn't in it.
library;

import '../l10n/l10n.dart';

/// What sets it off.
enum InternetWhen {
  /// It happens by itself, or as part of using a page.
  always,

  /// Only when the person asks for that one thing.
  onRequest,

  /// Only after a switch was turned on. All of them start off.
  switchedOn,

  /// Stays on the person's own network.
  localOnly,
}

/// One use. [hosts] are the servers this app names itself; some uses have
/// none, because the person picks the server.
final class InternetUse {
  const InternetUse(
    this.id,
    this.when, {
    required this.title,
    required this.text,
    this.hosts = const [],
  });

  final String id;
  final InternetWhen when;
  final List<String> hosts;
  final String Function(AppLocalizations) title;
  final String Function(AppLocalizations) text;
}

final internetUses = <InternetUse>[
  InternetUse(
    'map',
    InternetWhen.always,
    hosts: const ['tile.openstreetmap.org'],
    title: (l) => l.navMap,
    text: (l) => l.privMap,
  ),
  InternetUse(
    'areas',
    InternetWhen.always,
    hosts: const ['raw.githubusercontent.com'],
    title: (l) => l.localMeshSettings,
    text: (l) => l.privAreas,
  ),
  InternetUse(
    'map-download',
    InternetWhen.onRequest,
    hosts: const ['tiles.stadiamaps.com'],
    title: (l) => l.mapdlTitle,
    text: (l) => l.privMapDownload,
  ),
  InternetUse(
    'trails',
    InternetWhen.onRequest,
    hosts: const ['overpass-api.de'],
    title: (l) => l.trailTitle,
    text: (l) => l.privTrails,
  ),
  InternetUse(
    'heights',
    InternetWhen.onRequest,
    hosts: const ['api.open-meteo.com'],
    title: (l) => l.privHeightsTitle,
    text: (l) => l.privHeights,
  ),
  InternetUse(
    'links',
    InternetWhen.onRequest,
    title: (l) => l.privLinksTitle,
    text: (l) => l.privLinks,
  ),
  InternetUse(
    'map-app',
    InternetWhen.onRequest,
    hosts: const ['www.openstreetmap.org', 'maps.apple.com'],
    title: (l) => l.gshrMapOpen,
    text: (l) => l.gshrPrivMap,
  ),
  InternetUse(
    'translate',
    InternetWhen.onRequest,
    title: (l) => l.translate,
    text: (l) => l.privTranslate,
  ),
  InternetUse(
    'updates',
    InternetWhen.onRequest,
    hosts: const ['api.github.com', 'github.com'],
    title: (l) => l.newsUpdates,
    text: (l) => l.privUpdates,
  ),
  InternetUse(
    'who-heard',
    InternetWhen.onRequest,
    hosts: const ['analyzer.on8ar.eu'],
    title: (l) => l.cmsgAskTitle,
    text: (l) => l.cmsgPrivAsk,
  ),
  InternetUse(
    'fleet-station',
    InternetWhen.onRequest,
    title: (l) => l.grepStationTitle,
    text: (l) => l.grepStationPrivacy,
  ),
  InternetUse(
    'gifs',
    InternetWhen.switchedOn,
    hosts: const ['i.giphy.com', 'giphy.com'],
    title: (l) => l.gifShow,
    text: (l) => l.privGifs,
  ),
  InternetUse(
    'hop-names',
    InternetWhen.switchedOn,
    hosts: const ['analyzer.on8ar.eu'],
    title: (l) => l.lookUpUnknownIdsOnline,
    text: (l) => l.privHopNames,
  ),
  InternetUse(
    'observer-reach',
    InternetWhen.switchedOn,
    hosts: const ['analyzer.on8ar.eu'],
    title: (l) => l.observerReach,
    text: (l) => l.privReach,
  ),
  InternetUse(
    'missed-posts',
    InternetWhen.switchedOn,
    hosts: const ['analyzer.on8ar.eu'],
    title: (l) => l.cmsgMissedTitle,
    text: (l) => l.cmsgPrivMissed,
  ),
  InternetUse(
    'moderation',
    InternetWhen.switchedOn,
    hosts: const ['sentinel-relay.meshmayhem.org'],
    title: (l) => l.sntTitle,
    text: (l) => l.privModeration,
  ),
  InternetUse(
    'network-stats',
    InternetWhen.switchedOn,
    hosts: const ['sentinel.meshmayhem.org'],
    title: (l) => l.networkStatsShare,
    text: (l) => l.privStats,
  ),
  InternetUse(
    'coverage',
    InternetWhen.switchedOn,
    hosts: const ['coverage.meshmayhem.org'],
    title: (l) => l.covPageTitle,
    text: (l) => l.privCoverage,
  ),
  InternetUse(
    'mqtt',
    InternetWhen.switchedOn,
    title: (l) => l.mqttBridge,
    text: (l) => l.privMqtt,
  ),
  InternetUse(
    'automation',
    InternetWhen.switchedOn,
    title: (l) => l.ruleTitle,
    text: (l) => l.privAutomation,
  ),
  InternetUse(
    'bot-weather',
    InternetWhen.switchedOn,
    hosts: const ['api.open-meteo.com'],
    title: (l) => l.gautPrivBotWeatherTitle,
    text: (l) => l.gautPrivBotWeather,
  ),
  InternetUse(
    'weather-warnings',
    InternetWhen.switchedOn,
    hosts: const ['api.weather.gov'],
    title: (l) => l.gautWarnTitle,
    text: (l) => l.gautPrivWarn,
  ),
  InternetUse(
    'tak',
    InternetWhen.switchedOn,
    title: (l) => l.takShare,
    text: (l) => l.privTak,
  ),
  InternetUse(
    'radio-wifi',
    InternetWhen.localOnly,
    title: (l) => l.privWifiTitle,
    text: (l) => l.privWifi,
  ),
  InternetUse(
    'phone',
    InternetWhen.always,
    title: (l) => l.privPhoneTitle,
    text: (l) => l.privPhone,
  ),
];
