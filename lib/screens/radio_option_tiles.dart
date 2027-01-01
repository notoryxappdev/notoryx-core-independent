import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/distance_text.dart';
import '../app/gps_advert.dart';
import '../app/repeating.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../widgets/choice_tile.dart';

/// Sends settings changes to the radio. True when it took them.
typedef RadioChange = Future<bool> Function(
  List<RadioCommand> commands, {
  String? done,
});

/// [params] as the user chose them, with repeating turned off when the new
/// frequency doesn't allow it. The radio would refuse them otherwise.
Future<SetRadioParams> keepRepeatingIfAllowed(
  MeshSync sync,
  SetRadioParams params,
) async {
  if (params.clientRepeat != true) return params;
  final allowed = await sync.repeatFrequencies();
  if (allowed == null || allowed.allows(params.frequencyMhz)) return params;
  return SetRadioParams(
    frequencyMhz: params.frequencyMhz,
    bandwidthKhz: params.bandwidthKhz,
    spreadingFactor: params.spreadingFactor,
    codingRate: params.codingRate,
    clientRepeat: false,
  );
}

String _mhz(double value) => value.toStringAsFixed(3);

/// Whether this radio passes on other people's messages. The firmware only
/// allows it on set frequencies, so turning it on can mean moving there,
/// and turning it off then moves back.
class RepeatForOthersTile extends ConsumerWidget {
  const RepeatForOthersTile({
    required this.radio,
    required this.repeating,
    required this.onChange,
    super.key,
  });

  final ConnectedRadio radio;
  final bool repeating;
  final RadioChange onChange;

  Future<void> _set(BuildContext context, WidgetRef ref, bool on) async {
    final store = ref.read(storeProvider);
    final setting = repeatEarlierSetting(radio.key);
    final self = radio.self;
    if (!on) {
      final restored = context.l10n.repeatOffRestored;
      final earlier = decodeLora(
        await store.setting(setting),
        nowMhz: self.frequencyMhz,
      );
      final done = await onChange([
        earlier ?? loraWith(self, repeat: false),
      ], done: earlier == null ? null : restored);
      if (done) await store.removeSetting(setting);
      return;
    }

    final state = ref.read(connectionProvider);
    if (state is! Connected) return;
    final allowed = await state.sync.repeatFrequencies();
    if (allowed == null || allowed.allows(self.frequencyMhz)) {
      if (await onChange([loraWith(self, repeat: true)])) {
        await store.removeSetting(setting);
      }
      return;
    }
    if (!context.mounted) return;
    final mhz = await showDialog<double>(
      context: context,
      builder: (_) => _RepeatFrequencyDialog(allowed: allowed),
    );
    if (mhz == null) return;
    await store.saveSetting(setting, encodeLora(self, movedToMhz: mhz));
    await onChange([loraWith(self, repeat: true, frequencyMhz: mhz)]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => SwitchListTile(
    key: const ValueKey('settings-repeat-for-others'),
    secondary: const Icon(Icons.repeat),
    title: Text(context.l10n.repeatForOthers),
    subtitle: Text(context.l10n.repeatForOthersDetail),
    value: repeating,
    onChanged: (on) => _set(context, ref, on),
  );
}

class _RepeatFrequencyDialog extends StatelessWidget {
  const _RepeatFrequencyDialog({required this.allowed});

  final RepeatFrequencies allowed;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.repeatFrequencyTitle),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.repeatFrequencyBody),
          const SizedBox(height: 8),
          for (final range in allowed.ranges)
            if (range.highMhz - range.lowMhz < 0.001)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.graphic_eq),
                title: Text('${_mhz(range.lowMhz)} MHz'),
                onTap: () => Navigator.pop(context, range.lowMhz),
              )
            else
              // Picking a spot in a whole band is up to the user.
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.graphic_eq),
                title: Text(
                  context.l10n.repeatRange(
                    _mhz(range.lowMhz),
                    _mhz(range.highMhz),
                  ),
                ),
                subtitle: Text(context.l10n.repeatSetInLora),
              ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
    ],
  );
}

/// How many bytes each repeater adds to a flooded message's path.
class PathIdSizeTile extends StatelessWidget {
  const PathIdSizeTile({
    required this.bytes,
    required this.onChange,
    super.key,
  });

  final int bytes;
  final RadioChange onChange;

  @override
  Widget build(BuildContext context) => ChoiceTile<int>(
    icon: Icons.fingerprint,
    title: context.l10n.pathIdSize,
    detail: context.l10n.pathIdSizeDetail,
    value: bytes,
    choices: {for (var n = 1; n <= 3; n++) n: context.l10n.byteCount(n)},
    onChanged: (n) => onChange([SetPathHashSize(n)]),
  );
}

typedef TelemetryModes = ({int base, int location, int environment});

/// Who gets the radio's battery level, position and sensor readings when
/// they ask for them.
class ReadingsTiles extends StatelessWidget {
  const ReadingsTiles({
    required this.modes,
    required this.onChanged,
    super.key,
  });

