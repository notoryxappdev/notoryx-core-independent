import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../presets/area_presets_provider.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'safety.dart';

/// Settings keys in the store.
const _doneSetting = 'getting_started_done';
const _hiddenSetting = 'getting_started_hidden';

/// The steps of the Get started list, in the order shown. The names are
/// saved, so never change one.
enum StartStep { connect, area, profile, channel, message, safety, tools }

/// What the person has done from the Get started list, and whether they
/// hid it.
typedef GettingStarted = ({Set<StartStep> done, bool hidden});

/// Steps ticked before, and whether the list is hidden. A step is ticked
/// when [startStepsSeenProvider] sees that it really happened, and stays
/// ticked from then on.
final gettingStartedProvider =
    AsyncNotifierProvider<GettingStartedController, GettingStarted>(
      GettingStartedController.new,
    );

class GettingStartedController extends AsyncNotifier<GettingStarted> {
  @override
  Future<GettingStarted> build() async {
    final store = ref.read(storeProvider);
    final done = parseStartSteps(await store.setting(_doneSetting));
    final hidden = await store.setting(_hiddenSetting) == '1';
    return (done: done, hidden: hidden);
  }

  /// Ticks [step].
  Future<void> markDone(StartStep step) => markAllDone({step});

  /// Ticks [steps].
  Future<void> markAllDone(Set<StartStep> steps) async {
    // Until the saved ticks are read, there is nothing to add to.
    await future;
    if (!ref.mounted) return;
    final current = state.requireValue;
    if (current.done.containsAll(steps)) return;
    final done = {...current.done, ...steps};
    state = AsyncData((done: done, hidden: current.hidden));
    await ref
        .read(storeProvider)
        .saveSetting(_doneSetting, done.map((s) => s.name).join(','));
  }

  /// Hides the list for good (it can be brought back from All tools).
  Future<void> setHidden(bool hidden) async {
    final current = state.value ?? (done: <StartStep>{}, hidden: false);
    final store = ref.read(storeProvider);
    if (hidden) {
      await store.saveSetting(_hiddenSetting, '1');
    } else {
      await store.removeSetting(_hiddenSetting);
    }
    if (ref.mounted) state = AsyncData((done: current.done, hidden: hidden));
  }
}

/// Reads a stored list such as "area,safety"; unknown names are skipped.
Set<StartStep> parseStartSteps(String? stored) {
  if (stored == null || stored.isEmpty) return <StartStep>{};
  final byName = {for (final s in StartStep.values) s.name: s};
  return {for (final name in stored.split(',')) ?byName[name.trim()]};
}

/// Whether [name] is one a person gave the radio. A new radio goes by the
/// start of its own key.
bool isChosenName(String name, String radioKey) {
  final text = name.trim().toLowerCase();
  return text.isNotEmpty &&
      !(text.length >= 4 && radioKey.toLowerCase().startsWith(text));
}

/// Whether a radio has sent a chat message.
final _hasSentProvider = StreamProvider.autoDispose.family<bool, String>(
  (ref, radioKey) => uncovered(
    ref,
    false,
    () => ref.watch(storeProvider).watchHasSent(radioKey),
  ),
);

/// The steps that can be seen to be done right now, from what the app and
/// the radio really hold. Opening a page is not enough.
final startStepsSeenProvider = Provider.autoDispose<Set<StartStep>>((ref) {
  final radios = ref.watch(savedRadiosProvider).value ?? const [];
  final state = ref.watch(connectionProvider);
  final key = ref.watch(radioKeyProvider);
  final area = ref.watch(activeAreaProvider);
  final settings = ref.watch(radioSettingsProvider);
  final channels = key == null || key.isEmpty
      ? null
      : ref.watch(channelsProvider(key)).value;
  return {
    if (radios.isNotEmpty || state is Connected) StartStep.connect,
    if (area != null && settings != null && area.changesFrom(settings).isEmpty)
      StartStep.area,
    if (state case Connected(:final radio)
        when isChosenName(radio.self.name, radio.key))
      StartStep.profile,
    if (channels?.any((c) => c.name.isNotEmpty && c.name != 'Public') ?? false)
      StartStep.channel,
    if (key != null &&
        key.isNotEmpty &&
        (ref.watch(_hasSentProvider(key)).value ?? false))
      StartStep.message,
    if (ref.watch(safetyProvider).value?.recipients.isNotEmpty ?? false)
      StartStep.safety,
  };
});

/// Every step that is done: the ones ticked before and the ones seen now.
final startStepsDoneProvider = Provider.autoDispose<Set<StartStep>>((ref) {
  final ticked =
      ref.watch(gettingStartedProvider).value?.done ?? const <StartStep>{};
  return {...ticked, ...ref.watch(startStepsSeenProvider)};
});
