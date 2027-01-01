/// Network scan: a radio only hears networks on its exact settings, so this
/// switches it to each one in turn, asks repeaters to answer or just
/// listens, and always switches back.
///
/// While it runs, the radio doesn't add the strangers it hears to its
/// contacts. What has to be put back is saved before anything is changed,
/// so a scan cut short by the app closing or the link dropping is undone at
/// the next connection. Until then nothing else may use the air: see
/// [awayFromHomeNetworkProvider].
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../data/data.dart' hide WardriveHit;
import '../presets/area_preset.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'node_journal.dart' show advertIn;
import 'position.dart';
import 'quiet_call.dart';
import 'safety.dart';
import 'saved_networks.dart';
import 'trip.dart';
import 'wardrive.dart';

/// Networks further than this from the radio's frequency are in another
/// band its hardware probably can't tune to.
const scanBandMhz = 30.0;

/// How long a thorough scan can listen to each network.
const scanListenChoices = [
  Duration(seconds: 30),
  Duration(seconds: 45),
  Duration(seconds: 60),
  Duration(seconds: 90),
];

/// How long the steps of a scan take. Tests make them short.
typedef ScanTiming = ({
  /// For the radio to settle on new settings.
  Duration settle,

  /// To wait for repeaters to answer, and longer when something was heard.
  Duration answers,
  Duration more,

  /// Between tries to put the radio back.
  Duration retry,
});

final scanTimingProvider = Provider<ScanTiming>(
  (ref) => (
    settle: const Duration(milliseconds: 1500),
    answers: wardriveListen,
    more: const Duration(seconds: 15),
    retry: const Duration(seconds: 2),
  ),
);

/// Why a network is on the list to scan.
enum ScanSource { current, heard, saved, preset }

/// A network to try.
@immutable
final class ScanTarget {
  const ScanTarget({
    required this.name,
    required this.settings,
    required this.source,
    this.preset,
  });

  /// Empty for the radio's current settings when nothing has a name for
  /// them.
  final String name;
  final RadioSettings settings;
  final ScanSource source;

  /// The listed preset it is from, if any.
  final AreaPreset? preset;

  bool get isCurrent => source == ScanSource.current;
}

RadioSettings settingsOf(AreaPreset p) => (
  frequencyMhz: p.frequencyMhz,
  bandwidthKhz: p.bandwidthKhz,
  spreadingFactor: p.spreadingFactor,
  codingRate: p.codingRate,
);

/// The networks worth trying, each distinct setting once: the one in use
/// first so the scan has something to compare with, then the ones heard
/// before, the saved ones and the presets, all in the radio's band.
List<ScanTarget> scanTargets({
  required RadioSettings current,
  List<NetworkSighting> heard = const [],
  List<SavedNetwork> saved = const [],
  List<AreaPreset> presets = const [],
}) {
  final others = [
    // A saved name is the person's own, so it wins over the one from then.
    for (final s in heard)
      ScanTarget(
        name:
            saved
                .where((n) => sameSettings(n.settings, s.settings))
                .firstOrNull
                ?.name ??
            s.name,
        settings: s.settings,
        source: ScanSource.heard,
        preset: presets
            .where((p) => sameSettings(settingsOf(p), s.settings))
            .firstOrNull,
      ),
    for (final n in saved)
      ScanTarget(name: n.name, settings: n.settings, source: ScanSource.saved),
    for (final p in presets)
      ScanTarget(
        name: p.name,
        settings: settingsOf(p),
        source: ScanSource.preset,
        preset: p,
      ),
  ];
  final out = [
    ScanTarget(
      name:
          others
              .where((t) => sameSettings(t.settings, current))
              .firstOrNull
              ?.name ??
          '',
      settings: current,
      source: ScanSource.current,
    ),
  ];
  for (final t in others) {
    final far =
        (t.settings.frequencyMhz - current.frequencyMhz).abs() > scanBandMhz;
    if (far || out.any((o) => sameSettings(o.settings, t.settings))) continue;
    out.add(t);
  }
  return out;
}

/// What the radio was like before a scan. A part the person has changed
/// since is null and stays as they chose.
@immutable
final class ScanRestore {
  const ScanRestore({
    this.settings,
    this.repeats = false,
    this.manualAdd,
    this.autoAdd,
  });

  final RadioSettings? settings;

  /// Whether the radio passed on others' traffic. It doesn't while it's on
  /// someone else's network.
  final bool repeats;

  /// Whether contacts were added by hand, and which kinds were still added
  /// by themselves. Null when not changed or not known.
  final bool? manualAdd;
  final AutoAddConfig? autoAdd;

