import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/fleet.dart';
import '../app/fleet_radio.dart';
import '../app/text_folding.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../widgets/core_nav_bar.dart';
import '../widgets/notice.dart';

/// A repeater the radio knows about, to pick instead of typing its key.
typedef KnownRepeater = ({String key, String name});

/// The repeaters the current radio has as contacts or has heard, by name,
/// without the ones already on the list.
final fleetKnownRepeatersProvider = Provider.autoDispose<List<KnownRepeater>>((
  ref,
) {
  final radioKey = ref.watch(radioKeyProvider);
  if (radioKey == null) return const [];
  final listed = {
    for (final r in ref.watch(fleetProvider).value ?? const <FleetRepeater>[])
      r.key,
  };
  final found = <String, String>{};
  for (final c in ref.watch(contactsProvider(radioKey)).value ?? const []) {
    if (NodeType.fromByte(c.type) == NodeType.repeater) {
      found[c.publicKey.toLowerCase()] = c.name;
    }
  }
  for (final d in ref.watch(discoveredProvider(radioKey)).value ?? const []) {
    if (NodeType.fromByte(d.type) == NodeType.repeater) {
      found.putIfAbsent(d.publicKey.toLowerCase(), () => d.name);
    }
  }
  return [
    for (final e in found.entries)
      if (!listed.contains(e.key) && parseFleetKey(e.key) != null)
        (key: e.key, name: e.value),
  ]..sort((a, b) => foldText(a.name).compareTo(foldText(b.name)));
});

/// [known] narrowed to those whose name holds [query] or whose key starts
/// with it.
List<KnownRepeater> searchKnownRepeaters(
  List<KnownRepeater> known,
  String query,
) {
  final words = foldText(query);
  if (words.isEmpty) return known;
  final hex = query.replaceAll(RegExp(r'[\s:\-]'), '').toLowerCase();
  return [
    for (final r in known)
      if (foldText(r.name).contains(words) ||
          (hex.isNotEmpty && r.key.startsWith(hex)))
        r,
  ];
}

/// Adds a repeater to the list: picked from the ones the radio knows, or
/// by pasting its public key.
class FleetAddScreen extends ConsumerStatefulWidget {
  const FleetAddScreen({super.key});

  @override
  ConsumerState<FleetAddScreen> createState() => _FleetAddScreenState();
}

class _FleetAddScreenState extends ConsumerState<FleetAddScreen> {
  final _key = TextEditingController();
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _search = TextEditingController();
  FleetAddProblem? _problem;
  bool _adding = false;
  String _query = '';

  @override
  void dispose() {
    _key.dispose();
    _name.dispose();
    _password.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (_adding) return;
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    setState(() {
      _adding = true;
      _problem = null;
    });
    try {
      final key = await ref
          .read(fleetStoreProvider)
          .add(_key.text, name: _name.text);
      var kept = true;
      if (_password.text.isNotEmpty) {
        kept = await ref.read(fleetSecretsProvider).write(key, _password.text);
        ref.invalidate(fleetHasPasswordProvider(key));
      }
      if (!mounted) return;
      if (!kept) showNotice(context, l10n.fleetPasswordNotSaved);
      navigator.pop();
    } on FleetAddProblem catch (problem) {
      if (mounted) setState(() => _problem = problem);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  void _pick(KnownRepeater repeater) => setState(() {
    _key.text = repeater.key;
    _name.text = repeater.name;
    _problem = null;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final known = searchKnownRepeaters(
      ref.watch(fleetKnownRepeatersProvider),
      _query,
    );
    return Scaffold(
      appBar: AppBar(title: Text(l10n.fleetAdd)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: CustomScrollView(
            key: const ValueKey('fleet-add-list'),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                sliver: SliverList.list(
                  children: [
                    TextField(
                      key: const ValueKey('fleet-add-key'),
                      controller: _key,
                      autocorrect: false,
                      enableSuggestions: false,
                      minLines: 1,
                      maxLines: 3,
                      style: const TextStyle(fontFamily: 'monospace'),
                      onChanged: (_) {
                        if (_problem != null) setState(() => _problem = null);
                      },
                      decoration: InputDecoration(
                        labelText: l10n.fleetAddKey,
                        errorMaxLines: 3,
                        errorText: switch (_problem) {
                          null => null,
                          FleetAddProblem.badKey => l10n.fleetAddBadKey,
                          FleetAddProblem.listed => l10n.fleetAddListed,
                          FleetAddProblem.full => l10n.fleetAddFull(fleetMax),
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('fleet-add-name'),
                      controller: _name,
                      maxLength: 40,
                      decoration: InputDecoration(labelText: l10n.fleetAddName),
                    ),
                    TextField(
                      key: const ValueKey('fleet-add-password'),
                      controller: _password,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: l10n.fleetAddPassword,
                        helperText: l10n.fleetAddPasswordNote,
                        helperMaxLines: 3,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FilledButton.icon(
                        key: const ValueKey('fleet-add-save'),
                        icon: const Icon(Icons.add),
                        label: Text(l10n.add),
                        onPressed: _adding ? null : _add,
                      ),
                    ),
                    const Divider(height: 32),
                    Text(
                      l10n.fleetAddKnown,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const ValueKey('fleet-add-search'),
                      controller: _search,
                      autocorrect: false,
                      onChanged: (v) => setState(() => _query = v),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        labelText: l10n.fleetAddSearch,
                      ),
                    ),
                    if (known.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          l10n.fleetAddNoneKnown,
                          textAlign: TextAlign.center,
                        ),
                      ),
                  ],
                ),
              ),
              SliverList.builder(
                itemCount: known.length,
                itemBuilder: (context, i) {
                  final r = known[i];
                  return ListTile(
                    key: ValueKey('fleet-known-${r.key}'),
                    leading: const Icon(Icons.cell_tower),
                    title: Text(r.name),
                    subtitle: Text(
                      r.key.substring(0, 12).toUpperCase(),
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                    selected: parseFleetKey(_key.text) == r.key,
                    onTap: () => _pick(r),
                  );
                },
              ),
              SliverPadding(
                padding: EdgeInsets.only(bottom: roomUnderList(context)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
