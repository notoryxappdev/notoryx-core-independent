// The frequency hopping screen reads the radio's answer to `get fhss`,
// fills its form from it, and sends plans back as command-line text.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/fhss_screen.dart';

const _plan = '50,1,902.000,928.000,125.000,7,5';
const _off = '> $_plan off';
const _locked = '> $_plan auto locked slot=3 hz=912140000 radio2=off';
const _searching = '> $_plan auto search slot=0 hz=902260000 radio2=off';

/// Stands in for the radio's command line.
class _Radio {
  _Radio(this.status);

  /// What `get fhss` answers.
  String status;

  /// What `set fhss ...` answers.
  String setReply = 'OK - FHSS auto, radio2 suspended';

  /// What `get fhss` answers once a plan has been set.
  String? statusAfterSet;
  bool fails = false;
  final sent = <String>[];
  int running = 0;
  int mostAtOnce = 0;

  /// What `get fhss.rules` answers, and how often it was asked.
  String rules = 'Unknown command';
  int rulesAsked = 0;

  Future<String> run(String command) async {
    if (command == 'get fhss.rules') {
      rulesAsked++;
      if (fails) throw Exception('no reply');
      return rules;
    }
    sent.add(command);
    if (command.startsWith('set fhss.rules ')) {
      if (setReply.startsWith('OK')) rules = '> ${command.split(' ').last}';
      return setReply;
    }
    running++;
    if (running > mostAtOnce) mostAtOnce = running;
    await Future<void>.delayed(const Duration(milliseconds: 10));
    running--;
    if (fails) throw Exception('no reply');
    if (command == 'get fhss') return status;
    if (setReply.startsWith('OK') && statusAfterSet != null) {
      status = statusAfterSet!;
    }
    return setReply;
  }
}

