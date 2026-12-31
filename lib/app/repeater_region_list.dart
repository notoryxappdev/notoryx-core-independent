/// The regions held by one repeater, read over its command line, and the
/// switches that say which of them it passes floods on for.
library;

import 'dart:convert';

import 'repeater_command_line.dart';
import 'repeater_regions.dart';
import 'repeater_settings.dart';

/// Lists the repeater's regions as a tree.
const regionTreeCommand = 'region';

/// Lists the regions floods are passed on for, with commas between them.
const regionAllowedCommand = 'region list allowed';

/// Lists the regions floods are stopped for.
const regionDeniedCommand = 'region list denied';

/// Replies are cut a little under 150 bytes. One this long may have lost
/// its end.
const regionReplyCutBytes = 140;

/// Whether [reply] is long enough to have been cut.
bool regionReplyMayBeCut(String reply) =>
    utf8.encode(reply).length >= regionReplyCutBytes;

/// One region on a repeater.
final class RepeaterRegion {
  const RepeaterRegion({
    required this.name,
    this.depth = 0,
    this.home = false,
    required this.allowed,
  });

  /// `*` stands for posts that carry no region.
  final String name;

  /// How far inside other regions it sits; 0 is the top.
  final int depth;

  /// Whether this is the repeater's home region.
  final bool home;

  /// Whether floods in this region are passed on.
  final bool allowed;

  bool get isNoRegion => name == noRegionName;

  RepeaterRegion copyWith({bool? allowed}) => RepeaterRegion(
    name: name,
    depth: depth,
    home: home,
    allowed: allowed ?? this.allowed,
  );

  @override
  bool operator ==(Object other) =>
      other is RepeaterRegion &&
      other.name == name &&
      other.depth == depth &&
      other.home == home &&
      other.allowed == allowed;

  @override
  int get hashCode => Object.hash(name, depth, home, allowed);

  @override
  String toString() =>
      'RepeaterRegion($name, depth $depth'
      '${home ? ', home' : ''}${allowed ? ', allowed' : ''})';
}

String _withoutArrow(String reply) =>
    reply.replaceFirst(RegExp(r'^\s*-?>\s?'), '');

/// Reads the answer to `region`: one region per line, one space deeper for
/// each level, `^` after the home region and ` F` when floods are passed
/// on. The first line is `*`, for posts with no region. Null when [reply]
/// isn't that list.
List<RepeaterRegion>? parseRegionTree(String reply) {
  final lines = [
    for (final line in _withoutArrow(reply).split('\n'))
      if (line.trim().isNotEmpty) line.replaceAll('\r', ''),
  ];
  if (lines.isEmpty || !lines.first.trimLeft().startsWith(noRegionName)) {
    return null;
  }
  final out = <RepeaterRegion>[];
  for (final line in lines) {
    var rest = line.trimLeft();
    final depth = line.length - rest.length;
    rest = rest.trimRight();
    var allowed = false;
    var home = false;
    // The marks come after the name, in either order.
    for (var changed = true; changed;) {
      changed = false;
      if (rest.endsWith(' F')) {
        allowed = true;
        rest = rest.substring(0, rest.length - 2).trimRight();
        changed = true;
      }
      if (rest.endsWith('^') && rest.length > 1) {
        home = true;
        rest = rest.substring(0, rest.length - 1).trimRight();
        changed = true;
      }
    }
    if (rest.isEmpty || rest.contains(' ')) return null;
    if (out.any((r) => r.name == rest)) continue;
    out.add(
      RepeaterRegion(name: rest, depth: depth, home: home, allowed: allowed),
    );
  }
  return out;
}

/// Reads the answer to `region list allowed` or `region list denied`:
/// names with commas between them, or `-none-`. Null when [reply] isn't a
/// list, such as an error.
List<String>? parseRegionNameList(String reply) {
  final text = _withoutArrow(reply).trim();
  if (text.isEmpty) return null;
  if (text == '-none-') return const [];
  final names = [
    for (final part in text.split(','))
      if (part.trim().isNotEmpty) part.trim(),
  ];
  // Anything with spaces inside a name is a sentence, not a list.
  if (names.any((n) => n.contains(RegExp(r'\s')))) return null;
  return names.toSet().toList();
}

/// A repeater's regions as far as they could be read.
typedef RepeaterRegionList = ({
  List<RepeaterRegion> regions,

  /// Whether some regions may be missing, because an answer was cut and
  /// the rest could not be filled in.
  bool incomplete,
});

