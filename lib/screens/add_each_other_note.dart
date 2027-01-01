import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/add_each_other.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../l10n/l10n.dart';

/// Says on top of a direct chat that messages only arrive once both have
/// added each other. Gone for good when they have written, as [heard] tells,
/// or when it is closed.
class AddEachOtherNote extends ConsumerStatefulWidget {
  const AddEachOtherNote({
    required this.radioKey,
    required this.publicKey,
    required this.name,
    required this.heard,
    super.key,
  });

  final String radioKey;
  final String publicKey;
  final String name;
  final bool heard;

  @override
  ConsumerState<AddEachOtherNote> createState() => _AddEachOtherNoteState();
}

class _AddEachOtherNoteState extends ConsumerState<AddEachOtherNote> {
  bool _ended = false;

  void _end() {
    if (_ended || ref.read(coverModeProvider)) return;
    _ended = true;
    unawaited(
      endAddEachOther(
        ref.read(storeProvider),
        widget.radioKey,
        widget.publicKey,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final done = ref.watch(addEachOtherDoneProvider(widget.radioKey)).value;
    if (done == null || done.contains(widget.publicKey) || _ended) {
      return const SizedBox.shrink();
    }
    if (widget.heard) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _end();
      });
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Material(
        key: const ValueKey('add-each-other'),
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 4, 4),
          child: Row(
            children: [
              const ExcludeSemantics(child: Icon(Icons.info_outline, size: 20)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.l10n.directMessagesOnlyArriveIfHas(widget.name),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              IconButton(
                key: const ValueKey('add-each-other-close'),
                tooltip: context.l10n.close,
                icon: const Icon(Icons.close),
                onPressed: () => setState(_end),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