  String encode() => jsonEncode({
    if (settings case final s?) ...settingsJson(s),
    if (repeats) 'repeats': true,
    'manual': ?manualAdd,
    'flags': ?autoAdd?.flags,
    'hops': ?autoAdd?.maxHops,
  });

  /// Null when [raw] can't be read. Reads what older versions wrote too.
  static ScanRestore? decode(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return null;
      final settings = settingsFromJson(j);
      if (settings == null && j['manual'] == null && j['flags'] == null) {
        return null;
      }
      return ScanRestore(
        settings: settings,
        repeats: j['repeats'] == true,
        manualAdd: j['manual'] as bool?,
        autoAdd: switch ((j['flags'], j['hops'])) {
          (final int flags, final int hops) => AutoAddConfig(
            flags: flags,
            maxHops: hops,
          ),
          _ => null,
        },
      );
    } on Object {
      return null;
    }
  }
}

/// What listening to one network found.
@immutable
final class ScanResult {
  const ScanResult({
    required this.target,
    this.hits = const [],
    this.packets = 0,
    this.bestSnr,
    this.bestRssi,
    this.nodes = const {},
    this.error,
  });

  final ScanTarget target;

  /// Repeaters that answered.
  final List<WardriveHit> hits;

  /// Everything heard, the answers included.
  final int packets;
  final double? bestSnr;
  final int? bestRssi;

  /// Who was heard: a key, or the start of one, with its name if it gave
  /// one.
  final Map<String, String?> nodes;

  /// Why this network couldn't be tried.
  final String? error;

  bool get heardAnything => packets > 0 || hits.isNotEmpty;
}

/// Runs a scan over [targets]. [apply] switches the radio and [listen]
/// finds what is there. A network the radio refuses is noted and the scan
/// goes on. [restore] is always called at the end, whatever went wrong.
Future<List<ScanResult>> runScan({
  required List<ScanTarget> targets,
  required Future<void> Function(ScanTarget target) apply,
  required Future<ScanResult> Function(ScanTarget target) listen,
  required Future<void> Function() restore,
  bool Function()? cancelled,
  FutureOr<void> Function(ScanResult result)? found,
}) async {
  final results = <ScanResult>[];
  try {
    for (final target in targets) {
      if (cancelled?.call() ?? false) break;
      ScanResult result;
      try {
        await apply(target);
        if (cancelled?.call() ?? false) break;
        result = await listen(target);
      } on RadioRejected catch (e) {
        result = ScanResult(target: target, error: e.code.name);
      }
      results.add(result);
      await found?.call(result);
    }
  } finally {
    await restore();
  }
  return results;
}

/// Why a scan can't start, or how it went wrong.
enum ScanProblem {
  noRadio,
  sos,
  trip,
  drive,

  /// It stopped on the way; the radio is back on its own settings.
  stopped,

  /// The radio isn't back yet. The app goes on trying at each connection.
  notRestored,
}

final class ScanState {
  const ScanState({
    this.running = false,
    this.done = 0,
    this.total = 0,
    this.results = const [],
    this.problem,
    this.detail,
  });

  final bool running;
  final int done;
  final int total;
  final List<ScanResult> results;
  final ScanProblem? problem;

  /// What the radio or the phone said about [problem].
  final String? detail;
}

/// Why a scan can't start now, or null when it can.
final scanBlockedProvider = Provider<ScanProblem?>((ref) {
  if (ref.watch(connectionProvider) is! Connected) return ScanProblem.noRadio;
  // Under the cover the reason would tell of it. An SOS that hides brings the
  // radio home by itself.
  if (ref.watch(shownSafetyProvider).sosActive) {
    return ScanProblem.sos;
  }
  final radioKey = ref.watch(radioKeyProvider);
  if (radioKey != null &&
      (ref.watch(tripPlanProvider(radioKey)).value?.started ?? false)) {
    return ScanProblem.trip;
  }
  if (ref.watch(wardriveProvider) != null) return ScanProblem.drive;
  return null;
});

class NetworkScan extends Notifier<ScanState> {
  bool _cancel = false;
  void Function()? _endWait;
  Future<bool>? _puttingBack;

  @override
  ScanState build() {
    ref.onDispose(() => _endWait?.call());
    // The person may have set the network themselves.
    ref.listen(awayFromHomeNetworkProvider, (_, away) {
      if (away == null && ref.read(connectionProvider) is Connected) {
        restored();
      }
    });
    return const ScanState();
  }

  /// Stops after what is under way; waiting ends at once.
  void cancel() {
    _cancel = true;
    _endWait?.call();
  }