  final TelemetryModes modes;
  final ValueChanged<TelemetryModes> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    Widget tile(
      String id,
      IconData icon,
      String label,
      int bits,
      TelemetryModes Function(int bits) change,
    ) => ChoiceTile<TelemetrySharing>(
      key: ValueKey('settings-readings-$id'),
      icon: icon,
      title: label,
      value: TelemetrySharing.fromBits(bits),
      choices: {
        TelemetrySharing.nobody: l10n.readingsNobody,
        TelemetrySharing.chosen: l10n.readingsChosen,
        TelemetrySharing.everyone: l10n.readingsEveryone,
      },
      onChanged: (sharing) => onChanged(change(sharing.value)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Text(
            l10n.readingsDetail,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        tile(
          'battery',
          Icons.battery_std,
          l10n.infoBattery,
          modes.base,
          (v) => (
            base: v,
            location: modes.location,
            environment: modes.environment,
          ),
        ),
        tile(
          'position',
          Icons.place_outlined,
          l10n.position,
          modes.location,
          (v) =>
              (base: modes.base, location: v, environment: modes.environment),
        ),
        tile(
          'sensors',
          Icons.sensors,
          l10n.filterSensors,
          modes.environment,
          (v) => (base: modes.base, location: modes.location, environment: v),
        ),
      ],
    );
  }
}

/// The GPS built into some radios: on or off, and how often it's read.
/// Nothing at all on boards without one.
class RadioGpsTiles extends ConsumerStatefulWidget {
  const RadioGpsTiles({
    required this.radioKey,
    required this.onChange,
    super.key,
  });

  final String radioKey;
  final RadioChange onChange;

  @override
  ConsumerState<RadioGpsTiles> createState() => _RadioGpsTilesState();
}

class _RadioGpsTilesState extends ConsumerState<RadioGpsTiles>
    with AutomaticKeepAliveClientMixin {
  /// Asked for once, not each time it's scrolled back into view.
  @override
  bool get wantKeepAlive => true;

  /// Null while the radio hasn't reported a GPS.
  bool? _on;

  /// Seconds between readings as last set here. The radio doesn't report it.
  int? _interval;

  static const _choices = [0, 60, 300, 900, 1800, 3600];

  String get _setting => gpsIntervalSetting(widget.radioKey);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    final state = ref.read(connectionProvider);
    if (state is! Connected) return;
    final store = ref.read(storeProvider);
    final gps = (await state.sync.customSettings())['gps'];
    final interval = int.tryParse(await store.setting(_setting) ?? '');
    if (!mounted) return;
    setState(() {
      _on = gps == null ? null : gps != '0';
      _interval = _choices.contains(interval) ? interval : null;
    });
  }

  Future<void> _setOn(bool on) async {
    await widget.onChange([SetCustomSetting('gps', on ? '1' : '0')]);
    await _load();
  }

  Future<void> _setInterval(int seconds) async {
    final store = ref.read(storeProvider);
    if (await widget.onChange([SetCustomSetting('gps_interval', '$seconds')])) {
      await store.saveSetting(_setting, '$seconds');
      if (mounted) setState(() => _interval = seconds);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final on = _on;
    if (on == null) return const SizedBox.shrink();
    final l10n = context.l10n;
    return Column(
      children: [
        SwitchListTile(
          key: const ValueKey('settings-radio-gps'),
          secondary: const Icon(Icons.satellite_alt),
          title: Text(l10n.radioGps),
          subtitle: Text(l10n.radioGpsDetail),
          value: on,
          onChanged: _setOn,
        ),
        if (on)
          ChoiceTile<int>(
            key: const ValueKey('settings-radio-gps-every'),
            indent: true,
            title: l10n.radioGpsEvery,
            detail: _interval == null
                ? l10n.radioGpsUnknown
                : l10n.radioGpsAsSet,
            value: _interval,
            choices: {
              for (final seconds in _choices)
                seconds: seconds == 0
                    ? l10n.radioGpsAlways
                    : l10n.everyMinutes(seconds ~/ 60),
            },
            onChanged: _setInterval,
          ),
        if (on && !ref.watch(coverModeProvider))
          _GpsAdvertTile(radioKey: widget.radioKey),
      ],
    );
  }
}

/// Whether the radio tells its neighbours each time its GPS has moved it.
class _GpsAdvertTile extends ConsumerWidget {
  const _GpsAdvertTile({required this.radioKey});

  final String radioKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final connection = ref.watch(connectionProvider);
    final shares =
        connection is Connected &&
        connection.radio.self.advertLocationPolicy == 1;
    final on = ref.watch(gpsAdvertProvider(radioKey)).value ?? false;
    return SwitchListTile(
      key: const ValueKey('settings-radio-gps-advert'),
      contentPadding: const EdgeInsetsDirectional.only(start: 56, end: 24),
      title: Text(l10n.gautGpsAdvert),
      subtitle: Text(
        shares
            ? l10n.gautGpsAdvertHelp(
                shownAccuracy(
                  gpsAdvertDistance,
                  ref.watch(distanceUnitProvider),
                ),
              )
            : l10n.gautGpsAdvertNeeds,
      ),
      value: on && shares,
      onChanged: shares
          ? (on) => setGpsAdvert(ref.read(storeProvider), radioKey, on: on)
          : null,
    );
  }
}
