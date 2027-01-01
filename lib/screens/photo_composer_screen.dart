import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart' show NumberFormat;

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/photo_making.dart';
import '../l10n/l10n.dart';
import 'pin_pad.dart';
import '../widgets/light_tap.dart';

/// A photo the person agreed to send.
typedef PhotoToSend = ({Uint8List bytes, bool colour, bool recovery});

/// From this much time on the air, the page suggests a smaller size.
const longPhotoAirtime = Duration(seconds: 10);

/// Picks a photo for the mesh, cuts it, and shows what the others will get
/// and what each size costs. Pops a [PhotoToSend], or null if the person
/// backs out. Nothing is sent from here.
class PhotoComposerScreen extends ConsumerStatefulWidget {
  const PhotoComposerScreen({this.inRegion = false, super.key});

  /// Whether it goes out in a region, which makes each packet a little
  /// longer.
  final bool inRegion;

  @override
  ConsumerState<PhotoComposerScreen> createState() =>
      _PhotoComposerScreenState();
}

class _PhotoComposerScreenState extends ConsumerState<PhotoComposerScreen> {
  img.Image? _photo;
  Map<PhotoLook, MadePhoto> _made = const {};
  PhotoLook _look = PhotoLook.medium;
  PhotoShape _shape = PhotoShape.whole;
  double _slide = 0.5;
  bool _recovery = true;
  bool _busy = false;
  String? _problem;

  /// Counts the tries, so an older one that ends late is dropped.
  int _turn = 0;

