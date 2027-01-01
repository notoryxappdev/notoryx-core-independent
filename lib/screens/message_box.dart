import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show NumberFormat;

import '../app/connection.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/protocol/airtime.dart';
import '../radio/radio.dart';
import 'area_messages_screen.dart' show areaRadiusLabel;

/// Where a message is written. Under it: how long sending takes, and a byte
/// counter once the text gets near what one message can carry.
class MessageBox extends ConsumerWidget {
  const MessageBox({
    super.key,
    required this.controller,
    required this.outgoing,
    required this.onSend,
    required this.enabled,
    required this.isChannel,
    required this.squeezed,
    required this.inArea,
    this.contact,
    this.focusNode,
  });

  final TextEditingController controller;

  /// What was typed, as it goes out.
  final String Function(String typed) outgoing;

  /// Called for Enter, and for the send key of a phone's keyboard.
  final VoidCallback onSend;
  final bool enabled;
  final bool isChannel;

  /// Whether this chat's messages are compressed.
  final bool squeezed;

  /// Whether the limit to the area around the radio shows as on. With the
  /// radio away that message isn't kept to go out later, so the box doesn't
  /// say it is.
  final bool inArea;

  /// Who a direct message goes to, when the radio knows them.
  final Contact? contact;
  final FocusNode? focusNode;

  /// Enter sends, and with Shift it starts a new line. While letters are
  /// being put together, as for Japanese, Enter stays with that.
  KeyEventResult _onKey(KeyEvent event) {
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    final value = controller.value;
    if (!enter || (value.composing.isValid && !value.composing.isCollapsed)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (HardwareKeyboard.instance.isShiftPressed) {
      final at = value.selection.isValid
          ? value.selection
          : TextSelection.collapsed(offset: value.text.length);
      controller.value = TextEditingValue(
        text: value.text.replaceRange(at.start, at.end, '\n'),
        selection: TextSelection.collapsed(offset: at.start + 1),
      );
    } else if (event is KeyDownEvent) {
      onSend();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final radio = ref.watch(
      connectionProvider.select((s) => s is Connected ? s.radio.self : null),
    );
    final hint = !enabled
        ? (ref.watch(radioKeyProvider) ?? '').isEmpty
              ? l10n.mqttNotConnected
              : l10n.addSenderToReply
        : inArea
        ? l10n.areaMessageHint(areaRadiusLabel(ref))
        : radio == null
        ? l10n.goesOutWhenBack
        : l10n.message;
    final max = isChannel
        // The circle around the radio takes some of the room.
        ? MeshSync.channelTextRoom(ref.watch(radioNameProvider) ?? '') -
              (inArea ? areaTextCost(1) : 0)
        : maxDirectTextBytes;
    return ValueListenableBuilder(
      valueListenable: controller,
      builder: (context, value, _) {
        final text = outgoing(value.text.trim());
        final plain = utf8.encode(text).length;
        final sent = squeezed ? utf8.encode(smazWrap(text)).length : plain;
        // Compression makes room on a channel only.
        final used = isChannel ? sent : plain;
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          includeSemantics: false,
          onKeyEvent: (_, event) => _onKey(event),
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            // Gives phones a send key, and the text still wraps.
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.send,
            enabled: enabled,
            textCapitalization: TextCapitalization.sentences,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(
              hintText: hint,
              hintMaxLines: 2,
              helperText: text.isEmpty || radio == null
                  ? null
                  : _sendingTime(l10n, radio, sent),
              helperMaxLines: 2,
              counterText: used > max * 3 ~/ 4 ? '$used/$max' : null,
              counterStyle: used > max
                  ? TextStyle(color: Theme.of(context).colorScheme.error)
                  : null,
            ),
            // The box keeps the keyboard, for the next message.
            onEditingComplete: () {},
            onSubmitted: (_) => onSend(),
          ),
        );
      },
    );
  }

  /// How long [radio] needs to send [bytes] of text, in words. Null when its
  /// settings make no sense.
  String? _sendingTime(AppLocalizations l10n, SelfInfo radio, int bytes) {
    final route = contact?.outPathLength ?? pathUnknown;
    final time = loraAirtime(
      isChannel
          ? channelPacketBytes(bytes, utf8.encode(radio.name).length)
          : directPacketBytes(
              bytes,
              routeBytes: route == pathUnknown
                  ? 0
                  : (route & 0x3F) * ((route >> 6) + 1),
            ),
      radio,
    );
    if (time == Duration.zero) return null;
    final seconds = NumberFormat.decimalPatternDigits(
      locale: l10n.localeName,
      decimalDigits: 1,
    ).format(math.max(0.1, time.inMilliseconds / 1000));
    return l10n.sendingTakes(seconds);
  }
}
