import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';

/// Settings keys in the store.
const _doneSetting = 'getting_started_done';
const _hiddenSetting = 'getting_started_hidden';

/// The steps of the Get started list, in the order shown.
enum StartStep { connect, area, profile, channel, safety, tools }

/// What the person has done from the Get started list, and whether they
/// hid it.
typedef GettingStarted = ({Set<StartStep> done, bool hidden});

/// Steps ticked by hand (by opening them from the list). Connecting is
/// ticked by a saved radio instead, see [startStepsDoneProvider].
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
  Future<void> markDone(StartStep step) async {
    final current = state.value ?? (done: <StartStep>{}, hidden: false);
    if (current.done.contains(step)) return;
    final done = {...current.done, step};
    await ref
        .read(storeProvider)
        .saveSetting(_doneSetting, done.map((s) => s.name).join(','));
    if (ref.mounted) state = AsyncData((done: done, hidden: current.hidden));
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

/// Every step that is done: the ticked ones, plus [StartStep.connect] once
/// any radio has been saved.
final startStepsDoneProvider = Provider<Set<StartStep>>((ref) {
  final ticked =
      ref.watch(gettingStartedProvider).value?.done ?? const <StartStep>{};
  final radios = ref.watch(savedRadiosProvider).value ?? const [];
  final connected = ref.watch(connectionProvider) is Connected;
  return {...ticked, if (radios.isNotEmpty || connected) StartStep.connect};
});
