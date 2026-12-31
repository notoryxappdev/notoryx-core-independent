import 'dart:async';

import 'package:notoryx_core/app/repeater_command_line.dart';

/// A repeater's command line for tests: keeps settings, answers `get` and
/// `set`, and echoes each command's tag the way real firmware does.
class FakeRepeater {
  /// What the repeater holds, by setting name.
  final values = <String, String>{
    'name': 'Ridge Relay',
    'radio': '910.525,62.5,7,5',
    'tx': '22',
    'radio.rxgain': 'off',
    'lat': '47.5',
    'lon': '-122.25',
    'repeat': 'on',
    'allow.read.only': 'off',
    'multi.acks': '1',
    'loop.detect': 'minimal',
    'dutycycle': '50.0%',
    'af': '1.0',
    'advert.interval': '120',
    'flood.advert.interval': '12',
    'flood.max': '64',
    'owner.info': 'Sam|Hill club',
    'path.hash.mode': '0',
    'txdelay': '0.5',
    'direct.txdelay': '0.2',
    'rxdelay': '0',
    'int.thresh': '0',
    'agc.reset.interval': '0',
  };

  /// Every command received, without its tag.
  final commands = <String>[];

  /// Commands that get no answer at all.
  final silent = <String>{};

  /// Fixed answers by command, instead of the usual ones.
  final answers = <String, String>{};

  /// Settings that say OK but keep their old value.
  final stuck = <String>{};

  /// Whether answers carry the command's tag.
  bool echoTags = true;

  /// The answer to one tagged command as sent, or null for silence.
  String? answer(String tagged) {
    final (:tag, :text) = splitTag(tagged);
    commands.add(text);
    if (silent.contains(text)) return null;
    final reply = answers[text] ?? _reply(text);
    return echoTags && tag != null ? '$tag|$reply' : reply;
  }

  String _reply(String command) {
    if (command.startsWith('get ')) {
      final value = values[command.substring(4)];
      return value == null ? 'unknown config' : '> $value';
    }
    if (command.startsWith('set ')) {
      final rest = command.substring(4);
      final space = rest.indexOf(' ');
      final key = rest.substring(0, space);
      final value = rest.substring(space + 1);
      if (key == 'radio') {
        values[key] = value;
        return 'OK - reboot to apply';
      }
      if (!stuck.contains(key)) {
        values[key] = key == 'dutycycle' ? '$value%' : value;
      }
      return 'OK';
    }
    if (command.startsWith('password ')) {
      return 'password now: ${command.substring(9)}';
    }
    if (command.startsWith('time ')) return 'OK - clock set';
    if (command == 'advert' || command == 'advert.zerohop') return 'OK';
    return 'Unknown command';
  }

  /// A command line wired straight to this repeater.
  RepeaterCommandLine line({
    Duration wait = const Duration(milliseconds: 80),
    Duration lateWindow = lateReplyWindow,
    Duration answerAfter = Duration.zero,
  }) {
    final replies = StreamController<String>();
    return RepeaterCommandLine(
      send: (tagged) async {
        final reply = answer(tagged);
        if (reply != null) {
          Timer(answerAfter, () {
            if (!replies.isClosed) replies.add(reply);
          });
        }
      },
      replies: replies.stream,
      wait: () => wait,
      lateWindow: lateWindow,
      firstTag: 0x4F,
    );
  }
}