  Future<void> _pick({required bool camera}) async {
    final l10n = context.l10n;
    final turn = ++_turn;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final bytes = await ref.read(photoPickerProvider)(camera: camera);
      if (!mounted || turn != _turn || bytes == null) return;
      final photo = await ref.read(photoOpenerProvider)(bytes);
      if (!mounted || turn != _turn) return;
      if (photo == null) {
        setState(() => _problem = l10n.photoNotImage);
        return;
      }
      _photo = photo;
      _slide = 0.5;
      await _make();
    } on Object {
      // The camera is off limits, or the file went away.
      if (mounted) {
        setState(
          () => _problem = camera ? l10n.cphotoNoCamera : l10n.photoNotImage,
        );
      }
    } finally {
      if (mounted && turn == _turn) setState(() => _busy = false);
    }
  }

  /// Makes the photo again after the cut changed.
  Future<void> _remake() async {
    if (_photo == null) return;
    final turn = ++_turn;
    setState(() => _busy = true);
    try {
      await _make();
    } finally {
      if (mounted && turn == _turn) setState(() => _busy = false);
    }
  }

  Future<void> _make() async {
    final turn = _turn;
    final made = await ref.read(photoMakerProvider)(_photo!, _shape, _slide);
    if (!mounted || turn != _turn) return;
    setState(() {
      _made = made;
      if (!made.containsKey(_look)) _look = made.keys.first;
    });
  }

  String _shapeName(AppLocalizations l10n, PhotoShape shape) => switch (shape) {
    PhotoShape.whole => l10n.cphotoShapeWhole,
    PhotoShape.square => l10n.cphotoShapeSquare,
    PhotoShape.wide => l10n.cphotoShapeWide,
    PhotoShape.tall => l10n.cphotoShapeTall,
  };

  /// Whether the cut leaves something out, so there is a part to choose.
  bool get _cuts {
    final photo = _photo;
    if (photo == null) return false;
    final own = photo.width / photo.height;
    final wanted = _shape.ratio ?? own.clamp(0.5, 2.0);
    return (own / wanted - 1).abs() > 0.02;
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(coverModeProvider)) return const CoverGate();
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final radio = switch (ref.watch(connectionProvider)) {
      Connected(:final radio) => radio.self,
      _ => null,
    };
    final chosen = _made[_look];
    PhotoCost? cost(MadePhoto photo) => radio == null
        ? null
        : photoCost(photo, radio, recovery: _recovery, region: widget.inRegion);
    final chosenCost = chosen == null ? null : cost(chosen);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.cphotoTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l10n.cphotoIntro),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                key: const ValueKey('photo-gallery'),
                onPressed: _busy ? null : () => _pick(camera: false),
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(l10n.nodeLookPhoto),
              ),
              if (ref.watch(photoCameraProvider))
                FilledButton.tonalIcon(
                  key: const ValueKey('photo-camera'),
                  onPressed: _busy ? null : () => _pick(camera: true),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: Text(l10n.cphotoTake),
                ),
            ],
          ),
          if (_problem case final problem?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                problem,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (_busy)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(
                semanticsLabel: l10n.cphotoWorking,
              ),
            ),
          if (chosen != null) ...[
            const SizedBox(height: 16),
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 320,
                    maxHeight: 320,
                  ),
                  child: AspectRatio(
                    aspectRatio: chosen.width / chosen.height,
                    child: Image.memory(
                      chosen.preview,
                      key: const ValueKey('photo-preview'),
                      fit: BoxFit.fill, // The box has its shape already.
                      filterQuality: FilterQuality.medium,
                      gaplessPlayback: true,
                      semanticLabel: l10n.photo,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              l10n.cphotoPreview,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Text(l10n.cphotoShape, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final shape in PhotoShape.values)
                  ChoiceChip(
                    label: Text(_shapeName(l10n, shape)),
                    selected: _shape == shape,
                    onSelected: ticked((_) {
                      setState(() => _shape = shape);
                      unawaited(_remake());
                    }),
                  ),
              ],
            ),
            if (_cuts) ...[
              const SizedBox(height: 8),
              ExcludeSemantics(child: Text(l10n.cphotoSlide)),
              Slider(
                key: const ValueKey('photo-slide'),
                value: _slide,
                divisions: 10,
                semanticFormatterCallback: (v) =>
                    '${l10n.cphotoSlide} ${(v * 100).round()}%',
                onChanged: (v) => setState(() => _slide = v),
                onChangeEnd: (_) => _remake(),
              ),
            ],
            const SizedBox(height: 16),
            Text(l10n.cphotoSize, style: theme.textTheme.titleMedium),
            RadioGroup<PhotoLook>(
              groupValue: _look,
              onChanged: (look) => setState(() => _look = look ?? _look),
              child: Column(
                children: [
                  for (final photo in _made.values)
                    _LookTile(photo: photo, cost: cost(photo)),
                ],
              ),
            ),
            if (_look != PhotoLook.grey)
              SwitchListTile(
                key: const ValueKey('photo-recovery'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.cphotoRecovery),
                subtitle: Text(l10n.cphotoRecoveryNote),
                value: _recovery,
                onChanged: (on) => setState(() => _recovery = on),
              ),
            const SizedBox(height: 8),
            if (chosenCost == null)
              Text(l10n.connectToTheRadioFirst)
            else ...[
              Text(l10n.sendPhotoBody(chosenCost.bytes, chosenCost.packets)),
              if (chosenCost.airtime == Duration.zero)
                _Warning(l10n.cphotoNoAirtime)
              else if (chosenCost.airtime >= longPhotoAirtime)
                _Warning(l10n.cphotoLong),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const ValueKey('photo-send'),
              onPressed: _busy || chosenCost == null
                  ? null
                  : () => Navigator.pop<PhotoToSend>(context, (
                      bytes: chosen.bytes,
                      colour: chosen.look != PhotoLook.grey,
                      recovery: _recovery,
                    )),
              icon: const Icon(Icons.send),
              label: Text(l10n.send),
            ),
            const SizedBox(height: 16),
          ],
        ],
      ),
    );
  }
}

/// One size on offer, with its packets and time on the air.
class _LookTile extends StatelessWidget {
  const _LookTile({required this.photo, required this.cost});

  final MadePhoto photo;

  /// Null with no radio connected.
  final PhotoCost? cost;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final pixels = l10n.cphotoPixels(photo.width, photo.height);
    final price = switch (cost) {
      null => null,
      (:final packets, bytes: _, :final airtime)
          when airtime == Duration.zero =>
        l10n.cphotoPackets(packets),
      (:final packets, bytes: _, :final airtime) =>
        '${l10n.cphotoPackets(packets)} ${l10n.cphotoAirtime(NumberFormat.decimalPatternDigits(locale: l10n.localeName, decimalDigits: 1).format(airtime.inMilliseconds / 1000))}',
    };
    return RadioListTile<PhotoLook>(
      key: ValueKey('photo-look-${photo.look.name}'),
      contentPadding: EdgeInsets.zero,
      value: photo.look,
      title: Text(switch (photo.look) {
        PhotoLook.small => l10n.cphotoSmall,
        PhotoLook.medium => l10n.cphotoMedium,
        PhotoLook.large => l10n.cphotoLarge,
        PhotoLook.grey => l10n.cphotoGrey,
      }),
      subtitle: Text([pixels, ?price].join(' ')),
    );
  }
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      children: [
        Icon(
          Icons.warning_amber_outlined,
          color: Theme.of(context).colorScheme.error,
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}