void main() {
  Future<void> open(WidgetTester tester, _Radio radio) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: FhssSettingsView(run: radio.run),
      ),
    );
    await tester.pumpAndSettle();
  }

  String field(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

  FilledButton applyButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const ValueKey('fhss-apply')));

  testWidgets('says so when the firmware has no hopping', (tester) async {
    final radio = _Radio('Unknown command');
    await open(tester, radio);

    expect(radio.sent, ['get fhss']);
    expect(find.textContaining('doesn’t support frequency hopping'), findsOne);
    expect(find.byKey(const ValueKey('fhss-apply')), findsNothing);
    expect(find.byKey(const ValueKey('fhss-count')), findsNothing);
  });

  testWidgets('says the same when the radio refuses the command', (
    tester,
  ) async {
    final radio = _Radio(_off)..fails = true;
    await open(tester, radio);

    expect(find.textContaining('doesn’t support frequency hopping'), findsOne);
    expect(find.byKey(const ValueKey('fhss-apply')), findsNothing);
  });

  testWidgets('fills the form from the saved plan while hopping is off', (
    tester,
  ) async {
    final radio = _Radio('> 64,7,3,902.500,928.000,62.500,9,6 off');
    await open(tester, radio);

    expect(find.text('Off'), findsOne);
    expect(find.text('64,7,3,902.500,928.000,62.500,9,6'), findsOne);
    expect(field(tester, 'fhss-count'), '64');
    expect(field(tester, 'fhss-low'), '902.5');
    expect(field(tester, 'fhss-high'), '928');
    expect(field(tester, 'fhss-bandwidth'), '62.5');
    expect(find.text('SF9'), findsOne);
    expect(find.text('4/6'), findsOne);
    expect(find.text('Automatic'), findsOne);
    expect(find.byKey(const ValueKey('fhss-turn-off')), findsNothing);

    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    expect(field(tester, 'fhss-order-seed'), '7');
    expect(field(tester, 'fhss-spacing-seed'), '3');
  });

  testWidgets('shows the slot and frequency while hopping', (tester) async {
    final radio = _Radio(_locked);
    await open(tester, radio);

    expect(find.text('Locked'), findsOne);
    expect(find.text('3'), findsOne);
    expect(find.text('912.140 MHz'), findsOne);
    // 26 MHz over 50 channels, 50 slots of 400 ms.
    expect(find.text('520 kHz'), findsOne);
    expect(find.text('20 s'), findsOne);
    expect(find.byKey(const ValueKey('fhss-turn-off')), findsOne);
  });

  testWidgets('the firmware’s own US rules can be switched', (tester) async {
    final radio = _Radio(_off)..rules = '> off';
    await open(tester, radio);
    final tile = find.byKey(const ValueKey('fhss-rules'));
    bool on() => tester.widget<SwitchListTile>(tile).value;
    expect(on(), isFalse);

    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(radio.sent, contains('set fhss.rules fcc'));
    expect(on(), isTrue);

    // A refused change shows what the radio still has.
    radio.setReply = 'Error';
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(radio.sent, contains('set fhss.rules off'));
    expect(on(), isTrue);
  });

  testWidgets('without that switch in the firmware there is none here', (
    tester,
  ) async {
    for (final answer in ['Unknown command', '> maybe', 'fcc', '']) {
      final radio = _Radio(_off)..rules = answer;
      await open(tester, radio);
      expect(find.byKey(const ValueKey('fhss-rules')), findsNothing);
      expect(radio.rulesAsked, 1, reason: answer);
      await tester.pumpWidget(const SizedBox());
    }
    // Firmware without hopping isn't even asked.
    final radio = _Radio('Unknown command');
    await open(tester, radio);
    expect(radio.rulesAsked, 0);
  });

  testWidgets('apply asks first, then sends the plan', (tester) async {
    final radio = _Radio(_off)..statusAfterSet = _locked;
    await open(tester, radio);

    await tester.enterText(find.byKey(const ValueKey('fhss-count')), '60');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('fhss-apply')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Every radio on your mesh'), findsOne);
    expect(radio.sent, ['get fhss']);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(radio.sent, ['get fhss']);

    await tester.tap(find.byKey(const ValueKey('fhss-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fhss-apply-confirm')));
    await tester.pumpAndSettle();

    expect(radio.sent, [
      'get fhss',
      'set fhss 60,1,902.000,928.000,125.000,7,5',
      'get fhss',
    ]);
    expect(find.text('Locked'), findsOne);
    // Locked already, so there is nothing to wait for.
    await tester.pump(const Duration(seconds: 10));
    expect(radio.sent, hasLength(3));
  });

  testWidgets('a mode other than automatic is sent after the plan', (
    tester,
  ) async {
    final radio = _Radio(_off)
      ..statusAfterSet = '> $_plan leader leader slot=1 hz=902260000';
    await open(tester, radio);

    await tester.tap(find.byKey(const ValueKey('fhss-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leader').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fhss-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fhss-apply-confirm')));
    await tester.pumpAndSettle();

    expect(radio.sent, [
      'get fhss',
      'set fhss $_plan',
      'set fhss leader',
      'get fhss',
    ]);
    expect(radio.mostAtOnce, 1);
  });

  testWidgets('shows what the radio said when it refuses a plan', (
    tester,
  ) async {
    final radio = _Radio(_off)..setReply = 'Err - radio cannot tune plan';
    await open(tester, radio);

    await tester.tap(find.byKey(const ValueKey('fhss-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Follow only').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fhss-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fhss-apply-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('Err - radio cannot tune plan'), findsOne);
    // The mode isn't sent once the plan has been refused.
    expect(radio.sent, ['get fhss', 'set fhss $_plan', 'get fhss']);
    await tester.pump(const Duration(seconds: 10));
    expect(radio.sent, hasLength(3));
  });

  testWidgets('a radio still searching when the screen opens is followed', (
    tester,
  ) async {
    final radio = _Radio(_searching);
    await open(tester, radio);
    expect(find.text('Searching'), findsOne);
    expect(radio.sent, ['get fhss']);

    radio.status = _locked;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 50));
    expect(radio.sent, hasLength(2));
    expect(find.text('Locked'), findsOne);

    await tester.pump(const Duration(seconds: 10));
    expect(radio.sent, hasLength(2));
  });

  testWidgets('after applying, asks every 2 s until the radio is locked', (
    tester,
  ) async {
    final radio = _Radio(_off)..statusAfterSet = _searching;
    await open(tester, radio);

    await tester.tap(find.byKey(const ValueKey('fhss-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fhss-apply-confirm')));
    await tester.pumpAndSettle();
    expect(radio.sent, hasLength(3));
    expect(find.text('Searching'), findsOne);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 50));
    expect(radio.sent, hasLength(4));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 50));
    expect(radio.sent, hasLength(5));

    radio.status = _locked;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 50));
    expect(radio.sent, hasLength(6));
    expect(find.text('Locked'), findsOne);

    await tester.pump(const Duration(seconds: 10));
    expect(radio.sent, hasLength(6));
    expect(radio.sent.skip(3), everyElement('get fhss'));
    expect(radio.mostAtOnce, 1);
  });

  testWidgets('gives up asking after a minute', (tester) async {
    final radio = _Radio(_off)..statusAfterSet = _searching;
    await open(tester, radio);

    await tester.tap(find.byKey(const ValueKey('fhss-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fhss-apply-confirm')));
    await tester.pumpAndSettle();

    for (var i = 0; i < 45; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    await tester.pump(const Duration(milliseconds: 50));
    // The first status, the plan, the status after it, then 30 more.
    expect(radio.sent, hasLength(33));
  });

  testWidgets('stops asking when the screen is closed', (tester) async {
    final radio = _Radio(_off)..statusAfterSet = _searching;
    await open(tester, radio);

    await tester.tap(find.byKey(const ValueKey('fhss-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('fhss-apply-confirm')));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());

    await tester.pump(const Duration(seconds: 10));
    expect(radio.sent, hasLength(3));
  });

  testWidgets('turning hopping off sends set fhss off', (tester) async {
    final radio = _Radio(_locked)
      ..setReply = 'OK'
      ..statusAfterSet = _off;
    await open(tester, radio);

    await tester.tap(find.byKey(const ValueKey('fhss-turn-off')));
    await tester.pumpAndSettle();

    expect(radio.sent, ['get fhss', 'set fhss off', 'get fhss']);
    expect(find.text('Off'), findsOne);
    expect(find.byKey(const ValueKey('fhss-turn-off')), findsNothing);
  });

  testWidgets('a plan the radio would refuse can’t be applied', (tester) async {
    final radio = _Radio(_off);
    await open(tester, radio);
    expect(applyButton(tester).onPressed, isNotNull);

    await tester.enterText(find.byKey(const ValueKey('fhss-count')), '1');
    await tester.pump();
    expect(applyButton(tester).onPressed, isNull);
    expect(find.text('Use between 2 and 128 channels.'), findsOne);

    await tester.enterText(find.byKey(const ValueKey('fhss-count')), '50');
    await tester.enterText(find.byKey(const ValueKey('fhss-low')), 'abc');
    await tester.pump();
    expect(applyButton(tester).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('fhss-apply')));
    await tester.pumpAndSettle();
    expect(radio.sent, ['get fhss']);
  });

  testWidgets('warns, without blocking, about plans outside the US rules', (
    tester,
  ) async {
    final radio = _Radio(_off);
    await open(tester, radio);
    // The radio's own plan already has long packets to warn about.
    expect(find.textContaining('advisory checks'), findsOne);
    expect(find.textContaining('stay on one channel longer'), findsOne);
    expect(find.textContaining('outside 902–928 MHz'), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('fhss-count')), '40');
    await tester.enterText(find.byKey(const ValueKey('fhss-high')), '930');
    await tester.pump();

    expect(find.textContaining('advisory checks'), findsOne);
    expect(find.text('Part of this range is outside 902–928 MHz.'), findsOne);
    expect(
      find.text(
        'The US rule asks for at least 50 hopping channels at this bandwidth.',
      ),
      findsOne,
    );
    expect(applyButton(tester).onPressed, isNotNull);
  });

  testWidgets('the presets fill the form', (tester) async {
    final radio = _Radio('> 20,1,902.000,928.000,250.000,8,5 off');
    await open(tester, radio);

    await tester.tap(find.byKey(const ValueKey('fhss-preset-default')));
    await tester.pump();
    expect(field(tester, 'fhss-count'), '64');
    expect(field(tester, 'fhss-bandwidth'), '125');
    expect(find.text('SF7'), findsOne);

    await tester.tap(find.byKey(const ValueKey('fhss-preset-us50')));
    await tester.pump();
    expect(field(tester, 'fhss-count'), '50');
  });
}
