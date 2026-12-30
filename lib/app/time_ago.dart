import '../l10n/l10n.dart';

/// "just now", "5 min ago", "3 h ago", "2 days ago". [unixSeconds] is the
/// node's own clock, so a node with a wrong clock can look old or new.
String timeAgo(int unixSeconds, DateTime now, [AppLocalizations? l10n]) {
  if (unixSeconds <= 0) return l10n?.agoNever ?? 'never';
  final seconds = now.millisecondsSinceEpoch ~/ 1000 - unixSeconds;
  if (seconds < 60) return l10n?.agoJustNow ?? 'just now';
  if (seconds < 3600) {
    return l10n?.agoMinutes(seconds ~/ 60) ?? '${seconds ~/ 60} min ago';
  }
  if (seconds < 86400) {
    return l10n?.agoHours(seconds ~/ 3600) ?? '${seconds ~/ 3600} h ago';
  }
  final days = seconds ~/ 86400;
  return l10n?.agoDaysLong(days) ??
      (days == 1 ? '1 day ago' : '$days days ago');
}
