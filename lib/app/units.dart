/// The units distances, heights and temperatures are shown in. What is
/// stored, sent and exported stays in metres and degrees Celsius.
library;

import 'dart:async';
import 'dart:ui' show Locale;

import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';
import 'range_rings.dart';

/// What the person chose for distances and heights.
enum UnitChoice { automatic, metric, imperial }

/// What the person chose for temperatures. It is a choice of its own, since
/// the United Kingdom measures roads in miles and weather in Celsius.
enum TemperatureChoice { automatic, celsius, fahrenheit }

enum TemperatureUnit {
  celsius('°C'),
  fahrenheit('°F');

  const TemperatureUnit(this.symbol);
  final String symbol;
}

/// Everything a screen needs to write a measurement down.
typedef Units = ({DistanceUnit distance, TemperatureUnit temperature});

/// Metres and Celsius, as things are stored and sent.
const metricUnits = (
  distance: DistanceUnit.metric,
  temperature: TemperatureUnit.celsius,
);

/// Setting keys. Each holds the name of a choice; absent means automatic.
const unitChoiceKey = 'units.distance';
const temperatureChoiceKey = 'units.temperature';

/// Fahrenheit where the weather report uses it, Celsius elsewhere.
TemperatureUnit temperatureUnitFor(Locale locale) =>
    const {
      'US', 'LR', 'PR', 'GU', 'VI', 'AS', 'MP', 'UM', //
    }.contains(locale.countryCode)
    ? TemperatureUnit.fahrenheit
    : TemperatureUnit.celsius;

/// Where the phone says it is used. Tests replace this.
final phoneRegionProvider = Provider<Locale>(
  (ref) => WidgetsBinding.instance.platformDispatcher.locale,
);

/// The two choices, automatic until they are loaded.
typedef UnitChoices = ({UnitChoice distance, TemperatureChoice temperature});

final unitChoicesProvider = NotifierProvider<UnitChoicesNotifier, UnitChoices>(
  UnitChoicesNotifier.new,
);

class UnitChoicesNotifier extends Notifier<UnitChoices> {
  /// Set when the person chooses, so a slow load can't undo it.
  bool _chosen = false;

  @override
  UnitChoices build() {
    unawaited(_load());
    return (
      distance: UnitChoice.automatic,
      temperature: TemperatureChoice.automatic,
    );
  }

  Future<void> _load() async {
    final store = ref.read(storeProvider);
    final distance = await store.setting(unitChoiceKey);
    final temperature = await store.setting(temperatureChoiceKey);
    if (!ref.mounted || _chosen) return;
    state = (
      distance: UnitChoice.values.asNameMap()[distance] ?? UnitChoice.automatic,
      temperature:
          TemperatureChoice.values.asNameMap()[temperature] ??
          TemperatureChoice.automatic,
    );
  }

  Future<void> setDistance(UnitChoice choice) {
    _chosen = true;
    state = (distance: choice, temperature: state.temperature);
    return ref.read(storeProvider).saveSetting(unitChoiceKey, choice.name);
  }

  Future<void> setTemperature(TemperatureChoice choice) {
    _chosen = true;
    state = (distance: state.distance, temperature: choice);
    return ref
        .read(storeProvider)
        .saveSetting(temperatureChoiceKey, choice.name);
  }
}

/// Miles or kilometres: the person's choice, or the phone's region.
final distanceUnitProvider = Provider<DistanceUnit>(
  (ref) => switch (ref.watch(unitChoicesProvider).distance) {
    UnitChoice.automatic => distanceUnitFor(ref.watch(phoneRegionProvider)),
    UnitChoice.metric => DistanceUnit.metric,
    UnitChoice.imperial => DistanceUnit.imperial,
  },
);

/// Celsius or Fahrenheit: the person's choice, or the phone's region.
final temperatureUnitProvider = Provider<TemperatureUnit>(
  (ref) => switch (ref.watch(unitChoicesProvider).temperature) {
    TemperatureChoice.automatic => temperatureUnitFor(
      ref.watch(phoneRegionProvider),
    ),
    TemperatureChoice.celsius => TemperatureUnit.celsius,
    TemperatureChoice.fahrenheit => TemperatureUnit.fahrenheit,
  },
);

/// Both units together.
final unitsProvider = Provider<Units>(
  (ref) => (
    distance: ref.watch(distanceUnitProvider),
    temperature: ref.watch(temperatureUnitProvider),
  ),
);

/// Metres in a foot.
const metresPerFoot = 0.3048;

/// "m" or "ft", for a field a height is typed in.
String heightUnitName(DistanceUnit unit) =>
    unit == DistanceUnit.imperial ? 'ft' : 'm';

/// [metres] in the unit heights are shown in.
double heightIn(double metres, DistanceUnit unit) =>
    unit == DistanceUnit.imperial ? metres / metresPerFoot : metres;

/// A height typed in [unit], in metres.
double heightToMetres(double value, DistanceUnit unit) =>
    unit == DistanceUnit.imperial ? value * metresPerFoot : value;

/// A number for a text field: at most two decimals, and no trailing zeros,
/// so a limit typed as 70 °F comes back as "70".
String fieldNumber(double value) {
  final text = value.toStringAsFixed(2);
  final short = text.replaceFirst(RegExp(r'\.?0+$'), '');
  return short == '-0' ? '0' : short;
}
