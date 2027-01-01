/// Whether the radio's LoRa settings can work at all, and whether anyone
/// else is known to use them. It only tells: nothing here changes the radio.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../presets/area_preset.dart';
import '../presets/area_presets_provider.dart';
import '../presets/community_presets.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'demo_mode.dart';
import 'fhss.dart';
import 'network_scan.dart';
import 'saved_networks.dart';

/// The settings the person said are meant to be like that.
const radioCheckSetting = 'radio_check.fine';

/// How many of those are kept.
const maxFineSettings = 50;

/// What looks wrong.
enum RadioTrouble {
  /// A frequency, bandwidth or spreading factor of zero: the radio hears
  /// nobody and nobody hears it.
  unusable,

  /// No list or saved network has these settings.
  unknown,
}

/// Whether [s] lacks something a radio can't do without.
bool settingsUnusable(RadioSettings s) =>
    !(s.frequencyMhz > 0) || !(s.bandwidthKhz > 0) || s.spreadingFactor <= 0;

/// Whether radios on [a] and [b] hear each other. The coding rate doesn't
/// matter for that: every packet says its own.
bool hearEachOther(RadioSettings a, RadioSettings b) =>
    (a.frequencyMhz - b.frequencyMhz).abs() <= 0.0005 + 1e-9 &&
    (a.bandwidthKhz - b.bandwidthKhz).abs() <= 0.05 + 1e-9 &&
    a.spreadingFactor == b.spreadingFactor;

/// What looks wrong with [now], or null. [known] are the settings in use
/// somewhere; with none to compare with, nothing is called unknown.
RadioTrouble? checkRadioSettings(
  RadioSettings now,
  Iterable<RadioSettings> known,
) {
  if (settingsUnusable(now)) return RadioTrouble.unusable;
  if (known.isEmpty || known.any((k) => hearEachOther(now, k))) return null;
  return RadioTrouble.unknown;
}

/// What a combination is remembered by.
String settingsSignature(RadioSettings s) =>
    '${(s.frequencyMhz * 1000).round()}|${(s.bandwidthKhz * 1000).round()}'
    '|${s.spreadingFactor}';

List<String> _readFine(String? raw) {
  if (raw == null) return const [];
  try {
    return [...(jsonDecode(raw) as List).whereType<String>()];
  } on Object {
    return const [];
  }
}

final _fineProvider = StreamProvider<Set<String>>(
  (ref) => ref
      .watch(storeProvider)
      .watchSettingsWithPrefix(radioCheckSetting)
      .map((s) => _readFine(s['']).toSet()),
);

/// Remembers that [s] is meant to be like that, so it isn't asked again.
Future<void> settingsAreMeant(WidgetRef ref, RadioSettings s) =>
    ref.read(storeProvider).changeSetting(radioCheckSetting, (raw) {
      final signature = settingsSignature(s);
      final all = [
        for (final f in _readFine(raw))
          if (f != signature) f,
        signature,
      ];
      final over = all.length - maxFineSettings;
      return jsonEncode(over > 0 ? all.sublist(over) : all);
    });

/// Whether the connected radio hops between frequencies, so that its fixed
/// settings don't count. Firmware without hopping says no in its own way.
/// Asking costs no airtime.
final radioHoppingProvider = FutureProvider.autoDispose<bool>((ref) async {
  final sync = ref.watch(
    connectionProvider.select((c) => c is Connected ? c.sync : null),
  );
  // Older firmware has no command line, and so no hopping.
  if (sync == null || (sync.radio?.device.firmwareVersionCode ?? 0) < 14) {
    return false;
  }
  try {
    final reply = await sync.runRadioCommand(FhssPlan.getCommand);
    return FhssStatus.tryParse(reply)?.active ?? false;
  } on Object {
    return false;
  }
});

/// What to tell about the connected radio's settings, or null.
final radioCheckProvider =
    Provider.autoDispose<({RadioTrouble trouble, RadioSettings settings})?>((
      ref,
    ) {
      final settings = ref.watch(radioSettingsProvider);
      if (settings == null || ref.watch(demoModeProvider)) return null;
      if (ref.watch(networkScanProvider.select((s) => s.running)) ||
          ref.watch(awayFromHomeNetworkProvider) != null) {
        return null;
      }
      final presets = ref.watch(communityPresetsProvider).value;
      final networks = ref.watch(savedNetworksProvider).value;
      final areas = ref.watch(areaPresetsProvider).value;
      RadioSettings of(AreaPreset p) => (
        frequencyMhz: p.frequencyMhz,
        bandwidthKhz: p.bandwidthKhz,
        spreadingFactor: p.spreadingFactor,
        codingRate: p.codingRate,
      );
      final trouble = checkRadioSettings(settings, [
        ...?presets?.map(of),
        ...?areas?.map(of),
        ...?networks?.map((n) => n.settings),
      ]);
      if (trouble == null) return null;
      if (trouble == RadioTrouble.unknown) {
        final repeats = ref.watch(
          connectionProvider.select(
            (c) => c is Connected && (c.radio.device.clientRepeat ?? false),
          ),
        );
        final fine = ref.watch(_fineProvider).value;
        // Until all the lists are read, nothing can be called unknown. And
        // the offer to use the area's settings says the same and more.
        if (presets == null ||
            areas == null ||
            networks == null ||
            fine == null ||
            repeats ||
            ref.watch(coverModeProvider) ||
            fine.contains(settingsSignature(settings)) ||
            ref.watch(areaOfferProvider) != null) {
          return null;
        }
      }
      // Asked last, as most radios never need it. Nothing is said until the
      // radio has answered.
      if (ref.watch(radioHoppingProvider).value ?? true) return null;
      return (trouble: trouble, settings: settings);
    });
