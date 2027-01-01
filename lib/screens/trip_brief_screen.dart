import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../widgets/share_button.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/field_log.dart';
import '../app/safety.dart';
import '../data/data.dart';
import '../radio/radio.dart';
import '../l10n/l10n.dart';
import 'pin_pad.dart';
import '../app/demo_mode.dart';
import 'demo_gate.dart';

/// Writes down where you're going and sends it to your main chat and trip
/// contacts as one message.
class TripBriefScreen extends ConsumerStatefulWidget {
  const TripBriefScreen({super.key});

  @override
  ConsumerState<TripBriefScreen> createState() => _TripBriefScreenState();
}

class _TripBriefScreenState extends ConsumerState<TripBriefScreen> {
  final _where = TextEditingController();
  final _backBy = TextEditingController();
  final _people = TextEditingController();
  final _notes = TextEditingController();
  bool _sending = false;

  TripBrief get _brief => TripBrief(
    where: _where.text,
    backBy: _backBy.text,
    people: _people.text,
    notes: _notes.text,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final raw = await ref.read(storeProvider).setting(tripBriefSetting);
    if (!mounted) return;
    final saved = TripBrief.fromJson(raw);
    setState(() {
      _where.text = saved.where;
      _backBy.text = saved.backBy;
      _people.text = saved.people;
      _notes.text = saved.notes;
    });
  }

  @override
  void dispose() {
    _where.dispose();
    _backBy.dispose();
    _people.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final brief = _brief;
    setState(() => _sending = true);
    try {
      await ref
          .read(storeProvider)
          .saveSetting(tripBriefSetting, brief.toJson());
      final count = await ref
          .read(safetyProvider.notifier)
          .sendTripBrief(brief.text);
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.tripBriefSentTo(count))),
      );
    } on SafetyException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on RadioRequestException {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.theRadioCouldNotSendIt)),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _field(TextEditingController c, String label, String hint) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: c,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(labelText: label, hintText: hint),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (ref.watch(demoModeProvider)) return const DemoGate();
    // This screen would give the cover away, so it asks for the real PIN.
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final brief = _brief;
    final length = brief.byteLength;
    final tooLong = length > maxDirectTextBytes;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.tripBrief)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _field(
            _where,
            context.l10n.tripGoingTo,
            context.l10n.tripGoingToHint,
          ),
          _field(_backBy, context.l10n.tripBackBy, context.l10n.tripBackByHint),
          _field(
            _people,
            context.l10n.tripWhosGoing,
            context.l10n.tripWhosGoingHint,
          ),
          _field(_notes, context.l10n.tripNotes, context.l10n.tripNotesHint),
          if (!brief.isEmpty) ...[
            Text(context.l10n.willSend, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(brief.text),
            const SizedBox(height: 4),
          ],
          Text(
            tooLong
                ? context.l10n.bytesOfMaxTooLong(length, maxDirectTextBytes)
                : context.l10n.bytesOfMax(length, maxDirectTextBytes),
            style: theme.textTheme.bodySmall?.copyWith(
              color: tooLong ? theme.colorScheme.error : null,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            icon: const Icon(Icons.send),
            label: Text(context.l10n.sendToMainChatAndTrip),
            onPressed: brief.isEmpty || tooLong || _sending ? null : _send,
          ),
          const SizedBox(height: 8),
          ShareButton(
            key: const ValueKey('trip-brief-share'),
            onShare: brief.isEmpty
                ? null
                : (_) => shareText(context, ref, brief.text),
          ),
        ],
      ),
    );
  }
}
