/// Where the connected radio is, kept up to date while something watches it.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'mesh_alerts.dart' show updatingFirmwareProvider;
import 'rules.dart';
import 'zone_alerts.dart';

/// How often the radio is asked where it is, while anything needs to know.
/// The question stays between the phone and the radio.
final ownPositionEveryProvider = Provider<Duration>(
  (ref) => const Duration(minutes: 2),
);

/// The connected radio's newest position, or null without a radio or one.
/// A radio only tells it when connecting, so one that moves is asked again
/// while a zone alert or a rule about an area is on.
final ownPositionProvider =
    NotifierProvider<OwnPosition, ({double lat, double lon})?>(OwnPosition.new);

class OwnPosition extends Notifier<({double lat, double lon})?> {
  MeshSync? _sync;

  @override
  ({double lat, double lon})? build() {
    // Only listened to, so that nothing here waits for either to load.
    ref
      ..listen(storedRulesProvider, (_, _) {})
      ..listen(zoneSettingsProvider, (_, _) {});
    final connection = ref.watch(connectionProvider);
    if (connection is! Connected) {
      _sync = null;
      return null;
    }
    final sync = _sync = connection.sync;
    final timer = Timer.periodic(
      ref.watch(ownPositionEveryProvider),
      (_) => unawaited(_ask(sync)),
    );
    ref.onDispose(timer.cancel);
    return MeshSync.positionOf(connection.radio.self);
  }

  bool get _isNeeded {
    final rules = ref.read(storedRulesProvider).value ?? const [];
    if (rules.any((r) => r.on && r.conditions.any((c) => c is AreaCondition))) {
      return true;
    }
    final zones = ref.read(zoneSettingsProvider).value;
    return zones != null &&
        zones.enabled &&
        zones.includeRadio &&
        (zones.zones.isNotEmpty || zones.trail.isNotEmpty);
  }

  Future<void> _ask(MeshSync sync) async {
    if (!_isNeeded || ref.read(updatingFirmwareProvider)) return;
    try {
      final here = await sync.readPosition();
      if (!ref.mounted || !identical(sync, _sync) || here == null) return;
      state = here;
    } on Object {
      // No answer: the last known one stays.
    }
  }
}