  /// Waits [time], or until the scan is cancelled.
  Future<void> _wait(Duration time) {
    if (_cancel) return Future.value();
    final done = Completer<void>();
    final timer = Timer(time, () {
      if (!done.isCompleted) done.complete();
    });
    _endWait = () {
      timer.cancel();
      if (!done.isCompleted) done.complete();
    };
    return done.future;
  }

  /// Gets the radio back to its own network for something that can't wait:
  /// stops a scan, puts the settings back and takes [limit] at most. Says
  /// whether the radio is there.
  Future<bool> comeHome(Duration limit) async {
    final connection = ref.read(connectionProvider);
    if (connection is! Connected) return true; // nothing to get back
    final session = connection.sync.session;
    if (state.running) {
      cancel();
    } else if (session.away != null) {
      unawaited(restoreNow());
    }
    return session.untilHome(limit);
  }

  /// Tries every one of [targets]. With [listenOnly] nothing is sent and
  /// each network is listened to that long; otherwise repeaters are asked
  /// to answer.
  Future<void> start(List<ScanTarget> targets, {Duration? listenOnly}) async {
    if (state.running) return;
    final blocked = ref.read(scanBlockedProvider);
    final connection = ref.read(connectionProvider);
    if (blocked != null || connection is! Connected) {
      state = ScanState(problem: blocked ?? ScanProblem.noRadio);
      return;
    }
    final sync = connection.sync;
    final store = ref.read(storeProvider);
    final log = ref.read(connectionLogProvider);
    final timing = ref.read(scanTimingProvider);
    final controller = ref.read(connectionProvider.notifier);
    _cancel = false;
    // From here on [scanRestoreProvider] leaves the radio alone.
    state = ScanState(running: true, total: targets.length);
    var restored = false;

    void sameLink() {
      final now = ref.read(connectionProvider);
      if (now is! Connected || !identical(now.sync, sync)) {
        throw const RadioDisconnected();
      }
    }

    Future<void> restore() async {
      for (var attempt = 0; ; attempt++) {
        try {
          sameLink();
          await putBack(connection.radio.key);
          restored = true;
          return;
        } on Object catch (e) {
          log.add('network scan, putting the radio back: $e');
          if (attempt >= 2 || e is RadioDisconnected) return;
          await Future<void>.delayed(timing.retry);
          if (!ref.mounted) return;
        }
      }
    }

    try {
      // One an earlier scan left behind comes first: what the radio is on
      // now isn't its own then.
      await putBack(connection.radio.key);
      if (_cancel) {
        state = const ScanState();
        return;
      }
      sync.session.away = AwayReason.scanning;
      await _pause(sync, store);
      await runScan(
        targets: targets,
        apply: (t) async {
          sameLink();
          final s = t.settings;
          await controller.changeRadio([
            SetRadioParams(
              frequencyMhz: s.frequencyMhz,
              bandwidthKhz: s.bandwidthKhz,
              spreadingFactor: s.spreadingFactor,
              codingRate: s.codingRate,
            ),
          ], forScan: true);
        },
        listen: (t) => _listen(sync, t, timing, listenOnly),
        restore: restore,
        cancelled: () => _cancel,
        found: (result) async {
          state = ScanState(
            running: true,
            done: state.done + 1,
            total: targets.length,
            results: [...state.results, result],
          );
          // Saved right away, so what a scan found isn't lost with it.
          if (result.heardAnything) await _saveSighting(store, result);
        },
      );
      state = ScanState(
        done: state.done,
        total: targets.length,
        results: state.results,
        problem: restored ? null : ScanProblem.notRestored,
      );
    } on Object catch (e) {
      log.add('network scan: $e');
      if (!ref.mounted) return;
      if (!restored && !await _nothingPending(store, connection)) {
        await restore();
      } else {
        restored = true;
      }
      if (!ref.mounted) return;
      state = ScanState(
        done: state.done,
        total: targets.length,
        results: state.results,
        problem: restored ? ScanProblem.stopped : ScanProblem.notRestored,
        detail: '$e',
      );
    } finally {
      // It may never have left, or its settings can't be put back.
      if (sync.session.away == AwayReason.scanning) {
        await _noteAway(sync, store, connection.radio.key);
      }
    }
  }

  /// Takes down whether the radio may still be on another network.
  Future<void> _noteAway(MeshSync sync, MeshStore store, String key) async =>
      sync.session.away = await radioMayBeAway(store, key)
      ? AwayReason.notBack
      : null;

  /// Puts the connected radio back to what a scan saved for it, if
  /// anything, and forgets that only once the radio says it's there. A
  /// second call while one is under way waits for that one.
  Future<bool> putBack(String radioKey) =>
      _puttingBack ??= _putBack(radioKey)
          .whenComplete(() => _puttingBack = null);

