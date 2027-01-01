/// Asking a repeater or room server for its status, and what its page shows
/// while the answer is on its way.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../radio/radio.dart';
import 'auto_send.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'remote_busy.dart';
import 'repeater_logins.dart' show loginDoubtProvider;
import 'repeater_report.dart' show noteRepeaterChecked;
import 'safety.dart' show safetyClockProvider;
import 'server_history.dart';

/// How many times a check asks before giving up when a person is waiting for
/// it. One that repeats by itself asks once each round, to save airtime.
const statusTries = 3;

/// Why a status check brought nothing.
enum StatusTrouble { notConnected, notSent, noAnswer }

/// One question for the status that is under way.
typedef StatusTry = ({
  /// Which try this is, from 1, and how many there are at most.
  int number,
  int of,

  /// Whether it went out by flood. Null until the radio has sent it.
  bool? flooded,

  /// How long its answer is waited for. Null until the radio has sent it.
  Duration? wait,
});

/// What a server's page knows about its status.
final class StatusCheckState {
  const StatusCheckState({
    this.status,
    this.trying,
    this.trouble,
    this.kept = 0,
  });

  /// The last answer since the page opened.
  final ServerStatus? status;

  /// The question under way, or null with none.
  final StatusTry? trying;

  /// Why the last check brought nothing, or null when it did.
  final StatusTrouble? trouble;

  /// Goes up with each answer that was stored.
  final int kept;

  bool get busy => trying != null;
}

/// The status of the server with this public key, for as long as its page
/// is open.
final statusCheckProvider = NotifierProvider.autoDispose
    .family<StatusCheck, StatusCheckState, String>(StatusCheck.new);

class StatusCheck extends Notifier<StatusCheckState> {
  StatusCheck(this.publicKey);

  final String publicKey;

  /// Whether the page has asked already, by itself or for the person.
  bool _asked = false;

  @override
  StatusCheckState build() => const StatusCheckState();

  /// Asks by itself once after a login, unless something more important is
  /// going on or the person has asked meanwhile.
  Future<void> afterLogin() async {
    bool may() =>
        ref.mounted &&
        !_asked &&
        !ref.read(coverModeProvider) &&
        !ref.read(remoteBusyProvider);
    if (!may()) return;
    if (await autoSendHold(ref) != null || !may()) return;
    await check();
  }

  /// Asks for the status, up to [tries] times while no answer comes.
  /// Does nothing while a check is under way.
  Future<void> check({int tries = statusTries}) async {
    if (state.busy) return;
    _asked = true;
    final connection = ref.read(connectionProvider);
    final radioKey = ref.read(radioKeyProvider);
    if (connection is! Connected || radioKey == null) {
      return _show(trouble: StatusTrouble.notConnected);
    }
    final store = ref.read(storeProvider);
    final clock = ref.read(safetyClockProvider);
    final server = PublicKey.fromHex(publicKey);
    ServerStatus? status;
    try {
      for (var n = 1; n <= tries && status == null; n++) {
        // Asking again is the app's own doing, so that keeps still for what
        // matters more, and ends with the page or the connection.
        if (n > 1) {
          if (!ref.mounted || ref.read(coverModeProvider)) break;
          if (await autoSendHold(ref) != null || !ref.mounted) break;
          if (!identical(ref.read(connectionProvider), connection)) break;
        }
        _show(trying: (number: n, of: tries, flooded: null, wait: null));
        status = await connection.sync.requestStatus(
          server,
          onSent: (sent, wait) {
            if (!ref.mounted) return;
            _show(
              trying: (number: n, of: tries, flooded: sent.flooded, wait: wait),
            );
          },
        );
      }
    } on RadioRequestException {
      if (ref.mounted) _show(trouble: StatusTrouble.notSent);
      return;
    } on Object {
      if (ref.mounted) _show();
      rethrow;
    }
    // An answer counts even when the page has closed meanwhile.
    if (status != null) {
      final at = clock();
      await keepServerCheck(store, radioKey, publicKey, status, at);
      await noteRepeaterChecked(store, radioKey, publicKey, at);
    }
    if (!ref.mounted) return;
    final doubt = ref.read(loginDoubtProvider(publicKey).notifier);
    if (status == null) {
      doubt.missed();
      return _show(trouble: StatusTrouble.noAnswer);
    }
    doubt.answered();
    state = StatusCheckState(status: status, kept: state.kept + 1);
  }

  void _show({StatusTry? trying, StatusTrouble? trouble}) =>
      state = StatusCheckState(
        status: state.status,
        kept: state.kept,
        trying: trying,
        trouble: trouble,
      );
}