/// Puts a cut tree together with the allowed and denied lists. The last
/// entry of anything that was cut may be half a name, so it only counts
/// when another answer confirms it. [allowed] and [denied] are null when
/// the repeater didn't answer them.
RepeaterRegionList mergeRegionAnswers({
  required String tree,
  String? allowed,
  String? denied,
}) {
  final parsed = parseRegionTree(tree) ?? const <RepeaterRegion>[];
  if (!regionReplyMayBeCut(tree)) {
    return (regions: parsed, incomplete: false);
  }
  var incomplete = false;
  List<String>? names(String? reply) {
    final list = reply == null ? null : parseRegionNameList(reply);
    if (list == null) {
      incomplete = true;
      return null;
    }
    if (regionReplyMayBeCut(reply!)) {
      incomplete = true;
      // The last name may have lost its end.
      return list.isEmpty ? list : list.sublist(0, list.length - 1);
    }
    return list;
  }

  final allow = names(allowed);
  final deny = names(denied);
  final known = {...?allow, ...?deny};
  final regions = [...parsed];
  if (regions.isNotEmpty) {
    final last = regions.last;
    // Cut in the middle of the last line: keep it only if a list knows it,
    // and don't trust its marks.
    if (!known.contains(last.name)) {
      regions.removeLast();
      if (allow == null || deny == null) incomplete = true;
    }
  }
  final out = <RepeaterRegion>[
    for (final r in regions)
      r.copyWith(
        allowed: (allow?.contains(r.name) ?? false)
            ? true
            : (deny?.contains(r.name) ?? false)
            ? false
            : r.allowed,
      ),
  ];
  final seen = {for (final r in out) r.name};
  for (final name in [...?allow]) {
    if (seen.add(name)) out.add(RepeaterRegion(name: name, allowed: true));
  }
  for (final name in [...?deny]) {
    if (seen.add(name)) out.add(RepeaterRegion(name: name, allowed: false));
  }
  // The line for posts with no region always leads.
  out.sort(
    (a, b) => a.isNoRegion == b.isNoRegion ? 0 : (a.isNoRegion ? -1 : 1),
  );
  return (regions: out, incomplete: incomplete);
}

/// What came of reading a repeater's regions.
sealed class RegionRead {
  const RegionRead();
}

/// The list, whole or not.
final class RegionReadDone extends RegionRead {
  const RegionReadDone(this.list);

  final RepeaterRegionList list;
}

/// The repeater said something that isn't a region list.
final class RegionReadRefused extends RegionRead {
  const RegionReadRefused(this.reply);

  final String reply;
}

/// No answer, or the radio could not send the question.
final class RegionReadFailed extends RegionRead {
  const RegionReadFailed({required this.sent});

  /// False when the question never went out.
  final bool sent;
}

/// Asks the repeater for its regions. When the answer is long enough to
/// have been cut, the allowed and denied lists are asked for as well.
Future<RegionRead> readRepeaterRegions(
  RepeaterCommandLine line, {
  Duration gap = Duration.zero,
}) async {
  final tree = await line.ask(regionTreeCommand, attempts: 2);
  switch (tree) {
    case CommandNotSent():
      return const RegionReadFailed(sent: false);
    case CommandNoReply():
      return const RegionReadFailed(sent: true);
    case CommandAnswered(:final text):
      if (parseRegionTree(text) == null) return RegionReadRefused(text);
      if (!regionReplyMayBeCut(text)) {
        return RegionReadDone(mergeRegionAnswers(tree: text));
      }
      Future<String?> list(String command) async {
        await Future<void>.delayed(gap);
        final reply = await line.ask(command);
        return reply is CommandAnswered ? reply.text : null;
      }

      final allowed = await list(regionAllowedCommand);
      final denied = await list(regionDeniedCommand);
      return RegionReadDone(
        mergeRegionAnswers(tree: text, allowed: allowed, denied: denied),
      );
  }
}

/// How one command went.
enum CommandOutcome { ok, refused, noReply, notSent }

/// One command of a run, with what the repeater said to it. [outcome] is
/// null for a command that was never reached.
typedef CommandLineResult = ({
  String command,
  CommandOutcome? outcome,
  String reply,
});

/// Sends [command] and judges the answer: only one that starts with OK is
/// a success. An error or anything else the repeater says is a failure.
Future<CommandLineResult> runRegionCommand(
  RepeaterCommandLine line,
  String command,
) async {
  final reply = await line.ask(command);
  return switch (reply) {
    CommandAnswered(:final text) => (
      command: command,
      outcome: parseSetReply(text) == SetResult.refused
          ? CommandOutcome.refused
          : CommandOutcome.ok,
      reply: text.trim(),
    ),
    CommandNoReply() => (
      command: command,
      outcome: CommandOutcome.noReply,
      reply: '',
    ),
    CommandNotSent() => (
      command: command,
      outcome: CommandOutcome.notSent,
      reply: '',
    ),
  };
}

