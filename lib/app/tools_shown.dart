import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection.dart';

const allToolsSetting = 'tools_show_all';

/// The tools most people use, by tool id. The others wait behind a button
/// at the end of the list, and the search finds them all.
const commonTools = {
  'quick-messages',
  'scheduled',
  'auto-replies',
  'find-channels',
  'filters',
  'map-download',
  'trails',
  'track-log',
  'places',
  'coverage-tools',
  'field-guide',
  'radios',
  'repeater-test',
  'advert-reach',
  'fleet',
  'path-graph',
  'connection',
  'setup-guide',
  'safety',
  'alerts',
  'trip',
  'team-tracking',
  'app-lock',
  'backup',
  'settings',
  'troubleshooting',
  'whats-new',
  'about',
};

/// Whether the tools list shows the rare tools too.
class ShowAllTools extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async =>
      await ref.read(storeProvider).setting(allToolsSetting) == '1';

  Future<void> set(bool on) async {
    final store = ref.read(storeProvider);
    state = AsyncData(on);
    if (on) {
      await store.saveSetting(allToolsSetting, '1');
    } else {
      await store.removeSetting(allToolsSetting);
    }
  }
}

final showAllToolsProvider = AsyncNotifierProvider<ShowAllTools, bool>(
  ShowAllTools.new,
);
