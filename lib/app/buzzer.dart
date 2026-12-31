/// The radio's buzzer, switched with text commands over the cable or
/// Bluetooth. Nothing goes on the air.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../radio/radio.dart';
import 'connection.dart';

/// The first firmware version code whose radios take text commands.
const buzzerMinVersionCode = 14;

/// What the radio said its buzzer is: on, off, or null when it has none or
/// answered something else.
bool? parseBuzzer(String reply) {
  var text = reply.trim().toLowerCase();
  if (text.startsWith('>')) text = text.substring(1).trim();
  return switch (text) {
    'on' => true,
    'off' => false,
    _ => null,
  };
}

/// Whether the radio took a change.
bool buzzerTaken(String reply) {
  var text = reply.trim().toLowerCase();
  if (text.startsWith('>')) text = text.substring(1).trim();
  return RegExp(r'^ok\b').hasMatch(text);
}

/// The connected radio's buzzer: on, off, or null where it can't be
/// switched. Asked once for each connection.
class Buzzer extends AsyncNotifier<bool?> {
  @override
  Future<bool?> build() async {
    // Only another connection asks again, not a changed setting.
    final sync = ref.watch(
      connectionProvider.select((s) => s is Connected ? s.sync : null),
    );
    final code = sync?.radio?.device.firmwareVersionCode ?? 0;
    if (sync == null || code < buzzerMinVersionCode) return null;
    try {
      return parseBuzzer(await sync.runRadioCommand('get buzzer'));
    } on RadioRequestException {
      return null;
    }
  }

  /// Switches it and says whether the radio took that. The switch only
  /// moves when it did.
  Future<bool> set({required bool on}) async {
    final connection = ref.read(connectionProvider);
    if (connection is! Connected) return false;
    try {
      final reply = await connection.sync.runRadioCommand(
        'set buzzer ${on ? 'on' : 'off'}',
      );
      if (!buzzerTaken(reply)) return false;
    } on RadioRequestException {
      return false;
    }
    final now = ref.mounted ? ref.read(connectionProvider) : null;
    if (now is Connected && now.sync == connection.sync) state = AsyncData(on);
    return true;
  }
}

final buzzerProvider = AsyncNotifierProvider<Buzzer, bool?>(Buzzer.new);
