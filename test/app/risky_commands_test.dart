import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/risky_commands.dart';

void main() {
  test('commands that erase or replace the key are found', () {
    for (final c in [
      'erase',
      '  ERASE ',
      'factory_reset',
      'format now',
      'wipefs',
      'set prv.key 00ff',
      '01|erase',
      '01|set prv.key 00ff',
    ]) {
      expect(commandLosesKey(c), isTrue, reason: c);
      expect(isDestructiveCommand(c), isTrue, reason: c);
    }
    for (final c in [
      'get prv.key',
      'log erase',
      'eraser',
      'set name erase',
      'ver',
      '',
    ]) {
      expect(commandLosesKey(c), isFalse, reason: c);
      expect(isDestructiveCommand(c), isFalse, reason: c);
    }
  });

  test('a reboot is confirmed but keeps the key', () {
    expect(isDestructiveCommand('reboot'), isTrue);
    expect(commandLosesKey('reboot'), isFalse);
  });

  test('the name shown leaves a private key out', () {
    expect(riskyCommandName('set prv.key 00ff'), 'set prv.key');
    expect(riskyCommandName('format now'), 'format');
  });

  test('update mode and stopping posts with no region are confirmed', () {
    for (final c in [
      'start ota',
      '4F|start ota',
      '  START  OTA ',
      'region denyf *',
    ]) {
      expect(isDestructiveCommand(c), isTrue, reason: c);
      expect(commandLosesKey(c), isFalse, reason: c);
    }
    expect(riskyCommandName('4F|start ota'), 'start ota');
    expect(riskyCommandName('region denyf *'), 'region denyf *');
    for (final c in [
      'start',
      'start ota now',
      'region denyf ny',
      'region allowf *',
      'region',
      'region save',
    ]) {
      expect(isDestructiveCommand(c), isFalse, reason: c);
    }
  });
}