/// The command that turns floods in region [name] on or off.
String regionFloodCommand(String name, {required bool allow}) =>
    allow ? 'region allowf $name' : 'region denyf $name';

/// The commands that take [before] to [after]: one per switch that moved.
/// What is let through comes first and posts with no region are stopped
/// last, so a run that breaks off never leaves less getting through than
/// asked for.
List<String> regionChangeCommands(
  List<RepeaterRegion> before,
  List<RepeaterRegion> after,
) {
  final was = {for (final r in before) r.name: r.allowed};
  final moved = [
    for (final r in after)
      if (was[r.name] != null && was[r.name] != r.allowed) r,
  ];
  return [
    for (final r in moved)
      if (r.allowed) regionFloodCommand(r.name, allow: true),
    for (final r in moved)
      if (!r.allowed && !r.isNoRegion) regionFloodCommand(r.name, allow: false),
    for (final r in moved)
      if (!r.allowed && r.isNoRegion) regionFloodCommand(r.name, allow: false),
  ];
}

/// Whether [lines] hold a region that could not be added or allowed. Then
/// posts with no region must not be stopped, and nothing may be saved: the
/// repeater could end up passing on next to nothing for good.
bool regionRunHeldBack(Iterable<CommandLineResult> lines) => lines.any(
  (l) =>
      l.outcome != null &&
      l.outcome != CommandOutcome.ok &&
      (l.command.startsWith('region put ') ||
          l.command.startsWith('region allowf ')),
);

/// How applying switches went.
typedef RegionApplyResult = ({
  /// Every change, then the save if it was sent.
  List<CommandLineResult> lines,

  /// How many changes the repeater took.
  int changed,

  /// Whether the repeater wrote its list to storage. When changes were
  /// taken but this is false, a restart loses them.
  bool saved,
});

/// Sends [changes] one by one and stops at the first that fails. Whatever
/// did change is still saved, unless [regionRunHeldBack]. [onProgress]
/// hears each result as it comes.
Future<RegionApplyResult> applyRegionChanges(
  RepeaterCommandLine line,
  List<String> changes, {
  Duration gap = Duration.zero,
  void Function(List<CommandLineResult> soFar)? onProgress,
}) async {
  final lines = <CommandLineResult>[];
  var changed = 0;
  var stopped = false;
  for (final command in changes) {
    if (stopped) {
      lines.add((command: command, outcome: null, reply: ''));
      continue;
    }
    if (lines.isNotEmpty) await Future<void>.delayed(gap);
    final result = await runRegionCommand(line, command);
    lines.add(result);
    onProgress?.call(List.unmodifiable(lines));
    if (result.outcome == CommandOutcome.ok) {
      changed++;
    } else {
      stopped = true;
    }
  }
  var saved = false;
  if (changed > 0 && !regionRunHeldBack(lines)) {
    await Future<void>.delayed(gap);
    final save = await runRegionCommand(line, regionSaveCommand);
    lines.add(save);
    saved = save.outcome == CommandOutcome.ok;
    onProgress?.call(List.unmodifiable(lines));
  }
  return (lines: lines, changed: changed, saved: saved);
}

/// Sends every command of a region setup and keeps each answer. A failed
/// line doesn't stop the rest: the repeater's own answers show what took.
/// The save at the end is skipped when nothing before it worked, and so are
/// it and stopping posts with no region when [regionRunHeldBack].
Future<List<CommandLineResult>> runRegionSetup(
  RepeaterCommandLine line,
  List<String> commands, {
  Duration gap = Duration.zero,
  void Function(List<CommandLineResult> soFar)? onProgress,
}) async {
  final lines = <CommandLineResult>[];
  for (final command in commands) {
    final isSave = command == regionSaveCommand;
    if (isSave && !lines.any((l) => l.outcome == CommandOutcome.ok) ||
        (isSave || command == denyNoRegionCommand) &&
            regionRunHeldBack(lines)) {
      lines.add((command: command, outcome: null, reply: ''));
      continue;
    }
    // Once the radio can't send, the rest would only fail the same way.
    if (lines.lastOrNull?.outcome == CommandOutcome.notSent ||
        (lines.isNotEmpty && lines.last.outcome == null && !isSave)) {
      lines.add((command: command, outcome: null, reply: ''));
      continue;
    }
    if (lines.isNotEmpty) await Future<void>.delayed(gap);
    lines.add(await runRegionCommand(line, command));
    onProgress?.call(List.unmodifiable(lines));
  }
  return lines;
}
