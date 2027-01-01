import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/area_messages.dart' show areaOfferedProvider;
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/demo_mode.dart';
import '../app/whats_new.dart';
import '../l10n/l10n.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/core_widgets.dart';
import 'about_screen.dart';
import 'background_layer.dart';
import 'radio_settings_screen.dart';
import 'setting_catalog.dart';
import 'updates_screen.dart';
import 'whats_new_screen.dart';

/// The ids of what no settings page may show now: everything the cover
/// hides on the Tools page, while it is up, and what the demo leaves out.
/// All of them go by this.
final hiddenSettingsProvider = Provider.autoDispose<Set<String>>(
  (ref) => {
    if (ref.watch(coverModeProvider)) ...{
      ...coverHiddenTools,
      // Says which area the person asks about.
      'missed-posts',
    },
    if (ref.watch(demoModeProvider)) ...demoHiddenSettings,
  },
);

/// [rows] of the long page without those in [hidden]. A row says which
/// setting it is in its key, after the first dash: "settings-backup".
List<Widget> withoutHidden(Set<String> hidden, List<Widget> rows) => [
  for (final row in rows)
    if (row.key case ValueKey(:final String value)
        when hidden.contains(value.substring(value.indexOf('-') + 1)))
      ...const <Widget>[]
    else
      row,
];

/// The settings that can be used now: not those for firmware the radio
/// doesn't have, or that would give the person away under the cover.
final usableSettingsProvider = Provider.autoDispose<List<SettingEntry>>((ref) {
  final firmware = ref.watch(
    connectionProvider.select(
      (c) => c is Connected ? c.radio.device.firmwareVersionCode : null,
    ),
  );
  final areaLimits = ref.watch(areaOfferedProvider);
  final hidden = ref.watch(hiddenSettingsProvider);
  return [
    for (final s in allSettings)
      if ((s.minFirmware == null || (firmware ?? 0) >= s.minFirmware!) &&
          (areaLimits || !s.needsAreaLimits) &&
          !hidden.contains(s.id))
        s,
  ];
});

/// A short list of groups, a search that finds single settings, and the way
/// to every setting on one long page.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final settings = ref.watch(usableSettingsProvider);
    final found = _query.isEmpty
        ? const <SettingEntry>[]
        : [
            for (final s in settings)
              if (s.matches(l10n, _query)) s,
          ];
    return BackgroundLayer(
      scene: BackdropScene.more,
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.setgTitle)),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: EdgeInsets.only(bottom: roomUnderList(context)),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: TextField(
                    key: const ValueKey('settings-search'),
                    controller: _search,
                    onChanged: (v) =>
                        setState(() => _query = v.trim().toLowerCase()),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      labelText: l10n.setgSearch,
                    ),
                  ),
                ),
                if (_query.isNotEmpty) ...[
                  if (found.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(l10n.setgNone, textAlign: TextAlign.center),
                    ),
                  for (final s in found) SettingRow(s, showGroup: true),
                ] else ...[
                  const AppUpdateNote(),
                  for (final group in SettingGroup.values)
                    // The cover can leave a group with nothing in it.
                    if (settings.any((s) => s.group == group))
                      ActionRow(
                        key: ValueKey('settings-group-${group.name}'),
                        icon: group.icon,
                        title: group.title(l10n),
                        // What is in it, so nobody has to guess.
                        note: [
                          for (final s
                              in settings
                                  .where((s) => s.group == group)
                                  .take(3))
                            s.title(l10n),
                        ].join(', '),
                        onTap: () => _open(SettingGroupScreen(group)),
                      ),
                  const SizedBox(height: Gap.md),
                  const _NewsRow(),
                  ActionRow(
                    key: const ValueKey('settings-about'),
                    icon: Icons.info_outline,
                    title: l10n.aboutThisApp,
                    onTap: () => _open(const AboutScreen()),
                  ),
                  ActionRow(
                    key: const ValueKey('settings-all'),
                    icon: Icons.list,
                    title: l10n.setgAll,
                    note: l10n.setgAllNote,
                    onTap: () => _open(const RadioSettingsScreen()),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What's new, with a mark until it has been read after an update.
class _NewsRow extends ConsumerWidget {
  const _NewsRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final unread = ref.watch(newsUnreadProvider).value ?? false;
    return ActionRow(
      key: const ValueKey('settings-news'),
      icon: Icons.auto_awesome_outlined,
      title: l10n.newsTitle,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (unread) const UnreadDot(),
          const Icon(Icons.chevron_right_rounded),
        ],
      ),
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const WhatsNewScreen())),
    );
  }
}

/// The mark for news that hasn't been read. Screen readers say so too.
class UnreadDot extends StatelessWidget {
  const UnreadDot({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.l10n.filterUnread,
    child: Container(
      key: const ValueKey('news-unread'),
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Theme.of(context).colorScheme.primary,
      ),
    ),
  );
}

/// The settings of one group.
class SettingGroupScreen extends ConsumerWidget {
  const SettingGroupScreen(this.group, {super.key});

  final SettingGroup group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = [
      for (final s in ref.watch(usableSettingsProvider))
        if (s.group == group) s,
    ];
    return BackgroundLayer(
      scene: BackdropScene.more,
      child: Scaffold(
        appBar: AppBar(title: Text(group.title(context.l10n))),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView.builder(
              padding: EdgeInsets.only(top: 8, bottom: roomUnderList(context)),
              itemCount: settings.length,
              itemBuilder: (_, i) => SettingRow(settings[i]),
            ),
          ),
        ),
      ),
    );
  }
}

/// One setting in a group or among what the search found.
class SettingRow extends ConsumerWidget {
  const SettingRow(this.setting, {super.key, this.showGroup = false});

  final SettingEntry setting;

  /// Whether to name the group it is in, where that isn't clear.
  final bool showGroup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final connected = ref.watch(
      connectionProvider.select((c) => c is Connected),
    );
    final enabled = connected || !setting.needsRadio;
    final note = !enabled
        ? l10n.connectARadioToUseThis
        : setting.subtitle?.call(l10n) ??
              (showGroup ? setting.group.title(l10n) : null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.lg, 0, Gap.lg, Gap.sm),
      child: CoreTile(
        child:
            setting.tile ??
            ListTile(
              key: ValueKey('setting-${setting.id}'),
              enabled: enabled,
              leading: Icon(setting.icon),
              title: Text(setting.title(l10n)),
              subtitle: note == null ? null : Text(note),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setting.open(context),
            ),
      ),
    );
  }
}

/// The end of the long page: everything it doesn't already show, so that
/// "All settings" keeps its word.
class RemainingSettings extends ConsumerWidget {
  const RemainingSettings({super.key, required this.shown});

  /// The settings the page has already.
  final Set<String> shown;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    children: [
      for (final s in ref.watch(usableSettingsProvider))
        // A single row is on a page that has a row of its own here.
        if (!s.isRow && !shown.contains(s.id))
          s.tile ??
              ListTile(
                key: ValueKey('more-${s.id}'),
                enabled:
                    !s.needsRadio || ref.watch(connectionProvider) is Connected,
                leading: Icon(s.icon),
                title: Text(s.title(context.l10n)),
                subtitle: switch (s.subtitle) {
                  final subtitle? => Text(subtitle(context.l10n)),
                  null => null,
                },
                trailing: const Icon(Icons.chevron_right),
                onTap: () => s.open(context),
              ),
    ],
  );
}
