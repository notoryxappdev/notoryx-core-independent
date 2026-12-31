/// What the connected radio's firmware can do, going by what the radio
/// itself says. Asking costs no airtime: it all goes over the cable,
/// Bluetooth or Wi-Fi.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'connection.dart';
import 'fhss.dart';

/// Something only some radios can do.
enum RadioFeature {
  stats,
  autoAdd,
  repeat,
  pathIdSize,
  gps,
  commandLine,
  areaMessages,
  hopping;

  String label(AppLocalizations l10n) => switch (this) {
    stats => l10n.diagFeatStats,
    autoAdd => l10n.diagFeatAutoAdd,
    repeat => l10n.repeatForOthers,
    pathIdSize => l10n.pathIdSize,
    gps => l10n.radioGps,
    commandLine => l10n.commandLine,
    areaMessages => l10n.areaMessages,
    hopping => l10n.fhssTitle,
  };
}

/// Not answering is never taken for a no.
enum FeatureSupport { supported, unsupported, unknown }

/// The first protocol level whose device details say each of these, and
/// the first with a command line.
const _repeatLevel = 9, _pathLevel = 10, _commandLevel = 14;

/// Asks [sync]'s radio about each feature.
Future<Map<RadioFeature, FeatureSupport>> askRadioFeatures(
  MeshSync sync,
) async {
  final device = sync.radio?.device;
  final level = device?.firmwareVersionCode ?? 0;

  /// In the details the radio already gave: there, too old to have it, or
  /// left out without saying why.
  FeatureSupport told(Object? value, int since) => value != null
      ? FeatureSupport.supported
      : level > 0 && level < since
      ? FeatureSupport.unsupported
      : FeatureSupport.unknown;

  Future<(FeatureSupport, T?)> ask<T extends ReplyFrame>(
    RadioCommand command,
  ) async {
    try {
      return (FeatureSupport.supported, await sync.session.request<T>(command));
    } on RadioRejected catch (e) {
      return (
        e.code == RadioErrorCode.unsupportedCommand
            ? FeatureSupport.unsupported
            : FeatureSupport.unknown,
        null,
      );
    } on RadioFeatureDisabled {
      return (FeatureSupport.unsupported, null);
    } on RadioRequestException {
      return (FeatureSupport.unknown, null);
    }
  }

  // One after the other: the radio takes one command at a time.
  final stats = (await ask<RadioStats>(const GetRadioStats())).$1;
  final autoAdd = (await ask<AutoAddConfigReply>(const GetAutoAddConfig())).$1;
  final (_, board) = await ask<CustomSettings>(const GetCustomSettings());
  final area = await sync.areaSupport();
  var command = level == 0
      ? FeatureSupport.unknown
      : level < _commandLevel
      ? FeatureSupport.unsupported
      : FeatureSupport.unknown;
  var hopping = command;
  if (level >= _commandLevel) {
    final (can, reply) = await ask<CliReply>(
      const RunCliCommand(FhssPlan.getCommand),
    );
    command = can;
    hopping = switch (reply) {
      null => can,
      // Firmware without hopping answers something else.
      final r when FhssStatus.tryParse(r.text) != null =>
        FeatureSupport.supported,
      _ => FeatureSupport.unsupported,
    };
  }
  return {
    RadioFeature.stats: stats,
    RadioFeature.autoAdd: autoAdd,
    RadioFeature.repeat: told(device?.clientRepeat, _repeatLevel),
    RadioFeature.pathIdSize: told(device?.pathHashBytes, _pathLevel),
    RadioFeature.gps: switch (board) {
      null => FeatureSupport.unknown,
      final b when b.values.containsKey('gps') => FeatureSupport.supported,
      _ => FeatureSupport.unsupported,
    },
    RadioFeature.commandLine: command,
    RadioFeature.areaMessages: switch (area) {
      AreaSupport.supported => FeatureSupport.supported,
      AreaSupport.unsupported => FeatureSupport.unsupported,
      AreaSupport.unknown => FeatureSupport.unknown,
    },
    RadioFeature.hopping: hopping,
  };
}

/// The connected radio's features. Null with no radio.
final radioFeaturesProvider =
    FutureProvider.autoDispose<Map<RadioFeature, FeatureSupport>?>((ref) {
      // Changing a setting makes a new state for the same connection, which
      // is no reason to ask everything again.
      final sync = ref.watch(
        connectionProvider.select((c) => c is Connected ? c.sync : null),
      );
      return sync == null ? null : askRadioFeatures(sync);
    });
