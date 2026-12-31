import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/safety.dart';
import '../app/trip.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import '../widgets/backdrop.dart';
import 'background_layer.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

/// The plan of a radio's trip: its name, who is on it, how long someone
/// may be quiet, and how often to check in.
class TripPlanScreen extends ConsumerStatefulWidget {
  const TripPlanScreen({super.key, required this.radioKey});

  final String radioKey;

  @override
  ConsumerState<TripPlanScreen> createState() => _TripPlanScreenState();
}

class _TripPlanScreenState extends ConsumerState<TripPlanScreen> {
  final _name = TextEditingController();
  bool _loaded = false;

  TripController get _trip => ref.read(tripControllerProvider(widget.radioKey));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final plan = await ref.read(tripStoreProvider(widget.radioKey)).plan();
    if (!mounted) return;
    setState(() {
      _name.text = plan.name;
      _loaded = true;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick(List<Contact> choices) async {
    final safety = ref.read(safetyProvider.notifier);
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(context.l10n.addATripContact),
        children: [
          if (choices.isEmpty)
            Padding(
              padding: const EdgeInsets.all(Gap.lg),
              child: Text(context.l10n.noOtherPeopleInYourContacts),
            ),
          for (final c in choices)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, c.publicKey),
              child: Text(c.name),
            ),
        ],
      ),
    );
    if (picked != null) await safety.addTripContact(picked);
  }

  static String _span(AppLocalizations l10n, Duration d) => d.inMinutes < 60
      ? l10n.everyMinutes(d.inMinutes)
      : l10n.everyHours(d.inHours);

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final radioKey = widget.radioKey;
    final safety = ref.watch(safetyProvider).value ?? const SafetyState();
    final plan = ref.watch(tripPlanProvider(radioKey)).value;
    final people =
        (ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[])
            .where((c) => c.type == NodeType.chat.value)
            .toList();
    final names = {for (final c in people) c.publicKey: c.name};
    final full = safety.tripContacts.length >= maxTripContacts;
    return BackgroundLayer(
      scene: BackdropScene.more,
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.tripPlan)),
        body: ListView(
          padding: const EdgeInsets.all(Gap.lg),
          children: [
            TextField(
              key: const ValueKey('trip-name'),
              controller: _name,
              enabled: _loaded,
              maxLength: maxTripNameLength,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: l10n.tripNameLabel,
                hintText: l10n.tripDefaultName,
              ),
              onChanged: _trip.setName,
            ),
            const SizedBox(height: Gap.md),
            Text(l10n.tripContacts, style: theme.textTheme.titleMedium),
            if (safety.tripContacts.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: Gap.xs),
                child: Text(l10n.tripNoRoster),
              ),
            for (final key in safety.tripContacts)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.person_outline_rounded),
                title: Text(names[key] ?? shortTripKey(key)),
                subtitle: names.containsKey(key)
                    ? null
                    : Text(l10n.tripNotOnRadio),
                trailing: IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: l10n.remove,
                  onPressed: () =>
                      ref.read(safetyProvider.notifier).removeTripContact(key),
                ),
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('trip-add-contact'),
                icon: const Icon(Icons.person_add_alt_1_outlined),
                label: Text(l10n.addTripContact),
                onPressed: full
                    ? null
                    : () => _pick([
                        for (final c in people)
                          if (!safety.tripContacts.contains(c.publicKey)) c,
                      ]),
              ),
            ),
            const SizedBox(height: Gap.md),
            DropdownButtonFormField<Duration?>(
              key: ValueKey('trip-quiet-${safety.quietLimit}'),
              initialValue: safety.quietLimit,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: l10n.warnMeIfATripContact,
                helperText: l10n.nothingFromThemACheckIn,
                helperMaxLines: 3,
              ),
              items: [
                DropdownMenuItem(value: null, child: Text(l10n.never)),
                for (final d in quietChoices)
                  DropdownMenuItem(value: d, child: Text(_span(l10n, d))),
              ],
              onChanged: ref.read(safetyProvider.notifier).setQuietLimit,
            ),
            const SizedBox(height: Gap.lg),
            DropdownButtonFormField<Duration?>(
              key: ValueKey('trip-every-${plan?.every}'),
              initialValue: plan?.every,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: l10n.checkInEvery,
                helperText: l10n.tripPlanTimerNote,
                helperMaxLines: 3,
              ),
              items: [
                DropdownMenuItem(value: null, child: Text(l10n.off)),
                for (final d in checkInChoices)
                  DropdownMenuItem(value: d, child: Text(_span(l10n, d))),
              ],
              onChanged: plan == null ? null : _trip.setEvery,
            ),
            const SizedBox(height: Gap.lg),
            Text(l10n.tripPlanPositionNote, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
