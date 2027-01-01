import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/connection.dart';
import '../app/gifs.dart' show previewText;
import '../app/place_post.dart' show helpInPlace;
import '../app/shared_places.dart';
import '../app/time_ago.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import 'chats_tab.dart' show openThread;
import 'coordinates_view.dart';
import 'places_screen.dart' show saveSharedPlace;

/// The places shared in chats, each with a thin line along where it was
/// before. Draws nothing while the layer is turned off. Goes in a
/// [FlutterMap]'s children.
class SharedPlacesLayer extends ConsumerStatefulWidget {
  const SharedPlacesLayer({required this.radioKey, super.key});

  final String radioKey;

  @override
  ConsumerState<SharedPlacesLayer> createState() => _SharedPlacesLayerState();
}

class _SharedPlacesLayerState extends ConsumerState<SharedPlacesLayer> {
  @override
  void initState() {
    super.initState();
    // Once per visit is enough: it only keeps an old list short.
    tidyPlacesGone(
      ref.read(databaseProvider),
      ref.read(storeProvider),
      widget.radioKey,
    ).ignore();
  }

  @override
  Widget build(BuildContext context) {
    if (!(ref.watch(sharedPlacesLayerProvider).value ?? true)) {
      return const SizedBox.shrink();
    }
    final places = ref.watch(sharedPlacesProvider(widget.radioKey));
    if (places.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      children: [
        PolylineLayer(
          polylines: [
            for (final p in places)
              if (p.trail.isNotEmpty)
                Polyline(
                  points: [...p.trail, p.at],
                  strokeWidth: 2,
                  color: scheme.secondary.withValues(alpha: 0.7),
                  pattern: StrokePattern.dotted(),
                ),
          ],
        ),
        MarkerLayer(
          markers: [
            for (final p in places.reversed)
              Marker(
                key: ValueKey('shared-place-${p.message.id}'),
                point: p.at,
                width: 48,
                height: 48,
                alignment: Alignment.topCenter,
                child: _Pin(
                  icon: Icons.pin_drop,
                  colour: scheme.secondary,
                  label: p.name.isEmpty ? context.l10n.gmapPlace : p.name,
                  onTap: () => showSharedPlace(context, p),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Where people who called for help said they are. Always drawn: no layer
/// and no filter turns it off. Goes in a [FlutterMap]'s children.
class HelpCallsLayer extends ConsumerWidget {
  const HelpCallsLayer({required this.radioKey, super.key});

  final String radioKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final calls = [
      for (final (:message, :placed) in ref.watch(helpCallsProvider(radioKey)))
        if (placed != null)
          if (helpPosition(placed) case final at?)
            (message: message, placed: placed, at: at),
    ];
    if (calls.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return MarkerLayer(
      markers: [
        for (final c in calls.reversed)
          Marker(
            key: ValueKey('help-call-${c.message.id}'),
            point: c.at,
            width: 56,
            height: 56,
            alignment: Alignment.topCenter,
            child: _Pin(
              icon: Icons.sos,
              colour: scheme.error,
              filled: scheme.onError,
              label: l10n.gmapHelpFrom(
                _senderOf(l10n, c.message, _titlesOf(ref, radioKey)),
              ),
              onTap: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (_) =>
                    _HelpCard(message: c.message, placed: c.placed, at: c.at),
              ),
            ),
          ),
      ],
    );
  }
}

class _Pin extends StatelessWidget {
  const _Pin({
    required this.icon,
    required this.colour,
    required this.label,
    required this.onTap,
    this.filled,
  });

  final IconData icon;
  final Color colour;

  /// The icon's own colour on a disc of [colour]; null for no disc.
  final Color? filled;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: filled == null
            ? Icon(
                icon,
                size: 36,
                color: colour,
                shadows: const [
                  Shadow(color: Color(0x88000000), blurRadius: 4),
                ],
              )
            : DecoratedBox(
                decoration: BoxDecoration(
                  color: colour,
                  shape: BoxShape.circle,
                  border: Border.all(color: filled!, width: 2),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(icon, size: 28, color: filled),
                ),
              ),
      ),
    ),
  );
}

/// The names of a radio's chats.
Map<String, String> _titlesOf(WidgetRef ref, String radioKey) => {
  for (final c
      in ref.watch(contactsProvider(radioKey)).value ?? const <Contact>[])
    Threads.direct(c.publicKey): c.name,
  for (final c
      in ref.watch(channelsProvider(radioKey)).value ?? const <Channel>[])
    Threads.channel(c.slot): c.name,
};

String _senderOf(
  AppLocalizations l10n,
  Message m,
  Map<String, String> titles,
) => m.outgoing
    ? l10n.youLabel
    : m.senderName ?? titles[m.thread] ?? m.thread.substring(2).cut(8);

extension on String {
  String cut(int most) => length <= most ? this : substring(0, most);
}

/// Shows [place]: who shared it, where and when, and what can be done.
Future<void> showSharedPlace(BuildContext context, SharedPlace place) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PlaceCard(place: place),
    );

class _PlaceCard extends ConsumerWidget {
  const _PlaceCard({required this.place});

  final SharedPlace place;

  Future<void> _off(
    BuildContext context,
    WidgetRef ref, {
    required bool forGood,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final store = ref.read(storeProvider);
    Navigator.pop(context);
    await takeSharedPlaceOff(store, place, forGood: forGood);
    messenger.showSnackBar(
      SnackBar(
        content: Text(forGood ? l10n.gmapRemoved : l10n.gmapHidden),
        action: SnackBarAction(
          label: l10n.undo,
          onPressed: () => putSharedPlaceBack(store, place),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final name = place.name.isEmpty ? l10n.gmapPlace : place.name;
    return _Card(
      title: name,
      message: place.message,
      at: place.at,
      text: helpInPlace(place.message.body),
      actions: [
        ListTile(
          key: const Key('shared-place-save'),
          leading: const Icon(Icons.add_location_alt_outlined),
          title: Text(l10n.placesSaveAsWaypoint),
          onTap: () {
            final navigator = Navigator.of(context)..pop();
            saveSharedPlace(navigator.context, place.at, name: name);
          },
        ),
        ListTile(
          key: const Key('shared-place-hide'),
          leading: const Icon(Icons.visibility_off_outlined),
          title: Text(l10n.gmapHide),
          onTap: () => _off(context, ref, forGood: false),
        ),
        ListTile(
          key: const Key('shared-place-remove'),
          leading: const Icon(Icons.delete_outline),
          title: Text(l10n.gmapRemove),
          onTap: () => _off(context, ref, forGood: true),
        ),
      ],
    );
  }
}

class _HelpCard extends ConsumerWidget {
  const _HelpCard({
    required this.message,
    required this.placed,
    required this.at,
  });

  final Message message;

  /// The call that gave the position, [message] or an earlier one.
  final Message placed;
  final LatLng at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return _Card(
      title: l10n.gmapHelpFrom(
        _senderOf(l10n, message, _titlesOf(ref, message.radioKey)),
      ),
      message: message,
      at: at,
      text: previewText(message.body),
      placedAt: placed.id == message.id ? null : placed.storedAt,
    );
  }
}

/// What a message with a position says, with a way to its chat.
class _Card extends ConsumerWidget {
  const _Card({
    required this.title,
    required this.message,
    required this.at,
    this.text,
    this.placedAt,
    this.actions = const [],
  });

  final String title;
  final Message message;
  final LatLng at;
  final String? text;

  /// When the position was given, if not with [message].
  final int? placedAt;
  final List<Widget> actions;

  /// Whether the sender's name is proven: always in a direct chat, by a
  /// signature on a channel. Null when a signature is there and wrong.
  static bool? _proven(Message m) => m.outgoing || m.kind == MessageKind.direct
      ? true
      : m.signer == null
      ? false
      : m.signatureValid == true
      ? true
      : null;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final titles = _titlesOf(ref, message.radioKey);
    final chat = titles[message.thread] ?? '';
    final theme = Theme.of(context);
    final ago = timeAgo(message.storedAt ~/ 1000, DateTime.now(), l10n);
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(title, style: theme.textTheme.titleLarge),
                  ),
                  if (text case final text?) ...[
                    const SizedBox(height: 4),
                    Text(text),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    '${l10n.gmapSharedBy(_senderOf(l10n, message, titles), chat)}'
                    ' · $ago',
                  ),
                  switch (_proven(message)) {
                    true => const SizedBox.shrink(),
                    false => Text(
                      l10n.gmapNotProven,
                      style: theme.textTheme.bodySmall,
                    ),
                    null => Text(
                      l10n.signatureBad,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  },
                  const SizedBox(height: 4),
                  PositionLine(at, selectable: true),
                  if (placedAt case final given?)
                    Text(
                      l10n.followLastFix(
                        timeAgo(given ~/ 1000, DateTime.now(), l10n),
                      ),
                    ),
                ],
              ),
            ),
            ListTile(
              key: const Key('shared-place-chat'),
              leading: const Icon(Icons.chat_bubble_outline),
              title: Text(l10n.gmapOpenChat),
              onTap: () {
                final navigator = Navigator.of(context)..pop();
                openThread(
                  navigator.context,
                  thread: message.thread,
                  title: chat,
                  isChannel: message.kind == MessageKind.channel,
                );
              },
            ),
            ListTile(
              key: const Key('shared-place-copy'),
              leading: const Icon(Icons.copy),
              title: Text(l10n.copyCoordinates),
              onTap: () {
                final navigator = Navigator.of(context)..pop();
                showCoordinatesSheet(navigator.context, at);
              },
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}
