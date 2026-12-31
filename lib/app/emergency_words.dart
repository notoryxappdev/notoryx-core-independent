import '../l10n/l10n.dart';
import '../radio/protocol/emergency_text.dart';

/// That [body] is an emergency message and how serious it says it is, in
/// the app's language, or that it is a drill. Null for any other message.
/// Its codes aren't explained, because the app can't be sure of them.
String? emergencyWords(AppLocalizations l10n, String body) {
  final emergency = EmergencyText.parse(body);
  if (emergency == null) {
    // Mistyped: more than what it is can't be said.
    return EmergencyText.startsUrgent(body) ? l10n.cmsgLevelUnclear : null;
  }
  final level = switch (emergency.severity) {
    EmergencySeverity.mayday => l10n.cmsgLevelMayday,
    EmergencySeverity.urgent => l10n.cmsgLevelUrgent,
    EmergencySeverity.safety => l10n.cmsgLevelSafety,
    EmergencySeverity.routine => l10n.cmsgLevelRoutine,
  };
  return emergency.isDrill ? l10n.cmsgDrill(level) : level;
}