  Future<bool> _putBack(String radioKey) async {
    final store = ref.read(storeProvider);
    final key = scanRestoreSetting(radioKey);
    if (await store.setting(key) == null &&
        await store.setting(oldScanRestoreSetting) == null) {
      return false;
    }
    final controller = ref.read(connectionProvider.notifier);
    final connection = ref.read(connectionProvider);
    if (connection is! Connected || connection.radio.key != radioKey) {
      throw const RadioDisconnected();
    }
    final sync = connection.sync;
    // Nobody else changes the radio meanwhile, or this could undo it.
    sync.session.away = AwayReason.scanning;
    try {
      final raw = await store.setting(key);
      final from = raw != null ? key : oldScanRestoreSetting;
      final saved = ScanRestore.decode(
        raw ?? await store.setting(oldScanRestoreSetting),
      );
      if (saved == null) {
        await store.removeSetting(from);
        return false;
      }
      final s = saved.settings;
      // The network first, so nobody on the scanned one is added meanwhile.
      await controller.changeRadio([
        if (s != null)
          SetRadioParams(
            frequencyMhz: s.frequencyMhz,
            bandwidthKhz: s.bandwidthKhz,
            spreadingFactor: s.spreadingFactor,
            codingRate: s.codingRate,
            clientRepeat: saved.repeats ? true : null,
          ),
        if (saved.autoAdd case final config?) SetAutoAddConfig(config),
        if (saved.manualAdd case final manual?)
          _addByHand(sync.radio!.self, manual),
      ], forScan: true);
      final now = sync.radio!.self;
      final back =
          (s == null ||
              sameSettings((
                frequencyMhz: now.frequencyMhz,
                bandwidthKhz: now.bandwidthKhz,
                spreadingFactor: now.spreadingFactor,
                codingRate: now.codingRate,
              ), s)) &&
          (saved.manualAdd == null || now.manualAddContacts == saved.manualAdd);
      if (!back) throw StateError('the radio kept other settings');
      await store.removeSetting(from);
      return true;
    } finally {
      await _noteAway(sync, store, radioKey);
    }
  }

  /// The person says the radio's network is right as it is, so messages go
  /// out again and it isn't put back any more.
  Future<void> settingsAreFine() async {
    final connection = ref.read(connectionProvider);
    if (state.running || connection is! Connected) return;
    final store = ref.read(storeProvider);
    final sync = connection.sync;
    await changeScanLeftovers(store, connection.radio.key, withoutLora);
    await _noteAway(sync, store, connection.radio.key);
    // How contacts were added can still go back.
    unawaited(restoreNow());
  }

  /// Tries again to put the radio back after a scan that couldn't.
  Future<void> restoreNow() async {
    final radioKey = ref.read(radioKeyProvider);
    if (state.running || radioKey == null) return;
    try {
      await putBack(radioKey);
      if (ref.mounted) restored();
    } on Object catch (e) {
      if (ref.mounted) {
        ref.read(connectionLogProvider).add('network scan restore: $e');
      }
    }
  }

  /// The radio is back on its own settings after all.
  void restored() {
    if (state.problem != ScanProblem.notRestored) return;
    state = ScanState(
      done: state.done,
      total: state.total,
      results: state.results,
    );
  }

  Future<bool> _nothingPending(MeshStore store, Connected connection) async =>
      await store.setting(scanRestoreSetting(connection.radio.key)) == null;

  /// Saves how the radio is, then stops it adding contacts by itself.
  Future<void> _pause(MeshSync sync, MeshStore store) async {
    final radio = sync.radio!;
    final self = radio.self;
    final autoAdd = await sync.autoAddConfig();
    await store.saveSetting(
      scanRestoreSetting(radio.key),
      ScanRestore(
        settings: (
          frequencyMhz: self.frequencyMhz,
          bandwidthKhz: self.bandwidthKhz,
          spreadingFactor: self.spreadingFactor,
          codingRate: self.codingRate,
        ),
        repeats: radio.device.clientRepeat ?? false,
        manualAdd: self.manualAddContacts,
        autoAdd: autoAdd,
      ).encode(),
    );
    await ref.read(connectionProvider.notifier).changeRadio([
      _addByHand(self, true),
      if (autoAdd != null)
        SetAutoAddConfig(AutoAddConfig(flags: 0, maxHops: autoAdd.maxHops)),
    ], forScan: true);
  }

  Future<ScanResult> _listen(
    MeshSync sync,
    ScanTarget target,
    ScanTiming timing,
    Duration? listenOnly,
  ) async {
    var packets = 0;
    double? snr;
    int? rssi;
    final nodes = <String, String?>{};
    void note(double s, int r) {
      if (snr == null || s > snr!) snr = s;
      if (rssi == null || r > rssi!) rssi = r;
    }

    await _wait(timing.settle);
    final hits = <WardriveHit>[];
    final sub = sync.heard.listen((rx) {
      packets++;
      note(rx.snr, rx.rssi);
      final advert = advertIn(rx)?.advert;
      if (advert != null) {
        nodes[advert.publicKey.toLowerCase()] = advert.name;
      } else if (heardDirectly(rx) case final id?) {
        if (!nodes.keys.any((k) => sameRepeater(k, id))) nodes[id] = null;
      }
    });
    try {
      if (listenOnly != null) {
        await _wait(listenOnly);
      } else if (!_cancel) {
        final asked = RadioSession.whileAway(
          () => pingRepeaters(sync.session, listen: timing.answers),
        );
        // Longer than asking takes, so only cancelling ends it early.
        final enough = _wait(timing.answers + const Duration(minutes: 1));
        hits.addAll(await Future.any([asked, enough.then((_) => const [])]));
        _endWait?.call();
        for (final h in hits) {
          note(h.weHeard, h.rssi);
          nodes.putIfAbsent(h.publicKey.toLowerCase(), () => null);
        }
        if (hits.isNotEmpty || packets > 0) await _wait(timing.more);
      }
    } finally {
      await sub.cancel();
    }
    if (sync.session.isClosed) throw const RadioDisconnected();
    return ScanResult(
      target: target,
      hits: hits,
      // An answer may or may not be reported as a packet of its own too.
      packets: packets > hits.length ? packets : hits.length,
      bestSnr: snr,
      bestRssi: rssi,
      nodes: nodes,
    );
  }

  Future<void> _saveSighting(MeshStore store, ScanResult r) async {
    if (ref.read(coverModeProvider)) return; // it says where the person was
    LatLng? here;
    try {
      // Cancelling ends this wait too: the radio has to go back.
      here = await Future.any([
        ref.read(allowedPhonePositionProvider)(),
        _wait(const Duration(seconds: 10)).then((_) => null),
      ]);
      _endWait?.call();
    } on Object {
      here = null;
    }
    if (!ref.mounted) return;
    final radioKey = ref.read(radioKeyProvider);
    final names = {
      if (radioKey != null)
        for (final c in await store.contacts(radioKey))
          c.publicKey.toLowerCase(): c.name,
    };
    try {
      await addSighting(
        store,
        NetworkSighting(
          name: r.target.name.isEmpty
              ? settingsSummary(r.target.settings)
              : r.target.name,
          settings: r.target.settings,
          at: ref.read(safetyClockProvider)(),
          packets: r.packets,
          bestSnr: r.bestSnr,
          bestRssi: r.bestRssi,
          latitude: here?.latitude,
          longitude: here?.longitude,
          nodes: [
            for (final MapEntry(:key, :value) in r.nodes.entries.take(
              maxSightingNodes,
            ))
              switch (names[key] ?? value) {
                final name? when name.isNotEmpty => name,
                _ =>
                  key.length > 8
                      ? key.substring(0, 8).toUpperCase()
                      : key.toUpperCase(),
              },
          ],
        ),
      );
    } on Object catch (e) {
      ref.read(connectionLogProvider).add('network sighting: $e');
    }
  }
}

final networkScanProvider = NotifierProvider<NetworkScan, ScanState>(
  NetworkScan.new,
);

SetOtherParams _addByHand(SelfInfo self, bool byHand) => SetOtherParams(
  manualAddContacts: byHand,
  telemetryModes: self.telemetryModes,
  advertLocationPolicy: self.advertLocationPolicy,
  multiAcks: self.multiAcks,
);

/// Puts the radio back after a scan that couldn't: at each connection, and
/// once a scan has ended.
final scanRestoreProvider = Provider<void>((ref) {
  final sync = ref.watch(
    connectionProvider.select((s) => s is Connected ? s.sync : null),
  );
  final running = ref.watch(networkScanProvider.select((s) => s.running));
  if (sync == null || running) return;
  final log = ref.read(connectionLogProvider);
  final scan = ref.read(networkScanProvider.notifier);
  unawaited(() async {
    try {
      final radioKey = sync.radio?.key;
      if (radioKey == null) return;
      if (await scan.putBack(radioKey)) {
        log.add('network scan: settings restored');
        if (ref.mounted) scan.restored();
      }
    } on Object catch (e) {
      log.add('network scan restore: $e');
    }
  }());
});
